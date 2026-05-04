class_name NodeView extends Node2D

signal clicked
signal hovered
signal unhovered

const RADIUS: float = 48.0
const HIT_RADIUS: float = 56.0
const LABEL_FONT_SIZE: int = 24

var _data: MapNode
var _highlight: bool = false
var _hover: bool = false


func _ready() -> void:
	$Area2D.input_event.connect(_on_area_input)
	$Area2D.mouse_entered.connect(func():
		_hover = true
		queue_redraw()
		hovered.emit())
	$Area2D.mouse_exited.connect(func():
		_hover = false
		queue_redraw()
		unhovered.emit())
	($Area2D/Shape as CollisionShape2D).shape = CircleShape2D.new()
	(($Area2D/Shape as CollisionShape2D).shape as CircleShape2D).radius = HIT_RADIUS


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
	# Filled core
	draw_circle(Vector2.ZERO, RADIUS, Color(0.18, 0.18, 0.22))
	# Line-type rings (outermost = long, middle = medium, inner = short)
	# Single ring colored by the node's longest classification. Falls through
	# to short (green) when the node has no flags set, mirroring path_type.gd.
	var ring_color: Color = Const.SHORT_LINE_COLOR
	if _data.is_long:
		ring_color = Const.LONG_LINE_COLOR
	elif _data.is_medium:
		ring_color = Const.MEDIUM_LINE_COLOR
	draw_arc(Vector2.ZERO, RADIUS + 6.0, 0, TAU, 48, ring_color, 5.0)
	if _highlight:
		draw_arc(Vector2.ZERO, RADIUS + 20.0, 0, TAU, 48, Color.YELLOW, 6.0)
	if _hover:
		draw_arc(Vector2.ZERO, RADIUS + 20.0, 0, TAU, 48, Color(1, 1, 1, 0.5), 3.0)
	# First two characters of the node id, centered in the core.
	if _data.id != "":
		var label: String = _data.id.substr(0, 2)
		var font: Font = ThemeDB.fallback_font
		var text_w: float = font.get_string_size(label, HORIZONTAL_ALIGNMENT_CENTER, -1, LABEL_FONT_SIZE).x
		draw_string(font, Vector2(-text_w / 2.0, 8), label, HORIZONTAL_ALIGNMENT_CENTER, -1, LABEL_FONT_SIZE, Color(0.88, 0.88, 0.92))


func _on_area_input(_viewport: Node, event: InputEvent, _shape_idx: int) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			clicked.emit()
			get_viewport().set_input_as_handled()
