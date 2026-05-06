class_name MapEditor extends Node2D

## In-engine map authoring scene. Offline (no server connection).
##
## Modes: Select | Place Node | Connect Edges | Background
## File ops: New / Open / Save
##
## Layout: a full-screen MapView underneath, with a CanvasLayer overlay for UI.

enum Tool { SELECT, PLACE_NODE, CONNECT_EDGES, BACKGROUND }

const DEFAULT_MAPS_DIR := "res://data/maps"
const USER_MAPS_DIR := "user://maps"

@onready var _map_view: MapView = $MapView
@onready var _ui: CanvasLayer = $UI
@onready var _tool_label: Label = $UI/Toolbar/Margin/HBox/ToolLabel
@onready var _select_btn: Button = $UI/Toolbar/Margin/HBox/SelectBtn
@onready var _place_btn: Button = $UI/Toolbar/Margin/HBox/PlaceBtn
@onready var _connect_btn: Button = $UI/Toolbar/Margin/HBox/ConnectBtn
@onready var _background_btn: Button = $UI/Toolbar/Margin/HBox/BackgroundBtn
@onready var _new_btn: Button = $UI/Toolbar/Margin/HBox/NewBtn
@onready var _open_btn: Button = $UI/Toolbar/Margin/HBox/OpenBtn
@onready var _save_btn: Button = $UI/Toolbar/Margin/HBox/SaveBtn
@onready var _undo_btn: Button = $UI/Toolbar/Margin/HBox/UndoBtn
@onready var _redo_btn: Button = $UI/Toolbar/Margin/HBox/RedoBtn
@onready var _back_btn: Button = $UI/Toolbar/Margin/HBox/BackBtn

@onready var _inspector: PanelContainer = $UI/Inspector
@onready var _inspector_box: VBoxContainer = $UI/Inspector/Margin/VBox

@onready var _status: Label = $UI/Status

var _state: EditorState
var _tool: int = Tool.SELECT
var _connect_first: String = ""
var _current_path: String = ""


func _ready() -> void:
	$UI/Toolbar.theme = AppTheme.MAIN
	_inspector.theme = AppTheme.MAIN
	ButtonFx.attach_recursive($UI/Toolbar)
	_state = EditorState.new()
	_state.map.key = "untitled"
	_state.map.display_name = "Untitled Map"

	_map_view.allow_canvas_click = true
	_map_view.allow_node_drag = true
	_map_view.show_background = true
	_map_view.set_map(_state.map)
	_map_view.node_clicked.connect(_on_node_clicked)
	_map_view.canvas_clicked.connect(_on_canvas_clicked)
	_map_view.node_drag_ended.connect(_on_node_drag_ended)
	_map_view.edge_clicked.connect(_on_edge_clicked)
	_map_view.edge_handle_drag_ended.connect(_on_edge_handle_drag_ended)
	_map_view.background_drag_ended.connect(_on_background_drag_ended)
	_map_view.background_resize_ended.connect(_on_background_resize_ended)

	_select_btn.pressed.connect(func(): _set_tool(Tool.SELECT))
	_place_btn.pressed.connect(func(): _set_tool(Tool.PLACE_NODE))
	_connect_btn.pressed.connect(func(): _set_tool(Tool.CONNECT_EDGES))
	_background_btn.pressed.connect(func(): _set_tool(Tool.BACKGROUND))
	_new_btn.pressed.connect(_on_new)
	_open_btn.pressed.connect(_on_open)
	_save_btn.pressed.connect(_on_save)
	_undo_btn.pressed.connect(_on_undo)
	_redo_btn.pressed.connect(_on_redo)
	_back_btn.pressed.connect(func():
		Transitions.go("res://scenes/menu/main_menu.tscn"))

	_set_tool(Tool.SELECT)
	_refresh_inspector()
	_set_status("New map. Select a tool to start.")


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var k := event as InputEventKey
		if k.ctrl_pressed and k.keycode == KEY_Z and not k.shift_pressed:
			_on_undo()
		elif k.ctrl_pressed and (k.keycode == KEY_Y or (k.keycode == KEY_Z and k.shift_pressed)):
			_on_redo()
		elif k.keycode == KEY_1:
			_set_tool(Tool.SELECT)
		elif k.keycode == KEY_2:
			_set_tool(Tool.PLACE_NODE)
		elif k.keycode == KEY_3:
			_set_tool(Tool.CONNECT_EDGES)
		elif k.keycode == KEY_4:
			_set_tool(Tool.BACKGROUND)
		elif k.keycode == KEY_DELETE or k.keycode == KEY_BACKSPACE:
			# Inspector text fields receive the key first via gui_input, so this
			# only fires when the canvas has focus — safe to delete.
			if _state.selected_node_id != "":
				_delete_selected_node()
			elif _state.selected_edge_index != -1:
				_delete_selected_edge()
			elif _tool == Tool.BACKGROUND and _state.map.has_background():
				_clear_background()


