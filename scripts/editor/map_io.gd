class_name MapIO extends RefCounted

# Save/load GameMap via Godot ResourceSaver/Loader (.tres) and JSON round-trip
# in a shape compatible with the original TS game.


static func save_resource(map: GameMap, path: String) -> int:
	return ResourceSaver.save(map, path)


static func load_resource(path: String) -> GameMap:
	if not ResourceLoader.exists(path):
		return null
	var r := ResourceLoader.load(path)
	if r is GameMap:
		return r
	return null


# JSON shape, matching the original game where possible:
#   { "key": "...", "display_name": "...",
#     "nodes": [ {"id":..., "x":..., "y":..., "is_short":..., ...}, ... ],
#     "edges": [ {"a":id, "b":id, "is_bezier":..., "control_points":[{x,y}, ...]}, ... ] }
static func to_json(map: GameMap) -> String:
	return JSON.stringify(map.to_dict(), "  ")


static func from_json(text: String) -> GameMap:
	var v: Variant = JSON.parse_string(text)
	if typeof(v) != TYPE_DICTIONARY:
		return null
	return GameMap.from_dict(v)


static func save_json(map: GameMap, path: String) -> int:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(to_json(map))
	f.close()
	return OK


static func load_json(path: String) -> GameMap:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var text := f.get_as_text()
	f.close()
	return from_json(text)
