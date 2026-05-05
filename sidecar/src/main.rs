// Cops & Robbers per-game task orchestrator.
//
// Runs as a sidecar container alongside the Godot server. The lobby task
// exposes /provision-game, /fetch-replay, and /reconcile; game tasks expose
// /teardown and /upload-replay. Godot reaches this process over localhost
// HTTP. AWS credentials come from the ECS task role.

use std::collections::{HashMap, HashSet};
use std::env;
use std::net::SocketAddr;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use aws_config::BehaviorVersion;
use aws_sdk_ecs::types as ecs_t;
use aws_sdk_ecs::Client as EcsClient;
use aws_sdk_elasticloadbalancingv2::types as elb_t;
use aws_sdk_elasticloadbalancingv2::Client as ElbClient;
use aws_sdk_dynamodb::types as ddb_t;
use aws_sdk_dynamodb::Client as DdbClient;
use aws_sdk_s3::primitives::ByteStream;
use aws_sdk_s3::Client as S3Client;
use base64::Engine;
use axum::{
    extract::State,
    http::StatusCode,
    response::{IntoResponse, Response},
    routing::{get, post},
    Json, Router,
};
use rand::Rng;
use serde::{Deserialize, Serialize};
use tokio::net::TcpListener;
use tokio::time::{sleep, Instant};
use tracing::{info, warn};

const TAG_ALPHABET: &[u8] = b"abcdefghjkmnpqrstuvwxyz23456789";
const WARM_POOL_TARGET: usize = 1;
const WARM_SLOT_TTL_SECS: i64 = 30 * 60;
const REFILLER_INTERVAL_SECS: u64 = 10;
const SWEEPER_INTERVAL_SECS: u64 = 60;
const RESERVE_GRACE_SECS: u64 = 5;
// A game match has a hard cap. If a game task is still RUNNING this long
// after assignment, the sweeper force-stops it and tears down the
// listener/TG. 90 minutes is well past any reasonable Cops & Robbers match.
const MAX_GAME_DURATION_SECS: i64 = 90 * 60;

#[derive(Clone, Serialize)]
struct WarmSlot {
    slot_id: String,
    task_arn: String,
    task_ip: String,
    listener_port: i32,
    listener_arn: String,
    tg_arn: String,
    created_at: i64,
}

// Tracks a game task that has been assigned (the lobby pushed an Assignment
// to a warm slot's sidecar). Used by the sweeper to force-stop runaway
// games and to free AWS resources promptly when a game ends.
#[derive(Clone, Serialize)]
struct AssignedTask {
    game_id: String,
    slot: WarmSlot,
    assigned_at: i64,
}

#[derive(Clone)]
struct AppState {
    mode: String,
    stack_tag: String,
    nlb_arn: String,
    nlb_dns: String,
    cluster: String,
    game_port: i32,
    health_port: i32,
    control_port: i32,
    replay_bucket: String,
    voice_bucket: String,
    reports_table: String,
    ecs: EcsClient,
    elb: ElbClient,
    s3: S3Client,
    ddb: DdbClient,
    http: reqwest::Client,
    // Lobby-only.
    warm_pool: Arc<Mutex<Vec<WarmSlot>>>,
    reservations: Arc<Mutex<HashMap<String, WarmSlot>>>,
    assigned: Arc<Mutex<HashMap<String, AssignedTask>>>,
    pool_inflight: Arc<AtomicUsize>,
    // Game-only.
    assignment: Arc<Mutex<Option<Assignment>>>,
}

#[derive(Deserialize, Serialize, Clone)]
struct CopsPeer {
    username: String,
    #[serde(default)]
    stable_id: Option<String>,
    token: String,
}

#[derive(Deserialize)]
struct ProvisionRequest {
    game_id: String,
    game_name: String,
    map_key: String,
    creator: String,
    expected_peers: Vec<CopsPeer>,
    #[serde(default)]
    bot_names: Vec<String>,
}

#[derive(Serialize)]
struct ProvisionResponse {
    host: String,
    port: i32,
    task_arn: String,
    listener_arn: String,
    tg_arn: String,
}

#[derive(Deserialize)]
struct ReserveRequest {
    game_id: String,
}

#[derive(Deserialize)]
struct ReleaseRequest {
    game_id: String,
}

// Lobby's payload to a game-mode sidecar's POST /assign. Same shape as
// ProvisionRequest with the listener/TG ARNs the warm slot already owns
// (the game task uses these later to call /teardown).
#[derive(Serialize, Deserialize, Clone)]
struct Assignment {
    game_id: String,
    game_name: String,
    map_key: String,
    creator: String,
    expected_peers: Vec<CopsPeer>,
    bot_names: Vec<String>,
    listener_arn: String,
    tg_arn: String,
}

#[derive(Serialize)]
struct ReserveResponse {
    ok: bool,
    ready: bool,
    slot: WarmSlot,
}

#[derive(Serialize)]
struct WarmPoolStatusResponse {
    pool_size: usize,
    reservations: usize,
    assigned: usize,
    inflight: usize,
    slots: Vec<WarmSlot>,
    assigned_games: Vec<AssignedTask>,
}

#[derive(Deserialize)]
struct TeardownRequest {
    listener_arn: String,
    tg_arn: String,
}

#[derive(Deserialize)]
struct UploadReplayRequest {
    game_id: String,
    game: serde_json::Value,
    moves: serde_json::Value,
    #[serde(default)]
    players: serde_json::Value,
}

#[derive(Deserialize)]
struct FetchReplayRequest {
    game_id: String,
}

#[derive(Deserialize)]
struct ReportRequest {
    report_id: String,
    reporter: String,
    reported: String,
    game_id: String,
    #[serde(default)]
    reason: String,
    ts: i64,
    #[serde(default)]
    audio_b64: String,
}

#[derive(Serialize)]
struct ReportResponse {
    ok: bool,
    report_id: String,
    s3_key: String,
}

const VOICE_REPORT_TTL_DAYS: i64 = 14;

#[derive(Serialize)]
struct FetchReplayResponse {
    game: serde_json::Value,
    moves: serde_json::Value,
    #[serde(default, skip_serializing_if = "is_null")]
    players: serde_json::Value,
}

fn is_null(v: &serde_json::Value) -> bool {
    v.is_null()
}

struct AppError {
    status: StatusCode,
    detail: String,
}

impl AppError {
    fn new(status: StatusCode, detail: impl Into<String>) -> Self {
        Self { status, detail: detail.into() }
    }
    fn server(detail: impl Into<String>) -> Self {
        Self::new(StatusCode::INTERNAL_SERVER_ERROR, detail)
    }
}

impl IntoResponse for AppError {
    fn into_response(self) -> Response {
        (
            self.status,
            Json(serde_json::json!({ "detail": self.detail })),
        )
            .into_response()
    }
}

