// Cops & Robbers per-game task orchestrator.
//
// Runs as a sidecar container alongside the Godot server. The lobby task
// exposes /provision-game, /fetch-replay, and /reconcile; game tasks expose
// /teardown and /upload-replay. Godot reaches this process over localhost
// HTTP. AWS credentials come from the ECS task role.

use std::collections::HashSet;
use std::env;
use std::net::SocketAddr;
use std::sync::Arc;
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

#[derive(Clone)]
struct AppState {
    mode: String,
    stack_tag: String,
    nlb_arn: String,
    game_port: i32,
    health_port: i32,
    replay_bucket: String,
    voice_bucket: String,
    reports_table: String,
    ecs: EcsClient,
    elb: ElbClient,
    s3: S3Client,
    ddb: DdbClient,
}

#[derive(Deserialize, Clone)]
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
struct TeardownRequest {
    listener_arn: String,
    tg_arn: String,
}

#[derive(Deserialize)]
struct UploadReplayRequest {
    game_id: String,
    game: serde_json::Value,
    moves: serde_json::Value,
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

    let aws_cfg = aws_config::defaults(BehaviorVersion::latest())
        .region(aws_config::Region::new(region))
        .load()
        .await;

    let state = Arc::new(AppState {
        mode,
        stack_tag,
        nlb_arn,
        game_port,
        health_port,
        replay_bucket,
        voice_bucket,
        reports_table,
        ecs: EcsClient::new(&aws_cfg),
        elb: ElbClient::new(&aws_cfg),
        s3: S3Client::new(&aws_cfg),
        ddb: DdbClient::new(&aws_cfg),
    });

    let app = Router::new()
        .route("/healthz", get(healthz))
        .route("/provision-game", post(provision_game))
        .route("/teardown", post(teardown))
        .route("/reconcile", post(reconcile))
        .route("/upload-replay", post(upload_replay))
        .route("/fetch-replay", post(fetch_replay))
        .route("/report", post(submit_report))
        .with_state(state);

    let addr: SocketAddr = "127.0.0.1:8080".parse()?;
    let listener = TcpListener::bind(addr).await?;
    info!("listening on {}", addr);
    axum::serve(listener, app)
        .with_graceful_shutdown(shutdown_signal())
        .await?;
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

async fn provision_game(
    State(s): State<Arc<AppState>>,
    Json(req): Json<ProvisionRequest>,
) -> Result<Json<ProvisionResponse>, AppError> {
    require_lobby(&s)?;
    if s.nlb_arn.is_empty() {
        return Err(AppError::server("COPS_NLB_ARN not set"));
    }

    let cluster = env::var("COPS_CLUSTER")
        .map_err(|_| AppError::server("COPS_CLUSTER not set"))?;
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
    let nlb_dns = env::var("COPS_NLB_DNS")
        .map_err(|_| AppError::server("COPS_NLB_DNS not set"))?;

    let game_id = req.game_id.clone();
    info!(game = %game_id, peers = req.expected_peers.len(), "provisioning game");

    let listener_port = pick_listener_port(&s).await?;
    info!(game = %game_id, port = listener_port, "selected listener port");

    // 1. Target group for this game.
    let tg_name = short_name(&format!("cops-{}", game_id));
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
        .set_tags(Some(elb_tags(&s, &game_id)))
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

    // Faster deregistration so torn-down games free up the NLB quickly.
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

    // 2. Listener up-front so a port-in-use race surfaces before we spin up a task.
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
        .set_tags(Some(elb_tags(&s, &game_id)))
        .send()
        .await
    {
        Ok(out) => out
            .listeners
            .and_then(|v| v.into_iter().next())
            .and_then(|l| l.listener_arn)
            .ok_or_else(|| AppError::server("create_listener returned no listener"))?,
        Err(e) => {
            safe_delete_tg(&s, &tg_arn).await;
            return Err(AppError::server(format!(
                "create_listener failed: {}",
                err_str(&e)
            )));
        }
    };

    // 3. RunTask. Pass game state + auth tokens via env so the game task can
    // bootstrap its ServerGame and recognize incoming clients.
    let expected_peers_json =
        serde_json::to_string(&serialize_peers(&req.expected_peers)).unwrap_or_else(|_| "[]".into());
    let bot_names_json =
        serde_json::to_string(&req.bot_names).unwrap_or_else(|_| "[]".into());

    let server_env = vec![
        kv("COPS_MODE", "game"),
        kv("COPS_GAME_ID", &game_id),
        kv("COPS_GAME_NAME", &req.game_name),
        kv("COPS_MAP_KEY", &req.map_key),
        kv("COPS_CREATOR", &req.creator),
        kv("COPS_EXPECTED_PLAYERS", &expected_peers_json),
        kv("COPS_BOTS", &bot_names_json),
        kv("COPS_LISTENER_ARN", &listener_arn),
        kv("COPS_TG_ARN", &tg_arn),
    ];
    let mut sidecar_env = vec![
        kv("COPS_MODE", "game"),
        kv("COPS_GAME_ID", &game_id),
        kv("COPS_LISTENER_ARN", &listener_arn),
        kv("COPS_TG_ARN", &tg_arn),
    ];
    sidecar_env.push(kv("COPS_NLB_ARN", &s.nlb_arn));
    sidecar_env.push(kv("COPS_STACK", &s.stack_tag));

    let server_override = ecs_t::ContainerOverride::builder()
        .name("server")
        .set_environment(Some(server_env))
        .build();
    let sidecar_override = ecs_t::ContainerOverride::builder()
        .name("sidecar")
        .set_environment(Some(sidecar_env))
        .build();
    let task_override = ecs_t::TaskOverride::builder()
        .container_overrides(server_override)
        .container_overrides(sidecar_override)
        .build();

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
        .cluster(&cluster)
        .task_definition(&task_def)
        .count(1)
        .network_configuration(net_cfg)
        .overrides(task_override)
        .tags(
            ecs_t::Tag::builder()
                .key(format!("{}:game-id", s.stack_tag))
                .value(&game_id)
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
            safe_delete_listener(&s, &listener_arn).await;
            safe_delete_tg(&s, &tg_arn).await;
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
            safe_delete_listener(&s, &listener_arn).await;
            safe_delete_tg(&s, &tg_arn).await;
            return Err(AppError::server(format!(
                "run_task returned no task: {}",
                failures
            )));
        }
    };

