class_name GameMap extends Resource

@export var key: String = ""
@export var display_name: String = ""
@export var nodes: Array[MapNode] = []
@export var edges: Array[MapEdge] = []

# Optional background image rendered behind nodes/edges. Bytes live on the
# resource so .tres saves and JSON exports both stay self-contained — JSON
# encodes the bytes as base64. When background_image_data is empty (or size
# is zero) the background is treated as absent.
@export var background_image_data: PackedByteArray = PackedByteArray()
@export var background_image_format: String = ""    # "png" | "jpg" | "webp"
@export var background_position: Vector2 = Vector2.ZERO
@export var background_size: Vector2 = Vector2.ZERO


func find_node(id: String) -> MapNode:
	for n in nodes:
		if n.id == id:
			return n
	return null


func has_node(id: String) -> bool:
	return find_node(id) != null


func has_edge_between(a_id: String, b_id: String) -> bool:
	for e in edges:
		if e.connects(a_id, b_id):
			return true
	return false


func has_background() -> bool:
	return not background_image_data.is_empty() and background_size.x > 0.0 and background_size.y > 0.0


func to_dict() -> Dictionary:
	var ns: Array = []
	for n in nodes:
		ns.append(n.to_dict())
	var es: Array = []
	for e in edges:
		es.append(e.to_dict())
	var d: Dictionary = {
		"key": key,
		"display_name": display_name,
		"nodes": ns,
		"edges": es,
	}
	if has_background():
		d["background"] = {
			"format": background_image_format,
			"data_b64": Marshalls.raw_to_base64(background_image_data),
			"x": background_position.x,
			"y": background_position.y,
			"width": background_size.x,
			"height": background_size.y,
		}
	return d


static func from_dict(d: Dictionary) -> GameMap:
	var m := GameMap.new()
	m.key = String(d.get("key", ""))
	m.display_name = String(d.get("display_name", m.key))
	var ns: Array[MapNode] = []
	for nd in d.get("nodes", []):
		ns.append(MapNode.from_dict(nd))
	m.nodes = ns
	var es: Array[MapEdge] = []
	for ed in d.get("edges", []):
		es.append(MapEdge.from_dict(ed))
	m.edges = es
	var bg: Variant = d.get("background", null)
	if bg is Dictionary:
		m.background_image_format = String(bg.get("format", ""))
		m.background_image_data = Marshalls.base64_to_raw(String(bg.get("data_b64", "")))
		m.background_position = Vector2(float(bg.get("x", 0.0)), float(bg.get("y", 0.0)))
		m.background_size = Vector2(float(bg.get("width", 0.0)), float(bg.get("height", 0.0)))
	return m
