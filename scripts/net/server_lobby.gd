extends Node

## Server-side singleton (autoload). Tracks peer↔username mapping and the
## active games registry. Routes all client→server RPCs to the right
## ServerGame instance.
##
## Only does work when running as the server (multiplayer.is_server()). On
## client builds the autoload still loads but does nothing.
##
## Runs in three modes (via Const.server_mode()):
##   - dev   : local monolithic server. Owns lobby state AND ServerGame
##             instances in-process. Behaves the same as before the cloud port.
##   - lobby : ECS lobby task. Owns lobby state only; handle_start_game calls
##             the sidecar to provision a per-game ECS task and hands clients
##             off to it via the `game_assigned` RPC. No local ServerGame
##             instances are kept past start_game.
##   - game  : ECS per-game task. game_main.gd populates `games` with the
##             single ServerGame for this task and `expected_tokens` with the
##             per-player auth tokens minted by the lobby. handle_hello
##             validates the token; the rest of the dispatcher (move,
##             leave, replay-via-cache) is unchanged.

var peer_to_username: Dictionary = {} # peer_id (int) -> username (String)
var username_to_peer: Dictionary = {} # username -> peer_id
var games: Dictionary = {} # game_id -> ServerGame
var maps: Dictionary = {} # map_key -> GameMap (cached for create_game)

# Lobby-mode state. game_id -> { username: token } (per-player). Used to build
# the sidecar /provision-game payload at start time and to distribute tokens
# via the game_assigned RPC.
var game_player_tokens: Dictionary = {}

# Lobby-mode state. game_id -> { state: "connecting"|"ready"|"unavailable",
# message: String }. Reflects the warm-task pool reservation for each
# waiting room. Broadcast over the warm_status RPC; the waiting room UI
# gates the start button on state == "ready".
var warm_status: Dictionary = {}

# Game-mode state. Populated by game_main.gd at boot. username -> token. Empty
# in any other mode (no token required).
var expected_tokens: Dictionary = {}

# Tracks whether each game's turn timer has been kicked off after the first
# peer authenticates (game-task mode only; in dev/lobby this stays empty).
var _kicked_games: Dictionary = {} # game_id -> bool


func _ready() -> void:
	# Bundled maps load on both server and client (clients use them for the
	# lobby's map picker). Cheap, so always do it.
	_load_bundled_maps()
	# TtlPurger only makes sense in dev mode (lobby owns no games; per-game
	# tasks self-terminate when the match ends).
	if "--server" in OS.get_cmdline_user_args() and Const.server_mode() == Const.MODE_DEV:
		add_child(TtlPurger.new())


# Public entry points called by Net's @rpc methods. Each takes the calling
# peer_id; we look up the username and never trust client-provided names.

func handle_hello(peer_id: int, username: String, token: String = "") -> void:
	username = username.strip_edges()
	if username == "":
		Net.hello_rejected.rpc_id(peer_id, "empty_name")
		return
	# Game-task mode: require a token that matches what the lobby minted.
	if not expected_tokens.is_empty():
		var expected: String = expected_tokens.get(username, "")
		if expected == "" or token != expected:
			Net.hello_rejected.rpc_id(peer_id, "bad_token")
			return
	# Re-using a username on a different peer (lobby-mode lobby) is a
	# rejection; in game-task mode we treat it as a reconnect for the same
	# player and update the mapping.
	if username_to_peer.has(username) and username_to_peer[username] != peer_id:
		if expected_tokens.is_empty():
			Net.hello_rejected.rpc_id(peer_id, "name_taken")
			return
		# Game-task reconnect: drop the stale peer mapping.
		var old_peer: int = username_to_peer[username]
		peer_to_username.erase(old_peer)
	peer_to_username[peer_id] = username
	username_to_peer[username] = peer_id
	Net.hello_ack.rpc_id(peer_id, username)
	print("[Lobby] hello peer=%d username=%s" % [peer_id, username])

	# In game-task mode, hello implies "I'm here for the one game in this
	# task" — register and resync immediately, kick off the turn timer if
	# this is the first arrival.
	if not expected_tokens.is_empty():
		for g_id in games:
			var sg: ServerGame = games[g_id]
			if sg.get_player(username) == null:
				continue
			var p: GamePlayer = sg.get_player(username)
			p.peer_id = peer_id
			sg.register_peer(peer_id)
			sg.emit_initial_state_to(peer_id)
			if not _kicked_games.get(g_id, false):
				_kicked_games[g_id] = true
				sg.kick_off_if_idle()
			break


