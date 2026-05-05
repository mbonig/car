class_name EdgeView extends Node2D

# Editor-only: rendered as a draggable yellow disc at each control point when
# the edge is selected. Defined here (not on a separate class) since it's
# tightly coupled to EdgeView's draw cycle.
const HANDLE_RADIUS: float = 11.0
const HANDLE_HIT_RADIUS: float = 16.0

var _edge: MapEdge
var _from: MapNode
var _to: MapNode
var _selected: bool = false


func set_edge_data(e: MapEdge, from_node: MapNode, to_node: MapNode) -> void:
	_edge = e
	_from = from_node
	_to = to_node
	queue_redraw()


func get_edge_data() -> MapEdge:
	return _edge


func set_selected(on: bool) -> void:
	if _selected == on:
		return
	_selected = on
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
	if _selected:
		# Translucent yellow halo painted under the colored line so the
		# selection is visible against either short/medium/long colors.
		_draw_path(Color(1.0, 0.92, 0.2, 0.55), w + 8.0)
	_draw_path(c, w)
	if _selected:
		# Draw a control-point handle for each control point. The actual
		# hit-testing happens up in MapView; this is just visualization.
		for cp in _edge.control_points:
			draw_circle(cp, HANDLE_RADIUS, Color(1.0, 0.85, 0.1, 0.95))
			draw_arc(cp, HANDLE_RADIUS + 1.5, 0, TAU, 24, Color(0.12, 0.12, 0.12), 2.0)


func _draw_path(c: Color, w: float) -> void:
	if _edge.is_bezier and _edge.control_points.size() > 0:
		var poly: PackedVector2Array = GraphUtils.sample_edge_curve(_edge, _from, _to, 32)
		for i in poly.size() - 1:
			draw_line(poly[i], poly[i + 1], c, max(w, 1.5))
	else:
		draw_line(_from.position, _to.position, c, w)
