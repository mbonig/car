class_name VoicePlayback extends Node

## Per-remote-speaker playback. Each speaker gets one AudioStreamPlayer driven
## by an AudioStreamGenerator at SAMPLE_RATE_HZ; incoming PCM frames (int16
## mono) are decoded to Vector2 stereo and pushed into the generator's playback
## buffer. Drops frames from speakers the local player has muted (Voice.local_muted).
##
## The host scene (game_board / waiting_room) instantiates one of these and
## subscribes ClientNet.voice_frame_signal → on_frame.

const SAMPLE_RATE_HZ: int = 16000
const BUFFER_SECONDS: float = 0.5  # generator buffer; >= 2x frame interval

var _streams: Dictionary = {}  # speaker_name -> { player, playback }


func on_frame(speaker: String, _seq: int, pcm: PackedByteArray) -> void:
	if Voice.is_local_muted(speaker):
		return

	var entry: Dictionary = _streams.get(speaker, {})
	if entry.is_empty():
		entry = _create_stream_for(speaker)
		_streams[speaker] = entry
	# AudioStreamGenerator.get_stream_playback() can return null if the audio
	# thread hasn't picked up the play() yet; refetch lazily until it lands.
	var pb: AudioStreamGeneratorPlayback = entry.get("playback")
	if pb == null:
		var p: AudioStreamPlayer = entry["player"]
		if not p.playing:
			p.play()
		pb = p.get_stream_playback()
		entry["playback"] = pb
		if pb == null:
			return

	var sample_count: int = pcm.size() / 2
	var available: int = pb.get_frames_available()
	var to_push: int = min(sample_count, available)
	if to_push <= 0:
		# Buffer full — playback fell behind. Dropping is preferable to adding
		# latency for VOIP.
		return
	var frames := PackedVector2Array()
	frames.resize(to_push)
	for i in range(to_push):
		var lo: int = pcm[i * 2]
		var hi: int = pcm[i * 2 + 1]
		var i16: int = lo | (hi << 8)
		if i16 >= 32768:
			i16 -= 65536
		var s: float = float(i16) / 32767.0
		frames[i] = Vector2(s, s)
	pb.push_buffer(frames)
	Voice.note_frame_received(speaker)


func _create_stream_for(speaker: String) -> Dictionary:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = SAMPLE_RATE_HZ
	gen.buffer_length = BUFFER_SECONDS

	var player := AudioStreamPlayer.new()
	player.stream = gen
	player.bus = "Voice"
	# Same lesson as VoiceCapture: don't combine autoplay with explicit play().
	# A single deterministic start avoids the PulseAudio "Bad state" race.
	player.autoplay = false
	player.name = "voice_" + speaker
	add_child(player)
	player.play()
	var pb: AudioStreamGeneratorPlayback = player.get_stream_playback()
	return {"player": player, "playback": pb}


func forget_speaker(speaker: String) -> void:
	var entry: Dictionary = _streams.get(speaker, {})
	if entry.is_empty():
		return
	var p: AudioStreamPlayer = entry["player"]
	if is_instance_valid(p):
		p.queue_free()
	_streams.erase(speaker)
	Voice.forget_player(speaker)


func clear() -> void:
	for speaker in _streams.keys():
		var entry: Dictionary = _streams[speaker]
		var p: AudioStreamPlayer = entry["player"]
		if is_instance_valid(p):
			p.queue_free()
	_streams.clear()
