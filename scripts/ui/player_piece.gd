class_name PlayerPiece extends Node2D

## Visual marker for a player on the map. Refuses to draw if the location
## hasn't been resolved (the player hasn't placed yet, OR the renderer is a
## cop and the Robber's location is hidden).

const RADIUS: float = 12.0

@export var color: Color = Color.WHITE
var _label: String = ""
var _show: bool = true


func setup(p_label: String, p_color: Color) -> void:
	_label = p_label
	color = p_color
	queue_redraw()


func set_visible_piece(show: bool) -> void:
	if _show == show:
		return
	_show = show
	visible = show


func _draw() -> void:
	if not _show:
		return
	# Outer dark ring then filled disk.
	draw_circle(Vector2.ZERO, RADIUS + 2.0, Color(0, 0, 0, 0.8))
	draw_circle(Vector2.ZERO, RADIUS, color)
	# Single-letter label inside, centered.
	if _label != "":
		var font: Font = ThemeDB.fallback_font
		var text_w: float = font.get_string_size(_label, HORIZONTAL_ALIGNMENT_CENTER, -1, 14).x
		draw_string(font, Vector2(-text_w / 2, 5), _label, HORIZONTAL_ALIGNMENT_CENTER, -1, 14, Color.BLACK)