func _set_tool(t: int) -> void:
	_tool = t
	_connect_first = ""
	_map_view.clear_highlights()
	match t:
		Tool.SELECT: _tool_label.text = "Tool: Select"
		Tool.PLACE_NODE: _tool_label.text = "Tool: Place Node"
		Tool.CONNECT_EDGES: _tool_label.text = "Tool: Connect Edges"
		Tool.BACKGROUND: _tool_label.text = "Tool: Background"
	_select_btn.button_pressed = (t == Tool.SELECT)
	_place_btn.button_pressed = (t == Tool.PLACE_NODE)
	_connect_btn.button_pressed = (t == Tool.CONNECT_EDGES)
	_background_btn.button_pressed = (t == Tool.BACKGROUND)
	# Background-edit mode flips MapView's hit-test priorities so the user can
	# grab the image directly. Switching away clears any node/edge selection
	# state in the inspector.
	_map_view.allow_background_edit = (t == Tool.BACKGROUND)
	_map_view.set_background_handles_visible(t == Tool.BACKGROUND)
	if t == Tool.BACKGROUND:
		_state.selected_node_id = ""
		_state.selected_edge_index = -1
		_map_view.set_selected_edge(-1)
	_refresh_inspector()


func _on_node_clicked(node_id: String) -> void:
	match _tool:
		Tool.SELECT:
			_state.selected_node_id = node_id
			_state.selected_edge_index = -1
			_map_view.set_selected_edge(-1)
			_map_view.clear_highlights()
			_map_view.highlight_node(node_id, true)
			_refresh_inspector()
		Tool.CONNECT_EDGES:
			if _connect_first == "":
				_connect_first = node_id
				_map_view.clear_highlights()
				_map_view.highlight_node(node_id, true)
				_set_status("Click a second node to connect.")
			else:
				if node_id == _connect_first:
					_connect_first = ""
					_map_view.clear_highlights()
					_set_status("Cancelled: cannot connect a node to itself.")
					return
				if _state.map.has_edge_between(_connect_first, node_id):
					_set_status("Edge already exists.")
					_connect_first = ""
					_map_view.clear_highlights()
					return
				_create_edge(_connect_first, node_id)
				_connect_first = ""
				_map_view.clear_highlights()


func _on_node_drag_ended(node_id: String, from_pos: Vector2, to_pos: Vector2) -> void:
	if from_pos == to_pos:
		return
	_state.push_undo(
		func(): _apply_node_position(node_id, from_pos),
		func(): _apply_node_position(node_id, to_pos))
	if _state.selected_node_id == node_id:
		_refresh_inspector()
	_set_status("Moved node %s to (%d, %d)." % [node_id, int(to_pos.x), int(to_pos.y)])


func _apply_node_position(node_id: String, pos: Vector2) -> void:
	var n := _state.map.find_node(node_id)
	if n == null:
		return
	n.position = pos
	_map_view.refresh_node(node_id)
	_map_view.refresh_edges()
	if _state.selected_node_id == node_id:
		_refresh_inspector()