fn err_str<E: std::fmt::Display>(e: &E) -> String {
    format!("{}", e)
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| "info".into()),
        )
        .init();

    let region = env::var("AWS_REGION").unwrap_or_else(|_| "us-east-1".into());
    let mode = env::var("COPS_MODE").unwrap_or_else(|_| "lobby".into());
    let stack_tag = env::var("COPS_STACK").unwrap_or_else(|_| "cops".into());
    let nlb_arn = env::var("COPS_NLB_ARN").unwrap_or_default();
    let nlb_dns = env::var("COPS_NLB_DNS").unwrap_or_default();
    let cluster = env::var("COPS_CLUSTER").unwrap_or_default();
    let replay_bucket = env::var("COPS_REPLAY_BUCKET").unwrap_or_default();
    let voice_bucket = env::var("COPS_VOICE_BUCKET").unwrap_or_default();
    let reports_table = env::var("COPS_REPORTS_TABLE").unwrap_or_default();
    let game_port: i32 = env::var("COPS_GAME_PORT")
        .ok()
        .and_then(|v| v.parse().ok())
        .unwrap_or(24565);
    let health_port: i32 = env::var("COPS_HEALTH_PORT")
        .ok()
        .and_then(|v| v.parse().ok())
        .unwrap_or(4434);
    let control_port: i32 = env::var("COPS_CONTROL_PORT")
        .ok()
        .and_then(|v| v.parse().ok())
        .unwrap_or(8081);

    let aws_cfg = aws_config::defaults(BehaviorVersion::latest())
        .region(aws_config::Region::new(region))
        .load()
        .await;

    let state = Arc::new(AppState {
        mode: mode.clone(),
        stack_tag,
        nlb_arn,
        nlb_dns,
        cluster,
        game_port,
        health_port,
        control_port,
        replay_bucket,
        voice_bucket,
        reports_table,
        ecs: EcsClient::new(&aws_cfg),
        elb: ElbClient::new(&aws_cfg),
        s3: S3Client::new(&aws_cfg),
        ddb: DdbClient::new(&aws_cfg),
        http: reqwest::Client::builder()
            .timeout(Duration::from_secs(10))
            .build()
            .expect("reqwest client"),
        warm_pool: Arc::new(Mutex::new(Vec::new())),
        reservations: Arc::new(Mutex::new(HashMap::new())),
        assigned: Arc::new(Mutex::new(HashMap::new())),
        pool_inflight: Arc::new(AtomicUsize::new(0)),
        assignment: Arc::new(Mutex::new(None)),
    });

    if mode == "lobby" {
        // Background tasks keep the warm pool topped up and prune dead slots.
        tokio::spawn(warm_pool_refiller(state.clone()));
        tokio::spawn(warm_pool_sweeper(state.clone()));

        let app = Router::new()
            .route("/healthz", get(healthz))
            .route("/provision-game", post(provision_game))
            .route("/reserve-slot", post(reserve_slot))
            .route("/release-slot", post(release_slot))
            .route("/assign-reserved", post(assign_reserved))
            .route("/warm-pool", get(warm_pool_status))
            .route("/reconcile", post(reconcile))
            .route("/fetch-replay", post(fetch_replay))
            .route("/report", post(submit_report))
            .with_state(state);

        let addr: SocketAddr = "127.0.0.1:8080".parse()?;
        let listener = TcpListener::bind(addr).await?;
        info!("lobby sidecar listening on {}", addr);
        axum::serve(listener, app)
            .with_graceful_shutdown(shutdown_signal())
            .await?;
    } else {
        // Game mode runs two listeners:
        //   - 127.0.0.1:8080 — Godot's local API (teardown, upload-replay,
        //     report, healthz, assignment polling).
        //   - 0.0.0.0:control_port — cross-task control plane: the lobby
        //     sidecar pushes the game's Assignment here once the waiting
        //     room hits "start". SG ingress restricts to the lobby SG.
        let local_app = Router::new()
            .route("/healthz", get(healthz))
            .route("/teardown", post(teardown))
            .route("/upload-replay", post(upload_replay))
            .route("/report", post(submit_report))
            .route("/assignment", get(get_assignment))
            .with_state(state.clone());

        let control_app = Router::new()
            .route("/healthz", get(healthz))
            .route("/assign", post(assign))
            .with_state(state.clone());

        let local_addr: SocketAddr = "127.0.0.1:8080".parse()?;
        let control_addr: SocketAddr = format!("0.0.0.0:{}", control_port).parse()?;
        let local_listener = TcpListener::bind(local_addr).await?;
        let control_listener = TcpListener::bind(control_addr).await?;
        info!("game sidecar listening on {} (local) and {} (control)", local_addr, control_addr);

        let local_serve = axum::serve(local_listener, local_app)
            .with_graceful_shutdown(shutdown_signal());
        let control_serve = axum::serve(control_listener, control_app)
            .with_graceful_shutdown(shutdown_signal());
        let (a, b) = tokio::join!(local_serve, control_serve);
        a?;
        b?;
    }
    Ok(())
}

async fn shutdown_signal() {
    use tokio::signal::unix::{signal, SignalKind};
    let mut term = signal(SignalKind::terminate()).expect("install SIGTERM handler");
    let mut intr = signal(SignalKind::interrupt()).expect("install SIGINT handler");
    tokio::select! {
        _ = term.recv() => {}
        _ = intr.recv() => {}
    }
    info!("shutdown signal received");
}

// ---------------------------------------------------------------------------
// Handlers
// ---------------------------------------------------------------------------

async fn healthz(State(s): State<Arc<AppState>>) -> Json<serde_json::Value> {
    Json(serde_json::json!({ "ok": true, "mode": s.mode }))
}

fn require_lobby(s: &AppState) -> Result<(), AppError> {
    if s.mode != "lobby" {
        return Err(AppError::new(
            StatusCode::FORBIDDEN,
            format!("endpoint disabled in mode={}", s.mode),
        ));
    }
    Ok(())
}

fn require_game(s: &AppState) -> Result<(), AppError> {
    if s.mode != "game" {
        return Err(AppError::new(
            StatusCode::FORBIDDEN,
            format!("endpoint disabled in mode={}", s.mode),
        ));
    }
    Ok(())
}

// Legacy slow path: provision a warm task and immediately push the
// assignment. Used as a fallback when the warm pool is empty *and* the
// reservation API was bypassed (or as the final retry when /assign-reserved
// fails). Same contract as before so old clients keep working.
async fn provision_game(
    State(s): State<Arc<AppState>>,
    Json(req): Json<ProvisionRequest>,
) -> Result<Json<ProvisionResponse>, AppError> {
    require_lobby(&s)?;
    info!(game = %req.game_id, peers = req.expected_peers.len(), "provision_game (slow path)");
    let slot = provision_warm_task(&s).await?;
    let assignment = Assignment {
        game_id: req.game_id.clone(),
        game_name: req.game_name.clone(),
        map_key: req.map_key.clone(),
        creator: req.creator.clone(),
        expected_peers: req.expected_peers.clone(),
        bot_names: req.bot_names.clone(),
        listener_arn: slot.listener_arn.clone(),
        tg_arn: slot.tg_arn.clone(),
    };
    if let Err(e) = assign_to_slot(&s, &slot, &assignment).await {
        teardown_slot(&s, &slot).await;
        return Err(e);
    }
    Ok(Json(ProvisionResponse {
        host: s.nlb_dns.clone(),
        port: slot.listener_port,
        task_arn: slot.task_arn,
        listener_arn: slot.listener_arn,
        tg_arn: slot.tg_arn,
    }))
}

