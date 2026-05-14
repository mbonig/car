extends Node

## Client-side network state. Autoload at /root/ClientNet. Manages the ENet
## connection to the server, the local player's authoritative state cache,
## and signals that scenes subscribe to.

signal connection_state_changed(state: String) # "disconnected"|"connecting"|"connected"|"error"
signal hello_acked(username: String)
signal hello_rejected_signal(reason: String)
signal games_listed(games: Array)
signal game_created_signal(game_id: String)
signal player_added_signal(game_id: String, player: Dictionary)
signal player_removed_signal(game_id: String, player_name: String)
signal player_updated_signal(game_id: String, player: Dictionary)
signal game_updated_signal(game_id: String, game_data: Dictionary)
signal turn_started_signal(game_id: String, current_turn: String, deadline_unix_ms: int)
signal error_received(code: String, message: String)
signal replay_received(game_id: String, game_data: Dictionary, moves: Array)
signal game_handoff(host: String, port: int, game_id: String)
signal voice_frame_signal(speaker: String, seq: int, pcm: PackedByteArray)
signal voice_state_updated_signal(game_id: String, player_name: String, self_muted: bool)
signal report_ack_signal(report_id: String, ok: bool, message: String)
signal highlighter_updated_signal(player_name: String, world_pos: Vector2)
signal warm_status_signal(game_id: String, state: String, message: String)
signal kicked_from_game_signal(game_id: String)
signal mole_vote_resolved_signal(game_id: String, result: String, expelled: String, votes: Dictionary, was_mole: bool)

# Local cache: most-recent payloads per game so newly-arriving scenes can
# read current state without re-RPCing.
var games: Dictionary = {} # game_id -> Dictionary (latest game_data)
var players_by_game: Dictionary = {} # game_id -> { player_name: Dictionary }
# Warm-task pool status per game. game_id -> {state, message}. Lets the
# waiting room read current status synchronously on _ready (the RPC may
# have arrived before the scene loaded).
var warm_status_by_game: Dictionary = {}
var connected: bool = false

# Tracks which room the local player is "in" for voice purposes (the waiting
# room or the active game). Set by WaitingRoom / GameBoard on _ready, cleared
# on leave. Voice autoload reads it when sending self-mute toggles.
var current_room_id: String = ""

# Handoff retry policy. A freshly-launched ECS game task takes a few seconds
# before its UDP socket is bound and reachable through the NLB; retry the
# client connect a handful of times with a poll-based timeout shorter than
# ENet's internal ~5s failure declaration so we can bounce without the user
# falling back to the lobby UI.
const RECONNECT_MAX_ATTEMPTS := 10
const RECONNECT_ATTEMPT_TIMEOUT := 1.5
const RECONNECT_RETRY_DELAY := 0.5

# Token issued by the lobby's game_assigned RPC. Read once on the next
# successful connection (handoff to the game task) and consumed.
var pending_hello_token: String = ""
# Suppress connection_state_changed("disconnected") while we're closing the
# lobby peer to swap to a game task — UI scenes treat "disconnected" as a
# user-facing failure and we don't want them to bounce mid-handoff. Public so
# UI can also avoid showing "Disconnected" while connected is briefly false
# during the swap.
var swapping_servers: bool = false


func _ready() -> void:
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)


func connect_to_server(host: String, port: int) -> int:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(host, port)
	if err != OK:
		emit_signal("connection_state_changed", "error")
		return err
	multiplayer.multiplayer_peer = peer
	emit_signal("connection_state_changed", "connecting")
	return OK


func disconnect_from_server() -> void:
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = null
	connected = false
	emit_signal("connection_state_changed", "disconnected")


# ─────────── Outbound (client → server) helpers ───────────

func send_hello(username: String) -> void:
	Net.hello.rpc_id(1, username, "")


func send_hello_with_token(username: String, token: String) -> void:
	Net.hello.rpc_id(1, username, token)


func send_list_games() -> void:
	Net.list_games.rpc_id(1)


func send_create_game(name: String, map_key: String) -> void:
	Net.create_game.rpc_id(1, name, map_key)


func send_join_game(game_id: String) -> void:
	Net.join_game.rpc_id(1, game_id)


func send_start_game(game_id: String, map_key: String = "") -> void:
	Net.start_game.rpc_id(1, game_id, map_key)


func send_move_to_node(game_id: String, location: String) -> void:
	Net.move_to_node.rpc_id(1, game_id, location)


