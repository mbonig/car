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
signal edge_clicked(edge_index: int)
# Editor only (gated by allow_node_drag). Fires once when the user finishes a
# click+drag of a node, with the start and end positions, so the editor can
# record an undo step. Position updates during the drag happen live on the
# MapNode/NodeView already.
signal node_drag_ended(node_id: String, from_pos: Vector2, to_pos: Vector2)
# Same shape as node_drag_ended but for a bezier control-point handle on the
# currently selected edge. The MapEdge.control_points entry has already been
# updated to to_pos; from_pos is the position at press time.
signal edge_handle_drag_ended(edge_index: int, handle_index: int, from_pos: Vector2, to_pos: Vector2)

const NodeViewScene := preload("res://scenes/game/node_view.tscn")
const EdgeViewScene := preload("res://scenes/game/edge_view.tscn")

@export var min_zoom: float = 0.05
@export var max_zoom: float = 3.0
@export var allow_canvas_click: bool = false
# When true, pressing on a node and dragging moves that node. When false (game
# board), a press-on-node is a click-only interaction and motion is ignored
# (no pan, no drag) until release.
@export var allow_node_drag: bool = false

const _DRAG_THRESHOLD: float = 4.0
# How close (in world units) the cursor must be to an edge polyline for a
# press to count as an edge click. Edges render at width 6, so this is a
# fairly generous halo.
const _EDGE_HIT_THRESHOLD: float = 12.0

var _map: GameMap = null
var _camera: Camera2D
var _edges_root: Node2D
var _nodes_root: Node2D
var _pieces_root: Node2D
var _node_views: Dictionary = {} # node_id -> NodeView
var _edge_views: Array = []
var _selected_edge_index: int = -1
var _mouse_down: bool = false
var _panning: bool = false
var _press_pos: Vector2
# Set on left-press to whatever the cursor is over, mutually exclusive:
#   - _press_node_id != ""             → press on a node
#   - _press_handle_edge_index != -1   → press on a control handle of selected edge
#   - _press_edge_index != -1          → press on an edge body
#   - all three sentinels              → press on empty canvas
# Drives the click/pan/drag-node/drag-handle decision in motion + release.
var _press_node_id: String = ""
var _press_node_origin: Vector2
var _dragging_node: bool = false
var _press_edge_index: int = -1
var _press_handle_edge_index: int = -1
var _press_handle_index: int = -1
var _press_handle_origin: Vector2
var _dragging_handle: bool = false


func _ready() -> void:
	_camera = $Camera2D
	_edges_root = $Edges
	_nodes_root = $Nodes
	_pieces_root = $Pieces
	_camera.make_current()


func set_map(m: GameMap) -> void:
	_map = m
	_selected_edge_index = -1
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
	# Click/drag are routed through MapView's own _unhandled_input via
	# world-position hit-testing — see _node_id_at_world. NodeView only
	# surfaces hover here.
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
	# Preserve the selection visual through rebuilds — _edge_views is
	# index-aligned with _map.edges, so the same index stays meaningful.
	if _selected_edge_index >= 0 and _selected_edge_index < _edge_views.size():
		_edge_views[_selected_edge_index].set_selected(true)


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
			# A left-press is a candidate for one of:
			#   - click       (no motion past threshold) → *_clicked signal
			#   - drag-pan    (motion, press on empty canvas or edge body)
			#   - drag-node   (motion, press on a node,   allow_node_drag=true)
			#   - drag-handle (motion, press on a bezier handle of selected edge,
			#                  also gated on allow_node_drag)
			# Hit-test order at press: handle → node → edge → empty.
			if mb.pressed:
				_press_pos = mb.position
				_mouse_down = true
				_panning = false
				_dragging_node = false
				_dragging_handle = false
				_press_node_id = ""
				_press_edge_index = -1
				_press_handle_edge_index = -1
				_press_handle_index = -1
				var world: Vector2 = _camera.get_global_mouse_position()
				var handle: Vector2i = _handle_at_world(world)
				if handle.x != -1:
					_press_handle_edge_index = handle.x
					_press_handle_index = handle.y
					_press_handle_origin = _map.edges[handle.x].control_points[handle.y]
				else:
					_press_node_id = _node_id_at_world(world)
					if _press_node_id != "":
						_press_node_origin = _node_views[_press_node_id].position
					elif allow_canvas_click:
						_press_edge_index = _edge_index_at_world(world)
			else:
				var was_panning := _panning
				var was_dragging_node := _dragging_node
				var was_dragging_handle := _dragging_handle
				var was_pressed := _mouse_down
				var pressed_node := _press_node_id
				var pressed_edge := _press_edge_index
				var pressed_handle_edge := _press_handle_edge_index
				var pressed_handle_idx := _press_handle_index
				_mouse_down = false
				_panning = false
				_dragging_node = false
				_dragging_handle = false
				_press_node_id = ""
				_press_edge_index = -1
				_press_handle_edge_index = -1
				_press_handle_index = -1
				if was_dragging_handle:
					var to_pos: Vector2 = _map.edges[pressed_handle_edge].control_points[pressed_handle_idx]
					edge_handle_drag_ended.emit(pressed_handle_edge, pressed_handle_idx, _press_handle_origin, to_pos)
					get_viewport().set_input_as_handled()
				elif was_dragging_node:
					var nv: Node2D = _node_views.get(pressed_node)
					var to_pos2: Vector2 = nv.position if nv != null else _press_node_origin
					node_drag_ended.emit(pressed_node, _press_node_origin, to_pos2)
					get_viewport().set_input_as_handled()
				elif was_pressed and not was_panning:
					# Pressing a handle without dragging is a no-op — the edge
					# is already selected (that's how the handle came up).
					if pressed_node != "":
						node_clicked.emit(pressed_node)
					elif pressed_edge != -1:
						edge_clicked.emit(pressed_edge)
					elif pressed_handle_edge == -1 and allow_canvas_click:
						canvas_clicked.emit(_camera.get_global_mouse_position())
				if was_panning:
					get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and _mouse_down:
		var mm := event as InputEventMouseMotion
		if not _panning and not _dragging_node and not _dragging_handle and mm.position.distance_to(_press_pos) >= _DRAG_THRESHOLD:
			if _press_handle_edge_index != -1:
				# Handle drag is an editor-only interaction; gate it the same
				# way as node drag.
				if allow_node_drag:
					_dragging_handle = true
			elif _press_node_id != "":
				# Press started on a node: only the editor upgrades motion
				# into a node drag. In game mode we suppress both pan and
				# drag — a press on a node is a click-only interaction.
				if allow_node_drag:
					_dragging_node = true
			else:
				# Press on edge body or empty canvas → drag-pans.
				_panning = true
		if _dragging_handle:
			_map.edges[_press_handle_edge_index].control_points[_press_handle_index] = _camera.get_global_mouse_position()
			refresh_edges()
			get_viewport().set_input_as_handled()
		elif _dragging_node:
			var world: Vector2 = _camera.get_global_mouse_position()
			var n: MapNode = _map.find_node(_press_node_id) if _map != null else null
			var nv: Node2D = _node_views.get(_press_node_id)
			if n != null and nv != null:
				n.position = world
				nv.position = world
				refresh_edges()
			get_viewport().set_input_as_handled()
		elif _panning:
			_camera.position -= mm.relative / _camera.zoom.x
			get_viewport().set_input_as_handled()


