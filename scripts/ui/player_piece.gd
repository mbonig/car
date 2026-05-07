class_name PlayerPiece extends Node2D

## Visual marker for a player on the map. Refuses to draw if the location
## hasn't been resolved (the player hasn't placed yet, OR the renderer is a
## cop and the Robber's location is hidden).

## Sized to (mostly) fill a NodeView's inner core when alone on a node.
## Co-located pieces shrink and offset so they fit together inside the node.
const MAX_RADIUS: float = 40.0
const NODE_RADIUS: float = 48.0  # mirror of NodeView.RADIUS for layout math
const ANIM_DURATION: float = 0.45

@export var color: Color = Color.WHITE
var _label: String = ""
var _show: bool = true
var _radius: float = MAX_RADIUS

# Used by callers (GameBoard, ReplayPlayer) to detect when this piece's logical
# location changed since the last render so they know to animate vs. snap.
var anim_location: String = ""
var anim_offset: Vector2 = Vector2.ZERO
var _tween: Tween = null


func _ready() -> void:
	GameSize.multiplier_changed.connect(_on_size_multiplier_changed)


func setup(p_label: String, p_color: Color) -> void:
	_label = p_label
	color = p_color
	queue_redraw()


func set_visible_piece(show: bool) -> void:
	if _show == show:
		return
	_show = show
	visible = show


func set_radius(r: float) -> void:
	if is_equal_approx(_radius, r):
		return
	_radius = r
	queue_redraw()


func _on_size_multiplier_changed(_v: float) -> void:
	# Pieces are sized externally via set_radius() (see GameBoard / ReplayPlayer
	# calling layout_for() and animate_to/snap_to with the resulting radius).
	# When the multiplier changes mid-game we'd need a re-layout to pick up the
	# new size — but the next render pass (next move, next tick) will. Just
	# redraw with the current radius so any non-radius scale-dependent bits
	# stay in sync.
	queue_redraw()


## Visual layout for `count` pieces sharing a node: their disk radius and the
## radius of the ring on which they're distributed (0.0 if a single piece).
static func layout_for(count: int) -> Dictionary:
	var m: float = GameSize.multiplier
	if count <= 1:
		return {"radius": MAX_RADIUS * m, "offset_r": 0.0}
	var piece_r: float = max(14.0 * m, (NODE_RADIUS * m - 4.0 * m) * 0.5)
	var offset_r: float = NODE_RADIUS * m - piece_r - 2.0 * m
	return {"radius": piece_r, "offset_r": offset_r}


## Offset from a node's center for the i-th of `count` co-located pieces.
static func offset_for(index: int, count: int) -> Vector2:
	if count <= 1:
		return Vector2.ZERO
	var angle: float = TAU * float(index) / float(count) - PI / 2.0
	var r: float = float(layout_for(count).offset_r)
	return Vector2(cos(angle), sin(angle)) * r


## Instantly place the piece. Cancels any running animation.
func snap_to(pos: Vector2, target_radius: float) -> void:
	_kill_tween()
	position = pos
	set_radius(target_radius)


## Animate the piece from (from_node_pos + from_offset) to (to_node_pos + to_offset),
## following `curve_pts` (a polyline from→to) if non-empty, else lerping the
## endpoints linearly. Radius animates in parallel.
func animate_to(
	from_node_pos: Vector2, to_node_pos: Vector2,
	from_offset: Vector2, to_offset: Vector2,
	target_radius: float,
	curve_pts: PackedVector2Array,
) -> void:
	_kill_tween()
	var start_radius: float = _radius
	var poly: PackedVector2Array = curve_pts
	var step := func(t: float) -> void:
		var center: Vector2
		if poly.size() >= 2:
			center = _polyline_at(poly, t)
		else:
			center = from_node_pos.lerp(to_node_pos, t)
		var off: Vector2 = from_offset.lerp(to_offset, t)
		position = center + off
		set_radius(lerp(start_radius, target_radius, t))
	_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	_tween.tween_method(step, 0.0, 1.0, ANIM_DURATION)


func _kill_tween() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null


# Sample a polyline at parameter t in [0,1] by uniform-segment indexing. Cheap
# and good enough — animation samples 32-ish curve points which already smooth
# out the bezier; perceptual non-uniformity along bezier arc length isn't worth
# the cost of a baked Curve2D.
static func _polyline_at(pts: PackedVector2Array, t: float) -> Vector2:
	var n: int = pts.size()
	if n == 0:
		return Vector2.ZERO
	if n == 1 or t <= 0.0:
		return pts[0]
	if t >= 1.0:
		return pts[n - 1]
	var scaled: float = t * float(n - 1)
	var i: int = int(scaled)
	var frac: float = scaled - float(i)
	return pts[i].lerp(pts[i + 1], frac)


func _draw() -> void:
	if not _show:
		return
	# Tinted shadow underneath (offset down). Color-coded so multi-piece nodes
	# stay distinct without going skeumorphic.
	var shadow_color := color.darkened(0.45)
	shadow_color.a = 0.30
	draw_circle(Vector2(0, 4), _radius, shadow_color)
	# Colored disc.
	draw_circle(Vector2.ZERO, _radius, color)
	# Crisp white border so the disc reads on cream and overlapping nodes.
	draw_arc(Vector2.ZERO, _radius - 1.0, 0, TAU, 48, Palette.PANEL, 2.0)
	# Label, sized to the piece. Pick contrast based on disc luminance.
	if _label != "":
		var ink: Color = Palette.contrast_ink(color)
		var font: Font = AppTheme.fraunces_semibold if AppTheme != null and AppTheme.fraunces_semibold != null else ThemeDB.fallback_font
		var fsize: int = max(12, int(_radius * 0.85))
		var text_w: float = font.get_string_size(_label, HORIZONTAL_ALIGNMENT_CENTER, -1, fsize).x
		draw_string(font, Vector2(-text_w / 2.0, fsize * 0.35), _label, HORIZONTAL_ALIGNMENT_CENTER, -1, fsize, ink)
