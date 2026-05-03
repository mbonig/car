class_name NodeView extends Node2D

signal clicked
signal hovered

const RADIUS: float = 18.0
const HIT_RADIUS: float = 22.0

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
		queue_redraw())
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
	if _data.is_long:
		draw_arc(Vector2.ZERO, RADIUS + 6.0, 0, TAU, 48, Const.LONG_LINE_COLOR, 2.0)
	if _data.is_medium:
		draw_arc(Vector2.ZERO, RADIUS + 3.0, 0, TAU, 48, Const.MEDIUM_LINE_COLOR, 2.0)
	if _data.is_short:
		draw_arc(Vector2.ZERO, RADIUS, 0, TAU, 48, Const.SHORT_LINE_COLOR, 2.0)
	if _highlight:
		draw_arc(Vector2.ZERO, RADIUS + 10.0, 0, TAU, 48, Color.YELLOW, 3.0)
	if _hover:
		draw_arc(Vector2.ZERO, RADIUS + 10.0, 0, TAU, 48, Color(1, 1, 1, 0.5), 1.5)


func _on_area_input(_viewport: Node, event: InputEvent, _shape_idx: int) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			clicked.emit()
			get_viewport().set_input_as_handled()
