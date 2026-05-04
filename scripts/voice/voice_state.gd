extends Node

## Autoload at /root/Voice. Holds the local client's voice mute state and the
## bookkeeping needed to drive the mic-icon UI:
##   - self_muted: am I transmitting? Mirrors the server's authoritative copy.
##     Toggled by the local player; round-trips through Net.set_self_mute so
##     all peers see the mute state on their copy of GamePlayer.
##   - local_muted[name]: have I locally silenced this remote player? Per spec
##     §18 "for just yourself" — this is NEVER sent to the server.
##   - speaking[name]: epoch ms of the last received frame. UI calls
##     is_speaking(name) which returns true within SPEAKING_WINDOW_MS.
##
## Self-mute and local-mute are deliberately distinct visual states (see
## scripts/ui/mic_icon.gd).

signal self_mute_changed(muted: bool)
signal local_mute_changed(player_name: String, muted: bool)
signal speaking_changed(player_name: String, is_speaking: bool)

const SPEAKING_WINDOW_MS: int = 250

var self_muted: bool = false
var own_speaking: bool = false  # driven by local VAD; for own mic icon

var local_muted: Dictionary = {}    # player_name (String) -> bool
var _last_frame_ms: Dictionary = {} # player_name (String) -> int (epoch ms)
var _speaking_now: Dictionary = {}  # player_name (String) -> bool (cached)

var _tick: Timer


func _ready() -> void:
	# Cheap timer so speaking → silent transitions still emit signals when
	# frames stop arriving (otherwise UI would stay red forever).
	_tick = Timer.new()
	_tick.wait_time = 0.1
	_tick.autostart = true
	_tick.one_shot = false
	add_child(_tick)
	_tick.timeout.connect(_recompute_speaking)


func toggle_self_mute() -> void:
	set_self_muted(not self_muted)


func set_self_muted(v: bool) -> void:
	if self_muted == v:
		return
	self_muted = v
	self_mute_changed.emit(v)
	# Network round-trip — ClientNet sends to server, server broadcasts back.
	if ClientNet.connected and ClientNet.current_room_id != "":
		ClientNet.send_set_self_mute(ClientNet.current_room_id, v)


func is_local_muted(player_name: String) -> bool:
	return bool(local_muted.get(player_name, false))


func toggle_local_mute(player_name: String) -> void:
	var v: bool = not is_local_muted(player_name)
	local_muted[player_name] = v
	local_mute_changed.emit(player_name, v)


func note_frame_received(player_name: String) -> void:
	_last_frame_ms[player_name] = Time.get_ticks_msec()
	if not _speaking_now.get(player_name, false):
		_speaking_now[player_name] = true
		speaking_changed.emit(player_name, true)


func is_speaking(player_name: String) -> bool:
	return bool(_speaking_now.get(player_name, false))


func set_own_speaking(v: bool) -> void:
	if own_speaking == v:
		return
	own_speaking = v
	# UI repaints on speaking_changed; emit for the local player too. Use the
	# local username as the key so MicIcon._on_state_signal triggers and the
	# icon's internal name comparison resolves correctly.
	speaking_changed.emit(Username.username, v)


# Drop everything for a player who left.
func forget_player(player_name: String) -> void:
	local_muted.erase(player_name)
	_last_frame_ms.erase(player_name)
	if _speaking_now.get(player_name, false):
		_speaking_now[player_name] = false
		speaking_changed.emit(player_name, false)


func _recompute_speaking() -> void:
	var now: int = Time.get_ticks_msec()
	for name in _last_frame_ms.keys():
		var was_speaking: bool = _speaking_now.get(name, false)
		var is_now: bool = (now - int(_last_frame_ms[name])) < SPEAKING_WINDOW_MS
		if was_speaking != is_now:
			_speaking_now[name] = is_now
			speaking_changed.emit(name, is_now)