# Returns the id of the topmost NodeView whose world position is within
# NodeView.HIT_RADIUS of `world_pos`, or "" if none. Iterates in reverse
# insertion order so the latest-added (visually on top) wins overlaps.
func _node_id_at_world(world_pos: Vector2) -> String:
	var ids: Array = _node_views.keys()
	for i in range(ids.size() - 1, -1, -1):
		var id: String = ids[i]
		var nv: Node2D = _node_views[id]
		if world_pos.distance_to(nv.position) <= NodeView.HIT_RADIUS:
			return id
	return ""


# Returns the index of the closest edge whose polyline (or straight segment)
# passes within _EDGE_HIT_THRESHOLD of `world_pos`, or -1 if none.
func _edge_index_at_world(world_pos: Vector2) -> int:
	if _map == null:
		return -1
	var best_idx: int = -1
	var best_dist: float = _EDGE_HIT_THRESHOLD
	for i in _map.edges.size():
		var e: MapEdge = _map.edges[i]
		var a: MapNode = _map.find_node(e.node_a_id)
		var b: MapNode = _map.find_node(e.node_b_id)
		if a == null or b == null:
			continue
		var d: float = INF
		if e.is_bezier and e.control_points.size() > 0:
			var poly: PackedVector2Array = GraphUtils.sample_edge_curve(e, a, b, 24)
			for j in poly.size() - 1:
				var seg: Vector2 = Geometry2D.get_closest_point_to_segment(world_pos, poly[j], poly[j + 1])
				d = min(d, world_pos.distance_to(seg))
		else:
			var seg2: Vector2 = Geometry2D.get_closest_point_to_segment(world_pos, a.position, b.position)
			d = world_pos.distance_to(seg2)
		if d < best_dist:
			best_dist = d
			best_idx = i
	return best_idx


# Hit-test the visible bezier handles. Only the currently selected edge has
# handles drawn, so only its control_points are candidates. Returns
# (edge_index, handle_index) on hit, or (-1, -1) on miss.
func _handle_at_world(world_pos: Vector2) -> Vector2i:
	if _selected_edge_index < 0 or _map == null or _selected_edge_index >= _map.edges.size():
		return Vector2i(-1, -1)
	var e: MapEdge = _map.edges[_selected_edge_index]
	for i in e.control_points.size():
		if world_pos.distance_to(e.control_points[i]) <= EdgeView.HANDLE_HIT_RADIUS:
			return Vector2i(_selected_edge_index, i)
	return Vector2i(-1, -1)


# Editor calls this to highlight the selected edge and surface its bezier
# control handles for hit-testing/dragging. Pass -1 to clear.
func set_selected_edge(idx: int) -> void:
	if _selected_edge_index == idx:
		return
	if _selected_edge_index >= 0 and _selected_edge_index < _edge_views.size():
		_edge_views[_selected_edge_index].set_selected(false)
	_selected_edge_index = idx
	if _selected_edge_index >= 0 and _selected_edge_index < _edge_views.size():
		_edge_views[_selected_edge_index].set_selected(true)


func get_selected_edge_index() -> int:
	return _selected_edge_index


func _zoom_at(_screen_pos: Vector2, factor: float) -> void:
	var before: Vector2 = _camera.get_global_mouse_position()
	var z: float = clamp(_camera.zoom.x * factor, min_zoom, max_zoom)
	_camera.zoom = Vector2(z, z)
	var after: Vector2 = _camera.get_global_mouse_position()
	_camera.position += before - after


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
