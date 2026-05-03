class_name MapEdge extends Resource

@export var node_a_id: String = ""
@export var node_b_id: String = ""
@export var is_bezier: bool = false
@export var control_points: PackedVector2Array = PackedVector2Array()


func connects(a_id: String, b_id: String) -> bool:
	return (node_a_id == a_id and node_b_id == b_id) or (node_a_id == b_id and node_b_id == a_id)


func has_node_id(node_id: String) -> bool:
	return node_a_id == node_id or node_b_id == node_id


func other_end(node_id: String) -> String:
	if node_a_id == node_id:
		return node_b_id
	if node_b_id == node_id:
		return node_a_id
	return ""


func to_dict() -> Dictionary:
	var cps: Array = []
	for p in control_points:
		cps.append({"x": p.x, "y": p.y})
	return {
		"a": node_a_id,
		"b": node_b_id,
		"is_bezier": is_bezier,
		"control_points": cps,
	}


static func from_dict(d: Dictionary) -> MapEdge:
	var e := MapEdge.new()
	e.node_a_id = String(d.get("a", ""))
	e.node_b_id = String(d.get("b", ""))
	e.is_bezier = bool(d.get("is_bezier", false))
	var cps: Array = d.get("control_points", [])
	var packed := PackedVector2Array()
	for p in cps:
		packed.append(Vector2(float(p.get("x", 0.0)), float(p.get("y", 0.0))))
	e.control_points = packed
	return e
