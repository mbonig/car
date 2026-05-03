class_name PlayerPiece extends Node2D

## Visual marker for a player on the map. Refuses to draw if the location
## hasn't been resolved (the player hasn't placed yet, OR the renderer is a
## cop and the Robber's location is hidden).

## Sized to (mostly) fill a NodeView's inner core when alone on a node.
## Co-located pieces shrink and offset so they fit together inside the node.
const MAX_RADIUS: float = 40.0
const NODE_RADIUS: float = 48.0  # mirror of NodeView.RADIUS for layout math

@export var color: Color = Color.WHITE
var _label: String = ""
var _show: bool = true
var _radius: float = MAX_RADIUS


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


## Visual layout for `count` pieces sharing a node: their disk radius and the
## radius of the ring on which they're distributed (0.0 if a single piece).
static func layout_for(count: int) -> Dictionary:
	if count <= 1:
		return {"radius": MAX_RADIUS, "offset_r": 0.0}
	var piece_r: float = max(14.0, (NODE_RADIUS - 4.0) * 0.5)
	var offset_r: float = NODE_RADIUS - piece_r - 2.0
	return {"radius": piece_r, "offset_r": offset_r}


## Offset from a node's center for the i-th of `count` co-located pieces.
static func offset_for(index: int, count: int) -> Vector2:
	if count <= 1:
		return Vector2.ZERO
	var angle: float = TAU * float(index) / float(count) - PI / 2.0
	var r: float = float(layout_for(count).offset_r)
	return Vector2(cos(angle), sin(angle)) * r


func _draw() -> void:
	if not _show:
		return
	# Outer dark ring then filled disk.
	draw_circle(Vector2.ZERO, _radius + 2.0, Color(0, 0, 0, 0.8))
	draw_circle(Vector2.ZERO, _radius, color)
	# Label, sized to the piece.
	if _label != "":
		var font: Font = ThemeDB.fallback_font
		var fsize: int = max(12, int(_radius * 0.85))
		var text_w: float = font.get_string_size(_label, HORIZONTAL_ALIGNMENT_CENTER, -1, fsize).x
		draw_string(font, Vector2(-text_w / 2.0, fsize * 0.35), _label, HORIZONTAL_ALIGNMENT_CENTER, -1, fsize, Color.BLACK)