func handle_list_games(peer_id: int) -> void:
	# In game-task mode the lobby UI shouldn't be querying us, but answer
	# defensively with an empty list.
	if not expected_tokens.is_empty():
		Net.games_list.rpc_id(peer_id, [])
		return
	var listings: Array = []
	for g_id in games:
		var sg: ServerGame = games[g_id]
		if sg.game.status == Const.STATUS_FINISHED:
			continue
		listings.append(sg.get_listing_dict())
	Net.games_list.rpc_id(peer_id, listings)


func handle_create_game(peer_id: int, name: String, map_key: String) -> void:
	if not peer_to_username.has(peer_id):
		_err(peer_id, "no_username", "Send hello first")
		return
	var creator: String = peer_to_username[peer_id]
	var game_id: String = _generate_game_id()
	var sg := ServerGame.new()
	sg.name = "game_" + game_id
	add_child(sg)
	var g := GameFactory.new_game(game_id, name, creator, map_key)
	sg.setup(g, [])
	games[game_id] = sg
	# Per-player token table for this game (used at start_game in lobby mode
	# to build the sidecar payload; ignored in dev mode).
	game_player_tokens[game_id] = {}
	# Auto-join creator.
	_add_player_to_game(sg, creator, peer_id)
	Net.game_created.rpc_id(peer_id, game_id)
	print("[Lobby] create_game id=%s creator=%s" % [game_id, creator])

	# Lobby mode: kick off a warm-slot reservation so the start button can
	# enable as soon as a server is ready. Dev mode runs games in-process,
	# so the start button can enable immediately.
	if Const.server_mode() == Const.MODE_LOBBY:
		_set_warm_status(game_id, "connecting", "Connecting to game server...")
		_reserve_warm_slot(game_id)
	else:
		_set_warm_status(game_id, "ready", "")


func handle_join_game(peer_id: int, game_id: String) -> void:
	if not peer_to_username.has(peer_id):
		_err(peer_id, "no_username", "Send hello first")
		return
	if not games.has(game_id):
		_err(peer_id, "no_such_game", "Game not found")
		return
	var sg: ServerGame = games[game_id]
	if sg.game.status != Const.STATUS_WAITING_ROOM:
		_err(peer_id, "not_waiting_room", "Game already started")
		return
	var username: String = peer_to_username[peer_id]
	if sg.get_player(username) != null:
		# Already in the game; just resync.
		sg.register_peer(peer_id)
		sg.emit_initial_state_to(peer_id)
		_send_warm_status_to(peer_id, game_id)
		return
	_add_player_to_game(sg, username, peer_id)
	_send_warm_status_to(peer_id, game_id)


func handle_start_game(peer_id: int, game_id: String, map_key: String) -> void:
	if not games.has(game_id):
		_err(peer_id, "no_such_game", "Game not found")
		return
	var sg: ServerGame = games[game_id]
	var username: String = peer_to_username.get(peer_id, "")
	if username != sg.game.creator:
		_err(peer_id, "not_creator", "Only the creator can start the game")
		return
	if sg.game.status != Const.STATUS_WAITING_ROOM:
		_err(peer_id, "not_waiting_room", "Game already started")
		return
	if sg.players.size() < Const.MIN_PLAYERS:
		_err(peer_id, "not_enough_players", "Need at least %d" % Const.MIN_PLAYERS)
		return
	# Need at least one non-bot for the Robber pick.
	var has_human := false
	for p in sg.players:
		if not p.is_bot:
			has_human = true
			break
	if not has_human:
		_err(peer_id, "no_humans", "Game needs at least one non-bot player")
		return

	if Const.server_mode() == Const.MODE_LOBBY:
		_start_game_via_sidecar(sg, map_key if map_key != "" else sg.game.map_key)
		return

	# Dev mode: in-process start as before.
	var map_to_use: GameMap = maps.get(map_key, null)
	if map_to_use == null:
		map_to_use = maps.get(sg.game.map_key, null)
	if map_to_use == null:
		_err(peer_id, "no_such_map", "Map not loaded on server")
		return
	GameFactory.start_game(sg.game, sg.players, map_to_use)
	sg._broadcast_state()
	sg._start_turn_timer()
	# If the first player is a bot, kick its turn off.
	var first_player: GamePlayer = sg.get_player(sg.game.current_turn)
	if first_player != null and first_player.is_bot:
		sg._bot.call_deferred("take_bot_turn", first_player.player_name)