func _on_canvas_clicked(world_pos: Vector2) -> void:
	if _tool == Tool.PLACE_NODE:
		_create_node(world_pos)
	elif _tool == Tool.SELECT:
		_state.selected_node_id = ""
		_state.selected_edge_index = -1
		_map_view.set_selected_edge(-1)
		_map_view.clear_highlights()
		_refresh_inspector()


func _on_edge_clicked(edge_index: int) -> void:
	if _tool != Tool.SELECT:
		return
	_state.selected_node_id = ""
	_state.selected_edge_index = edge_index
	_map_view.clear_highlights()
	_map_view.set_selected_edge(edge_index)
	_refresh_inspector()


func _on_edge_handle_drag_ended(edge_index: int, handle_index: int, from_pos: Vector2, to_pos: Vector2) -> void:
	if from_pos == to_pos:
		return
	_state.push_undo(
		func(): _apply_edge_handle_position(edge_index, handle_index, from_pos),
		func(): _apply_edge_handle_position(edge_index, handle_index, to_pos))
	if _state.selected_edge_index == edge_index:
		_refresh_inspector()
	_set_status("Moved curve handle to (%d, %d)." % [int(to_pos.x), int(to_pos.y)])


func _apply_edge_handle_position(edge_index: int, handle_index: int, pos: Vector2) -> void:
	if edge_index < 0 or edge_index >= _state.map.edges.size():
		return
	var e: MapEdge = _state.map.edges[edge_index]
	if handle_index < 0 or handle_index >= e.control_points.size():
		return
	e.control_points[handle_index] = pos
	_map_view.refresh_edges()
	if _state.selected_edge_index == edge_index:
		_refresh_inspector()


func _create_node(pos: Vector2) -> void:
	var n := MapNode.new()
	n.id = _state.generate_node_id()
	n.position = pos
	_state.map.nodes.append(n)
	_map_view._add_node_view(n)
	var node_id := n.id
	_state.push_undo(
		func(): _undo_create_node(node_id),
		func(): _redo_create_node(n))
	_set_status("Added node %s at (%d, %d)." % [n.id, int(pos.x), int(pos.y)])


func _undo_create_node(node_id: String) -> void:
	_map_view.remove_node(node_id)
	_refresh_inspector()


func _redo_create_node(n: MapNode) -> void:
	_state.map.nodes.append(n)
	_map_view._add_node_view(n)


func _create_edge(a_id: String, b_id: String) -> void:
	var e := MapEdge.new()
	e.node_a_id = a_id
	e.node_b_id = b_id
	_state.map.edges.append(e)
	_map_view._add_edge_view(e)
	_state.push_undo(
		func(): _undo_create_edge(a_id, b_id),
		func(): _redo_create_edge(e))
	_set_status("Connected %s ↔ %s." % [a_id, b_id])


func _undo_create_edge(a_id: String, b_id: String) -> void:
	for i in range(_state.map.edges.size() - 1, -1, -1):
		if _state.map.edges[i].connects(a_id, b_id):
			_state.map.edges.remove_at(i)
			break
	_map_view.refresh_edges()


func _redo_create_edge(e: MapEdge) -> void:
	_state.map.edges.append(e)
	_map_view._add_edge_view(e)


func _on_undo() -> void:
	_state.undo()
	_refresh_inspector()


func _on_redo() -> void:
	_state.redo()
	_refresh_inspector()


