class_name BackgroundView extends Node2D

# Map-level background image, drawn beneath edges and nodes by virtue of being
# the first child of MapView (Godot 2D draws siblings in tree order). When the
# editor's Background tool is active, MapView calls set_handles_visible(true)
# and this node also draws four corner handles + a yellow rect outline so the
# user has something to grab. Hit-testing happens up in MapView; this script
# only renders.

const HANDLE_RADIUS: float = 11.0
const HANDLE_HIT_RADIUS: float = 16.0

# 0=TL, 1=TR, 2=BR, 3=BL — used as both the index of the dragged handle and as
# a stable corner ordering for hit-testing.
const CORNER_TL: int = 0
const CORNER_TR: int = 1
const CORNER_BR: int = 2
const CORNER_BL: int = 3

var _tex: ImageTexture = null
var _format: String = ""
var _pos: Vector2 = Vector2.ZERO
var _size: Vector2 = Vector2.ZERO
var _handles_visible: bool = false


# Returns true if the bytes decoded into a usable texture (or were intentionally
# empty). Returns false when bytes were present but couldn't be decoded — the
# caller should surface that to the user. Either way the rect (_pos/_size) is
# updated so callers don't have to special-case the failure path.
func set_data(bytes: PackedByteArray, fmt: String, pos: Vector2, sz: Vector2) -> bool:
	_format = fmt
	_pos = pos
	_size = sz
	if bytes.is_empty() or sz.x <= 0.0 or sz.y <= 0.0:
		_tex = null
		queue_redraw()
		return true
	var img := Image.new()
	var err: int = ERR_INVALID_DATA
	var f: String = fmt.to_lower()
	if f == "png":
		err = img.load_png_from_buffer(bytes)
	elif f == "jpg" or f == "jpeg":
		err = img.load_jpg_from_buffer(bytes)
	elif f == "webp":
		err = img.load_webp_from_buffer(bytes)
	if err != OK:
		_tex = null
		queue_redraw()
		return false
	_tex = ImageTexture.create_from_image(img)
	queue_redraw()
	return true


func clear_image() -> void:
	_tex = null
	_format = ""
	_pos = Vector2.ZERO
	_size = Vector2.ZERO
	queue_redraw()


func set_rect(pos: Vector2, sz: Vector2) -> void:
	_pos = pos
	_size = sz
	queue_redraw()


func get_rect_world() -> Rect2:
	return Rect2(_pos, _size)


func has_image() -> bool:
	return _tex != null and _size.x > 0.0 and _size.y > 0.0


func set_handles_visible(on: bool) -> void:
	if _handles_visible == on:
		return
	_handles_visible = on
	queue_redraw()


func corner_position(idx: int) -> Vector2:
	match idx:
		CORNER_TL: return _pos
		CORNER_TR: return _pos + Vector2(_size.x, 0.0)
		CORNER_BR: return _pos + _size
		CORNER_BL: return _pos + Vector2(0.0, _size.y)
	return Vector2.ZERO


func _draw() -> void:
	if not has_image():
		_draw_dot_grid()
		return
	draw_texture_rect(_tex, Rect2(_pos, _size), false)
	if _handles_visible:
		var halo := Palette.ACCENT_BLUE
		halo.a = 0.55
		draw_rect(Rect2(_pos, _size), halo, false, 2.0)
		for i in 4:
			var p: Vector2 = corner_position(i)
			draw_circle(p, HANDLE_RADIUS, Palette.ACCENT_BLUE)
			draw_arc(p, HANDLE_RADIUS + 1.5, 0, TAU, 24, Palette.INK, 2.0)


# Faint cream-on-cream playmat grid covering a generous extent around origin.
# Renders only when no map background image is set, so editor backgrounds
# stay untouched.
const _GRID_SPACING: float = 64.0
const _GRID_DOT_RADIUS: float = 1.5
const _GRID_EXTENT: float = 4000.0


func _draw_dot_grid() -> void:
	var dot_color: Color = Palette.BG.darkened(0.04)
	var x: float = -_GRID_EXTENT
	while x <= _GRID_EXTENT:
		var y: float = -_GRID_EXTENT
		while y <= _GRID_EXTENT:
			draw_circle(Vector2(x, y), _GRID_DOT_RADIUS, dot_color)
			y += _GRID_SPACING
		x += _GRID_SPACING
