class_name EdgeView extends Node2D

var _edge: MapEdge
var _from: MapNode
var _to: MapNode


func set_edge_data(e: MapEdge, from_node: MapNode, to_node: MapNode) -> void:
	_edge = e
	_from = from_node
	_to = to_node
	queue_redraw()


# Single color per edge: longest classification wins, matching
# PathType.classify so the visual lines up with the chip the Robber would
# generate when traversing this edge. "Short" is the catch-all (green).
func _color() -> Color:
	if _from.is_long and _to.is_long:
		return Const.LONG_LINE_COLOR
	if _from.is_medium and _to.is_medium:
		return Const.MEDIUM_LINE_COLOR
	return Const.SHORT_LINE_COLOR


func _draw() -> void:
	if _from == null or _to == null:
		return
	var c: Color = _color()
	var w: float = 6.0
	if _edge.is_bezier and _edge.control_points.size() > 0:
		_draw_bezier(c, w)
	else:
		draw_line(_from.position, _to.position, c, w)


func _draw_bezier(c: Color, w: float) -> void:
	var poly: PackedVector2Array = GraphUtils.sample_edge_curve(_edge, _from, _to, 32)
	for i in poly.size() - 1:
		draw_line(poly[i], poly[i + 1], c, max(w, 1.5))