func _refresh_inspector() -> void:
	for child in _inspector_box.get_children():
		child.queue_free()

	if _tool == Tool.BACKGROUND:
		_build_background_inspector()
		return
	if _state.selected_edge_index != -1:
		_build_edge_inspector()
		return
	if _state.selected_node_id != "":
		_build_node_inspector()
		return

	var title := Label.new()
	title.add_theme_font_size_override("font_size", 16)
	title.text = "Map: " + _state.map.display_name
	_inspector_box.add_child(title)
	_inspector_box.add_child(_make_label("Nodes: %d" % _state.map.nodes.size()))
	_inspector_box.add_child(_make_label("Edges: %d" % _state.map.edges.size()))
	_inspector_box.add_child(_make_label("Path: %s" % (_current_path if _current_path != "" else "(unsaved)")))

	var name_field := LineEdit.new()
	name_field.placeholder_text = "Display name"
	name_field.text = _state.map.display_name
	name_field.text_submitted.connect(func(t: String):
		_state.map.display_name = t
		_set_status("Name set."))
	_inspector_box.add_child(_make_label("Display name:"))
	_inspector_box.add_child(name_field)

	var key_field := LineEdit.new()
	key_field.placeholder_text = "Map key (e.g. map_01)"
	key_field.text = _state.map.key
	key_field.text_submitted.connect(func(t: String):
		_state.map.key = t
		_set_status("Key set."))
	_inspector_box.add_child(_make_label("Key:"))
	_inspector_box.add_child(key_field)


func _build_node_inspector() -> void:
	var title := Label.new()
	title.add_theme_font_size_override("font_size", 16)

	var n := _state.map.find_node(_state.selected_node_id)
	if n == null:
		_state.selected_node_id = ""
		_refresh_inspector()
		return

	title.text = "Node " + n.id
	_inspector_box.add_child(title)

	var x_spin := SpinBox.new()
	x_spin.min_value = -10000
	x_spin.max_value = 10000
	x_spin.step = 1
	x_spin.value = n.position.x
	x_spin.value_changed.connect(func(v: float):
		n.position.x = v
		_map_view.refresh_node(n.id)
		_map_view.refresh_edges())
	_inspector_box.add_child(_make_label("X:"))
	_inspector_box.add_child(x_spin)

	var y_spin := SpinBox.new()
	y_spin.min_value = -10000
	y_spin.max_value = 10000
	y_spin.step = 1
	y_spin.value = n.position.y
	y_spin.value_changed.connect(func(v: float):
		n.position.y = v
		_map_view.refresh_node(n.id)
		_map_view.refresh_edges())
	_inspector_box.add_child(_make_label("Y:"))
	_inspector_box.add_child(y_spin)

	for line_type in ["short", "medium", "long"]:
		var cb := CheckBox.new()
		cb.text = "is_" + line_type
		cb.button_pressed = _line_type_value(n, line_type)
		cb.toggled.connect(func(on: bool, lt: String = line_type):
			_set_line_type(n, lt, on)
			_map_view.refresh_node(n.id)
			_map_view.refresh_edges())
		_inspector_box.add_child(cb)

	var del_btn := Button.new()
	del_btn.text = "Delete node (Del)"
	del_btn.pressed.connect(_delete_selected_node)
	_inspector_box.add_child(del_btn)


