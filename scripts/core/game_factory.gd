class_name GameFactory extends RefCounted

## Helpers for creating and starting games. Server-side and tests use these.

# Build a fresh GameRecord in the waiting-room state from a creator + map.
static func new_game(game_id: String, name: String, creator: String, map_key: String) -> GameRecord:
	var g := GameRecord.new()
	g.id = game_id
	g.name = name
	g.creator = creator
	g.map_key = map_key
	g.status = Const.STATUS_WAITING_ROOM
	g.round = 0
	g.max_moves = Const.MAX_ROUNDS
	return g


# Transition a game from waiting-room into setup. Mutates the GameRecord.
# `players` is the joined player list; `m` is the chosen GameMap.
# Picks the Robber uniformly at random from non-bot players (§4.1).
# Cops list is everyone else, preserving join order minus the Robber.
# Sets current_turn to cops[0] (or the Robber, if no cops — shouldn't happen
# given MIN_PLAYERS = 3, but we handle it defensively).
# Returns the chosen Robber name.
static func start_game(
	game: GameRecord,
	players: Array,
	m: GameMap,
	now_unix: int = 0,
	rng: RandomNumberGenerator = null,
) -> String:
	# Snapshot map (§3.3 / §4.1).
	game.nodes = m.nodes.duplicate()
	game.edges = m.edges.duplicate()
	game.map_key = m.key

	var non_bots: Array = []
	for p in players:
		if not p.is_bot:
			non_bots.append(p)
	if non_bots.is_empty():
		return ""

	var rng_local: RandomNumberGenerator = rng if rng != null else RandomNumberGenerator.new()
	if rng == null:
		rng_local.randomize()
	var robber_idx: int = rng_local.randi_range(0, non_bots.size() - 1)
	var robber_player: GamePlayer = non_bots[robber_idx]
	game.robber = robber_player.player_name

	# Cops = everyone else, preserving original join order.
	var cops: Array = []
	for p in players:
		if p.player_name != game.robber:
			cops.append(p.player_name)
	var packed := PackedStringArray()
	for name in cops:
		packed.append(name)
	game.cops = packed

	# Mole selection (openspec/specs/mole-role): when enabled in the waiting
	# room, pick one non-bot, non-Robber player at random. Otherwise leave the
	# field empty so ViewFilter has nothing to redact.
	game.mole = ""
	if game.mole_enabled:
		var mole_candidates: Array = []
		for p in non_bots:
			if p.player_name != game.robber:
				mole_candidates.append(p)
		if mole_candidates.size() > 0:
			var mole_idx: int = rng_local.randi_range(0, mole_candidates.size() - 1)
			game.mole = (mole_candidates[mole_idx] as GamePlayer).player_name

	game.status = Const.STATUS_SETUP
	game.round = 0
	game.started_at = now_unix if now_unix > 0 else int(Time.get_unix_time_from_system())
	game.current_turn = cops[0] if not cops.is_empty() else game.robber

	return game.robber
