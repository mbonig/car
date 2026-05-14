class_name WaitingRoom extends Control

@export var game_id: String = ""

@onready var _title: Label = $Panel/Margin/VBox/Title
@onready var _balance: Label = $Panel/Margin/VBox/Balance
@onready var _list: VBoxContainer = $Panel/Margin/VBox/Players
@onready var _add_bot_btn: Button = $Panel/Margin/VBox/Bottom/AddBotBtn
@onready var _start_btn: Button = $Panel/Margin/VBox/Bottom/StartBtn
@onready var _leave_btn: Button = $Panel/Margin/VBox/Bottom/LeaveBtn
@onready var _status: Label = $Panel/Margin/VBox/Status
@onready var _mole_toggle: CheckBox = $Panel/Margin/VBox/MoleToggle

# Suppress the toggled signal while we sync the checkbox state from the server
# so the local UI mirror doesn't echo a redundant RPC right back.
var _syncing_mole_toggle: bool = false

var _game: Dictionary = {}
var _players: Dictionary = {}
var _voice_capture: VoiceCapture
var _voice_playback: VoicePlayback
# Warm-task pool readiness. "ready" gates the start button.
var _warm_state: String = "connecting"
var _warm_message: String = "Connecting to game server..."
# True while _status is showing a warm/connection message we own — lets us
# clear it once the server is ready without clobbering error/report-ack text.
var _status_owned_by_warm: bool = true


func _ready() -> void:
	theme = AppTheme.MAIN
	ButtonFx.attach_recursive(self)
	_title.text = "Waiting Room — invite code: %s" % game_id
	_add_bot_btn.pressed.connect(_on_add_bot)
	_start_btn.pressed.connect(_on_start)
	_leave_btn.pressed.connect(_on_leave)
	_mole_toggle.toggled.connect(_on_mole_toggle)
	ClientNet.game_updated_signal.connect(_on_game_updated)
	ClientNet.player_added_signal.connect(_on_player_added)
	ClientNet.player_removed_signal.connect(_on_player_removed)
	ClientNet.player_updated_signal.connect(_on_player_updated)
	ClientNet.error_received.connect(_on_error)
	ClientNet.voice_frame_signal.connect(_on_voice_frame)
	ClientNet.report_ack_signal.connect(_on_report_ack)
	ClientNet.warm_status_signal.connect(_on_warm_status)
	ClientNet.connection_state_changed.connect(_on_connection_state)
	ClientNet.kicked_from_game_signal.connect(_on_kicked_from_game)
	# Pull cached state if it's already arrived.
	if ClientNet.games.has(game_id):
		_game = ClientNet.games[game_id]
	if ClientNet.players_by_game.has(game_id):
		_players = (ClientNet.players_by_game[game_id] as Dictionary).duplicate()
	if ClientNet.warm_status_by_game.has(game_id):
		var ws: Dictionary = ClientNet.warm_status_by_game[game_id]
		_warm_state = str(ws.get("state", "connecting"))
		_warm_message = str(ws.get("message", ""))
	# Spec §18: voice in the waiting room is the same experience as in-game.
	ClientNet.current_room_id = game_id
	_voice_playback = VoicePlayback.new()
	add_child(_voice_playback)
	_voice_capture = VoiceCapture.new()
	_voice_capture.room_id = game_id
	add_child(_voice_capture)
	_refresh()


func _exit_tree() -> void:
	# If we leave WITHOUT going to the game board, clear room id so the Voice
	# autoload doesn't try to send self-mute toggles to a stale game id.
	# game_board sets its own current_room_id on entry, so we don't need to
	# guard against it here.
	if ClientNet.current_room_id == game_id:
		ClientNet.current_room_id = ""


