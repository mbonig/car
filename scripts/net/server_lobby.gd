extends Node

## Server-side singleton (autoload). Tracks peer↔username mapping and the
## active games registry. Routes all client→server RPCs to the right
## ServerGame instance.
##
## Only does work when running as the server (multiplayer.is_server()). On
## client builds the autoload still loads but does nothing.

var peer_to_username: Dictionary = {} # peer_id (int) -> username (String)
var username_to_peer: Dictionary = {} # username -> peer_id
var games: Dictionary = {} # game_id -> ServerGame
var maps: Dictionary = {} # map_key -> GameMap (cached for create_game)


func _ready() -> void:
	# Bundled maps load on both server and client (clients use them for the
	# lobby's map picker). Cheap, so always do it.
	_load_bundled_maps()
	# TtlPurger only runs on the server (client never enters the
	# games-finished cleanup path). Add lazily when --server is detected.
	if "--server" in OS.get_cmdline_user_args():
		add_child(TtlPurger.new())


# Public entry points called by Net's @rpc methods. Each takes the calling
# peer_id; we look up the username and never trust client-provided names.

func handle_hello(peer_id: int, username: String) -> void:
	username = username.strip_edges()
	if username == "":
		Net.hello_rejected.rpc_id(peer_id, "empty_name")
		return
	# If this username is already actively connected to another peer, reject.
	if username_to_peer.has(username) and username_to_peer[username] != peer_id:
		Net.hello_rejected.rpc_id(peer_id, "name_taken")
		return
	peer_to_username[peer_id] = username
	username_to_peer[username] = peer_id
	Net.hello_ack.rpc_id(peer_id, username)
	print("[Lobby] hello peer=%d username=%s" % [peer_id, username])


func handle_list_games(peer_id: int) -> void:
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
	# Auto-join creator.
	_add_player_to_game(sg, creator, peer_id)
	Net.game_created.rpc_id(peer_id, game_id)
	print("[Lobby] create_game id=%s creator=%s" % [game_id, creator])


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
		return
	_add_player_to_game(sg, username, peer_id)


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
	var map_to_use: GameMap = maps.get(map_key, null)
	if map_to_use == null:
		map_to_use = maps.get(sg.game.map_key, null)
	if map_to_use == null:
		_err(peer_id, "no_such_map", "Map not loaded on server")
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


func handle_remove_bot(peer_id: int, game_id: String, bot_name: String) -> void:
	if not games.has(game_id):
		return
	var sg: ServerGame = games[game_id]
	var username: String = peer_to_username.get(peer_id, "")
	if username != sg.game.creator:
		_err(peer_id, "not_creator", "")
		return
	var p: GamePlayer = sg.get_player(bot_name)
	if p == null or not p.is_bot:
		return
	sg.remove_player(bot_name)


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
	# If creator leaves an empty waiting-room game, nuke it.
	if sg.players.is_empty() and sg.game.status == Const.STATUS_WAITING_ROOM:
		games.erase(game_id)
		sg.queue_free()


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


func handle_request_replay(peer_id: int, game_id: String) -> void:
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


# Internals.

func _add_player_to_game(sg: ServerGame, username: String, peer_id: int) -> void:
	sg.register_peer(peer_id)
	var p := GamePlayer.new()
	p.player_name = username
	p.peer_id = peer_id
	p.joined_at = int(Time.get_unix_time_from_system() * 1000.0)
	sg.add_player(p)
	# Send the joiner the full current state so their UI lights up.
	sg.emit_initial_state_to(peer_id)


func _err(peer_id: int, code: String, message: String) -> void:
	Net.error_msg.rpc_id(peer_id, code, message)


func _generate_game_id() -> String:
	const HEX = "0123456789abcdef"
	var s := ""
	for i in 8:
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