// Reserve a warm slot for a specific game_id (called when a creator opens a
// waiting room). Pops from the pool; if empty, waits briefly for the
// refiller, then synchronously provisions one as a fallback. The slot is NOT
// assigned yet — that happens at /assign-reserved when the creator clicks
// start. Triggers a refill so the pool stays at WARM_POOL_TARGET.
async fn reserve_slot(
    State(s): State<Arc<AppState>>,
    Json(req): Json<ReserveRequest>,
) -> Result<Json<ReserveResponse>, AppError> {
    require_lobby(&s)?;
    if req.game_id.is_empty() {
        return Err(AppError::new(StatusCode::BAD_REQUEST, "game_id required"));
    }
    {
        let reservations = s.reservations.lock().unwrap();
        if let Some(existing) = reservations.get(&req.game_id) {
            return Ok(Json(ReserveResponse {
                ok: true,
                ready: true,
                slot: existing.clone(),
            }));
        }
    }

    // Try the pool first; if empty, wait briefly for the refiller, else
    // provision inline.
    let slot = match try_pop_warm_slot(&s) {
        Some(slot) => slot,
        None => match wait_for_pool_slot(&s, Duration::from_secs(RESERVE_GRACE_SECS)).await {
            Some(slot) => slot,
            None => {
                info!(game = %req.game_id, "pool empty after grace, provisioning inline");
                provision_warm_task(&s).await?
            }
        },
    };

    s.reservations
        .lock()
        .unwrap()
        .insert(req.game_id.clone(), slot.clone());
    info!(game = %req.game_id, slot = %slot.slot_id, "warm slot reserved");
    // Pool just dropped — kick refill.
    tokio::spawn(refill_once(s.clone()));

    Ok(Json(ReserveResponse {
        ok: true,
        ready: true,
        slot,
    }))
}

// Release a previously reserved slot (waiting room canceled before start).
// Stops the task and tears down its NLB resources — we don't recycle a
// reserved slot back to the pool because the warm Godot may have started
// receiving an /assign push and partially mutated state.
async fn release_slot(
    State(s): State<Arc<AppState>>,
    Json(req): Json<ReleaseRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_lobby(&s)?;
    let slot = s.reservations.lock().unwrap().remove(&req.game_id);
    let Some(slot) = slot else {
        return Ok(Json(serde_json::json!({ "ok": true, "released": false })));
    };
    info!(game = %req.game_id, slot = %slot.slot_id, "releasing reserved slot");
    teardown_slot(&s, &slot).await;
    tokio::spawn(refill_once(s.clone()));
    Ok(Json(serde_json::json!({ "ok": true, "released": true })))
}

// Click-start endpoint: push the Assignment to the warm task that was
// reserved for this game_id. Returns the same shape as /provision-game so
// the lobby Godot's existing handoff code is unchanged.
async fn assign_reserved(
    State(s): State<Arc<AppState>>,
    Json(req): Json<ProvisionRequest>,
) -> Result<Json<ProvisionResponse>, AppError> {
    require_lobby(&s)?;
    let slot = s.reservations.lock().unwrap().remove(&req.game_id);
    let Some(slot) = slot else {
        return Err(AppError::new(
            StatusCode::NOT_FOUND,
            format!("no reserved slot for game_id={}", req.game_id),
        ));
    };
    let assignment = Assignment {
        game_id: req.game_id.clone(),
        game_name: req.game_name.clone(),
        map_key: req.map_key.clone(),
        creator: req.creator.clone(),
        expected_peers: req.expected_peers.clone(),
        bot_names: req.bot_names.clone(),
        listener_arn: slot.listener_arn.clone(),
        tg_arn: slot.tg_arn.clone(),
    };
    if let Err(e) = assign_to_slot(&s, &slot, &assignment).await {
        warn!(game = %req.game_id, error = %e.detail, "/assign push failed; tearing down slot");
        teardown_slot(&s, &slot).await;
        // Don't auto-fall-back to slow path here — let the lobby Godot
        // decide whether to retry via /provision-game.
        return Err(e);
    }
    info!(game = %req.game_id, slot = %slot.slot_id, "assignment pushed");
    // Track the now-active game so the sweeper can detect a STOPPED task
    // (game ended cleanly) or force-stop a runaway one (max-duration TTL).
    s.assigned.lock().unwrap().insert(
        req.game_id.clone(),
        AssignedTask {
            game_id: req.game_id.clone(),
            slot: slot.clone(),
            assigned_at: now_unix(),
        },
    );
    Ok(Json(ProvisionResponse {
        host: s.nlb_dns.clone(),
        port: slot.listener_port,
        task_arn: slot.task_arn,
        listener_arn: slot.listener_arn,
        tg_arn: slot.tg_arn,
    }))
}

async fn warm_pool_status(
    State(s): State<Arc<AppState>>,
) -> Result<Json<WarmPoolStatusResponse>, AppError> {
    require_lobby(&s)?;
    let slots: Vec<WarmSlot> = s.warm_pool.lock().unwrap().clone();
    let reservations = s.reservations.lock().unwrap().len();
    let assigned_games: Vec<AssignedTask> =
        s.assigned.lock().unwrap().values().cloned().collect();
    let inflight = s.pool_inflight.load(Ordering::SeqCst);
    Ok(Json(WarmPoolStatusResponse {
        pool_size: slots.len(),
        reservations,
        assigned: assigned_games.len(),
        inflight,
        slots,
        assigned_games,
    }))
}

// Game-mode: lobby pushes the Assignment for this task here.
async fn assign(
    State(s): State<Arc<AppState>>,
    Json(req): Json<Assignment>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_game(&s)?;
    let mut guard = s.assignment.lock().unwrap();
    if let Some(existing) = guard.as_ref() {
        if existing.game_id == req.game_id {
            // Idempotent retry — same assignment.
            return Ok(Json(serde_json::json!({ "ok": true, "idempotent": true })));
        }
        return Err(AppError::new(
            StatusCode::CONFLICT,
            format!("already assigned to game_id={}", existing.game_id),
        ));
    }
    info!(game = %req.game_id, peers = req.expected_peers.len(), "assignment received");
    *guard = Some(req);
    Ok(Json(serde_json::json!({ "ok": true })))
}