func send_add_bot(game_id: String) -> void:
	Net.add_bot.rpc_id(1, game_id)


func send_remove_player(game_id: String, player_name: String) -> void:
	Net.remove_player.rpc_id(1, game_id, player_name)


func send_leave_game(game_id: String) -> void:
	Net.leave_game.rpc_id(1, game_id)


func send_update_player_connection(game_id: String) -> void:
	Net.update_player_connection.rpc_id(1, game_id)


func send_set_mole_enabled(game_id: String, enabled: bool) -> void:
	Net.set_mole_enabled.rpc_id(1, game_id, enabled)


func send_call_mole_vote(game_id: String) -> void:
	Net.call_mole_vote.rpc_id(1, game_id)


func send_cast_mole_vote(game_id: String, target: String) -> void:
	Net.cast_mole_vote.rpc_id(1, game_id, target)


func send_request_replay(game_id: String) -> void:
	Net.request_replay.rpc_id(1, game_id)


func send_voice_frame(game_id: String, seq: int, pcm: PackedByteArray) -> void:
	Net.voice_frame.rpc_id(1, game_id, seq, pcm)


func send_set_self_mute(game_id: String, muted: bool) -> void:
	Net.set_self_mute.rpc_id(1, game_id, muted)


func send_report_player(game_id: String, reported_username: String, reason: String) -> void:
	Net.report_player.rpc_id(1, game_id, reported_username, reason)


func send_update_highlighter(game_id: String, world_pos: Vector2) -> void:
	Net.update_highlighter.rpc_id(1, game_id, world_pos.x, world_pos.y)


# ─────────── Inbound (called by Net's @rpc methods) ───────────

func on_hello_ack(username: String) -> void:
	emit_signal("hello_acked", username)


func on_hello_rejected(reason: String) -> void:
	emit_signal("hello_rejected_signal", reason)


func on_games_list(games_arr: Array) -> void:
	emit_signal("games_listed", games_arr)


func on_game_created(game_id: String) -> void:
	emit_signal("game_created_signal", game_id)


func on_player_added(game_id: String, player: Dictionary) -> void:
	if not players_by_game.has(game_id):
		players_by_game[game_id] = {}
	(players_by_game[game_id] as Dictionary)[player["player_name"]] = player
	emit_signal("player_added_signal", game_id, player)


func on_player_removed(game_id: String, player_name: String) -> void:
	if players_by_game.has(game_id):
		(players_by_game[game_id] as Dictionary).erase(player_name)
	emit_signal("player_removed_signal", game_id, player_name)


func on_player_updated(game_id: String, player: Dictionary) -> void:
	if not players_by_game.has(game_id):
		players_by_game[game_id] = {}
	(players_by_game[game_id] as Dictionary)[player["player_name"]] = player
	emit_signal("player_updated_signal", game_id, player)


func on_game_updated(game_id: String, game_data: Dictionary) -> void:
	games[game_id] = game_data
	emit_signal("game_updated_signal", game_id, game_data)


func on_turn_started(game_id: String, current_turn: String, deadline_unix_ms: int) -> void:
	emit_signal("turn_started_signal", game_id, current_turn, deadline_unix_ms)


func on_error(code: String, message: String) -> void:
	emit_signal("error_received", code, message)


func on_replay_data(game_id: String, game_data: Dictionary, moves: Array) -> void:
	emit_signal("replay_received", game_id, game_data, moves)


func on_voice_frame(speaker: String, seq: int, pcm: PackedByteArray) -> void:
	emit_signal("voice_frame_signal", speaker, seq, pcm)


func on_voice_state_updated(game_id: String, player_name: String, self_muted: bool) -> void:
	# Update the cached player dict so HUD/WaitingRoom paint the mic icon
	# correctly without an extra round trip.
	if players_by_game.has(game_id):
		var dict: Dictionary = players_by_game[game_id]
		if dict.has(player_name):
			(dict[player_name] as Dictionary)["voice_self_muted"] = self_muted
	emit_signal("voice_state_updated_signal", game_id, player_name, self_muted)


func on_report_ack(report_id: String, ok: bool, message: String) -> void:
	emit_signal("report_ack_signal", report_id, ok, message)


func on_highlighter_relay(player_name: String, x: float, y: float) -> void:
	emit_signal("highlighter_updated_signal", player_name, Vector2(x, y))


func on_warm_status(game_id: String, state: String, message: String) -> void:
	warm_status_by_game[game_id] = {"state": state, "message": message}
	emit_signal("warm_status_signal", game_id, state, message)


