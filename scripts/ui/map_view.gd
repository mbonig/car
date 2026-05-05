class_name MapView extends Node2D

## A pan/zoom-able 2D view that renders a GameMap as nodes + edges.
## Used by both the in-game board and the map editor.
##
## Children:
##   $Camera2D - controls pan/zoom
##   $Edges    - container; one EdgeView child per MapEdge
##   $Nodes    - container; one NodeView child per MapNode
##   $Pieces   - container; player pieces drawn on top

signal node_clicked(node_id: String)
signal node_hovered(node_id: String)
signal node_unhovered(node_id: String)
signal canvas_clicked(world_pos: Vector2)

const NodeViewScene := preload("res://scenes/game/node_view.tscn")
const EdgeViewScene := preload("res://scenes/game/edge_view.tscn")

@export var min_zoom: float = 0.05
@export var max_zoom: float = 3.0
@export var allow_canvas_click: bool = false

const _DRAG_THRESHOLD: float = 4.0

var _map: GameMap = null
var _camera: Camera2D
var _edges_root: Node2D
var _nodes_root: Node2D
var _pieces_root: Node2D
var _node_views: Dictionary = {} # node_id -> NodeView
var _edge_views: Array = []
var _mouse_down: bool = false
var _panning: bool = false
var _press_pos: Vector2


func _ready() -> void:
	_camera = $Camera2D
	_edges_root = $Edges
	_nodes_root = $Nodes
	_pieces_root = $Pieces
	_camera.make_current()


func set_map(m: GameMap) -> void:
	_map = m
	_rebuild()


func get_map() -> GameMap:
	return _map


func _rebuild() -> void:
	for child in _nodes_root.get_children():
		child.queue_free()
	for child in _edges_root.get_children():
		child.queue_free()
	_node_views.clear()
	_edge_views.clear()
	if _map == null:
		return
	for e in _map.edges:
		_add_edge_view(e)
	for n in _map.nodes:
		_add_node_view(n)


func _add_node_view(n: MapNode) -> void:
	var nv := NodeViewScene.instantiate()
	nv.set_node_data(n)
	nv.connect("clicked", Callable(self, "_on_node_clicked").bind(n.id))
	nv.connect("hovered", Callable(self, "_on_node_hovered").bind(n.id))
	nv.connect("unhovered", Callable(self, "_on_node_unhovered").bind(n.id))
	_nodes_root.add_child(nv)
	_node_views[n.id] = nv


func _add_edge_view(e: MapEdge) -> void:
	if _map == null:
		return
	var a := _map.find_node(e.node_a_id)
	var b := _map.find_node(e.node_b_id)
	if a == null or b == null:
		return
	var ev := EdgeViewScene.instantiate()
	ev.set_edge_data(e, a, b)
	_edges_root.add_child(ev)
	_edge_views.append(ev)


func refresh_node(node_id: String) -> void:
	if not _node_views.has(node_id):
		return
	var n := _map.find_node(node_id)
	if n == null:
		return
	_node_views[node_id].set_node_data(n)


func refresh_edges() -> void:
	for child in _edges_root.get_children():
		child.queue_free()
	_edge_views.clear()
	if _map == null:
		return
	for e in _map.edges:
		_add_edge_view(e)


func add_node(n: MapNode) -> void:
	_map.nodes.append(n)
	_add_node_view(n)


func remove_node(node_id: String) -> void:
	if _node_views.has(node_id):
		_node_views[node_id].queue_free()
		_node_views.erase(node_id)
	for i in range(_map.nodes.size() - 1, -1, -1):
		if _map.nodes[i].id == node_id:
			_map.nodes.remove_at(i)
	for i in range(_map.edges.size() - 1, -1, -1):
		if _map.edges[i].has_node_id(node_id):
			_map.edges.remove_at(i)
	refresh_edges()


func add_edge(e: MapEdge) -> void:
	_map.edges.append(e)
	_add_edge_view(e)


func highlight_node(node_id: String, on: bool) -> void:
	if _node_views.has(node_id):
		_node_views[node_id].set_highlight(on)


func clear_highlights() -> void:
	for nv in _node_views.values():
		nv.set_highlight(false)


func get_pieces_root() -> Node2D:
	return _pieces_root


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom_at(mb.position, 1.1)
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom_at(mb.position, 1.0 / 1.1)
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			# Left-press on empty canvas (NodeView consumes the press when over a
			# node) starts a potential drag-to-pan; if the mouse moves past the
			# threshold before release, we pan, otherwise we treat it as a click.
			if mb.pressed:
				_mouse_down = true
				_panning = false
				_press_pos = mb.position
			else:
				var was_panning := _panning
				_mouse_down = false
				_panning = false
				if not was_panning and allow_canvas_click:
					canvas_clicked.emit(_camera.get_global_mouse_position())
				if was_panning:
					get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and _mouse_down:
		var mm := event as InputEventMouseMotion
		if not _panning and mm.position.distance_to(_press_pos) >= _DRAG_THRESHOLD:
			_panning = true
		if _panning:
			_camera.position -= mm.relative / _camera.zoom.x
			get_viewport().set_input_as_handled()


func _zoom_at(_screen_pos: Vector2, factor: float) -> void:
	var before: Vector2 = _camera.get_global_mouse_position()
	var z: float = clamp(_camera.zoom.x * factor, min_zoom, max_zoom)
	_camera.zoom = Vector2(z, z)
	var after: Vector2 = _camera.get_global_mouse_position()
	_camera.position += before - after


func _on_node_clicked(node_id: String) -> void:
	node_clicked.emit(node_id)


func _on_node_hovered(node_id: String) -> void:
	node_hovered.emit(node_id)


func _on_node_unhovered(node_id: String) -> void:
	node_unhovered.emit(node_id)


func center_on(world_pos: Vector2) -> void:
	_camera.position = world_pos


func get_camera() -> Camera2D:
	return _camera


# Sets the camera zoom + position so the entire map fits the current viewport,
# with a small margin. Clamped by min_zoom/max_zoom. No-op if the map has no
# nodes or the viewport hasn't been sized yet (deferred to next frame).
func fit_view_to_map(padding: float = 1.1) -> void:
	if _map == null or _map.nodes.is_empty() or _camera == null:
		return
	var vp: Vector2 = get_viewport_rect().size
	if vp.x <= 0.0 or vp.y <= 0.0:
		call_deferred("fit_view_to_map", padding)
		return
	var min_p: Vector2 = _map.nodes[0].position
	var max_p: Vector2 = min_p
	for n in _map.nodes:
		var p: Vector2 = n.position
		min_p.x = min(min_p.x, p.x)
		min_p.y = min(min_p.y, p.y)
		max_p.x = max(max_p.x, p.x)
		max_p.y = max(max_p.y, p.y)
	var span: Vector2 = max_p - min_p
	if span.x <= 0.0:
		span.x = 1.0
	if span.y <= 0.0:
		span.y = 1.0
	var z: float = min(vp.x / (span.x * padding), vp.y / (span.y * padding))
	z = clamp(z, min_zoom, max_zoom)
	_camera.zoom = Vector2(z, z)
	_camera.position = (min_p + max_p) * 0.5