// Game-mode: Godot polls this on localhost until the assignment lands.
async fn get_assignment(
    State(s): State<Arc<AppState>>,
) -> Result<Response, AppError> {
    require_game(&s)?;
    let snapshot = s.assignment.lock().unwrap().clone();
    Ok(match snapshot {
        Some(a) => Json(a).into_response(),
        None => StatusCode::NO_CONTENT.into_response(),
    })
}

async fn teardown(
    State(s): State<Arc<AppState>>,
    Json(req): Json<TeardownRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_game(&s)?;
    info!(listener = %req.listener_arn, tg = %req.tg_arn, "teardown");
    safe_delete_listener(&s, &req.listener_arn).await;

    // Best-effort: deregister any remaining targets, then delete the TG.
    match s
        .elb
        .describe_target_health()
        .target_group_arn(&req.tg_arn)
        .send()
        .await
    {
        Ok(out) => {
            let targets: Vec<elb_t::TargetDescription> = out
                .target_health_descriptions
                .unwrap_or_default()
                .into_iter()
                .filter_map(|t| {
                    let target = t.target?;
                    let id = target.id?;
                    Some(
                        elb_t::TargetDescription::builder()
                            .id(id)
                            .set_port(target.port)
                            .build(),
                    )
                })
                .collect();
            if !targets.is_empty() {
                if let Err(e) = s
                    .elb
                    .deregister_targets()
                    .target_group_arn(&req.tg_arn)
                    .set_targets(Some(targets))
                    .send()
                    .await
                {
                    warn!(error = %err_str(&e), "deregister failed");
                }
            }
        }
        Err(e) => warn!(error = %err_str(&e), "describe_target_health failed"),
    }

    safe_delete_tg(&s, &req.tg_arn).await;
    Ok(Json(serde_json::json!({ "ok": true })))
}

// Write the entire end-of-game state — game record (incl. map nodes/edges,
// robber path, winner), full move history, and player roster — to a single
// S3 object keyed by game_id. This is the authoritative replay record.
async fn upload_replay(
    State(s): State<Arc<AppState>>,
    Json(req): Json<UploadReplayRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_game(&s)?;
    if s.replay_bucket.is_empty() {
        return Err(AppError::server("COPS_REPLAY_BUCKET not set"));
    }
    let combined = serde_json::json!({
        "game_id": req.game_id,
        "saved_at": now_unix(),
        "game": req.game,
        "moves": req.moves,
        "players": req.players,
    });
    let body = serde_json::to_vec(&combined)
        .map_err(|e| AppError::server(format!("encode replay: {}", e)))?;
    let key = format!("{}.json", req.game_id);

    s.s3
        .put_object()
        .bucket(&s.replay_bucket)
        .key(&key)
        .body(ByteStream::from(body))
        .content_type("application/json")
        .send()
        .await
        .map_err(|e| AppError::server(format!("put {}: {}", key, err_str(&e))))?;

    info!(game = %req.game_id, bucket = %s.replay_bucket, key = %key, "replay uploaded");
    Ok(Json(serde_json::json!({ "ok": true })))
}

async fn fetch_replay(
    State(s): State<Arc<AppState>>,
    Json(req): Json<FetchReplayRequest>,
) -> Result<Json<FetchReplayResponse>, AppError> {
    require_lobby(&s)?;
    if s.replay_bucket.is_empty() {
        return Err(AppError::server("COPS_REPLAY_BUCKET not set"));
    }
    let key = format!("{}.json", req.game_id);
    let combined = get_json_object(&s, &key).await?;
    let game = combined.get("game").cloned().unwrap_or(serde_json::Value::Null);
    let moves = combined.get("moves").cloned().unwrap_or(serde_json::Value::Array(vec![]));
    let players = combined.get("players").cloned().unwrap_or(serde_json::Value::Null);
    Ok(Json(FetchReplayResponse { game, moves, players }))
}

async fn submit_report(
    State(s): State<Arc<AppState>>,
    Json(req): Json<ReportRequest>,
) -> Result<Json<ReportResponse>, AppError> {
    // Voice reports are filed from both lobby (waiting room) and game tasks.
    if s.voice_bucket.is_empty() {
        return Err(AppError::server("COPS_VOICE_BUCKET not set"));
    }
    if s.reports_table.is_empty() {
        return Err(AppError::server("COPS_REPORTS_TABLE not set"));
    }

    // Decode the rolling-buffer WAV. Empty audio is allowed (e.g. reported
    // player never spoke during the buffer window) — we still file the report.
    let audio_bytes: Vec<u8> = if req.audio_b64.is_empty() {
        Vec::new()
    } else {
        base64::engine::general_purpose::STANDARD
            .decode(req.audio_b64.as_bytes())
            .map_err(|e| AppError::new(StatusCode::BAD_REQUEST, format!("audio_b64 decode: {}", e)))?
    };

    let s3_key = format!("reports/{}/{}.wav", req.game_id, req.report_id);

    if !audio_bytes.is_empty() {
        s.s3
            .put_object()
            .bucket(&s.voice_bucket)
            .key(&s3_key)
            .body(ByteStream::from(audio_bytes))
            .content_type("audio/wav")
            .send()
            .await
            .map_err(|e| AppError::server(format!("put report wav: {}", err_str(&e))))?;
    }

    // 14-day TTL — DynamoDB TTL purges the row when wall clock crosses it.
    let ttl: i64 = (req.ts / 1000) + VOICE_REPORT_TTL_DAYS * 86_400;

    let mut item = std::collections::HashMap::new();
    item.insert("report_id".into(), ddb_t::AttributeValue::S(req.report_id.clone()));
    item.insert("reporter".into(), ddb_t::AttributeValue::S(req.reporter.clone()));
    item.insert("reported".into(), ddb_t::AttributeValue::S(req.reported.clone()));
    item.insert("game_id".into(), ddb_t::AttributeValue::S(req.game_id.clone()));
    item.insert("reason".into(), ddb_t::AttributeValue::S(req.reason.clone()));
    item.insert("ts".into(), ddb_t::AttributeValue::N(req.ts.to_string()));
    item.insert("ttl".into(), ddb_t::AttributeValue::N(ttl.to_string()));
    item.insert("s3_key".into(), ddb_t::AttributeValue::S(s3_key.clone()));
    item.insert(
        "s3_bucket".into(),
        ddb_t::AttributeValue::S(s.voice_bucket.clone()),
    );

    s.ddb
        .put_item()
        .table_name(&s.reports_table)
        .set_item(Some(item))
        .send()
        .await
        .map_err(|e| AppError::server(format!("put report row: {}", err_str(&e))))?;

    info!(
        report = %req.report_id,
        game = %req.game_id,
        reporter = %req.reporter,
        reported = %req.reported,
        bytes = audio_bytes_len(&req.audio_b64),
        "voice report filed"
    );

    Ok(Json(ReportResponse {
        ok: true,
        report_id: req.report_id,
        s3_key,
    }))
}


fn audio_bytes_len(b64: &str) -> usize {
    // Estimated decoded length, for logging only.
    if b64.is_empty() { 0 } else { b64.len() * 3 / 4 }
}