    info!(game = %game_id, task = %task_arn, "starting");

    // 4. Wait for the task to get an ENI + private IP, then register it.
    let task_ip = match wait_for_task_ip(&s, &cluster, &task_arn, Duration::from_secs(90)).await
    {
        Ok(ip) => ip,
        Err(e) => {
            safe_stop_task(&s, &cluster, &task_arn, "timeout waiting for task IP").await;
            safe_delete_listener(&s, &listener_arn).await;
            safe_delete_tg(&s, &tg_arn).await;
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
        return Err(AppError::server(format!(
            "register_targets failed: {}",
            err_str(&e)
        )));
    }

    // 5. Wait for target to report healthy so clients aren't told about a port
    // that will drop their first UDP packets.
    if wait_for_target_healthy(&s, &tg_arn, &task_ip, s.game_port, Duration::from_secs(90))
        .await
        .is_err()
    {
        warn!(game = %game_id, "health check timed out; returning anyway");
    }

    Ok(Json(ProvisionResponse {
        host: nlb_dns,
        port: listener_port,
        task_arn,
        listener_arn,
        tg_arn,
    }))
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

async fn upload_replay(
    State(s): State<Arc<AppState>>,
    Json(req): Json<UploadReplayRequest>,
) -> Result<Json<serde_json::Value>, AppError> {
    require_game(&s)?;
    if s.replay_bucket.is_empty() {
        return Err(AppError::server("COPS_REPLAY_BUCKET not set"));
    }
    let game_body = serde_json::to_vec(&req.game)
        .map_err(|e| AppError::server(format!("encode game: {}", e)))?;
    let moves_body = serde_json::to_vec(&req.moves)
        .map_err(|e| AppError::server(format!("encode moves: {}", e)))?;

    let game_key = format!("{}/game.json", req.game_id);
    let moves_key = format!("{}/moves.json", req.game_id);

    s.s3
        .put_object()
        .bucket(&s.replay_bucket)
        .key(&game_key)
        .body(ByteStream::from(game_body))
        .content_type("application/json")
        .send()
        .await
        .map_err(|e| AppError::server(format!("put game.json: {}", err_str(&e))))?;

    s.s3
        .put_object()
        .bucket(&s.replay_bucket)
        .key(&moves_key)
        .body(ByteStream::from(moves_body))
        .content_type("application/json")
        .send()
        .await
        .map_err(|e| AppError::server(format!("put moves.json: {}", err_str(&e))))?;

    info!(game = %req.game_id, bucket = %s.replay_bucket, "replay uploaded");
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
    let game_key = format!("{}/game.json", req.game_id);
    let moves_key = format!("{}/moves.json", req.game_id);

    let game = get_json_object(&s, &game_key).await?;
    let moves = get_json_object(&s, &moves_key).await?;
    Ok(Json(FetchReplayResponse { game, moves }))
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

fn kv(name: &str, value: &str) -> ecs_t::KeyValuePair {
    ecs_t::KeyValuePair::builder()
        .name(name)
        .value(value)
        .build()
}

fn serialize_peers(peers: &[CopsPeer]) -> Vec<serde_json::Value> {
    peers
        .iter()
        .map(|p| {
            serde_json::json!({
                "username": p.username,
                "stable_id": p.stable_id.clone().unwrap_or_default(),
                "token": p.token,
            })
        })
        .collect()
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
