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
const ERR_VOTE_OPEN: String = "vote_open"
const ERR_EXPELLED: String = "expelled"

# Reasons for rejecting a mole-vote call/cast (used by ServerGame error replies).
const VOTE_OK: String = ""
const VOTE_ERR_NOT_PLAYING: String = "vote_not_playing"
const VOTE_ERR_NO_MOLE: String = "vote_no_mole"
const VOTE_ERR_MOLE_FOUND: String = "vote_mole_found"
const VOTE_ERR_ALREADY_OPEN: String = "vote_already_open"
const VOTE_ERR_NOT_ELIGIBLE: String = "vote_not_eligible"
const VOTE_ERR_BAD_TARGET: String = "vote_bad_target"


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
	# A pending mole vote pauses every move until it resolves
	# (openspec/specs/mole-vote, "Move RPCs are rejected while a vote is open").
	if game.mole_vote != null:
		result.error = ERR_VOTE_OPEN
		return result
	if game.is_expelled(username):
		result.error = ERR_EXPELLED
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


# Single source of truth for "is the Robber's location visible to non-Robber
# recipients right now?" (openspec/specs/mole-vote). Combines the static
# EXPOSURE_ROUNDS rule with the post-Mole-expulsion window (round counter
# bounded by `robber_exposed_until_round`).
static func is_robber_exposed(game: GameRecord) -> bool:
	if game.status == Const.STATUS_FINISHED:
		return true
	if Const.is_exposure_round(game.round):
		return true
	if game.robber_exposed_until_round > 0 and game.round <= game.robber_exposed_until_round:
		return true
	return false


# Returns "" if the caller may open a mole vote right now; otherwise a VOTE_ERR_*
# code identifying why the call should be rejected (openspec/specs/mole-vote,
# "Calling a mole vote" scenarios).
static func is_mole_vote_callable(game: GameRecord, caller: String) -> String:
	if game.status != Const.STATUS_PLAYING:
		return VOTE_ERR_NOT_PLAYING
	if not game.has_mole():
		return VOTE_ERR_NO_MOLE
	if game.mole_expelled:
		return VOTE_ERR_MOLE_FOUND
	if game.mole_vote != null:
		return VOTE_ERR_ALREADY_OPEN
	# Caller must be a cop in the current turn order. The Robber can never call
	# a vote; an expelled player is no longer in `cops`.
	if caller == game.robber:
		return VOTE_ERR_NOT_ELIGIBLE
	var in_cops := false
	for c in game.cops:
		if c == caller:
			in_cops = true
			break
	if not in_cops:
		return VOTE_ERR_NOT_ELIGIBLE
	return VOTE_OK


# Returns "" if `voter` may cast a ballot for `target`; otherwise a VOTE_ERR_*
# code. Caller is expected to have already checked that a vote is open.
static func can_cast_mole_vote(game: GameRecord, voter: String, target: String) -> String:
	if game.mole_vote == null:
		return VOTE_ERR_NOT_PLAYING
	if voter == game.robber:
		return VOTE_ERR_NOT_ELIGIBLE
	var voter_in_cops := false
	for c in game.cops:
		if c == voter:
			voter_in_cops = true
			break
	if not voter_in_cops:
		return VOTE_ERR_NOT_ELIGIBLE
	# Target must be a current-cop-order player (not the Robber, not expelled,
	# not a stranger).
	var target_in_cops := false
	for c in game.cops:
		if c == target:
			target_in_cops = true
			break
	if not target_in_cops:
		return VOTE_ERR_BAD_TARGET
	return VOTE_OK


# Tally the vote. Returns a Dictionary with:
#   result:   VoteAction.RESULT_EXPELLED | RESULT_NO_MAJORITY
#   expelled: target username (or "" on no-majority)
#   was_mole: bool
# Strict-majority rule: exactly one candidate has strictly more votes than
# every other candidate. Ties and empty ballots resolve to no-majority.
static func tally_mole_vote(game: GameRecord) -> Dictionary:
	var out := {
		"result": VoteAction.RESULT_NO_MAJORITY,
		"expelled": "",
		"was_mole": false,
	}
	if game.mole_vote == null:
		return out
	var counts: Dictionary = {}
	for voter in (game.mole_vote.votes as Dictionary):
		var target: String = String((game.mole_vote.votes as Dictionary)[voter])
		counts[target] = int(counts.get(target, 0)) + 1
	if counts.is_empty():
		return out
	var top_count: int = -1
	var top_target: String = ""
	var tied: bool = false
	for k in counts:
		var c: int = int(counts[k])
		if c > top_count:
			top_count = c
			top_target = k
			tied = false
		elif c == top_count:
			tied = true
	if tied:
		return out
	out["result"] = VoteAction.RESULT_EXPELLED
	out["expelled"] = top_target
	out["was_mole"] = (top_target == game.mole)
	return out


# Applies an expulsion to the game in-place: appends to expelled_players,
# removes from cops, and advances current_turn off the expelled player if
# necessary. No-op if the player is already expelled or not in cops.
static func expel_player(game: GameRecord, username: String) -> void:
	if username == "":
		return
	if game.is_expelled(username):
		return
	# Compute who's next in the ORIGINAL order — only needed if the expelled
	# player happens to hold current_turn. Walking from the expelled index
	# forward and skipping `username` preserves the spec's "next non-expelled
	# player in cop order" guarantee.
	var advance_turn: bool = (game.current_turn == username)
	var next_after_expelled: String = ""
	if advance_turn:
		var order: PackedStringArray = game.turn_order()
		var idx: int = -1
		for i in order.size():
			if order[i] == username:
				idx = i
				break
		if idx >= 0 and order.size() > 1:
			var step: int = 1
			while step < order.size():
				var candidate: String = order[(idx + step) % order.size()]
				if candidate != username:
					next_after_expelled = candidate
					break
				step += 1
	# Remove from cops, preserving order.
	var new_cops := PackedStringArray()
	for c in game.cops:
		if c != username:
			new_cops.append(c)
	game.cops = new_cops
	game.expelled_players.append(username)
	if advance_turn and next_after_expelled != "":
		game.current_turn = next_after_expelled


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
