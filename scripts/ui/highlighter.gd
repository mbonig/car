class_name Highlighter extends Node2D

## A remote player's on-screen pointer (spec §19). Drawn in world coordinates
## under MapView's pieces root so it inherits the camera transform. Tip is
## anchored at local (0, 0); the silhouette extends down-and-right like a
## standard OS cursor pointing up-left.

const ARROW_LEN: float = 38.0
const ARROW_WIDTH: float = 22.0
const OUTLINE: float = 2.5
const SHADOW_OFFSET: Vector2 = Vector2(2, 4)
const LABEL_FONT_SIZE: int = 14
const LABEL_OFFSET: Vector2 = Vector2(6, 44)

var _label: String = ""
var _color: Color = Color.WHITE


func _ready() -> void:
	GameSize.multiplier_changed.connect(func(_v): queue_redraw())


func setup(player_name: String, color: Color) -> void:
	_label = player_name.substr(0, 1).to_upper() if player_name != "" else ""
	_color = color
	queue_redraw()


func _process(_delta: float) -> void:
	# Counter-scale by the active camera's zoom so the pointer stays a constant
	# on-screen size regardless of how far the player has zoomed in/out.
	var cam := get_viewport().get_camera_2d()
	if cam == null:
		return
	var z: float = cam.zoom.x
	if z <= 0.0:
		return
	var s: float = 1.0 / z
	if not is_equal_approx(scale.x, s):
		scale = Vector2(s, s)


func _draw() -> void:
	var m: float = GameSize.multiplier
	var arrow_len: float = ARROW_LEN * m
	var arrow_width: float = ARROW_WIDTH * m
	var tip := Vector2.ZERO
	var right := Vector2(arrow_width, arrow_len * 0.75)
	var down := Vector2(arrow_width * 0.45, arrow_len)
	var pts := PackedVector2Array([tip, right, down])
	# Drop shadow first, offset down-right.
	var shadow := Palette.INK
	shadow.a = 0.25
	var shadow_offset: Vector2 = SHADOW_OFFSET * m
	var shadow_pts := PackedVector2Array([
		tip + shadow_offset, right + shadow_offset, down + shadow_offset,
	])
	draw_colored_polygon(shadow_pts, shadow)
	# Filled fill, then ink outline on top.
	draw_colored_polygon(pts, _color)
	draw_polyline(PackedVector2Array([tip, right, down, tip]), Palette.INK, OUTLINE * m, true)
	if _label != "":
		var font: Font = AppTheme.inter_semibold if AppTheme != null and AppTheme.inter_semibold != null else ThemeDB.fallback_font
		var fsize: int = int(round(LABEL_FONT_SIZE * m))
		var label_offset: Vector2 = LABEL_OFFSET * m
		# Ink stroke for readability on light colored fills.
		for dx in [-1, 1]:
			for dy in [-1, 1]:
				draw_string(font, label_offset + Vector2(dx, dy), _label, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Palette.INK)
		draw_string(font, label_offset, _label, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Palette.PANEL)