func handle_move_to_node(peer_id: int, game_id: String, location: String) -> void:
	if not games.has(game_id):
		_err(peer_id, "no_such_game", "Game not found")
		return
	var sg: ServerGame = games[game_id]
	var username: String = peer_to_username.get(peer_id, "")
	if username == "":
		_err(peer_id, "no_username", "Send hello first")
		return
	sg.resolve_move(username, location)


func handle_add_bot(peer_id: int, game_id: String) -> void:
	if not games.has(game_id):
		_err(peer_id, "no_such_game", "Game not found")
		return
	var sg: ServerGame = games[game_id]
	var username: String = peer_to_username.get(peer_id, "")
	if username != sg.game.creator:
		_err(peer_id, "not_creator", "Only the creator can add bots")
		return
	if sg.game.status != Const.STATUS_WAITING_ROOM:
		_err(peer_id, "not_waiting_room", "Cannot add bots after start")
		return
	var bot_name: String = _generate_bot_name(sg)
	var bot := GamePlayer.new()
	bot.player_name = bot_name
	bot.is_bot = true
	bot.joined_at = int(Time.get_unix_time_from_system() * 1000.0)
	sg.add_player(bot)


func handle_remove_player(peer_id: int, game_id: String, player_name: String) -> void:
	if not games.has(game_id):
		return
	var sg: ServerGame = games[game_id]
	var username: String = peer_to_username.get(peer_id, "")
	if username != sg.game.creator:
		_err(peer_id, "not_creator", "Only the creator can remove players")
		return
	if sg.game.status != Const.STATUS_WAITING_ROOM:
		_err(peer_id, "not_waiting_room", "Cannot remove players after start")
		return
	if player_name == sg.game.creator:
		_err(peer_id, "cannot_remove_creator", "The creator cannot be removed")
		return
	var p: GamePlayer = sg.get_player(player_name)
	if p == null:
		return
	var was_bot: bool = p.is_bot
	sg.remove_player(player_name)
	if not was_bot:
		# Tell the kicked client to bail back to the lobby, then drop their
		# peer subscription so they stop receiving voice/state broadcasts.
		var kicked_peer: int = username_to_peer.get(player_name, 0)
		if kicked_peer != 0:
			Net.kicked_from_game.rpc_id(kicked_peer, game_id)
			sg.unregister_peer(kicked_peer)
		if game_player_tokens.has(game_id):
			(game_player_tokens[game_id] as Dictionary).erase(player_name)
		_force_mole_off_if_below_threshold(sg)


func handle_leave_game(peer_id: int, game_id: String) -> void:
	if not games.has(game_id):
		return
	var sg: ServerGame = games[game_id]
	var username: String = peer_to_username.get(peer_id, "")
	if username == "":
		return
	if sg.get_player(username) != null:
		sg.remove_player(username)
	sg.unregister_peer(peer_id)
	# In lobby mode also drop the per-player token so it can't be reused.
	if game_player_tokens.has(game_id):
		(game_player_tokens[game_id] as Dictionary).erase(username)
	_force_mole_off_if_below_threshold(sg)
	# If creator leaves an empty waiting-room game, nuke it.
	if sg.players.is_empty() and sg.game.status == Const.STATUS_WAITING_ROOM:
		games.erase(game_id)
		game_player_tokens.erase(game_id)
		warm_status.erase(game_id)
		sg.queue_free()
		# Lobby mode: release the warm slot we'd reserved for this room.
		if Const.server_mode() == Const.MODE_LOBBY:
			_release_warm_slot(game_id)


