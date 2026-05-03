class_name EdgeView extends Node2D

var _edge: MapEdge
var _from: MapNode
var _to: MapNode


func set_edge_data(e: MapEdge, from_node: MapNode, to_node: MapNode) -> void:
	_edge = e
	_from = from_node
	_to = to_node
	queue_redraw()


# Determine which line types (long/medium/short) this edge "belongs to" based
# on the booleans of its two endpoints. A move's path-type comes from the same
# membership rules in path_type.gd, so the visual matches what the Robber's
# clue chip would say.
func _shared_types() -> Array:
	var types: Array = []
	if _from.is_long and _to.is_long:
		types.append(Const.LONG_LINE_COLOR)
	if _from.is_medium and _to.is_medium:
		types.append(Const.MEDIUM_LINE_COLOR)
	if _from.is_short and _to.is_short:
		types.append(Const.SHORT_LINE_COLOR)
	if types.is_empty():
		types.append(Color(0.4, 0.4, 0.4))
	return types


func _draw() -> void:
	if _from == null or _to == null:
		return
	var colors := _shared_types()
	var base_width: float = 6.0
	# Layer multiple strokes for a node pair sharing multiple line types.
	for i in colors.size():
		var w: float = base_width - i * 2.0
		var c: Color = colors[i]
		if _edge.is_bezier and _edge.control_points.size() > 0:
			_draw_bezier(c, w)
		else:
			draw_line(_from.position, _to.position, c, max(w, 1.5))


func _draw_bezier(c: Color, w: float) -> void:
	var pts := PackedVector2Array()
	pts.append(_from.position)
	for cp in _edge.control_points:
		pts.append(cp)
	pts.append(_to.position)
	# Sample the curve as a polyline.
	var samples: int = 32
	var poly := PackedVector2Array()
	for i in samples + 1:
		var t: float = float(i) / float(samples)
		poly.append(_de_casteljau(pts, t))
	for i in poly.size() - 1:
		draw_line(poly[i], poly[i + 1], c, max(w, 1.5))


static func _de_casteljau(pts: PackedVector2Array, t: float) -> Vector2:
	var working := pts.duplicate()
	while working.size() > 1:
		var next := PackedVector2Array()
		for i in working.size() - 1:
			next.append(working[i].lerp(working[i + 1], t))
		working = next
	return working[0]
