class_name LocalGame extends Node

## Hot-seat game controller. Owns the authoritative GameRecord + players and
## drives the turn loop locally. No networking. The "current viewer" rotates
## as turn ownership rotates so each player sees the appropriate filtered view.
##
## GameBoard listens for the signals below to redraw and to insert the
## "Pass device to <next>" interlude between turns.

signal state_changed
signal move_resolved(username: String, prev_location: String, target_id: String, is_robber_move: bool)
signal turn_advanced(next_username: String)
signal game_finished(winner: String)

var game: GameRecord
var players: Array = [] # Array[GamePlayer]
var map_data: GameMap
var _moves_log: Array = [] # Array[MoveAction], for replay


func setup(g: GameRecord, p_list: Array, m: GameMap) -> void:
	game = g
	players = p_list
	map_data = m
	emit_signal("state_changed")


func get_player(username: String) -> GamePlayer:
	for p in players:
		if p.player_name == username:
			return p
	return null


func get_view_for(username: String) -> Dictionary:
	# Returns {"game": filtered_game_dict, "players": [filtered_player_dict, ...]}
	return {
		"game": ViewFilter.filter_game(game, username),
		"players": ViewFilter.filter_all_players(players, username, game),
	}


func get_moves_log() -> Array:
	return _moves_log


# Try to play a move on behalf of `username`. Returns the apply_move result.
func try_move(username: String, target_id: String) -> Dictionary:
	var result: Dictionary = GameLogic.apply_move(game, players, username, target_id)
	if not result.ok:
		return result
	var action := MoveAction.new()
	action.ts_ms = int(Time.get_unix_time_from_system() * 1000.0)
	action.username = username
	action.location = target_id
	action.prev_location = result.prev_location
	_moves_log.append(action)
	emit_signal("move_resolved", username, result.prev_location, target_id, result.is_robber_move)
	emit_signal("state_changed")
	if result.game_ended:
		emit_signal("game_finished", game.winner)
	else:
		emit_signal("turn_advanced", game.current_turn)
	return result


func legal_targets_for_current_turn() -> Array:
	var p: GamePlayer = get_player(game.current_turn)
	if p == null:
		return []
	if game.status == Const.STATUS_SETUP:
		var ids: Array = []
		for n in game.nodes:
			ids.append(n.id)
		return ids
	if game.status == Const.STATUS_PLAYING and p.location != "":
		var ns: Array = GraphUtils.neighbors(game.edges, p.location)
		return ns
	return []
