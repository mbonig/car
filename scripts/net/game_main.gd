class_name GameMain extends Node

## Cloud per-game-task entry point. Held by `scenes/boot/game_main.tscn`.
##
## The task starts in a "warm" state: ENet listening, NLB health probe
## answered, but no ServerGame yet. It polls the local sidecar's
## /assignment endpoint until the lobby pushes the game's Assignment via
## the sidecar's cross-task /assign control port. Once received, the
## ServerGame is constructed and the match begins.
##
## Local docker dev keeps working: if env vars (COPS_GAME_ID etc.) are set
## at boot, we bootstrap from those immediately without polling.
##
## Assignment dict shape (matches sidecar's Rust `Assignment` struct):
##   {game_id, game_name, map_key, creator,
##    expected_peers: [{username, stable_id, token}, ...],
##    bot_names: [str, ...],
##    listener_arn, tg_arn}
##
## On finish, waits a short replay window so still-connected clients can
## fetch state, uploads the replay to S3 via the sidecar, and self-terminates.

const REPLAY_WINDOW_SECONDS := 60.0
const ASSIGNMENT_POLL_SECONDS := 1.0
# Hard cap on _await_assignment so a task whose lobby crashed (or whose
# reservation got swept upstream) self-terminates instead of polling forever.
const ASSIGNMENT_WAIT_MAX_SECS := 10 * 60
# Once bootstrapped, retire the task if no peers have been connected for this
# long. Spec §16 keeps players in the match record on disconnect; this only
# retires the *server* once nobody's there to listen.
const ABANDONED_GAME_GRACE_SECS := 5 * 60
const ABANDONED_CHECK_INTERVAL := 30.0

var _health_tcp: TCPServer = null
var _server_game: ServerGame = null
var _shutting_down: bool = false
# Persisted on the assignment so /teardown can find them at game-end.
var _listener_arn: String = ""
var _tg_arn: String = ""
var _last_connected_unix: int = 0


func _ready() -> void:
	var port: int = ServerMain.requested_port
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, 128)
	if err != OK:
		push_error("Failed to start game task on port %d: %d" % [port, err])
		get_tree().quit(1)
		return
	multiplayer.multiplayer_peer = peer
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	ServerMain.running = true
	print("[Game] Listening on ENet UDP port %d" % port)

	_health_tcp = TCPServer.new()
	var hp: int = Const.health_port()
	var herr := _health_tcp.listen(hp)
	if herr == OK:
		print("[Game] Healthcheck on TCP port %d" % hp)
	else:
		push_warning("[Game] Health TCP bind failed on %d: %d" % [hp, herr])

	# Local dev path: env vars set by docker-run still work without going
	# through the lobby/control-plane handoff.
	if Const.game_id_env() != "":
		print("[Game] Bootstrapping from env vars (local dev)")
		if not _bootstrap_game(_assignment_from_env()):
			get_tree().quit(1)
			return
		_server_game.finished.connect(_on_game_finished)
		_start_abandoned_watchdog()
		return

	# Cloud path: wait for the lobby to push the Assignment.
	_await_assignment()


func _await_assignment() -> void:
	print("[Game] Waiting for assignment push from lobby...")
	var deadline := int(Time.get_unix_time_from_system()) + ASSIGNMENT_WAIT_MAX_SECS
	while not _shutting_down:
		if int(Time.get_unix_time_from_system()) >= deadline:
			push_warning("[Game] No assignment within %ds; self-terminating" % ASSIGNMENT_WAIT_MAX_SECS)
			get_tree().quit(0)
			return
		var r: Dictionary = await SidecarClient.get_json(self, "/assignment", 5.0)
		if r.get("ok", false) and typeof(r.get("body")) == TYPE_DICTIONARY:
			var assignment: Dictionary = r["body"]
			if not _bootstrap_game(assignment):
				get_tree().quit(1)
				return
			_server_game.finished.connect(_on_game_finished)
			_start_abandoned_watchdog()
			return
		await get_tree().create_timer(ASSIGNMENT_POLL_SECONDS).timeout