func _build_edge_inspector() -> void:
	var idx: int = _state.selected_edge_index
	if idx < 0 or idx >= _state.map.edges.size():
		_state.selected_edge_index = -1
		_map_view.set_selected_edge(-1)
		_refresh_inspector()
		return
	var e: MapEdge = _state.map.edges[idx]

	var title := Label.new()
	title.add_theme_font_size_override("font_size", 16)
	title.text = "Edge"
	_inspector_box.add_child(title)
	_inspector_box.add_child(_make_label("From: %s" % e.node_a_id))
	_inspector_box.add_child(_make_label("To:   %s" % e.node_b_id))

	var curve_cb := CheckBox.new()
	curve_cb.text = "Curve (bezier)"
	curve_cb.button_pressed = e.is_bezier
	curve_cb.toggled.connect(func(on: bool):
		_set_edge_curve(idx, on))
	_inspector_box.add_child(curve_cb)

	if e.is_bezier:
		_inspector_box.add_child(_make_label("Drag the yellow handle on the curve to reshape, or:"))
		for cp_idx in e.control_points.size():
			var cp: Vector2 = e.control_points[cp_idx]
			_inspector_box.add_child(_make_label("Control %d:" % cp_idx))
			# SpinBox edits update data + canvas in place; the inspector
			# itself is NOT refreshed (that would destroy the SpinBox the
			# user is currently editing). Per-edit undo is intentionally
			# skipped to match the node X/Y inspector pattern.
			var cx := SpinBox.new()
			cx.min_value = -100000
			cx.max_value = 100000
			cx.step = 1
			cx.value = cp.x
			cx.value_changed.connect(func(v: float, ci: int = cp_idx):
				var ee: MapEdge = _state.map.edges[idx]
				ee.control_points[ci] = Vector2(v, ee.control_points[ci].y)
				_map_view.refresh_edges())
			_inspector_box.add_child(cx)
			var cy := SpinBox.new()
			cy.min_value = -100000
			cy.max_value = 100000
			cy.step = 1
			cy.value = cp.y
			cy.value_changed.connect(func(v: float, ci: int = cp_idx):
				var ee: MapEdge = _state.map.edges[idx]
				ee.control_points[ci] = Vector2(ee.control_points[ci].x, v)
				_map_view.refresh_edges())
			_inspector_box.add_child(cy)

	var del_btn := Button.new()
	del_btn.text = "Delete edge (Del)"
	del_btn.pressed.connect(_delete_selected_edge)
	_inspector_box.add_child(del_btn)


func _build_background_inspector() -> void:
	var title := Label.new()
	title.add_theme_font_size_override("font_size", 16)
	title.text = "Background image"
	_inspector_box.add_child(title)

	if not _state.map.has_background():
		_inspector_box.add_child(_make_label("No background set."))
		var pick_btn := Button.new()
		pick_btn.text = "Choose Image…"
		pick_btn.pressed.connect(_choose_background_image)
		_inspector_box.add_child(pick_btn)
		_inspector_box.add_child(_make_label("Tip: corners resize (aspect-locked); body translates."))
		return

	_inspector_box.add_child(_make_label("Format: %s" % _state.map.background_image_format))
	_inspector_box.add_child(_make_label("Bytes:  %d" % _state.map.background_image_data.size()))

	var replace_btn := Button.new()
	replace_btn.text = "Replace Image…"
	replace_btn.pressed.connect(_choose_background_image)
	_inspector_box.add_child(replace_btn)

	var bg_pos: Vector2 = _state.map.background_position
	var bg_size: Vector2 = _state.map.background_size
	# Aspect ratio is locked: editing one size dimension derives the other so
	# the SpinBoxes match the canvas drag behavior.
	var aspect: float = (bg_size.x / bg_size.y) if bg_size.y > 0.0 else 1.0

	var px := _make_spin(-100000, 100000, 1, bg_pos.x)
	px.value_changed.connect(func(v: float):
		_state.map.background_position.x = v
		_map_view.refresh_background())
	_inspector_box.add_child(_make_label("X:"))
	_inspector_box.add_child(px)

	var py := _make_spin(-100000, 100000, 1, bg_pos.y)
	py.value_changed.connect(func(v: float):
		_state.map.background_position.y = v
		_map_view.refresh_background())
	_inspector_box.add_child(_make_label("Y:"))
	_inspector_box.add_child(py)

	# Width/height edits are aspect-locked: setting one updates the other in
	# the data model + canvas. The other SpinBox isn't reflected back here to
	# avoid clobbering whichever field the user is currently editing — the
	# next inspector refresh (drag end / undo / tool switch) catches up.
	var sw := _make_spin(_BG_INSPECTOR_MIN, 100000, 1, bg_size.x)
	sw.value_changed.connect(func(v: float):
		var h: float = v / max(aspect, 0.0001)
		_state.map.background_size = Vector2(v, h)
		_map_view.refresh_background())
	_inspector_box.add_child(_make_label("Width:"))
	_inspector_box.add_child(sw)

	var sh := _make_spin(_BG_INSPECTOR_MIN, 100000, 1, bg_size.y)
	sh.value_changed.connect(func(v: float):
		var w: float = v * aspect
		_state.map.background_size = Vector2(w, v)
		_map_view.refresh_background())
	_inspector_box.add_child(_make_label("Height:"))
	_inspector_box.add_child(sh)

	_inspector_box.add_child(_make_label("Drag image to move; drag a corner to resize."))

	var del_btn := Button.new()
	del_btn.text = "Remove Background (Del)"
	del_btn.pressed.connect(_clear_background)
	_inspector_box.add_child(del_btn)