async fn get_json_object(
    s: &AppState,
    key: &str,
) -> Result<serde_json::Value, AppError> {
    let resp = s
        .s3
        .get_object()
        .bucket(&s.replay_bucket)
        .key(key)
        .send()
        .await
        .map_err(|e| {
            if let Some(svc) = e.as_service_error() {
                if svc.is_no_such_key() {
                    return AppError::new(StatusCode::NOT_FOUND, format!("missing {}", key));
                }
            }
            AppError::server(format!("get {}: {}", key, err_str(&e)))
        })?;
    let bytes = resp
        .body
        .collect()
        .await
        .map_err(|e| AppError::server(format!("read {}: {}", key, err_str(&e))))?
        .into_bytes();
    serde_json::from_slice(&bytes)
        .map_err(|e| AppError::server(format!("parse {}: {}", key, e)))
}

/// Drop listeners + target groups tagged by us whose owning task is gone.
/// Called at lobby startup so a crash mid-provision doesn't leak resources.
async fn reconcile(
    State(s): State<Arc<AppState>>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_lobby(&s)?;
    let cluster = env::var("COPS_CLUSTER")
        .map_err(|_| AppError::server("COPS_CLUSTER not set"))?;

    let running = list_running_game_ids(&s, &cluster).await?;
    info!(games = running.len(), "reconcile: running games");

    let mut orphans: u32 = 0;
    let listeners = s
        .elb
        .describe_listeners()
        .load_balancer_arn(&s.nlb_arn)
        .send()
        .await
        .map_err(|e| AppError::server(format!("describe_listeners: {}", err_str(&e))))?
        .listeners
        .unwrap_or_default();

    for l in listeners {
        let Some(arn) = l.listener_arn else { continue };
        let Some(game_id) = game_id_from_tags(&s, &arn).await else { continue };
        if running.contains(&game_id) {
            continue;
        }
        info!(listener = %arn, game = %game_id, "deleting orphan listener");
        safe_delete_listener(&s, &arn).await;
        orphans += 1;
    }

    let mut pages = s.elb.describe_target_groups().into_paginator().send();
    while let Some(page) = pages.next().await {
        let page = page.map_err(|e| {
            AppError::server(format!("describe_target_groups: {}", err_str(&e)))
        })?;
        for tg in page.target_groups.unwrap_or_default() {
            let Some(name) = tg.target_group_name.as_deref() else { continue };
            if !name.starts_with("cops-") {
                continue;
            }
            let Some(arn) = tg.target_group_arn else { continue };
            let Some(game_id) = game_id_from_tags(&s, &arn).await else { continue };
            if running.contains(&game_id) {
                continue;
            }
            info!(tg = %arn, game = %game_id, "deleting orphan TG");
            safe_delete_tg(&s, &arn).await;
            orphans += 1;
        }
    }

    Ok(Json(serde_json::json!({
        "ok": true,
        "orphans_removed": orphans,
        "games_running": running.len(),
    })))
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

fn elb_tags(s: &AppState, game_id: &str) -> Vec<elb_t::Tag> {
    vec![
        elb_t::Tag::builder()
            .key(format!("{}:stack", s.stack_tag))
            .value(&s.stack_tag)
            .build(),
        elb_t::Tag::builder()
            .key(format!("{}:game-id", s.stack_tag))
            .value(game_id)
            .build(),
    ]
}

fn short_name(base: &str) -> String {
    let clean: String = base
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() || c == '-' { c } else { '-' })
        .collect();
    let trimmed = if clean.len() > 28 { &clean[..28] } else { clean.as_str() };
    let mut rng = rand::thread_rng();
    let tail: String = (0..3)
        .map(|_| TAG_ALPHABET[rng.gen_range(0..TAG_ALPHABET.len())] as char)
        .collect();
    format!("{}-{}", trimmed, tail)
}

async fn pick_listener_port(s: &AppState) -> Result<i32, AppError> {
    let port_min: i32 = env::var("COPS_LISTENER_PORT_MIN")
        .ok()
        .and_then(|v| v.parse().ok())
        .unwrap_or(40000);
    let port_max: i32 = env::var("COPS_LISTENER_PORT_MAX")
        .ok()
        .and_then(|v| v.parse().ok())
        .unwrap_or(40099);
    let listeners = s
        .elb
        .describe_listeners()
        .load_balancer_arn(&s.nlb_arn)
        .send()
        .await
        .map_err(|e| AppError::server(format!("describe_listeners: {}", err_str(&e))))?
        .listeners
        .unwrap_or_default();
    let used: HashSet<i32> = listeners.iter().filter_map(|l| l.port).collect();
    for port in port_min..=port_max {
        if !used.contains(&port) {
            return Ok(port);
        }
    }
    Err(AppError::new(
        StatusCode::SERVICE_UNAVAILABLE,
        "no listener ports available",
    ))
}

async fn wait_for_task_ip(
    s: &AppState,
    cluster: &str,
    task_arn: &str,
    timeout: Duration,
) -> Result<String, AppError> {
    let deadline = Instant::now() + timeout;
    while Instant::now() < deadline {
        let desc = s
            .ecs
            .describe_tasks()
            .cluster(cluster)
            .tasks(task_arn)
            .send()
            .await
            .map_err(|e| AppError::server(format!("describe_tasks: {}", err_str(&e))))?;
        if let Some(t) = desc.tasks.as_ref().and_then(|v| v.first()) {
            if t.last_status.as_deref() == Some("STOPPED") {
                return Err(AppError::server(format!(
                    "task stopped during startup: {}",
                    t.stopped_reason.clone().unwrap_or_default()
                )));
            }
            for att in t.attachments.as_deref().unwrap_or(&[]) {
                if att.r#type.as_deref() != Some("ElasticNetworkInterface") {
                    continue;
                }
                for d in att.details.as_deref().unwrap_or(&[]) {
                    if d.name.as_deref() == Some("privateIPv4Address") {
                        if let Some(v) = d.value.as_deref() {
                            if !v.is_empty() {
                                return Ok(v.to_string());
                            }
                        }
                    }
                }
            }
        }
        sleep(Duration::from_secs(2)).await;
    }
    Err(AppError::new(
        StatusCode::GATEWAY_TIMEOUT,
        "timeout waiting for task IP",
    ))
}

async fn wait_for_target_healthy(
    s: &AppState,
    tg_arn: &str,
    target_ip: &str,
    port: i32,
    timeout: Duration,
) -> Result<(), ()> {
    let deadline = Instant::now() + timeout;
    while Instant::now() < deadline {
        let target = elb_t::TargetDescription::builder()
            .id(target_ip)
            .port(port)
            .build();
        if let Ok(out) = s
            .elb
            .describe_target_health()
            .target_group_arn(tg_arn)
            .targets(target)
            .send()
            .await
        {
            for t in out.target_health_descriptions.unwrap_or_default() {
                if let Some(state) = t.target_health.and_then(|h| h.state) {
                    let s_str = state.as_str();
                    if s_str == "healthy" {
                        return Ok(());
                    }
                    if s_str == "unused" {
                        break;
                    }
                }
            }
        }
        sleep(Duration::from_secs(3)).await;
    }
    Err(())
}