func handle_set_mole_enabled(peer_id: int, game_id: String, enabled: bool) -> void:
	if not games.has(game_id):
		return
	var sg: ServerGame = games[game_id]
	var username: String = peer_to_username.get(peer_id, "")
	# Creator-only, waiting-room-only, requires the 3+ humans gate.
	if username != sg.game.creator:
		return
	if sg.game.status != Const.STATUS_WAITING_ROOM:
		return
	if enabled and _human_count(sg) < Const.MIN_PLAYERS:
		# Silently reject — UI mirrors the same condition.
		return
	if sg.game.mole_enabled == enabled:
		return
	sg.game.mole_enabled = enabled
	sg._broadcast_state()


func handle_call_mole_vote(peer_id: int, game_id: String) -> void:
	if not games.has(game_id):
		return
	var sg: ServerGame = games[game_id]
	var username: String = peer_to_username.get(peer_id, "")
	if username == "":
		_err(peer_id, "no_username", "Send hello first")
		return
	sg.handle_call_mole_vote(username)


func handle_cast_mole_vote(peer_id: int, game_id: String, target: String) -> void:
	if not games.has(game_id):
		return
	var sg: ServerGame = games[game_id]
	var username: String = peer_to_username.get(peer_id, "")
	if username == "":
		_err(peer_id, "no_username", "Send hello first")
		return
	sg.handle_cast_mole_vote(username, target)


# Force the mole_enabled toggle back to false if the human count drops below
# the threshold (covered by openspec/specs/mole-role "Human leaves, gate closes").
# Returns true if the flag was flipped.
func _force_mole_off_if_below_threshold(sg: ServerGame) -> bool:
	if not sg.game.mole_enabled:
		return false
	if sg.game.status != Const.STATUS_WAITING_ROOM:
		return false
	if _human_count(sg) >= Const.MIN_PLAYERS:
		return false
	sg.game.mole_enabled = false
	sg._broadcast_state()
	return true


func _human_count(sg: ServerGame) -> int:
	var n: int = 0
	for p in sg.players:
		if not p.is_bot:
			n += 1
	return n


func handle_update_player_connection(peer_id: int, game_id: String) -> void:
	if not games.has(game_id):
		return
	var sg: ServerGame = games[game_id]
	var username: String = peer_to_username.get(peer_id, "")
	if username == "":
		return
	var p: GamePlayer = sg.get_player(username)
	if p != null:
		p.peer_id = peer_id
		sg.register_peer(peer_id)
		sg.emit_initial_state_to(peer_id)


func handle_voice_frame(peer_id: int, game_id: String, seq: int, pcm: PackedByteArray) -> void:
	if not games.has(game_id):
		return
	(games[game_id] as ServerGame).handle_voice_frame(peer_id, seq, pcm)


func handle_set_self_mute(peer_id: int, game_id: String, muted: bool) -> void:
	if not games.has(game_id):
		return
	(games[game_id] as ServerGame).handle_set_self_mute(peer_id, muted)


func handle_report_player(peer_id: int, game_id: String, reported_username: String, reason: String) -> void:
	if not games.has(game_id):
		Net.report_ack.rpc_id(peer_id, "", false, "Game not found")
		return
	(games[game_id] as ServerGame).handle_report_player(peer_id, reported_username, reason)


func handle_update_highlighter(peer_id: int, game_id: String, x: float, y: float) -> void:
	# Unreliable channel — bail silently on bad inputs to avoid log noise.
	if not games.has(game_id):
		return
	(games[game_id] as ServerGame).handle_highlighter(peer_id, x, y)


