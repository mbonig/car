class_name GameMain extends Node

## Cloud per-game-task entry point. Held by `scenes/boot/game_main.tscn`.
##
## Boots a single ServerGame from environment variables that the lobby's
## sidecar set as RunTask container overrides:
##   COPS_GAME_ID, COPS_GAME_NAME, COPS_MAP_KEY, COPS_CREATOR
##   COPS_EXPECTED_PLAYERS = [{username, stable_id, token}, ...]
##   COPS_BOTS             = [bot_name, ...]
##   COPS_LISTENER_ARN, COPS_TG_ARN  (passed back to /teardown)
##
## On finish, waits a short replay window so still-connected clients can
## fetch state, uploads the replay to S3 via the sidecar, and self-terminates.

const REPLAY_WINDOW_SECONDS := 60.0

var _health_tcp: TCPServer = null
var _server_game: ServerGame = null
var _shutting_down: bool = false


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

	if not _bootstrap_game():
		get_tree().quit(1)
		return

	_server_game.finished.connect(_on_game_finished)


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


# Build the ServerGame from env vars and start it. Returns false on any
# missing/malformed input — the caller should quit the process.
func _bootstrap_game() -> bool:
	var game_id := Const.game_id_env()
	var game_name := Const.game_name_env()
	var map_key := Const.map_key_env()
	var creator := Const.creator_env()
	var expected_json := Const.expected_players_env()
	var bots_json := Const.bots_env()

	if game_id == "" or map_key == "" or creator == "":
		push_error("[Game] Missing required env (COPS_GAME_ID=%s, COPS_MAP_KEY=%s, COPS_CREATOR=%s)" % [game_id, map_key, creator])
		return false

	var sg := ServerGame.new()
	sg.name = "game_" + game_id
	add_child(sg)
	var g := GameFactory.new_game(game_id, game_name if game_name != "" else game_id, creator, map_key)
	sg.setup(g, [])

	var expected_tokens: Dictionary = {}
	var expected: Variant = JSON.parse_string(expected_json) if expected_json != "" else []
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

	var bots: Variant = JSON.parse_string(bots_json) if bots_json != "" else []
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
	return true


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
	var payload := {
		"game_id": _server_game.game.id,
		"game": _server_game.game.to_dict(),
		"moves": moves_dicts,
	}
	var result: Dictionary = await SidecarClient.post_json(self, "/upload-replay", payload, 60.0)
	if not result.get("ok", false):
		push_warning("[Game] /upload-replay failed: %s" % str(result.get("error", "")))
	else:
		print("[Game] Replay uploaded for %s" % _server_game.game.id)


func _teardown() -> void:
	var listener_arn := Const.listener_arn_env()
	var tg_arn := Const.tg_arn_env()
	if listener_arn == "" or tg_arn == "":
		# No NLB listener was registered (e.g. local docker run); skip cleanup.
		return
	var payload := {
		"listener_arn": listener_arn,
		"tg_arn": tg_arn,
	}
	var result: Dictionary = await SidecarClient.post_json(self, "/teardown", payload, 30.0)
	if not result.get("ok", false):
		push_warning("[Game] /teardown failed: %s" % str(result.get("error", "")))
