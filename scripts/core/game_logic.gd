class_name GameLogic extends RefCounted

## Pure, engine-agnostic game logic. Used by:
##   - the live server (per-game ServerGame instance) to resolve real moves
##   - the replay scene to step through a recorded move log
## Does NOT touch RPC, persistence, timers, or audio. Mutates the GameRecord
## and Array[GamePlayer] passed in.
##
## All round-counter / robber_moves rules trace directly to spec §4.3, §4.4,
## §5.2, §5.3, §6, §17. Comments cite the section that drives each rule.

const RESULT_OK: String = ""
const ERR_NOT_YOUR_TURN: String = "not_your_turn"
const ERR_NO_SUCH_NODE: String = "no_such_node"
const ERR_NO_SUCH_PLAYER: String = "no_such_player"
const ERR_NOT_ADJACENT: String = "not_adjacent"
const ERR_SAME_NODE: String = "same_node"
const ERR_GAME_FINISHED: String = "game_finished"
const ERR_NOT_PLAYING: String = "not_playing"


# Result of apply_move: a Dictionary with keys
#   ok: bool, error: String, is_robber_move: bool, is_setup_complete: bool,
#   game_ended: bool, pre_round: int, prev_location: String, path_type: String
static func apply_move(
	game: GameRecord,
	players: Array,
	username: String,
	target_id: String,
	now_unix: int = 0,
) -> Dictionary:
	var result: Dictionary = {
		"ok": false,
		"error": "",
		"is_robber_move": false,
		"is_setup_complete": false,
		"game_ended": false,
		"pre_round": game.round,
		"prev_location": "",
		"path_type": "",
	}

	if game.status == Const.STATUS_FINISHED:
		result.error = ERR_GAME_FINISHED
		return result
	if game.status != Const.STATUS_SETUP and game.status != Const.STATUS_PLAYING:
		result.error = ERR_NOT_PLAYING
		return result
	if game.current_turn != username:
		result.error = ERR_NOT_YOUR_TURN
		return result

	var target_node: MapNode = game.find_node(target_id)
	if target_node == null:
		result.error = ERR_NO_SUCH_NODE
		return result

	var player: GamePlayer = _find_player(players, username)
	if player == null:
		result.error = ERR_NO_SUCH_PLAYER
		return result

	# §5.1: in playing, target must be adjacent and different.
	if game.status == Const.STATUS_PLAYING:
		if target_id == player.location:
			result.error = ERR_SAME_NODE
			return result
		if not game.has_edge_between(player.location, target_id):
			result.error = ERR_NOT_ADJACENT
			return result

	var is_robber_move: bool = (username == game.robber)
	result.is_robber_move = is_robber_move
	var pre_round: int = game.round
	result.pre_round = pre_round

	# §4.3: round increments at the moment the Robber's turn begins to be
	# processed, BEFORE resolving the Robber's move.
	if is_robber_move:
		game.round = pre_round + 1

	var prev_location: String = player.location
	result.prev_location = prev_location
	player.location = target_id

	# §4.4: if this was the Robber's setup placement, flip to playing. The
	# round was already bumped to 1 in the step above; no robber_moves entry.
	if is_robber_move and game.status == Const.STATUS_SETUP:
		game.status = Const.STATUS_PLAYING
		result.is_setup_complete = true

	# §5.3: append a robber_moves entry only if Robber moved AND pre_round != 0.
	# (Skips the setup placement, where pre_round was 0.)
	var path_type_str: String = ""
	if is_robber_move and pre_round != 0:
		var prev_node: MapNode = game.find_node(prev_location)
		path_type_str = PathType.classify(prev_node, target_node)
		result.path_type = path_type_str
		# Decision happens BEFORE we know whether the move ended the game,
		# but per §5.3 we also expose if the move ends the game. We compute
		# end-of-game below; do a tentative push and overwrite if needed.
		var will_expose: bool = Const.is_exposure_round(pre_round)
		if will_expose:
			game.robber_moves.append(RobberMoveEntry.make_exposed(prev_location))
		else:
			game.robber_moves.append(RobberMoveEntry.make_path_type(path_type_str))

	# §6: win check.
	var cops_win: bool = false
	if game.robber != "":
		var robber_player: GamePlayer = _find_player(players, game.robber)
		if robber_player != null and robber_player.location != "":
			for cop_name in game.cops:
				var cop_player: GamePlayer = _find_player(players, cop_name)
				if cop_player != null and cop_player.location == robber_player.location:
					cops_win = true
					break
	var robber_wins: bool = (not cops_win) and (game.round > Const.MAX_ROUNDS)

	if cops_win or robber_wins:
		game.status = Const.STATUS_FINISHED
		game.winner = Const.WINNER_COPS if cops_win else Const.WINNER_ROBBER
		game.ttl_unix = (now_unix if now_unix > 0 else _now()) + Const.FINISHED_TTL_SECONDS
		result.game_ended = true
		# §6: force the most recent robber_moves entry (if Robber's move ended
		# the game) to exposed form. Idempotent if already exposed by §5.3.
		if is_robber_move and pre_round != 0 and not game.robber_moves.is_empty():
			var last: RobberMoveEntry = game.robber_moves[-1]
			if not last.is_exposed():
				game.robber_moves[-1] = RobberMoveEntry.make_exposed(prev_location)

	# §4.2: advance turn (cosmetic if game ended; no further moves accepted).
	game.current_turn = game.next_turn(username)

	result.ok = true
	return result


static func _find_player(players: Array, username: String) -> GamePlayer:
	for p in players:
		if p.player_name == username:
			return p
	return null


static func _now() -> int:
	return int(Time.get_unix_time_from_system())


# Convenience: resolve a finished game's robber_moves into fully-exposed form
# for end-of-game broadcast / replay's post-finish reveal (§5.3, §12).
# Requires the original move log to look up prev_location for each robber move.
static func expose_all_robber_moves(
	game: GameRecord,
	robber_move_actions: Array,
) -> Array:
	# robber_move_actions: Array[MoveAction] of just the Robber's moves, in
	# order, EXCLUDING the setup placement. (One per entry in robber_moves.)
	var out: Array = []
	for i in game.robber_moves.size():
		var entry: RobberMoveEntry = game.robber_moves[i]
		if entry.is_exposed():
			out.append(entry)
		else:
			var src: MoveAction = robber_move_actions[i] if i < robber_move_actions.size() else null
			if src != null:
				out.append(RobberMoveEntry.make_exposed(src.prev_location))
			else:
				out.append(entry)
	return out