async fn list_running_game_ids(
    s: &AppState,
    cluster: &str,
) -> Result<HashSet<String>, AppError> {
    let mut running: HashSet<String> = HashSet::new();
    let key = format!("{}:game-id", s.stack_tag);
    for status in [ecs_t::DesiredStatus::Running, ecs_t::DesiredStatus::Pending] {
        let mut pages = s
            .ecs
            .list_tasks()
            .cluster(cluster)
            .desired_status(status)
            .into_paginator()
            .send();
        while let Some(page) = pages.next().await {
            let page = page
                .map_err(|e| AppError::server(format!("list_tasks: {}", err_str(&e))))?;
            let arns = page.task_arns.unwrap_or_default();
            if arns.is_empty() {
                continue;
            }
            let desc = s
                .ecs
                .describe_tasks()
                .cluster(cluster)
                .set_tasks(Some(arns))
                .include(ecs_t::TaskField::Tags)
                .send()
                .await
                .map_err(|e| {
                    AppError::server(format!("describe_tasks: {}", err_str(&e)))
                })?;
            for t in desc.tasks.unwrap_or_default() {
                for tag in t.tags.unwrap_or_default() {
                    if tag.key.as_deref() == Some(key.as_str()) {
                        if let Some(v) = tag.value {
                            running.insert(v);
                        }
                    }
                }
            }
        }
    }
    Ok(running)
}

async fn game_id_from_tags(s: &AppState, resource_arn: &str) -> Option<String> {
    let resp = match s
        .elb
        .describe_tags()
        .resource_arns(resource_arn)
        .send()
        .await
    {
        Ok(r) => r,
        Err(e) => {
            warn!(arn = %resource_arn, error = %err_str(&e), "describe_tags failed");
            return None;
        }
    };
    let stack_key = format!("{}:stack", s.stack_tag);
    let game_key = format!("{}:game-id", s.stack_tag);
    for td in resp.tag_descriptions.unwrap_or_default() {
        let mut stack_match = false;
        let mut game_id: Option<String> = None;
        for tag in td.tags.unwrap_or_default() {
            let k = tag.key.as_deref().unwrap_or("");
            let v = tag.value.unwrap_or_default();
            if k == stack_key && v == s.stack_tag {
                stack_match = true;
            } else if k == game_key {
                game_id = Some(v);
            }
        }
        if stack_match {
            if let Some(r) = game_id {
                return Some(r);
            }
        }
    }
    None
}

async fn safe_delete_listener(s: &AppState, arn: &str) {
    match s.elb.delete_listener().listener_arn(arn).send().await {
        Ok(_) => {}
        Err(e) => {
            if let Some(svc) = e.as_service_error() {
                if svc.is_listener_not_found_exception() {
                    return;
                }
            }
            warn!(arn = %arn, error = %err_str(&e), "delete_listener failed");
        }
    }
}

async fn safe_delete_tg(s: &AppState, arn: &str) {
    let mut last_err: Option<String> = None;
    for attempt in 0..5u32 {
        match s.elb.delete_target_group().target_group_arn(arn).send().await {
            Ok(_) => return,
            Err(e) => {
                last_err = Some(err_str(&e));
                sleep(Duration::from_secs(1u64 << attempt)).await;
            }
        }
    }
    warn!(arn = %arn, error = ?last_err, "delete_target_group gave up");
}

async fn safe_stop_task(s: &AppState, cluster: &str, task_arn: &str, reason: &str) {
    let truncated: String = reason.chars().take(255).collect();
    if let Err(e) = s
        .ecs
        .stop_task()
        .cluster(cluster)
        .task(task_arn)
        .reason(truncated)
        .send()
        .await
    {
        warn!(error = %err_str(&e), "stop_task failed");
    }
}

// ---------------------------------------------------------------------------
// Warm pool internals
// ---------------------------------------------------------------------------

fn now_unix() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

fn random_slot_id() -> String {
    let mut rng = rand::thread_rng();
    let tail: String = (0..8)
        .map(|_| TAG_ALPHABET[rng.gen_range(0..TAG_ALPHABET.len())] as char)
        .collect();
    format!("warm-{}", tail)
}

fn try_pop_warm_slot(s: &AppState) -> Option<WarmSlot> {
    s.warm_pool.lock().unwrap().pop()
}

async fn wait_for_pool_slot(s: &AppState, timeout: Duration) -> Option<WarmSlot> {
    let deadline = Instant::now() + timeout;
    while Instant::now() < deadline {
        if let Some(slot) = try_pop_warm_slot(s) {
            return Some(slot);
        }
        sleep(Duration::from_millis(250)).await;
    }
    None
}

