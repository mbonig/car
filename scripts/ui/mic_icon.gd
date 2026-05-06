class_name MicIcon extends Control

## Small clickable microphone glyph used next to every player name in the HUD
## and waiting room (spec §18). Drawn procedurally so we don't ship an asset.
##
## Four visual states (driven by Voice + ClientNet caches):
##   - IDLE        : grey; player is unmuted and not currently speaking
##   - SPEAKING    : red;  player is currently transmitting voice
##   - SELF_MUTED  : dark with diagonal slash; the player muted themselves
##   - LOCAL_MUTED : orange with slash; YOU silenced this player locally
##   - BOT         : washed-out, non-interactive
##
## Click semantics (spec §18):
##   - own mic    -> Voice.toggle_self_mute()
##   - other mic  -> Voice.toggle_local_mute(name)
## A click on the player's NAME (handled by the host scene) opens the report
## modal — that path is intentionally separate.

signal pressed(player_name: String)

enum State { IDLE, SPEAKING, SELF_MUTED, LOCAL_MUTED, BOT }

const SIZE := Vector2(20, 20)
const COLOR_IDLE := Color(0.353, 0.376, 0.447)         # ink_muted
const COLOR_SPEAKING := Color(0.902, 0.224, 0.275)     # robber red
const COLOR_SELF_MUTED := Color(0.247, 0.267, 0.325)   # ink darkened
const COLOR_LOCAL_MUTED := Color(0.957, 0.694, 0.165)  # cop_amber
const COLOR_BOT := Color(0.353, 0.376, 0.447, 0.5)     # ink_muted faded

@export var player_name: String = ""
@export var is_bot: bool = false

var _state: int = State.IDLE


func _init() -> void:
	custom_minimum_size = SIZE
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	tooltip_text = "Toggle mute"


func _ready() -> void:
	if is_bot:
		_apply(State.BOT)
		return
	# Live updates. Connections survive across all the relevant signals; tree
	# cleanup is handled in _exit_tree.
	Voice.self_mute_changed.connect(_on_state_signal)
	Voice.local_mute_changed.connect(_on_state_signal)
	Voice.speaking_changed.connect(_on_state_signal)
	ClientNet.voice_state_updated_signal.connect(_on_state_signal)
	ClientNet.player_updated_signal.connect(_on_state_signal)
	pressed.connect(_on_pressed)
	_recompute()


func _exit_tree() -> void:
	if is_bot:
		return
	if Voice.self_mute_changed.is_connected(_on_state_signal):
		Voice.self_mute_changed.disconnect(_on_state_signal)
	if Voice.local_mute_changed.is_connected(_on_state_signal):
		Voice.local_mute_changed.disconnect(_on_state_signal)
	if Voice.speaking_changed.is_connected(_on_state_signal):
		Voice.speaking_changed.disconnect(_on_state_signal)
	if ClientNet.voice_state_updated_signal.is_connected(_on_state_signal):
		ClientNet.voice_state_updated_signal.disconnect(_on_state_signal)
	if ClientNet.player_updated_signal.is_connected(_on_state_signal):
		ClientNet.player_updated_signal.disconnect(_on_state_signal)


func _on_state_signal(_a = null, _b = null, _c = null) -> void:
	_recompute()


func _on_pressed(_n: String) -> void:
	if is_bot:
		return
	if player_name == Username.username:
		Voice.toggle_self_mute()
	else:
		Voice.toggle_local_mute(player_name)


func _recompute() -> void:
	if is_bot:
		_apply(State.BOT)
		return
	if player_name == Username.username:
		if Voice.self_muted:
			_apply(State.SELF_MUTED)
		elif Voice.own_speaking:
			_apply(State.SPEAKING)
		else:
			_apply(State.IDLE)
		return
	if Voice.is_local_muted(player_name):
		_apply(State.LOCAL_MUTED)
		return
	if _remote_self_muted():
		_apply(State.SELF_MUTED)
		return
	_apply(State.SPEAKING if Voice.is_speaking(player_name) else State.IDLE)


func _remote_self_muted() -> bool:
	if ClientNet.current_room_id == "":
		return false
	if not ClientNet.players_by_game.has(ClientNet.current_room_id):
		return false
	var dict: Dictionary = ClientNet.players_by_game[ClientNet.current_room_id]
	if not dict.has(player_name):
		return false
	return bool((dict[player_name] as Dictionary).get("voice_self_muted", false))


func _apply(s: int) -> void:
	if _state == s:
		return
	_state = s
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			pressed.emit(player_name)
			accept_event()


func _draw() -> void:
	var color: Color = _color_for_state()
	var w: float = size.x
	var h: float = size.y
	var cx: float = w * 0.5
	var cap_w: float = w * 0.42
	var cap_h: float = h * 0.55
	var cap_rect := Rect2(Vector2(cx - cap_w * 0.5, h * 0.10), Vector2(cap_w, cap_h))
	draw_rect(cap_rect, color, true, -1.0)
	draw_circle(Vector2(cx, h * 0.10 + cap_w * 0.5), cap_w * 0.5, color)
	draw_circle(Vector2(cx, h * 0.10 + cap_h), cap_w * 0.5, color)
	var u_top: float = h * 0.55
	var u_bot: float = h * 0.80
	var u_w: float = w * 0.55
	draw_line(Vector2(cx - u_w * 0.5, u_top), Vector2(cx - u_w * 0.5, u_bot), color, 1.5)
	draw_line(Vector2(cx + u_w * 0.5, u_top), Vector2(cx + u_w * 0.5, u_bot), color, 1.5)
	draw_line(Vector2(cx - u_w * 0.5, u_bot), Vector2(cx + u_w * 0.5, u_bot), color, 1.5)
	draw_line(Vector2(cx, u_bot), Vector2(cx, h * 0.95), color, 1.5)
	draw_line(Vector2(cx - w * 0.25, h * 0.95), Vector2(cx + w * 0.25, h * 0.95), color, 1.5)

	if _state == State.SELF_MUTED or _state == State.LOCAL_MUTED:
		draw_line(Vector2(2, 2), Vector2(w - 2, h - 2), color, 2.0)


func _color_for_state() -> Color:
	match _state:
		State.SPEAKING: return COLOR_SPEAKING
		State.SELF_MUTED: return COLOR_SELF_MUTED
		State.LOCAL_MUTED: return COLOR_LOCAL_MUTED
		State.BOT: return COLOR_BOT
		_: return COLOR_IDLE
