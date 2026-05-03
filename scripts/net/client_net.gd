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

# Local cache: most-recent payloads per game so newly-arriving scenes can
# read current state without re-RPCing.
var games: Dictionary = {} # game_id -> Dictionary (latest game_data)
var players_by_game: Dictionary = {} # game_id -> { player_name: Dictionary }
var connected: bool = false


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
	Net.hello.rpc_id(1, username)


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


func send_remove_bot(game_id: String, bot_name: String) -> void:
	Net.remove_bot.rpc_id(1, game_id, bot_name)


func send_leave_game(game_id: String) -> void:
	Net.leave_game.rpc_id(1, game_id)


func send_update_player_connection(game_id: String) -> void:
	Net.update_player_connection.rpc_id(1, game_id)


func send_request_replay(game_id: String) -> void:
	Net.request_replay.rpc_id(1, game_id)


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


# ─────────── Multiplayer signals ───────────

func _on_connected() -> void:
	connected = true
	emit_signal("connection_state_changed", "connected")


func _on_connection_failed() -> void:
	connected = false
	emit_signal("connection_state_changed", "error")


func _on_server_disconnected() -> void:
	connected = false
	emit_signal("connection_state_changed", "disconnected")