static func _make_spin(min_v: float, max_v: float, step: float, value: float) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = min_v
	s.max_value = max_v
	s.step = step
	s.value = value
	return s


const _BG_INSPECTOR_MIN: float = 16.0


func _choose_background_image() -> void:
	var dlg := FileDialog.new()
	dlg.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dlg.access = FileDialog.ACCESS_FILESYSTEM
	dlg.add_filter("*.png,*.jpg,*.jpeg,*.webp ; Image")
	dlg.current_dir = ProjectSettings.globalize_path(DEFAULT_MAPS_DIR)
	dlg.file_selected.connect(func(path: String):
		_load_background_image_from_path(path)
		dlg.queue_free())
	add_child(dlg)
	dlg.popup_centered_ratio(0.7)


func _load_background_image_from_path(path: String) -> void:
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		_set_status("Image load failed: empty or unreadable file.")
		return
	var fmt: String = _format_from_path(path)
	if fmt == "":
		_set_status("Unsupported image format: %s" % path.get_extension())
		return
	var img := Image.new()
	var err: int = ERR_INVALID_DATA
	match fmt:
		"png": err = img.load_png_from_buffer(bytes)
		"jpg": err = img.load_jpg_from_buffer(bytes)
		"webp": err = img.load_webp_from_buffer(bytes)
	if err != OK:
		_set_status("Image decode failed (err %d)." % err)
		return
	# Default size: native pixel size. Default position: center the image at
	# the current camera target so it lands somewhere visible.
	var native: Vector2 = Vector2(img.get_width(), img.get_height())
	if native.x <= 0.0 or native.y <= 0.0:
		_set_status("Image has no pixels.")
		return
	var center: Vector2 = _map_view.get_camera().position
	var new_pos: Vector2 = center - native * 0.5
	var prev := _capture_background_state()
	var next: Dictionary = {
		"data": bytes,
		"format": fmt,
		"position": new_pos,
		"size": native,
	}
	_apply_background_state(next)
	_state.push_undo(
		func(): _apply_background_state(prev),
		func(): _apply_background_state(next))
	_set_status("Loaded background %s (%dx%d)." % [path.get_file(), int(native.x), int(native.y)])


static func _format_from_path(path: String) -> String:
	var ext: String = path.get_extension().to_lower()
	if ext == "png": return "png"
	if ext == "jpg" or ext == "jpeg": return "jpg"
	if ext == "webp": return "webp"
	return ""


func _capture_background_state() -> Dictionary:
	return {
		"data": _state.map.background_image_data,
		"format": _state.map.background_image_format,
		"position": _state.map.background_position,
		"size": _state.map.background_size,
	}


func _apply_background_state(s: Dictionary) -> void:
	_state.map.background_image_data = s.get("data", PackedByteArray())
	_state.map.background_image_format = String(s.get("format", ""))
	_state.map.background_position = s.get("position", Vector2.ZERO)
	_state.map.background_size = s.get("size", Vector2.ZERO)
	_map_view.refresh_background()
	if _tool == Tool.BACKGROUND:
		_refresh_inspector()


func _clear_background() -> void:
	if not _state.map.has_background():
		return
	var prev := _capture_background_state()
	var empty: Dictionary = {
		"data": PackedByteArray(),
		"format": "",
		"position": Vector2.ZERO,
		"size": Vector2.ZERO,
	}
	_apply_background_state(empty)
	_state.push_undo(
		func(): _apply_background_state(prev),
		func(): _apply_background_state(empty))
	_set_status("Removed background.")


