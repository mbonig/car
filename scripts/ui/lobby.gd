class_name Lobby extends Control

## Lobby browser. On entry, ensures we're connected to a server and have
## said hello. Refreshes the games list periodically.

@onready var _list: VBoxContainer = $Panel/Margin/VBox/GamesList
@onready var _code_input: LineEdit = $Panel/Margin/VBox/JoinByCode/CodeInput
@onready var _join_code_btn: Button = $Panel/Margin/VBox/JoinByCode/JoinByCodeBtn
@onready var _create_btn: Button = $Panel/Margin/VBox/Bottom/CreateBtn
@onready var _refresh_btn: Button = $Panel/Margin/VBox/Bottom/RefreshBtn
@onready var _back_btn: Button = $Panel/Margin/VBox/Bottom/BackBtn
@onready var _status: Label = $Panel/Margin/VBox/Status
@onready var _create_dialog: AcceptDialog = $CreateDialog
@onready var _create_name: LineEdit = $CreateDialog/VBox/NameInput
@onready var _create_map: OptionButton = $CreateDialog/VBox/MapPicker


func _ready() -> void:
	theme = AppTheme.MAIN
	ButtonFx.attach_recursive(self)
	_create_btn.pressed.connect(_on_create_pressed)
	_refresh_btn.pressed.connect(_on_refresh)
	_back_btn.pressed.connect(_on_back)
	_join_code_btn.pressed.connect(_on_join_by_code)
	_code_input.text_submitted.connect(func(_t): _on_join_by_code())
	ClientNet.games_listed.connect(_on_games_listed)
	ClientNet.game_created_signal.connect(_on_game_created)
	ClientNet.error_received.connect(_on_error)
	ClientNet.player_added_signal.connect(_on_player_added)
	_create_dialog.confirmed.connect(_on_create_confirmed)
	_populate_map_options()
	_status.text = "Connected as %s" % Username.username
	_on_refresh()


func _populate_map_options() -> void:
	_create_map.clear()
	# Pull from the local res://data/maps directory; the server is expected
	# to have the same maps (we ship the JSON in the project).
	var dir := DirAccess.open("res://data/maps")
	if dir == null:
		return
	for f in dir.get_files():
		if f.ends_with(".json"):
			var key := f.replace(".json", "")
			_create_map.add_item(key)


func _on_refresh() -> void:
	ClientNet.send_list_games()


func _on_games_listed(games: Array) -> void:
	for child in _list.get_children():
		child.queue_free()
	if games.is_empty():
		var empty := Label.new()
		empty.text = "(no games yet — click Create)"
		_list.add_child(empty)
		return
	for g in games:
		var row := Button.new()
		row.text = "%s — %s — %s — %d players" % [g["name"], g["map_key"], g["status"], g["players"]]
		var game_id: String = g["id"]
		row.pressed.connect(func(): _on_join(game_id))
		_list.add_child(row)


func _on_join(game_id: String) -> void:
	_status.text = "Joining %s..." % game_id
	ClientNet.send_join_game(game_id)
	_go_to_waiting_room(game_id)


func _on_join_by_code() -> void:
	var code: String = _code_input.text.strip_edges().to_lower()
	if code == "":
		_status.text = "Enter an invite code."
		return
	_on_join(code)


func _on_create_pressed() -> void:
	_create_name.text = "%s's game" % Username.username
	_create_dialog.popup_centered()


func _on_create_confirmed() -> void:
	var name: String = _create_name.text.strip_edges()
	if name == "":
		return
	var map_key := _create_map.get_item_text(_create_map.selected) if _create_map.item_count > 0 else ""
	ClientNet.send_create_game(name, map_key)


func _on_game_created(game_id: String) -> void:
	_status.text = "Created %s" % game_id
	_go_to_waiting_room(game_id)


func _on_player_added(_game_id: String, _player: Dictionary) -> void:
	# Just refresh the list count.
	_on_refresh()


func _on_error(_code: String, message: String) -> void:
	_status.text = "Error: " + message


func _go_to_waiting_room(game_id: String) -> void:
	var scene: PackedScene = load("res://scenes/lobby/waiting_room.tscn")
	var inst: Control = scene.instantiate()
	inst.set("game_id", game_id)
	get_tree().root.add_child(inst)
	get_tree().current_scene = inst
	queue_free()


func _on_back() -> void:
	ClientNet.disconnect_from_server()
	Transitions.go("res://scenes/menu/main_menu.tscn")