// Build the same NLB + ECS chain as the legacy provision_game, but with
// no game-specific env. Returns a healthy WarmSlot.
async fn provision_warm_task(s: &AppState) -> Result<WarmSlot, AppError> {
    if s.nlb_arn.is_empty() {
        return Err(AppError::server("COPS_NLB_ARN not set"));
    }
    if s.cluster.is_empty() {
        return Err(AppError::server("COPS_CLUSTER not set"));
    }
    let task_def = env::var("COPS_GAME_TASK_DEF")
        .map_err(|_| AppError::server("COPS_GAME_TASK_DEF not set"))?;
    let subnets: Vec<String> = env::var("COPS_GAME_SUBNETS")
        .map_err(|_| AppError::server("COPS_GAME_SUBNETS not set"))?
        .split(',')
        .filter(|x| !x.is_empty())
        .map(|x| x.to_string())
        .collect();
    let sg = env::var("COPS_GAME_SECURITY_GROUP")
        .map_err(|_| AppError::server("COPS_GAME_SECURITY_GROUP not set"))?;
    let vpc_id = env::var("COPS_VPC_ID")
        .map_err(|_| AppError::server("COPS_VPC_ID not set"))?;

    let slot_id = random_slot_id();
    info!(slot = %slot_id, "provisioning warm task");

    let listener_port = pick_listener_port(s).await?;

    let tg_name = short_name(&format!("cops-{}", slot_id));
    let tg_arn = match s
        .elb
        .create_target_group()
        .name(&tg_name)
        .protocol(elb_t::ProtocolEnum::Udp)
        .port(s.game_port)
        .vpc_id(&vpc_id)
        .target_type(elb_t::TargetTypeEnum::Ip)
        .health_check_protocol(elb_t::ProtocolEnum::Tcp)
        .health_check_port(s.health_port.to_string())
        .health_check_interval_seconds(10)
        .healthy_threshold_count(2)
        .unhealthy_threshold_count(2)
        .set_tags(Some(elb_tags(s, &slot_id)))
        .send()
        .await
    {
        Ok(out) => out
            .target_groups
            .and_then(|v| v.into_iter().next())
            .and_then(|tg| tg.target_group_arn)
            .ok_or_else(|| AppError::server("create_target_group returned no TG"))?,
        Err(e) => {
            return Err(AppError::server(format!(
                "create_target_group failed: {}",
                err_str(&e)
            )))
        }
    };

    if let Err(e) = s
        .elb
        .modify_target_group_attributes()
        .target_group_arn(&tg_arn)
        .attributes(
            elb_t::TargetGroupAttribute::builder()
                .key("deregistration_delay.timeout_seconds")
                .value("15")
                .build(),
        )
        .send()
        .await
    {
        warn!(error = %err_str(&e), "modify TG attributes failed");
    }

    let action = elb_t::Action::builder()
        .r#type(elb_t::ActionTypeEnum::Forward)
        .target_group_arn(&tg_arn)
        .build();
    let listener_arn = match s
        .elb
        .create_listener()
        .load_balancer_arn(&s.nlb_arn)
        .protocol(elb_t::ProtocolEnum::Udp)
        .port(listener_port)
        .default_actions(action)
        .set_tags(Some(elb_tags(s, &slot_id)))
        .send()
        .await
    {
        Ok(out) => out
            .listeners
            .and_then(|v| v.into_iter().next())
            .and_then(|l| l.listener_arn)
            .ok_or_else(|| AppError::server("create_listener returned no listener"))?,
        Err(e) => {
            safe_delete_tg(s, &tg_arn).await;
            return Err(AppError::server(format!(
                "create_listener failed: {}",
                err_str(&e)
            )));
        }
    };

    // RunTask with no game-specific overrides — the warm task waits in its
    // sidecar's /assignment poll loop until the lobby pushes the
    // Assignment. The task definition already sets COPS_MODE=game and
    // friends, so we don't need overrides at all.
    let awsvpc = ecs_t::AwsVpcConfiguration::builder()
        .set_subnets(Some(subnets))
        .security_groups(sg)
        .assign_public_ip(ecs_t::AssignPublicIp::Disabled)
        .build()
        .map_err(|e| AppError::server(format!("awsvpc cfg: {}", e)))?;
    let net_cfg = ecs_t::NetworkConfiguration::builder()
        .awsvpc_configuration(awsvpc)
        .build();

    let mut run = s
        .ecs
        .run_task()
        .cluster(&s.cluster)
        .task_definition(&task_def)
        .count(1)
        .network_configuration(net_cfg)
        .tags(
            ecs_t::Tag::builder()
                .key(format!("{}:game-id", s.stack_tag))
                .value(&slot_id)
                .build(),
        )
        .tags(
            ecs_t::Tag::builder()
                .key(format!("{}:stack", s.stack_tag))
                .value(&s.stack_tag)
                .build(),
        )
        .propagate_tags(ecs_t::PropagateTags::TaskDefinition);

    let capacity_provider = env::var("COPS_CAPACITY_PROVIDER").unwrap_or_default();
    if !capacity_provider.is_empty() {
        run = run.capacity_provider_strategy(
            ecs_t::CapacityProviderStrategyItem::builder()
                .capacity_provider(capacity_provider)
                .weight(1)
                .base(0)
                .build()
                .map_err(|e| AppError::server(format!("capacity provider: {}", e)))?,
        );
    } else {
        run = run.launch_type(ecs_t::LaunchType::Ec2);
    }

    let run_out = match run.send().await {
        Ok(o) => o,
        Err(e) => {
            safe_delete_listener(s, &listener_arn).await;
            safe_delete_tg(s, &tg_arn).await;
            return Err(AppError::server(format!(
                "run_task failed: {}",
                err_str(&e)
            )));
        }
    };

    let task_arn = match run_out
        .tasks
        .as_ref()
        .and_then(|v| v.first())
        .and_then(|t| t.task_arn.clone())
    {
        Some(a) => a,
        None => {
            let failures = run_out
                .failures
                .as_ref()
                .map(|f| format!("{:?}", f))
                .unwrap_or_default();
            safe_delete_listener(s, &listener_arn).await;
            safe_delete_tg(s, &tg_arn).await;
            return Err(AppError::server(format!(
                "run_task returned no task: {}",
                failures
            )));
        }
    };

    let task_ip = match wait_for_task_ip(s, &s.cluster, &task_arn, Duration::from_secs(90)).await {
        Ok(ip) => ip,
        Err(e) => {
            safe_stop_task(s, &s.cluster, &task_arn, "timeout waiting for task IP").await;
            safe_delete_listener(s, &listener_arn).await;
            safe_delete_tg(s, &tg_arn).await;
            return Err(e);
        }
    };

    if let Err(e) = s
        .elb
        .register_targets()
        .target_group_arn(&tg_arn)
        .targets(
            elb_t::TargetDescription::builder()
                .id(&task_ip)
                .port(s.game_port)
                .build(),
        )
        .send()
        .await
    {
        safe_stop_task(s, &s.cluster, &task_arn, "register_targets failed").await;
        safe_delete_listener(s, &listener_arn).await;
        safe_delete_tg(s, &tg_arn).await;
        return Err(AppError::server(format!(
            "register_targets failed: {}",
            err_str(&e)
        )));
    }

    if wait_for_target_healthy(s, &tg_arn, &task_ip, s.game_port, Duration::from_secs(90))
        .await
        .is_err()
    {
        warn!(slot = %slot_id, "health check timed out; returning anyway");
    }

    let slot = WarmSlot {
        slot_id,
        task_arn,
        task_ip,
        listener_port,
        listener_arn,
        tg_arn,
        created_at: now_unix(),
    };
    info!(slot = %slot.slot_id, task = %slot.task_arn, ip = %slot.task_ip, port = slot.listener_port, "warm slot ready");
    Ok(slot)
}

// Push the Assignment to a warm task's sidecar via the cross-task control
// port. Idempotent on the receiving side (same game_id is a no-op).
async fn assign_to_slot(
    s: &AppState,
    slot: &WarmSlot,
    assignment: &Assignment,
) -> Result<(), AppError> {
    let url = format!("http://{}:{}/assign", slot.task_ip, s.control_port);
    let resp = s
        .http
        .post(&url)
        .json(assignment)
        .timeout(Duration::from_secs(10))
        .send()
        .await
        .map_err(|e| AppError::server(format!("/assign POST to {} failed: {}", url, e)))?;
    let status = resp.status();
    if !status.is_success() {
        let body = resp.text().await.unwrap_or_default();
        return Err(AppError::server(format!(
            "/assign returned {}: {}",
            status, body
        )));
    }
    Ok(())
}

// Best-effort full cleanup of a warm slot: stop the ECS task, then delete
// the listener + target group. Used when releasing a reservation or when
// /assign push fails.
async fn teardown_slot(s: &AppState, slot: &WarmSlot) {
    safe_stop_task(s, &s.cluster, &slot.task_arn, "warm slot teardown").await;
    safe_delete_listener(s, &slot.listener_arn).await;
    safe_delete_tg(s, &slot.tg_arn).await;
}