func _on_background_drag_ended(from_rect: Rect2, to_rect: Rect2) -> void:
	if from_rect == to_rect:
		return
	_state.push_undo(
		func(): _apply_background_rect(from_rect),
		func(): _apply_background_rect(to_rect))
	_refresh_inspector()
	_set_status("Moved background to (%d, %d)." % [int(to_rect.position.x), int(to_rect.position.y)])


func _on_background_resize_ended(from_rect: Rect2, to_rect: Rect2) -> void:
	if from_rect == to_rect:
		return
	_state.push_undo(
		func(): _apply_background_rect(from_rect),
		func(): _apply_background_rect(to_rect))
	_refresh_inspector()
	_set_status("Resized background to %dx%d." % [int(to_rect.size.x), int(to_rect.size.y)])


func _apply_background_rect(r: Rect2) -> void:
	_state.map.background_position = r.position
	_state.map.background_size = r.size
	_map_view.refresh_background()
	if _tool == Tool.BACKGROUND:
		_refresh_inspector()


func _set_edge_curve(idx: int, on: bool) -> void:
	if idx < 0 or idx >= _state.map.edges.size():
		return
	var e: MapEdge = _state.map.edges[idx]
	var prev_is_bezier: bool = e.is_bezier
	var prev_cps: PackedVector2Array = e.control_points.duplicate()
	if on:
		e.is_bezier = true
		# Seed a single control point at the midpoint with a perpendicular
		# offset so the curve is immediately visible. If control points
		# already exist (e.g. user re-toggled), keep them.
		if e.control_points.size() == 0:
			var a := _state.map.find_node(e.node_a_id)
			var b := _state.map.find_node(e.node_b_id)
			if a != null and b != null:
				var mid: Vector2 = (a.position + b.position) * 0.5
				var dir: Vector2 = (b.position - a.position).normalized()
				var perp: Vector2 = Vector2(-dir.y, dir.x)
				var seg_len: float = a.position.distance_to(b.position)
				e.control_points = PackedVector2Array([mid + perp * max(seg_len * 0.25, 80.0)])
	else:
		e.is_bezier = false
		e.control_points = PackedVector2Array()
	_map_view.refresh_edges()
	_state.push_undo(
		func(): _restore_edge_curve(idx, prev_is_bezier, prev_cps),
		func(): _restore_edge_curve(idx, e.is_bezier, e.control_points.duplicate()))
	_refresh_inspector()
	_set_status("Curve %s for edge." % ("on" if on else "off"))


func _restore_edge_curve(idx: int, is_bezier: bool, cps: PackedVector2Array) -> void:
	if idx < 0 or idx >= _state.map.edges.size():
		return
	var e: MapEdge = _state.map.edges[idx]
	e.is_bezier = is_bezier
	e.control_points = cps.duplicate()
	_map_view.refresh_edges()
	if _state.selected_edge_index == idx:
		_refresh_inspector()


func _delete_selected_edge() -> void:
	var idx: int = _state.selected_edge_index
	if idx < 0 or idx >= _state.map.edges.size():
		return
	var e: MapEdge = _state.map.edges[idx]
	# Snapshot for undo. MapEdge is a Resource, but the editor only mutates
	# is_bezier / control_points + endpoints; a shallow ref is fine here
	# because nothing else holds onto the same instance.
	var copy := e
	_state.map.edges.remove_at(idx)
	_state.selected_edge_index = -1
	_map_view.set_selected_edge(-1)
	_map_view.refresh_edges()
	_state.push_undo(
		func(): _undo_delete_edge(copy, idx),
		func():
			_state.map.edges.remove_at(idx)
			_map_view.refresh_edges())
	_refresh_inspector()
	_set_status("Deleted edge.")


