class_name MainMenu extends Control

const SAMPLE_MAP_PATH := "res://data/maps/map_01.json"
const EXPLAINER_MAP_PATH := "res://data/menu_explainer.json"

@onready var _online_btn: Button = $Center/Cols/ActionsCard/Actions/OnlineBtn
@onready var _quick_btn: Button = $Center/Cols/ActionsCard/Actions/QuickBtn
@onready var _editor_btn: Button = $Center/Cols/ActionsCard/Actions/EditorBtn
@onready var _quit_btn: Button = $Center/Cols/ActionsCard/Actions/QuitBtn
@onready var _name_label: Label = $Center/Cols/ActionsCard/Actions/Name
@onready var _host_input: LineEdit = $Center/Cols/ActionsCard/Actions/Host
@onready var _status: Label = $Center/Cols/ActionsCard/Actions/Status
@onready var _map_preview: SubViewportContainer = $Center/Cols/ExplainerCard/Explainer/MapPreview
@onready var _preview_map_view: MapView = $Center/Cols/ExplainerCard/Explainer/MapPreview/SubViewport/MapView
@onready var _legend: HBoxContainer = $Center/Cols/ExplainerCard/Explainer/Legend
@onready var _legend_long: ColorRect = $Center/Cols/ExplainerCard/Explainer/Legend/LongItem/Swatch
@onready var _legend_medium: ColorRect = $Center/Cols/ExplainerCard/Explainer/Legend/MediumItem/Swatch
@onready var _legend_short: ColorRect = $Center/Cols/ExplainerCard/Explainer/Legend/ShortItem/Swatch

var _connecting: bool = false
var _name_edit: LineEdit = null


func _ready() -> void:
	theme = AppTheme.MAIN
	ButtonFx.attach_recursive(self)
	_online_btn.pressed.connect(_on_online)
	_quick_btn.pressed.connect(_on_quick_game)
	_editor_btn.pressed.connect(_on_open_editor)
	_quit_btn.pressed.connect(func(): get_tree().quit())
	_refresh_name_label()
	# Make the name label click-to-edit (default Label.mouse_filter = IGNORE).
	_name_label.mouse_filter = Control.MOUSE_FILTER_STOP
	_name_label.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_name_label.tooltip_text = "Click to edit your name"
	_name_label.gui_input.connect(_on_name_clicked)
	# The server endpoint is build-time configured; players don't pick it.
	_host_input.visible = false
	ClientNet.connection_state_changed.connect(_on_conn_state)
	ClientNet.hello_acked.connect(_on_hello_acked)
	ClientNet.hello_rejected_signal.connect(_on_hello_rejected)
	_setup_explainer()


# Tint legend swatches from Const so they can never drift from the in-game
# palette, then load the small explainer map into the MapPreview SubViewport.
# If the map fails to load we hide the preview and legend entirely — the rest
# of the menu must keep working.
func _setup_explainer() -> void:
	_legend_long.color = Palette.PATH_LONG
	_legend_medium.color = Palette.PATH_MEDIUM
	_legend_short.color = Palette.PATH_SHORT
	var m: GameMap = MapIO.load_json(EXPLAINER_MAP_PATH)
	if m == null:
		push_warning("MainMenu: failed to load %s" % EXPLAINER_MAP_PATH)
		_map_preview.visible = false
		_legend.visible = false
		return
	_preview_map_view.set_map(m)
	# Defer fit until the SubViewport has a real size on the first frame.
	# Padding is inversely proportional to render size (fit_view_to_map divides
	# by it). 1.65 ≈ 1.15 / 0.7, shrinking the preview by ~30% so the outermost
	# node rings clear the SubViewport edges.
	_preview_map_view.call_deferred("fit_view_to_map", 1.65)


func _refresh_name_label() -> void:
	_name_label.text = "You: " + Username.username


func _on_name_clicked(event: InputEvent) -> void:
	if not (event is InputEventMouseButton):
		return
	var mb: InputEventMouseButton = event
	if not (mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT):
		return
	_begin_name_edit()


func _begin_name_edit() -> void:
	if _name_edit != null:
		return
	_name_edit = LineEdit.new()
	_name_edit.text = Username.username
	_name_edit.placeholder_text = "Your name"
	_name_edit.custom_minimum_size = Vector2(320, 0)
	_name_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_name_edit.text_submitted.connect(func(_t): _commit_name_edit())
	_name_edit.focus_exited.connect(_commit_name_edit)
	# Drop the LineEdit where the label sits and hide the label until we're done.
	var vbox: VBoxContainer = _name_label.get_parent()
	vbox.add_child(_name_edit)
	vbox.move_child(_name_edit, _name_label.get_index())
	_name_label.visible = false
	_name_edit.grab_focus()
	_name_edit.select_all()


func _commit_name_edit() -> void:
	if _name_edit == null:
		return
	var n: String = _name_edit.text.strip_edges()
	if n != "":
		Username.set_username(n)
	_refresh_name_label()
	_name_label.visible = true
	_name_edit.queue_free()
	_name_edit = null


func _on_online() -> void:
	if _connecting:
		return
	_connecting = true
	var host: String = Const.server_host()
	var port: int = Const.server_port()
	_status.text = "Connecting to %s:%d..." % [host, port]
	var err: int = ClientNet.connect_to_server(host, port)
	if err != OK:
		_status.text = "Connect failed (err %d)" % err
		_connecting = false


func _on_conn_state(state: String) -> void:
	match state:
		"connecting": _status.text = "Connecting..."
		"connected":
			_status.text = "Connected. Authenticating..."
			ClientNet.send_hello(Username.username)
		"disconnected":
			_status.text = "Disconnected."
			_connecting = false
		"error":
			_status.text = "Connection error."
			_connecting = false


func _on_hello_acked(_username: String) -> void:
	_status.text = "Authenticated."
	Transitions.go("res://scenes/lobby/lobby.tscn")


func _on_hello_rejected(reason: String) -> void:
	_status.text = "Hello rejected: " + reason
	ClientNet.disconnect_from_server()
	_connecting = false


func _on_open_editor() -> void:
	Transitions.go("res://scenes/editor/map_editor.tscn")


func _on_quick_game() -> void:
	var m: GameMap = MapIO.load_json(SAMPLE_MAP_PATH)
	if m == null:
		_status.text = "Could not load %s" % SAMPLE_MAP_PATH
		return
	var players: Array = [_make_player("Alice"), _make_player("Bob"), _make_player("Carol")]
	var g := GameFactory.new_game("local_quick", "Quick Game", "Alice", m.key)
	var rng := RandomNumberGenerator.new()
	rng.seed = int(Time.get_unix_time_from_system())
	GameFactory.start_game(g, players, m, 0, rng)
	var board_scene: PackedScene = load("res://scenes/game/game_board.tscn")
	var board: GameBoard = board_scene.instantiate()
	board.back_to_menu.connect(_back_from_board)
	get_tree().root.add_child(board)
	board.start_hotseat(g, players, m)
	get_tree().current_scene = board
	queue_free()


func _back_from_board() -> void:
	Transitions.go("res://scenes/menu/main_menu.tscn")


static func _make_player(name: String) -> GamePlayer:
	var p := GamePlayer.new()
	p.player_name = name
	p.joined_at = int(Time.get_unix_time_from_system() * 1000.0)
	return p
