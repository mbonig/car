class_name ViewFilter extends RefCounted

## The single source of truth for "should the recipient see the Robber's
## location?" and "should the recipient see who the Mole is?" Used by both the
## live server (Phase 3) and the local hot-seat controller (Phase 2). Pure
## functions only.
##
## The Robber's location is visible only when:
##   - the recipient IS the Robber, OR
##   - GameLogic.is_robber_exposed(game) returns true. That predicate covers:
##       - status == "finished"
##       - round is in EXPOSURE_ROUNDS
##       - round is inside the post-Mole-expulsion exposure window
##
## The Mole's identity (game.mole) is visible only when:
##   - the recipient IS the Robber, OR
##   - the recipient IS the Mole (so the Mole's own client knows their role).
## For everyone else, game.mole is stamped to "".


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
# robber_moves replaced by their fully-exposed form on finished games and
# the `mole` field redacted to "" for cop recipients.
# To produce the exposed form we need the robber's MoveAction log so we can
# recover prev_location for each path-type entry. If `robber_actions` is
# empty, we leave path-type entries as-is.
static func filter_game(
	game: GameRecord,
	recipient: String,
	robber_actions: Array = [],
) -> Dictionary:
	var d: Dictionary = game.to_dict()
	if game.status == Const.STATUS_FINISHED and not robber_actions.is_empty():
		var exposed: Array = GameLogic.expose_all_robber_moves(game, robber_actions)
		var rms: Array = []
		for e in exposed:
			rms.append(e.to_dict())
		d["robber_moves"] = rms
	# Mole identity is hidden info shared only with the Robber and the Mole.
	if not _can_see_mole(recipient, game):
		d["mole"] = ""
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
	# GameLogic.is_robber_exposed covers the static EXPOSURE_ROUNDS, finished
	# games, and the post-Mole-expulsion window in one predicate.
	if GameLogic.is_robber_exposed(game):
		return false
	return true


static func _can_see_mole(recipient: String, game: GameRecord) -> bool:
	if game.mole == "":
		return true  # nothing to hide
	if recipient == game.robber:
		return true
	if recipient == game.mole:
		return true
	return false


# Debug-only invariant check. Call after constructing a filtered Game payload
# bound for `recipient` to confirm `mole` was redacted when it should have
# been. Cheap; no-ops in release builds. Intended for use in broadcast paths
# so a future bug that bypasses filter_game() trips an assert immediately.
static func assert_payload_safe(payload: Dictionary, recipient: String, game: GameRecord) -> void:
	if not OS.is_debug_build():
		return
	if game.mole == "":
		return
	var payload_mole: String = String(payload.get("mole", ""))
	if payload_mole == "":
		return
	if recipient == game.robber or recipient == game.mole:
		return
	push_error("[ViewFilter] mole identity leaked to %s in game %s" % [recipient, game.id])

