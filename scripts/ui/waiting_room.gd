class_name WaitingRoom extends Control

@export var game_id: String = ""

@onready var _title: Label = $Panel/Margin/VBox/Title
@onready var _balance: Label = $Panel/Margin/VBox/Balance
@onready var _list: VBoxContainer = $Panel/Margin/VBox/Players
@onready var _add_bot_btn: Button = $Panel/Margin/VBox/Bottom/AddBotBtn
@onready var _start_btn: Button = $Panel/Margin/VBox/Bottom/StartBtn
@onready var _leave_btn: Button = $Panel/Margin/VBox/Bottom/LeaveBtn
@onready var _status: Label = $Panel/Margin/VBox/Status

var _game: Dictionary = {}
var _players: Dictionary = {}


func _ready() -> void:
	_title.text = "Waiting Room — %s" % game_id
	_add_bot_btn.pressed.connect(_on_add_bot)
	_start_btn.pressed.connect(_on_start)
	_leave_btn.pressed.connect(_on_leave)
	ClientNet.game_updated_signal.connect(_on_game_updated)
	ClientNet.player_added_signal.connect(_on_player_added)
	ClientNet.player_removed_signal.connect(_on_player_removed)
	ClientNet.player_updated_signal.connect(_on_player_updated)
	ClientNet.error_received.connect(_on_error)
	# Pull cached state if it's already arrived.
	if ClientNet.games.has(game_id):
		_game = ClientNet.games[game_id]
	if ClientNet.players_by_game.has(game_id):
		_players = (ClientNet.players_by_game[game_id] as Dictionary).duplicate()
	_refresh()


func _refresh() -> void:
	for child in _list.get_children():
		child.queue_free()
	for name in _players:
		var p: Dictionary = _players[name]
		var l := Label.new()
		var tag: String = " (bot)" if p.get("is_bot", false) else ""
		var creator_tag: String = " (creator)" if name == _game.get("creator", "") else ""
		l.text = "• %s%s%s" % [name, tag, creator_tag]
		_list.add_child(l)
	_balance.text = Const.balance_hint(_players.size())
	# Only the creator can start / add bots.
	var is_creator: bool = (Username.username == _game.get("creator", ""))
	_add_bot_btn.disabled = not is_creator
	_start_btn.disabled = not is_creator or _players.size() < Const.MIN_PLAYERS
	# If status flipped to setup/playing, transition to GameBoard.
	var status: String = _game.get("status", "")
	if status == Const.STATUS_SETUP or status == Const.STATUS_PLAYING:
		_go_to_game_board()


func _on_add_bot() -> void:
	ClientNet.send_add_bot(game_id)


func _on_start() -> void:
	ClientNet.send_start_game(game_id, _game.get("map_key", ""))


func _on_leave() -> void:
	ClientNet.send_leave_game(game_id)
	get_tree().change_scene_to_file("res://scenes/lobby/lobby.tscn")


func _on_game_updated(g_id: String, data: Dictionary) -> void:
	if g_id != game_id:
		return
	_game = data
	_refresh()


func _on_player_added(g_id: String, p: Dictionary) -> void:
	if g_id != game_id:
		return
	_players[p["player_name"]] = p
	_refresh()


func _on_player_removed(g_id: String, name: String) -> void:
	if g_id != game_id:
		return
	_players.erase(name)
	_refresh()


func _on_player_updated(g_id: String, p: Dictionary) -> void:
	if g_id != game_id:
		return
	_players[p["player_name"]] = p
	_refresh()


func _on_error(_code: String, message: String) -> void:
	_status.text = "Error: " + message


func _go_to_game_board() -> void:
	var scene: PackedScene = load("res://scenes/game/game_board.tscn")
	var board: GameBoard = scene.instantiate()
	get_tree().root.add_child(board)
	get_tree().current_scene = board
	board.start_networked(game_id, Username.username)
	queue_free()
