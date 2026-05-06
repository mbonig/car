class_name VoiceCapture extends Node

## Microphone capture + voice-activity detection. Runs an AudioStreamMicrophone
## on the "Capture" bus, polls its effect's recorded buffer at FRAME_INTERVAL,
## downsamples to 16 kHz mono int16, and ships a frame to the server when RMS
## crosses the VAD threshold.
##
## Owners of this node should set `room_id` (the game id or waiting-room id the
## local player is in); frames key on it server-side.
##
## Debugging hints:
##   - `debug = true` enables a periodic heartbeat that reports peak RMS, peak
##     sample magnitude, and frames sent. peak_abs == 0 over many seconds means
##     the OS isn't feeding mic data to Godot (snap confinement, wrong default
##     source, muted device, etc.).
##   - Set COPS_AUDIO_INPUT="<device-name>" to override Godot's default input
##     device when PA/PipeWire's "Default" routes to a monitor instead of the mic.

const SAMPLE_RATE_HZ: int = 16000
const FRAME_INTERVAL_S: float = 0.04  # 25 frames/sec; ~1280 bytes per frame (fits ENet MTU 1392)
const VAD_THRESHOLD: float = 0.005   # RMS in [0,1]; tuned for typical mic levels
const VAD_HANGOVER_FRAMES: int = 3   # keep transmitting briefly after speech
const DIAG_TICK_INTERVAL: int = 25   # every Nth tick (~5s) print a heartbeat when debug=true

@export var room_id: String = ""
@export var debug: bool = false

var _player: AudioStreamPlayer
var _capture_effect: AudioEffectCapture
var _ticker: Timer
var _seq: int = 0
var _hangover: int = 0
var _capture_bus_idx: int = -1
var _capture_sample_rate: int = SAMPLE_RATE_HZ
var _tick_count: int = 0
var _peak_rms_since_log: float = 0.0
var _peak_abs_since_log: float = 0.0
var _frames_sent_since_log: int = 0


func _ready() -> void:
	_capture_bus_idx = AudioServer.get_bus_index("Capture")
	if _capture_bus_idx < 0:
		push_error("[VoiceCapture] no Capture audio bus; check default_bus_layout.tres")
		return

	_capture_effect = AudioEffectCapture.new()
	_capture_effect.buffer_length = 1.0
	AudioServer.add_bus_effect(_capture_bus_idx, _capture_effect)

	var override: String = OS.get_environment("COPS_AUDIO_INPUT")
	if override != "":
		AudioServer.input_device = override
		print("[VoiceCapture] forced input_device='%s' (from COPS_AUDIO_INPUT)" % override)

	# Start the mic stream exactly once. Calling play() multiple times (or
	# combining with autoplay) cycles the PulseAudio input stream and leaves
	# it in a "Bad state" — observed as buffers filling with zeros forever.
	_player = AudioStreamPlayer.new()
	_player.stream = AudioStreamMicrophone.new()
	_player.bus = "Capture"
	_player.autoplay = false
	add_child(_player)
	# Defer one frame so the audio driver has finished input-device init before
	# we call play(); avoids racing PA's source open with our request.
	call_deferred("_start_capture_once")

	_capture_sample_rate = int(AudioServer.get_mix_rate())

	_ticker = Timer.new()
	_ticker.wait_time = FRAME_INTERVAL_S
	_ticker.autostart = true
	_ticker.one_shot = false
	add_child(_ticker)
	_ticker.timeout.connect(_on_tick)

	if debug:
		_log_audio_environment()


func _start_capture_once() -> void:
	if _player == null:
		return
	if _player.playing:
		return
	_player.play()
	if not _player.playing:
		push_warning("[VoiceCapture] play() did not start the mic stream — driver rejected the input device")