// One-shot refill: if pool + reservations + inflight is below target, kick
// off a single warm task provision. Spawned from reserve_slot/release_slot
// and from the periodic refiller.
async fn refill_once(s: Arc<AppState>) {
    let need = {
        let pool_len = s.warm_pool.lock().unwrap().len();
        let res_len = s.reservations.lock().unwrap().len();
        let inflight = s.pool_inflight.load(Ordering::SeqCst);
        WARM_POOL_TARGET.saturating_sub(pool_len + res_len + inflight)
    };
    if need == 0 {
        return;
    }
    s.pool_inflight.fetch_add(1, Ordering::SeqCst);
    let outcome = provision_warm_task(&s).await;
    s.pool_inflight.fetch_sub(1, Ordering::SeqCst);
    match outcome {
        Ok(slot) => s.warm_pool.lock().unwrap().push(slot),
        Err(e) => warn!(error = %e.detail, "warm pool refill failed"),
    }
}

async fn warm_pool_refiller(s: Arc<AppState>) {
    // Initial settle so AWS clients are warm and any /reconcile from a
    // prior lobby has a chance to clear orphans.
    sleep(Duration::from_secs(5)).await;
    loop {
        refill_once(s.clone()).await;
        sleep(Duration::from_secs(REFILLER_INTERVAL_SECS)).await;
    }
}

// Periodically prune dead/stale slots: tasks that ECS reports STOPPED and
// any slot older than WARM_SLOT_TTL_SECS. Refiller replaces them.
async fn warm_pool_sweeper(s: Arc<AppState>) {
    sleep(Duration::from_secs(SWEEPER_INTERVAL_SECS)).await;
    loop {
        sweep_once(&s).await;
        sleep(Duration::from_secs(SWEEPER_INTERVAL_SECS)).await;
    }
}

async fn sweep_once(s: &AppState) {
    if s.cluster.is_empty() {
        return;
    }
    // Snapshot the three lifecycle stages we track.
    let pool: Vec<WarmSlot> = s.warm_pool.lock().unwrap().clone();
    let reservations: Vec<(String, WarmSlot)> = s
        .reservations
        .lock()
        .unwrap()
        .iter()
        .map(|(k, v)| (k.clone(), v.clone()))
        .collect();
    let assigned: Vec<AssignedTask> = s.assigned.lock().unwrap().values().cloned().collect();
    let now = now_unix();

    // Check pool slots.
    for slot in &pool {
        let dead = slot_is_dead(s, slot, now).await;
        if !dead {
            continue;
        }
        // Remove by slot_id (only if still present — could have been popped).
        let removed = {
            let mut guard = s.warm_pool.lock().unwrap();
            guard
                .iter()
                .position(|x| x.slot_id == slot.slot_id)
                .map(|idx| guard.remove(idx))
        };
        if let Some(removed) = removed {
            info!(slot = %removed.slot_id, "sweeper evicting pool slot");
            teardown_slot(s, &removed).await;
        }
    }

    for (game_id, slot) in &reservations {
        let dead = slot_is_dead(s, slot, now).await;
        if !dead {
            continue;
        }
        let removed = s.reservations.lock().unwrap().remove(game_id);
        if let Some(removed) = removed {
            info!(game = %game_id, slot = %removed.slot_id, "sweeper evicting reserved slot");
            teardown_slot(s, &removed).await;
        }
    }

    // Assigned (in-game) tasks: drop bookkeeping when the game ends and
    // cleanup any orphan AWS resources; force-stop runaway games.
    for at in &assigned {
        let status = describe_task_status(s, &at.slot.task_arn).await;
        let age = now - at.assigned_at;
        match status {
            TaskStatus::Stopped => {
                let removed = s.assigned.lock().unwrap().remove(&at.game_id);
                if let Some(removed) = removed {
                    info!(game = %at.game_id, slot = %removed.slot.slot_id, "sweeper: assigned task stopped, clearing tracking");
                    // Defensive: the game's own /teardown should have deleted
                    // the listener+TG. Best-effort cleanup catches any that
                    // self-teardown missed (delete is idempotent).
                    safe_delete_listener(s, &removed.slot.listener_arn).await;
                    safe_delete_tg(s, &removed.slot.tg_arn).await;
                }
            }
            TaskStatus::Running if age > MAX_GAME_DURATION_SECS => {
                let removed = s.assigned.lock().unwrap().remove(&at.game_id);
                if let Some(removed) = removed {
                    warn!(game = %at.game_id, slot = %removed.slot.slot_id, age, "sweeper: force-stopping runaway game (exceeded MAX_GAME_DURATION)");
                    teardown_slot(s, &removed.slot).await;
                }
            }
            TaskStatus::Missing => {
                // ECS doesn't know about it — stale record, drop tracking.
                let removed = s.assigned.lock().unwrap().remove(&at.game_id);
                if let Some(removed) = removed {
                    info!(game = %at.game_id, slot = %removed.slot.slot_id, "sweeper: assigned task missing from ECS, clearing tracking");
                    safe_delete_listener(s, &removed.slot.listener_arn).await;
                    safe_delete_tg(s, &removed.slot.tg_arn).await;
                }
            }
            _ => {} // Running but within budget — leave it alone.
        }
    }
}

enum TaskStatus { Running, Stopped, Missing, Other }

async fn describe_task_status(s: &AppState, task_arn: &str) -> TaskStatus {
    match s
        .ecs
        .describe_tasks()
        .cluster(&s.cluster)
        .tasks(task_arn)
        .send()
        .await
    {
        Ok(out) => {
            let Some(t) = out.tasks.and_then(|v| v.into_iter().next()) else {
                return TaskStatus::Missing;
            };
            match t.last_status.as_deref() {
                Some("STOPPED") => TaskStatus::Stopped,
                Some("RUNNING") => TaskStatus::Running,
                _ => TaskStatus::Other,
            }
        }
        Err(e) => {
            warn!(arn = %task_arn, error = %err_str(&e), "describe_tasks in sweeper failed");
            TaskStatus::Other
        }
    }
}

async fn slot_is_dead(s: &AppState, slot: &WarmSlot, now: i64) -> bool {
    if now - slot.created_at > WARM_SLOT_TTL_SECS {
        return true;
    }
    match s
        .ecs
        .describe_tasks()
        .cluster(&s.cluster)
        .tasks(&slot.task_arn)
        .send()
        .await
    {
        Ok(out) => {
            let Some(t) = out.tasks.and_then(|v| v.into_iter().next()) else {
                return true;
            };
            matches!(t.last_status.as_deref(), Some("STOPPED"))
        }
        Err(e) => {
            warn!(slot = %slot.slot_id, error = %err_str(&e), "describe_tasks in sweeper failed");
            false
        }
    }
}
