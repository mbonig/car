class_name MainMenu extends Control

const SAMPLE_MAP_PATH := "res://data/maps/sample_hex.json"

@onready var _online_btn: Button = $Center/VBox/OnlineBtn
@onready var _quick_btn: Button = $Center/VBox/QuickBtn
@onready var _editor_btn: Button = $Center/VBox/EditorBtn
@onready var _quit_btn: Button = $Center/VBox/QuitBtn
@onready var _name_label: Label = $Center/VBox/Name
@onready var _host_input: LineEdit = $Center/VBox/Host
@onready var _status: Label = $Center/VBox/Status

var _connecting: bool = false


func _ready() -> void:
	_online_btn.pressed.connect(_on_online)
	_quick_btn.pressed.connect(_on_quick_game)
	_editor_btn.pressed.connect(_on_open_editor)
	_quit_btn.pressed.connect(func(): get_tree().quit())
	_name_label.text = "You: " + Username.username
	_host_input.text = "%s:%d" % [Const.DEFAULT_SERVER_HOST, Const.DEFAULT_SERVER_PORT]
	ClientNet.connection_state_changed.connect(_on_conn_state)
	ClientNet.hello_acked.connect(_on_hello_acked)
	ClientNet.hello_rejected_signal.connect(_on_hello_rejected)


func _on_online() -> void:
	if _connecting:
		return
	_connecting = true
	var hp: PackedStringArray = _host_input.text.split(":")
	var host: String = hp[0] if hp.size() > 0 else Const.DEFAULT_SERVER_HOST
	var port: int = int(hp[1]) if hp.size() > 1 else Const.DEFAULT_SERVER_PORT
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
	get_tree().change_scene_to_file("res://scenes/lobby/lobby.tscn")


func _on_hello_rejected(reason: String) -> void:
	_status.text = "Hello rejected: " + reason
	ClientNet.disconnect_from_server()
	_connecting = false


func _on_open_editor() -> void:
	get_tree().change_scene_to_file("res://scenes/editor/map_editor.tscn")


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
	get_tree().change_scene_to_file("res://scenes/menu/main_menu.tscn")


static func _make_player(name: String) -> GamePlayer:
	var p := GamePlayer.new()
	p.player_name = name
	p.joined_at = int(Time.get_unix_time_from_system() * 1000.0)
	return p
