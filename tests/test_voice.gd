extends "res://tests/test_base.gd"

# Voice-comms tests: wire format (WavWriter), rolling buffer (VoiceRelay
# internals), and the new GamePlayer.voice_self_muted serialization field.

func test_game_player_voice_self_muted_round_trip() -> void:
	var p := GamePlayer.new()
	p.player_name = "alice"
	p.voice_self_muted = true
	var d: Dictionary = p.to_dict()
	assert_true(d.has("voice_self_muted"))
	assert_eq(d["voice_self_muted"], true)
	var p2 := GamePlayer.from_dict(d)
	assert_eq(p2.voice_self_muted, true)
	# Default when the field is missing.
	var p3 := GamePlayer.from_dict({"player_name": "bob"})
	assert_eq(p3.voice_self_muted, false)


func test_wav_writer_header_and_layout() -> void:
	var pcm := PackedByteArray()
	# 100 samples of a flat int16 = 1234 → 200 data bytes.
	for i in range(100):
		pcm.append(0xD2)  # 1234 low byte
		pcm.append(0x04)  # 1234 high byte
	var wav: PackedByteArray = WavWriter.wrap(pcm)
	# RIFF / WAVE / fmt  / data marker positions.
	assert_eq(wav.slice(0, 4).get_string_from_ascii(), "RIFF")
	assert_eq(wav.slice(8, 12).get_string_from_ascii(), "WAVE")
	assert_eq(wav.slice(12, 16).get_string_from_ascii(), "fmt ")
	assert_eq(wav.slice(36, 40).get_string_from_ascii(), "data")
	# Sample rate at offset 24 (LE u32) = 16000 = 0x3E80
	assert_eq(int(wav[24]), 0x80)
	assert_eq(int(wav[25]), 0x3E)
	# data size at offset 40 (LE u32) = 200
	assert_eq(int(wav[40]), 200)
	# Total file size = 8 (RIFF hdr) + 200 (data) + 36 (fmt+data hdrs) = 244
	assert_eq(wav.size(), 44 + 200)


func test_voice_relay_ring_buffer_unfilled_snapshot() -> void:
	var rel := VoiceRelay.new()
	rel.register_speaker("alice")
	# Push a small chunk; snapshot should return exactly what was pushed.
	var chunk := PackedByteArray([1, 2, 3, 4, 5, 6])
	(rel._speakers["alice"] as RefCounted).append(chunk)
	var snap: PackedByteArray = (rel._speakers["alice"] as RefCounted).snapshot()
	assert_eq(snap.size(), 6)
	for i in range(6):
		assert_eq(int(snap[i]), int(chunk[i]))


func test_voice_relay_ring_buffer_wraps_to_keep_tail() -> void:
	var rel := VoiceRelay.new()
	rel.register_speaker("alice")
	var rb: RefCounted = rel._speakers["alice"]
	# Two pushes that together exceed the ring (~960KB). Use a manageable
	# total so the test doesn't allocate forever: write 30 1-byte chunks
	# tagged 0..29 sequentially after first filling the buffer with 0xff.
	var fill := PackedByteArray()
	fill.resize(VoiceRelay.RING_BYTES)
	for i in range(VoiceRelay.RING_BYTES):
		fill[i] = 0xff
	rb.append(fill)
	# Now overwrite the first 5 bytes via wrap.
	var tail := PackedByteArray([0xa, 0xb, 0xc, 0xd, 0xe])
	rb.append(tail)
	var snap: PackedByteArray = rb.snapshot()
	assert_eq(snap.size(), VoiceRelay.RING_BYTES)
	# Oldest byte should now be 0xff (everything since the wrap), and the
	# last 5 bytes should be our tail in order.
	assert_eq(int(snap[VoiceRelay.RING_BYTES - 5]), 0xa)
	assert_eq(int(snap[VoiceRelay.RING_BYTES - 4]), 0xb)
	assert_eq(int(snap[VoiceRelay.RING_BYTES - 3]), 0xc)
	assert_eq(int(snap[VoiceRelay.RING_BYTES - 2]), 0xd)
	assert_eq(int(snap[VoiceRelay.RING_BYTES - 1]), 0xe)