func _process(_dt: float) -> void:
	if _health_tcp == null:
		return
	while _health_tcp.is_connection_available():
		var conn := _health_tcp.take_connection()
		if conn:
			conn.disconnect_from_host()


func _on_peer_connected(peer_id: int) -> void:
	print("[Game] Peer connected: %d" % peer_id)
	ServerLobby.on_peer_connected(peer_id)


func _on_peer_disconnected(peer_id: int) -> void:
	print("[Game] Peer disconnected: %d" % peer_id)
	ServerLobby.on_peer_disconnected(peer_id)


# Build the ServerGame from an assignment dict and start it. Returns false on
# any missing/malformed input — the caller should quit the process.
func _bootstrap_game(a: Dictionary) -> bool:
	var game_id: String = str(a.get("game_id", ""))
	var game_name: String = str(a.get("game_name", ""))
	var map_key: String = str(a.get("map_key", ""))
	var creator: String = str(a.get("creator", ""))

	if game_id == "" or map_key == "" or creator == "":
		push_error("[Game] Assignment missing required fields (game_id=%s, map_key=%s, creator=%s)" % [game_id, map_key, creator])
		return false

	_listener_arn = str(a.get("listener_arn", ""))
	_tg_arn = str(a.get("tg_arn", ""))

	var sg := ServerGame.new()
	sg.name = "game_" + game_id
	add_child(sg)
	var g := GameFactory.new_game(game_id, game_name if game_name != "" else game_id, creator, map_key)
	sg.setup(g, [])

	var expected_tokens: Dictionary = {}
	var expected: Variant = a.get("expected_peers", [])
	if typeof(expected) == TYPE_ARRAY:
		for entry in expected:
			if typeof(entry) != TYPE_DICTIONARY:
				continue
			var username: String = str(entry.get("username", "")).strip_edges()
			var token: String = str(entry.get("token", ""))
			if username == "":
				continue
			expected_tokens[username] = token
			# Append directly — broadcasting is pointless before peers connect.
			var p := GamePlayer.new()
			p.player_name = username
			p.peer_id = 0
			p.is_bot = false
			p.joined_at = int(Time.get_unix_time_from_system() * 1000.0)
			sg.players.append(p)

	var bots: Variant = a.get("bot_names", [])
	if typeof(bots) == TYPE_ARRAY:
		for bot_name in bots:
			var bp := GamePlayer.new()
			bp.player_name = str(bot_name)
			bp.is_bot = true
			bp.joined_at = int(Time.get_unix_time_from_system() * 1000.0)
			sg.players.append(bp)

	# Maps were loaded by ServerLobby._ready (which still runs in game-task mode).
	var map_to_use: GameMap = ServerLobby.maps.get(map_key, null)
	if map_to_use == null:
		push_error("[Game] Map '%s' not loaded on server" % map_key)
		return false
	if sg.players.size() < Const.MIN_PLAYERS:
		push_error("[Game] Need %d players to start; got %d" % [Const.MIN_PLAYERS, sg.players.size()])
		return false

	GameFactory.start_game(sg.game, sg.players, map_to_use)

	# Register with ServerLobby's dispatcher tables so the existing
	# handle_move_to_node / handle_leave_game / handle_update_player_connection
	# routes into this ServerGame without needing a parallel dispatcher.
	ServerLobby.games[game_id] = sg
	ServerLobby.expected_tokens = expected_tokens

	ServerStore.save_game(sg.game, sg.players)
	_server_game = sg
	print("[Game] Game %s ready; %d players, %d expected humans" % [game_id, sg.players.size(), expected_tokens.size()])

	# Hello can land on the game task before _bootstrap_game finishes (the
	# ENet socket has been listening since boot for health checks). Any peer
	# already in ServerLobby.peer_to_username got name-mapped but skipped
	# game registration, so resync them here. Their token wasn't validated
	# at hello time — accept on username match since the lobby gated the
	# handoff and a malicious client racing the bootstrap can't know a
	# legitimate username it doesn't already own.
	for peer_id in ServerLobby.peer_to_username.keys():
		var name: String = ServerLobby.peer_to_username[peer_id]
		if not expected_tokens.has(name):
			continue
		var pp: GamePlayer = sg.get_player(name)
		if pp == null:
			continue
		pp.peer_id = peer_id
		sg.register_peer(peer_id)
		sg.emit_initial_state_to(peer_id)
		if not ServerLobby._kicked_games.get(game_id, false):
			ServerLobby._kicked_games[game_id] = true
			sg.kick_off_if_idle()
	return true


