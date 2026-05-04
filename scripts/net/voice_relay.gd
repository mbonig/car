class_name VoiceRelay extends Node

## Server-side voice room. One instance per ServerGame (covers both the
## waiting-room and gameplay phases of that game). Two responsibilities:
##
##   1. Fan out: receive a voice frame from peer A, ship it to every other
##      peer in the room via Net.voice_frame_relay.rpc_id (mirrors how
##      ServerGame's _broadcast_state loops with rpc_id for hidden-info redaction).
##   2. Record: append every accepted frame to a 30 s rolling ring buffer keyed
##      by speaker username so a later report_player call can snapshot the clip
##      and hand it to the sidecar for S3 upload (spec §18).
##
## Self-muted speakers don't reach this code — ServerGame rejects their
## voice_frame upstream — but as a defense-in-depth check, accept_frame ignores
## frames from a speaker the relay believes to be self-muted.
##
## Local (per-recipient) mute is NOT enforced here: per spec §18 it is "for
## just yourself" and lives in the client's Voice autoload.

const SAMPLE_RATE_HZ: int = 16000
const RING_SECONDS: int = 30
const RING_BYTES: int = SAMPLE_RATE_HZ * RING_SECONDS * 2  # int16 mono


class _RingBuffer extends RefCounted:
	var buf: PackedByteArray
	var write: int = 0
	var filled: bool = false

	func _init() -> void:
		buf = PackedByteArray()
		buf.resize(RING_BYTES)

	func append(chunk: PackedByteArray) -> void:
		var n: int = chunk.size()
		if n == 0:
			return
		if n >= RING_BYTES:
			# Frame larger than the whole ring — keep only the tail.
			var slice_start: int = n - RING_BYTES
			for i in range(RING_BYTES):
				buf[i] = chunk[slice_start + i]
			write = 0
			filled = true
			return
		var first: int = min(n, RING_BYTES - write)
		for i in range(first):
			buf[write + i] = chunk[i]
		var remaining: int = n - first
		if remaining > 0:
			for i in range(remaining):
				buf[i] = chunk[first + i]
			filled = true
			write = remaining
		else:
			write = (write + n) % RING_BYTES
			if write == 0:
				filled = true

	# Returns oldest→newest concatenation suitable for WavWriter.wrap.
	func snapshot() -> PackedByteArray:
		if not filled:
			var head := PackedByteArray()
			head.resize(write)
			for i in range(write):
				head[i] = buf[i]
			return head
		var out := PackedByteArray()
		out.resize(RING_BYTES)
		for i in range(RING_BYTES):
			out[i] = buf[(write + i) % RING_BYTES]
		return out


var room_id: String = ""
var _speakers: Dictionary = {} # username -> _RingBuffer
var _peers: Array = []         # peer_ids that should receive frames
var _self_muted: Dictionary = {} # username -> bool (server's authoritative copy)


func register_speaker(username: String) -> void:
	if _speakers.has(username):
		return
	_speakers[username] = _RingBuffer.new()


func unregister_speaker(username: String) -> void:
	_speakers.erase(username)
	_self_muted.erase(username)


func register_peer(peer_id: int) -> void:
	if not _peers.has(peer_id):
		_peers.append(peer_id)


func unregister_peer(peer_id: int) -> void:
	_peers.erase(peer_id)


func set_self_muted(username: String, muted: bool) -> void:
	_self_muted[username] = muted


func is_self_muted(username: String) -> bool:
	return bool(_self_muted.get(username, false))


# Called by ServerGame.handle_voice_frame after authenticating the sender.
func accept_frame(speaker: String, seq: int, pcm: PackedByteArray, sender_peer_id: int) -> void:
	if pcm.is_empty():
		return
	if is_self_muted(speaker):
		return
	if not _speakers.has(speaker):
		register_speaker(speaker)
	(_speakers[speaker] as _RingBuffer).append(pcm)
	for peer_id in _peers:
		if peer_id == sender_peer_id:
			continue
		Net.voice_frame_relay.rpc_id(peer_id, speaker, seq, pcm)


# For report_player: encode the rolling buffer as a WAV byte buffer.
func snapshot_wav(speaker: String) -> PackedByteArray:
	if not _speakers.has(speaker):
		return PackedByteArray()
	var pcm: PackedByteArray = (_speakers[speaker] as _RingBuffer).snapshot()
	if pcm.is_empty():
		return PackedByteArray()
	return WavWriter.wrap(pcm)