# Called by ServerGame.handle_report_player after it snapshots the rolling
# audio. Talks to the sidecar (which does the S3 + DDB writes) and acks the
# reporter with the resulting report_id.
func submit_voice_report(reporter_peer_id: int, game_id: String, reporter: String, reported: String, reason: String, wav_bytes: PackedByteArray) -> void:
	var report_id: String = _new_report_id()
	var ts_ms: int = int(Time.get_unix_time_from_system() * 1000.0)
	var payload := {
		"report_id": report_id,
		"reporter": reporter,
		"reported": reported,
		"game_id": game_id,
		"reason": reason,
		"ts": ts_ms,
		"audio_b64": Marshalls.raw_to_base64(wav_bytes),
	}
	var result: Dictionary = await SidecarClient.post_json(self, "/report", payload, 30.0)
	if result.get("ok", false):
		Net.report_ack.rpc_id(reporter_peer_id, report_id, true, "")
	else:
		var err_str: String = str(result.get("error", "unknown"))
		push_warning("[Lobby] voice report submit failed: %s" % err_str)
		Net.report_ack.rpc_id(reporter_peer_id, report_id, false, "Report submission failed")


func _new_report_id() -> String:
	# 16 hex chars from system entropy. Sidecar accepts whatever we hand it.
	const HEX = "0123456789abcdef"
	var s := ""
	for i in 16:
		s += HEX[randi() % 16]
	return s


func handle_request_replay(peer_id: int, game_id: String) -> void:
	if Const.server_mode() == Const.MODE_LOBBY:
		# Lobby doesn't hold finished games — fetch from S3 via sidecar.
		_fetch_replay_via_sidecar(peer_id, game_id)
		return
	if not games.has(game_id):
		_err(peer_id, "no_such_game", "Game not found")
		return
	var sg: ServerGame = games[game_id]
	if sg.game.status != Const.STATUS_FINISHED:
		_err(peer_id, "not_finished", "Replay only available for finished games")
		return
	var moves_dicts: Array = []
	for m in sg.moves:
		moves_dicts.append(m.to_dict())
	Net.replay_data.rpc_id(peer_id, game_id, sg.game.to_dict(), moves_dicts)


# Lookup helpers used by ServerGame.

func username_for_peer(peer_id: int) -> String:
	return peer_to_username.get(peer_id, "")


func peer_for_username(username: String) -> int:
	return username_to_peer.get(username, 0)


# Connection lifecycle (called from ServerMain on the multiplayer signals).

func on_peer_connected(peer_id: int) -> void:
	# Nothing to do until the peer says hello; the username binding happens
	# in handle_hello.
	pass


func on_peer_disconnected(peer_id: int) -> void:
	var username: String = peer_to_username.get(peer_id, "")
	if username == "":
		return
	peer_to_username.erase(peer_id)
	username_to_peer.erase(username)
	# Don't auto-remove the player from in-progress games (per spec §16: no
	# auto-pass on disconnect). Just unsubscribe from broadcasts.
	for g_id in games:
		var sg: ServerGame = games[g_id]
		if sg.connected_peers.has(peer_id):
			sg.unregister_peer(peer_id)
	# Waiting rooms are not in-progress matches — drop the disconnected user
	# so an abandoned room (e.g. creator closes their tab) frees its warm slot
	# instead of holding it until the sidecar's reservation TTL expires.
	for g_id in games.keys():
		var sg: ServerGame = games[g_id]
		if sg.game.status != Const.STATUS_WAITING_ROOM:
			continue
		if sg.get_player(username) == null:
			continue
		sg.remove_player(username)
		if game_player_tokens.has(g_id):
			(game_player_tokens[g_id] as Dictionary).erase(username)
		_force_mole_off_if_below_threshold(sg)
		if sg.players.is_empty():
			games.erase(g_id)
			game_player_tokens.erase(g_id)
			warm_status.erase(g_id)
			sg.queue_free()
			if Const.server_mode() == Const.MODE_LOBBY:
				_release_warm_slot(g_id)
			break


# Internals.

