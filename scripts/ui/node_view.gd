class_name NodeView extends Node2D

signal hovered
signal unhovered

const RADIUS: float = 48.0
const HIT_RADIUS: float = 56.0
const LABEL_FONT_SIZE: int = 22

var _data: MapNode
var _highlight: bool = false
var _hover: bool = false


func _ready() -> void:
	# Mouse buttons are NOT consumed here — MapView owns press/release/motion
	# routing (click vs. drag-pan vs. drag-node) so it can use world-position
	# hit-testing. Area2D stays only for hover detection.
	$Area2D.mouse_entered.connect(func():
		_hover = true
		queue_redraw()
		hovered.emit())
	$Area2D.mouse_exited.connect(func():
		_hover = false
		queue_redraw()
		unhovered.emit())
	($Area2D/Shape as CollisionShape2D).shape = CircleShape2D.new()
	_apply_hit_radius()
	GameSize.multiplier_changed.connect(_on_size_multiplier_changed)


func _on_size_multiplier_changed(_v: float) -> void:
	_apply_hit_radius()
	queue_redraw()


func _apply_hit_radius() -> void:
	(($Area2D/Shape as CollisionShape2D).shape as CircleShape2D).radius = HIT_RADIUS * GameSize.multiplier


func set_node_data(n: MapNode) -> void:
	_data = n
	position = n.position
	queue_redraw()


func get_node_data() -> MapNode:
	return _data


func set_highlight(on: bool) -> void:
	if _highlight == on:
		return
	_highlight = on
	queue_redraw()


func _draw() -> void:
	if _data == null:
		return
	var m: float = GameSize.multiplier
	var r: float = RADIUS * m
	# Drop shadow under the token (offset down + slightly larger).
	draw_circle(Vector2(0, 4 * m), r + 1.0 * m, Palette.PANEL_SHADOW)
	# Token core: white disk.
	draw_circle(Vector2.ZERO, r, Palette.PANEL)
	# Ink ring outlining the token. Drops the path-color ring (which lied when
	# a node sat on multiple edge types) — path classification is on edges.
	draw_arc(Vector2.ZERO, r + 2.0 * m, 0, TAU, 48, Palette.INK, 3.0 * m)
	if _highlight:
		draw_arc(Vector2.ZERO, r + 10.0 * m, 0, TAU, 48, Palette.ACCENT_BLUE, 4.0 * m)
	if _hover:
		var hover_color := Palette.INK
		hover_color.a = 0.35
		draw_arc(Vector2.ZERO, r + 8.0 * m, 0, TAU, 48, hover_color, 2.0 * m)
	# First two characters of the node id, centered in the core.
	if _data.id != "":
		var label: String = _data.id.substr(0, 2)
		var font: Font = AppTheme.fraunces_semibold if AppTheme != null and AppTheme.fraunces_semibold != null else ThemeDB.fallback_font
		var fsize: int = int(round(LABEL_FONT_SIZE * m))
		var text_w: float = font.get_string_size(label, HORIZONTAL_ALIGNMENT_CENTER, -1, fsize).x
		draw_string(font, Vector2(-text_w / 2.0, 8 * m), label, HORIZONTAL_ALIGNMENT_CENTER, -1, fsize, Palette.INK)
