extends Node

## RPC bus. Autoload at /root/Net. Both sides have an instance; the @rpc
## methods declared here are how clients and the server talk. Each method
## dispatches to ClientNet or ServerLobby depending on which side is running.
##
## Conventions:
##   - Client→Server methods use @rpc("any_peer", "reliable").
##     Inside them we read multiplayer.get_remote_sender_id() to identify
##     the caller; the server NEVER trusts a username sent from the wire.
##   - Server→Client methods use @rpc("authority", "reliable") and are
##     invoked via rpc_id(peer) for filtered broadcasts or rpc() for
##     unfiltered ones.
##   - Payloads are Dictionary, not Resource — see view_filter.gd / *_to_dict.

# ───────────────────────── Client → Server ─────────────────────────

@rpc("any_peer", "reliable")
func hello(username: String, token: String = "") -> void:
	if not multiplayer.is_server(): return
	ServerLobby.handle_hello(multiplayer.get_remote_sender_id(), username, token)


@rpc("any_peer", "reliable")
func list_games() -> void:
	if not multiplayer.is_server(): return
	ServerLobby.handle_list_games(multiplayer.get_remote_sender_id())


@rpc("any_peer", "reliable")
func create_game(name: String, map_key: String) -> void:
	if not multiplayer.is_server(): return
	ServerLobby.handle_create_game(multiplayer.get_remote_sender_id(), name, map_key)


@rpc("any_peer", "reliable")
func join_game(game_id: String) -> void:
	if not multiplayer.is_server(): return
	ServerLobby.handle_join_game(multiplayer.get_remote_sender_id(), game_id)


@rpc("any_peer", "reliable")
func start_game(game_id: String, map_key: String) -> void:
	if not multiplayer.is_server(): return
	ServerLobby.handle_start_game(multiplayer.get_remote_sender_id(), game_id, map_key)


@rpc("any_peer", "reliable")
func move_to_node(game_id: String, location: String) -> void:
	if not multiplayer.is_server(): return
	ServerLobby.handle_move_to_node(multiplayer.get_remote_sender_id(), game_id, location)


@rpc("any_peer", "reliable")
func add_bot(game_id: String) -> void:
	if not multiplayer.is_server(): return
	ServerLobby.handle_add_bot(multiplayer.get_remote_sender_id(), game_id)


@rpc("any_peer", "reliable")
func remove_player(game_id: String, player_name: String) -> void:
	if not multiplayer.is_server(): return
	ServerLobby.handle_remove_player(multiplayer.get_remote_sender_id(), game_id, player_name)


@rpc("any_peer", "reliable")
func leave_game(game_id: String) -> void:
	if not multiplayer.is_server(): return
	ServerLobby.handle_leave_game(multiplayer.get_remote_sender_id(), game_id)


@rpc("any_peer", "reliable")
func update_player_connection(game_id: String) -> void:
	if not multiplayer.is_server(): return
	ServerLobby.handle_update_player_connection(multiplayer.get_remote_sender_id(), game_id)


# ───── Mole role / vote (openspec: mole-role, mole-vote) ─────

@rpc("any_peer", "reliable")
func set_mole_enabled(game_id: String, enabled: bool) -> void:
	if not multiplayer.is_server(): return
	ServerLobby.handle_set_mole_enabled(multiplayer.get_remote_sender_id(), game_id, enabled)


@rpc("any_peer", "reliable")
func call_mole_vote(game_id: String) -> void:
	if not multiplayer.is_server(): return
	ServerLobby.handle_call_mole_vote(multiplayer.get_remote_sender_id(), game_id)


@rpc("any_peer", "reliable")
func cast_mole_vote(game_id: String, target: String) -> void:
	if not multiplayer.is_server(): return
	ServerLobby.handle_cast_mole_vote(multiplayer.get_remote_sender_id(), game_id, target)


@rpc("any_peer", "reliable")
func request_replay(game_id: String) -> void:
	if not multiplayer.is_server(): return
	ServerLobby.handle_request_replay(multiplayer.get_remote_sender_id(), game_id)


# ───── Voice comms (spec §18) ─────
# Voice frames are loss-tolerant — drop is preferable to retransmit-induced
# latency. Mute toggles and reports are reliable.

@rpc("any_peer", "unreliable_ordered")
func voice_frame(game_id: String, seq: int, pcm: PackedByteArray) -> void:
	if not multiplayer.is_server(): return
	ServerLobby.handle_voice_frame(multiplayer.get_remote_sender_id(), game_id, seq, pcm)


@rpc("any_peer", "reliable")
func set_self_mute(game_id: String, muted: bool) -> void:
	if not multiplayer.is_server(): return
	ServerLobby.handle_set_self_mute(multiplayer.get_remote_sender_id(), game_id, muted)


@rpc("any_peer", "reliable")
func report_player(game_id: String, reported_username: String, reason: String) -> void:
	if not multiplayer.is_server(): return
	ServerLobby.handle_report_player(multiplayer.get_remote_sender_id(), game_id, reported_username, reason)