func _add_player_to_game(sg: ServerGame, username: String, peer_id: int) -> void:
	sg.register_peer(peer_id)
	var p := GamePlayer.new()
	p.player_name = username
	p.peer_id = peer_id
	p.joined_at = int(Time.get_unix_time_from_system() * 1000.0)
	sg.add_player(p)
	# Mint a per-player auth token so the lobby can hand it to the eventual
	# game task. Dev mode never uses it but storing it is cheap.
	if game_player_tokens.has(sg.game.id):
		(game_player_tokens[sg.game.id] as Dictionary)[username] = _new_token()
	# Send the joiner the full current state so their UI lights up.
	sg.emit_initial_state_to(peer_id)


func _start_game_via_sidecar(sg: ServerGame, map_key: String) -> void:
	var game_id: String = sg.game.id
	# Build expected_peers list (humans only; bots are listed separately so
	# the game task knows to construct them locally without a token).
	var token_table: Dictionary = game_player_tokens.get(game_id, {})
	var expected_peers: Array = []
	var bot_names: Array = []
	for p in sg.players:
		if p.is_bot:
			bot_names.append(p.player_name)
			continue
		expected_peers.append({
			"username": p.player_name,
			"stable_id": p.player_name, # cops doesn't have a separate stable ID; use the username
			"token": token_table.get(p.player_name, _new_token()),
		})
	# Persist any newly minted tokens.
	for entry in expected_peers:
		token_table[entry["username"]] = entry["token"]

	var payload := {
		"game_id": game_id,
		"game_name": sg.game.name,
		"map_key": map_key,
		"creator": sg.game.creator,
		"expected_peers": expected_peers,
		"bot_names": bot_names,
	}

	var notify_peers: Array = sg.connected_peers.duplicate()
	print("[Lobby] starting game_id=%s humans=%d bots=%d" % [game_id, expected_peers.size(), bot_names.size()])
	# Push the assignment to the task reserved at create-game time.
	var result: Dictionary = await SidecarClient.post_json(self, "/assign-reserved", payload, 15.0)
	if not result.get("ok", false) or typeof(result.get("body")) != TYPE_DICTIONARY:
		# Fallback: provision a fresh task synchronously. Used when the
		# reservation was lost (sidecar restart, sweeper TTL, etc.).
		push_warning("[Lobby] assign-reserved failed for %s: %s; falling back to /provision-game" % [game_id, str(result.get("error", "unknown"))])
		_set_warm_status(game_id, "connecting", "Provisioning game server...")
		result = await SidecarClient.post_json(self, "/provision-game", payload, 180.0)
		if not result.get("ok", false) or typeof(result.get("body")) != TYPE_DICTIONARY:
			var err_str: String = str(result.get("error", "unknown"))
			push_warning("[Lobby] provision failed for %s: %s" % [game_id, err_str])
			_set_warm_status(game_id, "unavailable", "Game server unavailable, please retry")
			for peer_id in notify_peers:
				Net.error_msg.rpc_id(peer_id, "provision_failed", err_str)
			# Leave the game in waiting-room so the creator can retry.
			return

	var body: Dictionary = result["body"]
	var host: String = str(body.get("host", ""))
	var port: int = int(body.get("port", 0))
	if host == "" or port == 0:
		for peer_id in notify_peers:
			Net.error_msg.rpc_id(peer_id, "provision_failed", "sidecar returned no host/port")
		return

	# Hand each connected peer off to the new game task with their token.
	for peer_id in notify_peers:
		var username: String = peer_to_username.get(peer_id, "")
		if username == "":
			continue
		var token: String = token_table.get(username, "")
		Net.game_assigned.rpc_id(peer_id, host, port, token, game_id)

	# The game task is now authoritative for this game; drop our placeholder.
	games.erase(game_id)
	game_player_tokens.erase(game_id)
	warm_status.erase(game_id)
	sg.queue_free()
	print("[Lobby] handed off game %s to %s:%d" % [game_id, host, port])


# Game-task reservation helpers (lobby mode only).
#
# A creator opening a waiting room asks the sidecar to provision a game
# task immediately. The waiting room shows "connecting..." until the task
# is healthy, at which point the start button enables.
func _reserve_warm_slot(game_id: String) -> void:
	var result: Dictionary = await SidecarClient.post_json(self, "/reserve-slot", {"game_id": game_id}, 180.0)
	# The waiting room may have been disbanded while we waited; bail.
	if not games.has(game_id):
		return
	if result.get("ok", false) and typeof(result.get("body")) == TYPE_DICTIONARY:
		_set_warm_status(game_id, "ready", "")
	else:
		var err_str: String = str(result.get("error", "unknown"))
		push_warning("[Lobby] reserve-slot failed for %s: %s" % [game_id, err_str])
		_set_warm_status(game_id, "unavailable", "Game server unavailable, please retry")


