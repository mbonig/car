class_name MapNode extends Resource

@export var id: String = ""
@export var position: Vector2 = Vector2.ZERO
@export var is_short: bool = false
@export var is_medium: bool = false
@export var is_long: bool = false


func to_dict() -> Dictionary:
	return {
		"id": id,
		"x": position.x,
		"y": position.y,
		"is_short": is_short,
		"is_medium": is_medium,
		"is_long": is_long,
	}


static func from_dict(d: Dictionary) -> MapNode:
	var n := MapNode.new()
	n.id = String(d.get("id", ""))
	n.position = Vector2(float(d.get("x", 0.0)), float(d.get("y", 0.0)))
	n.is_short = bool(d.get("is_short", false))
	n.is_medium = bool(d.get("is_medium", false))
	n.is_long = bool(d.get("is_long", false))
	return n


func duplicate_node() -> MapNode:
	var c := MapNode.new()
	c.id = id
	c.position = position
	c.is_short = is_short
	c.is_medium = is_medium
	c.is_long = is_long
	return c