func _undo_delete_edge(e: MapEdge, idx: int) -> void:
	# Reinsert at the same index so subsequent undos that reference indices
	# stay consistent.
	var clamped: int = clamp(idx, 0, _state.map.edges.size())
	_state.map.edges.insert(clamped, e)
	_map_view.refresh_edges()


func _delete_selected_node() -> void:
	var node_id := _state.selected_node_id
	if node_id == "":
		return
	var n := _state.map.find_node(node_id)
	if n == null:
		return
	var copy := n.duplicate_node()
	var incident: Array = []
	for e in _state.map.edges:
		if e.has_node_id(node_id):
			incident.append(e)
	_map_view.remove_node(node_id)
	_state.selected_node_id = ""
	_state.push_undo(
		func(): _undo_delete_node(copy, incident),
		func(): _map_view.remove_node(node_id))
	_refresh_inspector()
	_set_status("Deleted node %s." % node_id)


func _undo_delete_node(n: MapNode, incident: Array) -> void:
	_state.map.nodes.append(n)
	_map_view._add_node_view(n)
	for e in incident:
		_state.map.edges.append(e)
		_map_view._add_edge_view(e)


func _line_type_value(n: MapNode, lt: String) -> bool:
	match lt:
		"short": return n.is_short
		"medium": return n.is_medium
		"long": return n.is_long
	return false


func _set_line_type(n: MapNode, lt: String, on: bool) -> void:
	match lt:
		"short": n.is_short = on
		"medium": n.is_medium = on
		"long": n.is_long = on


static func _make_label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	return l


func _on_new() -> void:
	_state = EditorState.new()
	_state.map.key = "untitled"
	_state.map.display_name = "Untitled Map"
	_current_path = ""
	_map_view.set_map(_state.map)
	_refresh_inspector()
	_set_status("New map.")


func _on_open() -> void:
	var dlg := FileDialog.new()
	dlg.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	# ACCESS_FILESYSTEM (not RESOURCES) so the dialog can browse outside the
	# project too — useful when pulling in a JSON map a teammate emailed you.
	# Default still points at res://data/maps/, where the canonical maps live.
	dlg.access = FileDialog.ACCESS_FILESYSTEM
	dlg.add_filter("*.json,*.tres ; Map (JSON or .tres)")
	dlg.add_filter("*.json ; Map JSON")
	dlg.add_filter("*.tres ; Map resource")
	dlg.current_dir = ProjectSettings.globalize_path(DEFAULT_MAPS_DIR)
	dlg.file_selected.connect(func(path: String):
		var m: GameMap = null
		if path.to_lower().ends_with(".json"):
			m = MapIO.load_json(path)
		else:
			m = MapIO.load_resource(path)
		if m == null:
			_set_status("Load failed: %s" % path)
		else:
			_state = EditorState.new(m)
			_current_path = path
			_map_view.set_map(_state.map)
			_map_view.fit_view_to_map()
			_refresh_inspector()
			_set_status("Loaded %s" % path)
		dlg.queue_free())
	add_child(dlg)
	dlg.popup_centered_ratio(0.7)


func _on_save() -> void:
	var dlg := FileDialog.new()
	dlg.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	# ACCESS_FILESYSTEM (not ACCESS_USERDATA) so the user can write anywhere
	# on disk — including res://data/maps/, where the lobby loads maps from
	# at startup. Default to data/maps/ to make the canonical path one click.
	dlg.access = FileDialog.ACCESS_FILESYSTEM
	dlg.add_filter("*.json ; Map JSON")
	dlg.current_dir = ProjectSettings.globalize_path(DEFAULT_MAPS_DIR)
	dlg.current_file = (_state.map.key if _state.map.key != "" else "untitled") + ".json"
	dlg.file_selected.connect(func(path: String):
		var err := MapIO.save_json(_state.map, path)
		if err == OK:
			_set_status("Saved %s" % path)
		else:
			_set_status("Save failed (err %d)" % err)
		dlg.queue_free())
	add_child(dlg)
	dlg.popup_centered_ratio(0.7)


func _set_status(text: String) -> void:
	_status.text = text