func on_kicked_from_game(game_id: String) -> void:
	players_by_game.erase(game_id)
	games.erase(game_id)
	warm_status_by_game.erase(game_id)
	emit_signal("kicked_from_game_signal", game_id)


func on_mole_vote_resolved(game_id: String, result: String, expelled: String, votes: Dictionary, was_mole: bool) -> void:
	emit_signal("mole_vote_resolved_signal", game_id, result, expelled, votes, was_mole)


# ─────────── Lobby → game-task handoff ───────────

# Called when the lobby sends Net.game_assigned. Closes the current peer,
# reconnects to the assigned host:port with retries, and re-sends hello with
# the lobby-issued token. UI scenes don't need to handle this directly — the
# new server will broadcast game_updated/turn_started as usual once the
# handshake completes.
func handle_game_assigned(host: String, port: int, token: String, game_id: String) -> void:
	pending_hello_token = token
	swapping_servers = true
	emit_signal("game_handoff", host, port, game_id)
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = null
	connected = false
	# Wait one frame so ENet finishes tearing down before we rebind.
	await get_tree().process_frame

	var resolved := _resolve_ipv4(host)
	print("[ClientNet] Handoff → %s (%s):%d game=%s" % [host, resolved, port, game_id])
	for attempt in range(1, RECONNECT_MAX_ATTEMPTS + 1):
		var peer := ENetMultiplayerPeer.new()
		var err := peer.create_client(resolved, port)
		if err != OK:
			push_warning("[ClientNet] handoff create_client err=%d attempt %d/%d" % [err, attempt, RECONNECT_MAX_ATTEMPTS])
			if attempt < RECONNECT_MAX_ATTEMPTS:
				await get_tree().create_timer(RECONNECT_RETRY_DELAY).timeout
			continue
		multiplayer.multiplayer_peer = peer
		emit_signal("connection_state_changed", "connecting")
		var outcome := await _wait_for_peer_outcome(peer, RECONNECT_ATTEMPT_TIMEOUT)
		if outcome == "connected":
			swapping_servers = false
			return
		peer.close()
		if multiplayer.multiplayer_peer == peer:
			multiplayer.multiplayer_peer = null
		if attempt < RECONNECT_MAX_ATTEMPTS:
			push_warning("[ClientNet] handoff %s — attempt %d/%d; retrying in %.1fs" % [outcome, attempt, RECONNECT_MAX_ATTEMPTS, RECONNECT_RETRY_DELAY])
			await get_tree().create_timer(RECONNECT_RETRY_DELAY).timeout
	push_error("[ClientNet] handoff exhausted %d attempts to %s:%d" % [RECONNECT_MAX_ATTEMPTS, host, port])
	swapping_servers = false
	emit_signal("connection_state_changed", "error")


func _resolve_ipv4(host: String) -> String:
	# Force IPv4 so a DNS64-synthesized AAAA for an IPv4-only NLB doesn't get
	# silently dropped by an upstream resolver.
	if host.is_valid_ip_address():
		return host
	var addrs := IP.resolve_hostname_addresses(host, IP.TYPE_IPV4)
	if addrs.is_empty():
		return host
	return addrs[0]


func _wait_for_peer_outcome(peer: ENetMultiplayerPeer, timeout: float) -> String:
	# Poll faster than ENet's internal ~5s failure declaration so we can issue
	# another attempt before the user notices.
	var deadline := Time.get_ticks_msec() + int(timeout * 1000.0)
	while Time.get_ticks_msec() < deadline:
		var status := peer.get_connection_status()
		if status == MultiplayerPeer.CONNECTION_CONNECTED:
			return "connected"
		if status == MultiplayerPeer.CONNECTION_DISCONNECTED:
			return "failed"
		await get_tree().process_frame
	return "timeout"


# ─────────── Multiplayer signals ───────────

func _on_connected() -> void:
	connected = true
	emit_signal("connection_state_changed", "connected")
	# Handoff: re-authenticate to the game task automatically with the
	# lobby-issued token. UI scenes are unaware of the swap.
	if pending_hello_token != "" and Username.has_name():
		var t := pending_hello_token
		pending_hello_token = ""
		send_hello_with_token(Username.username, t)


func _on_connection_failed() -> void:
	connected = false
	emit_signal("connection_state_changed", "error")


func _on_server_disconnected() -> void:
	connected = false
	if swapping_servers:
		return
	emit_signal("connection_state_changed", "disconnected")