func _log_audio_environment() -> void:
	var driver: String = OS.get_environment("AUDIODRIVER")
	if driver == "":
		driver = "(default)"
	print("[VoiceCapture] ready room=%s mix_rate=%d capture_bus=%d driver=%s input_enabled=%s" % [
		room_id, _capture_sample_rate, _capture_bus_idx, driver,
		str(ProjectSettings.get_setting("audio/driver/enable_input"))])
	var devs: PackedStringArray = AudioServer.get_input_device_list()
	print("[VoiceCapture] input_device='%s' available=%s" % [AudioServer.input_device, str(devs)])
	print("[VoiceCapture] _player.playing=%s bus=%s" % [str(_player.playing), _player.bus])


func _on_tick() -> void:
	if _capture_effect == null:
		return
	_tick_count += 1
	var available: int = _capture_effect.get_frames_available()
	if available <= 0:
		return
	var frames: PackedVector2Array = _capture_effect.get_buffer(available)
	if frames.is_empty():
		return

	var rms: float = _rms_mono(frames)
	if debug:
		if rms > _peak_rms_since_log:
			_peak_rms_since_log = rms
		for f in frames:
			var s_abs: float = absf((f.x + f.y) * 0.5)
			if s_abs > _peak_abs_since_log:
				_peak_abs_since_log = s_abs

	var speaking: bool = rms > VAD_THRESHOLD
	if speaking:
		_hangover = VAD_HANGOVER_FRAMES
	elif _hangover > 0:
		_hangover -= 1

	Voice.set_own_speaking(speaking)

	if Voice.self_muted or room_id == "" or (not speaking and _hangover == 0):
		_diag_heartbeat()
		return
	if not ClientNet.connected:
		_diag_heartbeat()
		return

	var pcm: PackedByteArray = _to_pcm16_16khz(frames)
	if pcm.is_empty():
		return
	ClientNet.send_voice_frame(room_id, _seq, pcm)
	_seq += 1
	if debug:
		_frames_sent_since_log += 1
	_diag_heartbeat()


func _diag_heartbeat() -> void:
	if not debug:
		return
	if _tick_count % DIAG_TICK_INTERVAL != 0:
		return
	print("[VoiceCapture] tick=%d peak_rms=%.4f peak_abs=%.4f sent=%d self_muted=%s connected=%s room=%s" % [
		_tick_count, _peak_rms_since_log, _peak_abs_since_log, _frames_sent_since_log,
		str(Voice.self_muted), str(ClientNet.connected), room_id])
	_peak_rms_since_log = 0.0
	_peak_abs_since_log = 0.0
	_frames_sent_since_log = 0


func _rms_mono(frames: PackedVector2Array) -> float:
	var sum_sq: float = 0.0
	for f in frames:
		var s: float = (f.x + f.y) * 0.5
		sum_sq += s * s
	return sqrt(sum_sq / float(max(1, frames.size())))


func _to_pcm16_16khz(frames: PackedVector2Array) -> PackedByteArray:
	# Nearest-neighbor downsample. Mic is typically at the project mix rate
	# (44.1 / 48 kHz); we want SAMPLE_RATE_HZ. Quality is fine for VOIP.
	var src_rate: int = _capture_sample_rate
	if src_rate <= 0:
		src_rate = SAMPLE_RATE_HZ
	var step: float = float(src_rate) / float(SAMPLE_RATE_HZ)
	var out_count: int = int(float(frames.size()) / step)
	if out_count <= 0:
		return PackedByteArray()

	var bytes := PackedByteArray()
	bytes.resize(out_count * 2)
	for i in range(out_count):
		var src_i: int = int(float(i) * step)
		if src_i >= frames.size():
			src_i = frames.size() - 1
		var f: Vector2 = frames[src_i]
		var s: float = clampf((f.x + f.y) * 0.5, -1.0, 1.0)
		var i16: int = int(s * 32767.0)
		bytes[i * 2] = i16 & 0xff
		bytes[i * 2 + 1] = (i16 >> 8) & 0xff
	return bytes