# Build an assignment dict from container env vars, for local docker dev.
func _assignment_from_env() -> Dictionary:
	var expected_json := Const.expected_players_env()
	var bots_json := Const.bots_env()
	var expected: Variant = JSON.parse_string(expected_json) if expected_json != "" else []
	var bots: Variant = JSON.parse_string(bots_json) if bots_json != "" else []
	return {
		"game_id": Const.game_id_env(),
		"game_name": Const.game_name_env(),
		"map_key": Const.map_key_env(),
		"creator": Const.creator_env(),
		"expected_peers": expected if typeof(expected) == TYPE_ARRAY else [],
		"bot_names": bots if typeof(bots) == TYPE_ARRAY else [],
		"listener_arn": Const.listener_arn_env(),
		"tg_arn": Const.tg_arn_env(),
	}


func _on_game_finished() -> void:
	if _shutting_down:
		return
	_shutting_down = true
	print("[Game] Match finished; replay window %.0fs" % REPLAY_WINDOW_SECONDS)
	# Let still-connected clients pull replay/final state for a moment, then
	# upload to S3 and tear down the AWS resources we own.
	await get_tree().create_timer(REPLAY_WINDOW_SECONDS).timeout
	await _upload_replay()
	await _teardown()
	print("[Game] Exiting")
	get_tree().quit(0)


func _upload_replay() -> void:
	if _server_game == null:
		return
	var moves_dicts: Array = []
	for m in _server_game.moves:
		moves_dicts.append(m.to_dict())
	var player_dicts: Array = []
	for p in _server_game.players:
		player_dicts.append(p.to_dict())
	var payload := {
		"game_id": _server_game.game.id,
		"game": _server_game.game.to_dict(),
		"moves": moves_dicts,
		"players": player_dicts,
	}
	var result: Dictionary = await SidecarClient.post_json(self, "/upload-replay", payload, 60.0)
	if not result.get("ok", false):
		push_warning("[Game] /upload-replay failed: %s" % str(result.get("error", "")))
	else:
		print("[Game] Replay uploaded for %s" % _server_game.game.id)


func _teardown() -> void:
	if _listener_arn == "" or _tg_arn == "":
		# No NLB listener was registered (e.g. local docker run); skip cleanup.
		return
	var payload := {
		"listener_arn": _listener_arn,
		"tg_arn": _tg_arn,
	}
	var result: Dictionary = await SidecarClient.post_json(self, "/teardown", payload, 30.0)
	if not result.get("ok", false):
		push_warning("[Game] /teardown failed: %s" % str(result.get("error", "")))


func _start_abandoned_watchdog() -> void:
	_last_connected_unix = int(Time.get_unix_time_from_system())
	var t := Timer.new()
	t.wait_time = ABANDONED_CHECK_INTERVAL
	t.autostart = true
	t.timeout.connect(_check_abandoned)
	add_child(t)


func _check_abandoned() -> void:
	if _shutting_down or _server_game == null:
		return
	if _server_game.game.status == Const.STATUS_FINISHED:
		return
	if _server_game.connected_peers.size() > 0:
		_last_connected_unix = int(Time.get_unix_time_from_system())
		return
	var idle: int = int(Time.get_unix_time_from_system()) - _last_connected_unix
	if idle < ABANDONED_GAME_GRACE_SECS:
		return
	push_warning("[Game] No peers for %ds; aborting match" % idle)
	_shutting_down = true
	await _upload_replay()
	await _teardown()
	get_tree().quit(0)
