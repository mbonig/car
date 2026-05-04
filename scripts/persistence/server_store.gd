class_name ServerStore extends RefCounted

## Server-side game persistence. Per the plan §11:
##   user://games/<game_id>/game.tres   — GameRecord (.tres for inspectability)
##   user://games/<game_id>/players.tres — Array[GamePlayer]
##   user://games/<game_id>/moves.log   — JSON-encoded MoveAction per line
##
## Note: Godot's ResourceSaver doesn't reliably round-trip typed Array[Custom]
## fields without import side effects — and we already have to_dict/from_dict
## helpers on every Resource. So we sidestep .tres entirely and serialize
## game.json + players.json + moves.log all as JSON. This is portable, easy
## to inspect by hand, and keeps persistence completely independent of
## Godot's resource importer.

const ROOT_DIR := "user://games"


static func _ensure_root() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ROOT_DIR))


static func _game_dir(game_id: String) -> String:
	return ROOT_DIR + "/" + game_id


static func _ensure_game_dir(game_id: String) -> void:
	_ensure_root()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_game_dir(game_id)))


static func save_game(game: GameRecord, players: Array) -> int:
	# Lobby mode never owns games long enough to need disk persistence (start
	# hands them off to a per-game task and forgets). Skip explicitly so a
	# stray write from new code can't litter the lobby's filesystem.
	if Const.server_mode() == Const.MODE_LOBBY:
		return OK
	_ensure_game_dir(game.id)
	var f := FileAccess.open(_game_dir(game.id) + "/game.json", FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(game.to_dict(), "  "))
	f.close()
	var p := FileAccess.open(_game_dir(game.id) + "/players.json", FileAccess.WRITE)
	if p == null:
		return FileAccess.get_open_error()
	var pdicts: Array = []
	for pl in players:
		pdicts.append(pl.to_dict())
	p.store_string(JSON.stringify(pdicts, "  "))
	p.close()
	return OK


static func load_game(game_id: String) -> Dictionary:
	# Returns {"game": GameRecord, "players": Array[GamePlayer]} or empty dict on miss.
	var gpath := _game_dir(game_id) + "/game.json"
	if not FileAccess.file_exists(gpath):
		return {}
	var gf := FileAccess.open(gpath, FileAccess.READ)
	var gd: Variant = JSON.parse_string(gf.get_as_text())
	gf.close()
	if typeof(gd) != TYPE_DICTIONARY:
		return {}
	var game := GameRecord.from_dict(gd)
	var ppath := _game_dir(game_id) + "/players.json"
	var players: Array = []
	if FileAccess.file_exists(ppath):
		var pf := FileAccess.open(ppath, FileAccess.READ)
		var pd: Variant = JSON.parse_string(pf.get_as_text())
		pf.close()
		if typeof(pd) == TYPE_ARRAY:
			for entry in pd:
				players.append(GamePlayer.from_dict(entry))
	return {"game": game, "players": players}


static func append_move(game_id: String, action: MoveAction) -> int:
	if Const.server_mode() == Const.MODE_LOBBY:
		return OK
	_ensure_game_dir(game_id)
	var path := _game_dir(game_id) + "/moves.log"
	var f := FileAccess.open(path, FileAccess.READ_WRITE) if FileAccess.file_exists(path) else FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.seek_end()
	f.store_line(JSON.stringify(action.to_dict()))
	f.close()
	return OK


static func read_moves(game_id: String) -> Array:
	var path := _game_dir(game_id) + "/moves.log"
	var out: Array = []
	if not FileAccess.file_exists(path):
		return out
	var f := FileAccess.open(path, FileAccess.READ)
	while not f.eof_reached():
		var line := f.get_line()
		if line == "":
			continue
		var d: Variant = JSON.parse_string(line)
		if typeof(d) == TYPE_DICTIONARY:
			out.append(MoveAction.from_dict(d))
	f.close()
	return out


static func list_game_ids() -> Array:
	var dir := DirAccess.open(ROOT_DIR)
	if dir == null:
		return []
	var out: Array = []
	for d in dir.get_directories():
		out.append(d)
	return out


static func purge_game(game_id: String) -> void:
	var dir_path := ProjectSettings.globalize_path(_game_dir(game_id))
	var d := DirAccess.open(_game_dir(game_id))
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	DirAccess.remove_absolute(dir_path)
