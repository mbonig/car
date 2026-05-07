class_name EdgeView extends Node2D

# Editor-only: rendered as a draggable cop-blue disc at each control point when
# the edge is selected. Defined here (not on a separate class) since it's
# tightly coupled to EdgeView's draw cycle.
const HANDLE_RADIUS: float = 11.0
const HANDLE_HIT_RADIUS: float = 16.0

const _BEZIER_SAMPLES: int = 32

var _edge: MapEdge
var _from: MapNode
var _to: MapNode
var _selected: bool = false


func _ready() -> void:
	GameSize.multiplier_changed.connect(func(_v): queue_redraw())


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
		return Palette.PATH_LONG
	if _from.is_medium and _to.is_medium:
		return Palette.PATH_MEDIUM
	return Palette.PATH_SHORT


func _path_type() -> String:
	if _from.is_long and _to.is_long:
		return Const.PATH_LONG
	if _from.is_medium and _to.is_medium:
		return Const.PATH_MEDIUM
	return Const.PATH_SHORT


func _draw() -> void:
	if _from == null or _to == null:
		return
	var m: float = GameSize.multiplier
	var poly: PackedVector2Array = _polyline()
	var c: Color = _color()
	var ptype: String = _path_type()
	var w: float = (6.0 if ptype == Const.PATH_LONG else 5.0) * m
	if _selected:
		# Cop-blue halo painted under the colored line so the selection is
		# visible against either short/medium/long colors on cream.
		var halo := Palette.ACCENT_BLUE
		halo.a = 0.4
		_draw_solid(poly, halo, w + 8.0 * m)
	# 1px ink-tinted outline beneath the colored line for definition on cream.
	var outline := Palette.INK
	outline.a = 0.15
	_draw_solid(poly, outline, w + 1.0 * m)
	# Path-typed line with style.
	if ptype == Const.PATH_LONG:
		_draw_dotted(poly, c, w, 3.0 * m, 5.0 * m)
	elif ptype == Const.PATH_MEDIUM:
		_draw_dashed(poly, c, w, 8.0 * m, 6.0 * m)
	else:
		_draw_solid(poly, c, w)
	if _selected:
		# Draw a control-point handle for each control point. The actual
		# hit-testing happens up in MapView; this is just visualization.
		var hr: float = HANDLE_RADIUS * m
		for cp in _edge.control_points:
			draw_circle(cp, hr, Palette.ACCENT_BLUE)
			draw_arc(cp, hr + 1.5 * m, 0, TAU, 24, Palette.INK, 2.0 * m)


func _polyline() -> PackedVector2Array:
	if _edge.is_bezier and _edge.control_points.size() > 0:
		return GraphUtils.sample_edge_curve(_edge, _from, _to, _BEZIER_SAMPLES)
	return PackedVector2Array([_from.position, _to.position])


func _draw_solid(poly: PackedVector2Array, c: Color, w: float) -> void:
	for i in poly.size() - 1:
		draw_line(poly[i], poly[i + 1], c, max(w, 1.5))


func _draw_dashed(poly: PackedVector2Array, c: Color, w: float, on_len: float, off_len: float) -> void:
	_draw_pattern(poly, c, w, on_len, off_len)


func _draw_dotted(poly: PackedVector2Array, c: Color, w: float, on_len: float, off_len: float) -> void:
	# Dots are squares of length on_len drawn as line segments — cheaper than
	# circles and consistent with the dashed implementation.
	_draw_pattern(poly, c, w, on_len, off_len)


# Stride along the polyline drawing alternating on/off segments. Lengths are
# in world units; pattern wraps continuously across vertex breaks.
func _draw_pattern(poly: PackedVector2Array, c: Color, w: float, on_len: float, off_len: float) -> void:
	if poly.size() < 2:
		return
	var total_period: float = on_len + off_len
	var phase: float = 0.0  # 0..on_len = drawing; on_len..total_period = gap
	for i in poly.size() - 1:
		var a: Vector2 = poly[i]
		var b: Vector2 = poly[i + 1]
		var seg_len: float = a.distance_to(b)
		if seg_len <= 0.0:
			continue
		var dir: Vector2 = (b - a) / seg_len
		var traveled: float = 0.0
		while traveled < seg_len:
			var remaining_in_phase: float = (on_len - phase) if phase < on_len else (total_period - phase)
			var step: float = min(remaining_in_phase, seg_len - traveled)
			var p_start: Vector2 = a + dir * traveled
			var p_end: Vector2 = a + dir * (traveled + step)
			if phase < on_len:
				draw_line(p_start, p_end, c, max(w, 1.5))
			traveled += step
			phase = fmod(phase + step, total_period)