func _refresh() -> void:
	for child in _list.get_children():
		child.queue_free()
	var creator: String = _game.get("creator", "")
	# Only the creator can start / add bots; start additionally gates on the
	# warm game server being reserved and ready, and on the client still
	# being connected to the lobby (so a dropped link doesn't let the
	# creator fire a start RPC into the void).
	var is_creator: bool = (Username.username == creator)
	var on_name_click := func(n: String):
		_open_report_modal(n)
	var on_remove_click := func(n: String):
		ClientNet.send_remove_player(game_id, n)
	for name in _players:
		var p: Dictionary = _players[name]
		var is_bot: bool = bool(p.get("is_bot", false))
		var on_remove: Callable = on_remove_click if (is_creator and name != creator) else Callable()
		# Plain neutral background — waiting room has no per-player color yet.
		var row: HBoxContainer = PlayerRow.build(name, is_bot, Color(0.25, 0.30, 0.40), creator, on_name_click, on_remove)
		_list.add_child(row)
	_balance.text = Const.balance_hint(_players.size())
	_add_bot_btn.disabled = not is_creator
	_start_btn.disabled = (not is_creator) or (_players.size() < Const.MIN_PLAYERS) or (_warm_state != "ready") or (not ClientNet.connected)
	# Mole toggle: visible to everyone, interactive only for the creator, and
	# only when at least 3 humans are in the game. The server is authoritative
	# on the gate — the UI is a mirror.
	var humans: int = _human_count()
	var mole_enabled_state: bool = bool(_game.get("mole_enabled", false))
	_syncing_mole_toggle = true
	_mole_toggle.button_pressed = mole_enabled_state
	_syncing_mole_toggle = false
	_mole_toggle.disabled = (not is_creator) or humans < Const.MIN_PLAYERS
	# Surface the connection status when the server isn't ready yet. The
	# label is otherwise used for error/report acks, so only overwrite while
	# we're actively waiting on a server. During a lobby→game-task handoff
	# `connected` flips false for ~one frame; show "Starting game..." instead
	# of the alarming "Disconnected from server." flash.
	if ClientNet.swapping_servers:
		_status.text = "Starting game..."
		_status_owned_by_warm = true
	elif not ClientNet.connected:
		_status.text = "Disconnected from server."
		_status_owned_by_warm = true
	elif _warm_state != "ready":
		_status.text = _warm_message
		_status_owned_by_warm = true
	elif _status_owned_by_warm:
		_status.text = ""
		_status_owned_by_warm = false
	# If status flipped to setup/playing, transition to GameBoard.
	var status: String = _game.get("status", "")
	if status == Const.STATUS_SETUP or status == Const.STATUS_PLAYING:
		_go_to_game_board()


func _on_warm_status(g_id: String, state: String, message: String) -> void:
	if g_id != game_id:
		return
	_warm_state = state
	_warm_message = message
	_refresh()


func _on_connection_state(_state: String) -> void:
	# Re-evaluate button gating whenever the lobby link flips state.
	_refresh()


func _on_kicked_from_game(g_id: String) -> void:
	if g_id != game_id:
		return
	Transitions.go("res://scenes/lobby/lobby.tscn")


func _on_add_bot() -> void:
	ClientNet.send_add_bot(game_id)


func _on_mole_toggle(pressed: bool) -> void:
	if _syncing_mole_toggle:
		return
	ClientNet.send_set_mole_enabled(game_id, pressed)


func _human_count() -> int:
	var n: int = 0
	for name in _players:
		var p: Dictionary = _players[name]
		if not bool(p.get("is_bot", false)):
			n += 1
	return n


func _on_start() -> void:
	ClientNet.send_start_game(game_id, _game.get("map_key", ""))


func _on_leave() -> void:
	ClientNet.send_leave_game(game_id)
	Transitions.go("res://scenes/lobby/lobby.tscn")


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
	_status_owned_by_warm = false


func _on_voice_frame(speaker: String, seq: int, pcm: PackedByteArray) -> void:
	if _voice_playback != null:
		_voice_playback.on_frame(speaker, seq, pcm)


func _on_report_ack(_report_id: String, ok: bool, message: String) -> void:
	_status.text = "Report submitted." if ok else ("Report failed: " + message)
	_status_owned_by_warm = false


func _open_report_modal(reported: String) -> void:
	# Skip self-clicks (own name button does open the modal so the player can
	# easily dismiss it; spec §18 doesn't say either way, prefer terse).
	if reported == Username.username:
		return
	var modal: ReportModal = preload("res://scenes/ui/report_modal.tscn").instantiate()
	add_child(modal)
	modal.open(game_id, reported)


func _go_to_game_board() -> void:
	var scene: PackedScene = load("res://scenes/game/game_board.tscn")
	var board: GameBoard = scene.instantiate()
	get_tree().root.add_child(board)
	get_tree().current_scene = board
	board.start_networked(game_id, Username.username)
	queue_free()