# ───── Highlighters (spec §19) ─────
# Cops broadcast a screen-space pointer to coordinate verbally. Position is in
# MapView world coordinates; the server fans it out to every other peer in the
# game (including the robber per spec). Drops are fine — these are
# unreliable_ordered.

@rpc("any_peer", "unreliable_ordered")
func update_highlighter(game_id: String, x: float, y: float) -> void:
	if not multiplayer.is_server(): return
	ServerLobby.handle_update_highlighter(multiplayer.get_remote_sender_id(), game_id, x, y)


# ───────────────────────── Server → Client ─────────────────────────

@rpc("authority", "reliable")
func hello_ack(username: String) -> void:
	if multiplayer.is_server(): return
	ClientNet.on_hello_ack(username)


@rpc("authority", "reliable")
func hello_rejected(reason: String) -> void:
	if multiplayer.is_server(): return
	ClientNet.on_hello_rejected(reason)


@rpc("authority", "reliable")
func games_list(games: Array) -> void:
	if multiplayer.is_server(): return
	ClientNet.on_games_list(games)


@rpc("authority", "reliable")
func game_created(game_id: String) -> void:
	if multiplayer.is_server(): return
	ClientNet.on_game_created(game_id)


@rpc("authority", "reliable")
func player_added(game_id: String, player: Dictionary) -> void:
	if multiplayer.is_server(): return
	ClientNet.on_player_added(game_id, player)


@rpc("authority", "reliable")
func player_removed(game_id: String, player_name: String) -> void:
	if multiplayer.is_server(): return
	ClientNet.on_player_removed(game_id, player_name)


# Sent only to the kicked client so its UI can leave the waiting room.
# Everyone else also gets player_removed; this is the additional one-shot
# notice for the player being removed.
@rpc("authority", "reliable")
func kicked_from_game(game_id: String) -> void:
	if multiplayer.is_server(): return
	ClientNet.on_kicked_from_game(game_id)


@rpc("authority", "reliable")
func player_updated(game_id: String, player: Dictionary) -> void:
	if multiplayer.is_server(): return
	ClientNet.on_player_updated(game_id, player)


@rpc("authority", "reliable")
func game_updated(game_id: String, game_data: Dictionary) -> void:
	if multiplayer.is_server(): return
	ClientNet.on_game_updated(game_id, game_data)


@rpc("authority", "reliable")
func turn_started(game_id: String, current_turn: String, deadline_unix_ms: int) -> void:
	if multiplayer.is_server(): return
	ClientNet.on_turn_started(game_id, current_turn, deadline_unix_ms)


@rpc("authority", "reliable")
func error_msg(code: String, message: String) -> void:
	if multiplayer.is_server(): return
	ClientNet.on_error(code, message)


@rpc("authority", "reliable")
func mole_vote_resolved(game_id: String, result: String, expelled: String, votes: Dictionary, was_mole: bool) -> void:
	if multiplayer.is_server(): return
	ClientNet.on_mole_vote_resolved(game_id, result, expelled, votes, was_mole)


@rpc("authority", "reliable")
func replay_data(game_id: String, game_data: Dictionary, moves: Array) -> void:
	if multiplayer.is_server(): return
	ClientNet.on_replay_data(game_id, game_data, moves)


# Lobby → client handoff: the lobby has provisioned a per-game ECS task and
# the client should reconnect to it with the supplied token. Cloud only;
# in dev mode the server runs handle_start_game in-process and never sends
# this RPC. See ClientNet.handle_game_assigned for the reconnect logic.
@rpc("authority", "reliable")
func game_assigned(host: String, port: int, token: String, game_id: String) -> void:
	if multiplayer.is_server(): return
	ClientNet.handle_game_assigned(host, port, token, game_id)


# Warm-task pool status for a game's waiting room. State is one of
# "connecting" / "ready" / "unavailable". Cloud only — dev mode skips this.
# The waiting room gates the start button on state == "ready".
@rpc("authority", "reliable")
func warm_status(game_id: String, state: String, message: String) -> void:
	if multiplayer.is_server(): return
	ClientNet.on_warm_status(game_id, state, message)


# ───── Voice comms (spec §18, server → client) ─────

@rpc("authority", "unreliable_ordered")
func voice_frame_relay(speaker: String, seq: int, pcm: PackedByteArray) -> void:
	if multiplayer.is_server(): return
	ClientNet.on_voice_frame(speaker, seq, pcm)


@rpc("authority", "reliable")
func voice_state_updated(game_id: String, player_name: String, self_muted: bool) -> void:
	if multiplayer.is_server(): return
	ClientNet.on_voice_state_updated(game_id, player_name, self_muted)


@rpc("authority", "reliable")
func report_ack(report_id: String, ok: bool, message: String) -> void:
	if multiplayer.is_server(): return
	ClientNet.on_report_ack(report_id, ok, message)


# ───── Highlighters (server → client, spec §19) ─────

@rpc("authority", "unreliable_ordered")
func highlighter_relay(player_name: String, x: float, y: float) -> void:
	if multiplayer.is_server(): return
	ClientNet.on_highlighter_relay(player_name, x, y)