func _release_warm_slot(game_id: String) -> void:
	# Fire-and-forget — the slot belongs to the sidecar's internal state, and
	# leaks are caught by the periodic sweeper if this call drops.
	var result: Dictionary = await SidecarClient.post_json(self, "/release-slot", {"game_id": game_id}, 30.0)
	if not result.get("ok", false):
		push_warning("[Lobby] release-slot failed for %s: %s" % [game_id, str(result.get("error", ""))])


func _set_warm_status(game_id: String, state: String, message: String) -> void:
	warm_status[game_id] = {"state": state, "message": message}
	_broadcast_warm_status(game_id)


func _broadcast_warm_status(game_id: String) -> void:
	if not games.has(game_id):
		return
	var entry: Dictionary = warm_status.get(game_id, {"state": "ready", "message": ""})
	var sg: ServerGame = games[game_id]
	for peer_id in sg.connected_peers:
		Net.warm_status.rpc_id(peer_id, game_id, entry["state"], entry["message"])


func _send_warm_status_to(peer_id: int, game_id: String) -> void:
	var entry: Dictionary = warm_status.get(game_id, {"state": "ready", "message": ""})
	Net.warm_status.rpc_id(peer_id, game_id, entry["state"], entry["message"])


func _fetch_replay_via_sidecar(peer_id: int, game_id: String) -> void:
	var result: Dictionary = await SidecarClient.post_json(self, "/fetch-replay", {"game_id": game_id}, 30.0)
	if not result.get("ok", false) or typeof(result.get("body")) != TYPE_DICTIONARY:
		_err(peer_id, "no_such_game", "Replay not found")
		return
	var body: Dictionary = result["body"]
	var game_dict: Variant = body.get("game", null)
	var moves: Variant = body.get("moves", [])
	if typeof(game_dict) != TYPE_DICTIONARY or typeof(moves) != TYPE_ARRAY:
		_err(peer_id, "bad_replay", "Replay payload malformed")
		return
	Net.replay_data.rpc_id(peer_id, game_id, game_dict, moves)


func _err(peer_id: int, code: String, message: String) -> void:
	Net.error_msg.rpc_id(peer_id, code, message)


func _generate_game_id() -> String:
	const HEX = "0123456789abcdef"
	var s := ""
	for i in 4:
		s += HEX[randi() % 16]
	return s


func _new_token() -> String:
	const HEX = "0123456789abcdef"
	var s := ""
	for i in 24:
		s += HEX[randi() % 16]
	return s


func _generate_bot_name(sg: ServerGame) -> String:
	const ADJ = ["clever", "sneaky", "swift", "lucky", "wily", "delightful", "stoic", "brave"]
	const NOUN = ["robin", "fox", "owl", "wolf", "panther", "lynx", "raven", "hawk"]
	var attempt := 0
	while attempt < 100:
		var name: String = "%s_%s" % [ADJ[randi() % ADJ.size()], NOUN[randi() % NOUN.size()]]
		if sg.get_player(name) == null:
			return name
		attempt += 1
	return "bot_" + str(randi() % 1000)


func _load_bundled_maps() -> void:
	var dir := DirAccess.open("res://data/maps")
	if dir == null:
		return
	for f in dir.get_files():
		var path := "res://data/maps/" + f
		if f.ends_with(".json"):
			var m := MapIO.load_json(path)
			if m != null:
				if m.key == "":
					m.key = f.replace(".json", "")
				maps[m.key] = m
		elif f.ends_with(".tres"):
			var m := MapIO.load_resource(path)
			if m != null:
				maps[m.key] = m
	print("[Lobby] Loaded %d map(s): %s" % [maps.size(), str(maps.keys())])
