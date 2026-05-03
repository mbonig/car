class_name ViewFilter extends RefCounted

## The single source of truth for "should the recipient see the Robber's
## location?" Used by both the live server (Phase 3) and the local hot-seat
## controller (Phase 2). Pure functions only.
##
## The Robber's location is visible only when:
##   - the recipient IS the Robber, OR
##   - game.status == "finished", OR
##   - game.round is in EXPOSURE_ROUNDS.


# Returns a Dictionary that mirrors GamePlayer.to_dict() but with the
# `location` field zeroed out for non-Robber recipients on non-exposure rounds.
# Always strips peer_id (no point exposing transport ids).
static func filter_player(p: GamePlayer, recipient: String, game: GameRecord) -> Dictionary:
	var d: Dictionary = p.to_dict()
	d.erase("peer_id")
	if _hide_robber_location(p, recipient, game):
		d["location"] = ""
	return d


# Returns a Dictionary that mirrors GameRecord.to_dict() but with
# robber_moves replaced by their fully-exposed form on finished games.
# To produce the exposed form we need the robber's MoveAction log so we can
# recover prev_location for each path-type entry. If `robber_actions` is
# empty, we leave path-type entries as-is.
static func filter_game(
	game: GameRecord,
	_recipient: String,
	robber_actions: Array = [],
) -> Dictionary:
	var d: Dictionary = game.to_dict()
	if game.status == Const.STATUS_FINISHED and not robber_actions.is_empty():
		var exposed: Array = GameLogic.expose_all_robber_moves(game, robber_actions)
		var rms: Array = []
		for e in exposed:
			rms.append(e.to_dict())
		d["robber_moves"] = rms
	return d


# Convenience: filter a list of all players for one recipient. Returns
# Array[Dictionary], not Array[GamePlayer].
static func filter_all_players(players: Array, recipient: String, game: GameRecord) -> Array:
	var out: Array = []
	for p in players:
		out.append(filter_player(p, recipient, game))
	return out


static func _hide_robber_location(p: GamePlayer, recipient: String, game: GameRecord) -> bool:
	if p.player_name != game.robber:
		return false
	if recipient == game.robber:
		return false
	if game.status == Const.STATUS_FINISHED:
		return false
	if Const.is_exposure_round(game.round):
		return false
	return true
