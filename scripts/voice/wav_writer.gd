class_name WavWriter extends RefCounted

## Server-side helper. Wraps a raw int16 mono PCM buffer in a minimal RIFF/WAVE
## header so it can be uploaded to S3 as a self-describing audio file. No
## external deps; matches the format produced by VoiceCapture.

const SAMPLE_RATE_HZ: int = 16000
const NUM_CHANNELS: int = 1
const BITS_PER_SAMPLE: int = 16


static func wrap(pcm_int16_le: PackedByteArray) -> PackedByteArray:
	var byte_rate: int = SAMPLE_RATE_HZ * NUM_CHANNELS * BITS_PER_SAMPLE / 8
	var block_align: int = NUM_CHANNELS * BITS_PER_SAMPLE / 8
	var data_size: int = pcm_int16_le.size()
	var fmt_chunk_size: int = 16
	var riff_size: int = 4 + (8 + fmt_chunk_size) + (8 + data_size)

	var b := PackedByteArray()
	_append_str(b, "RIFF")
	_append_u32(b, riff_size)
	_append_str(b, "WAVE")
	_append_str(b, "fmt ")
	_append_u32(b, fmt_chunk_size)
	_append_u16(b, 1)                  # PCM
	_append_u16(b, NUM_CHANNELS)
	_append_u32(b, SAMPLE_RATE_HZ)
	_append_u32(b, byte_rate)
	_append_u16(b, block_align)
	_append_u16(b, BITS_PER_SAMPLE)
	_append_str(b, "data")
	_append_u32(b, data_size)
	b.append_array(pcm_int16_le)
	return b


static func _append_str(b: PackedByteArray, s: String) -> void:
	b.append_array(s.to_ascii_buffer())


static func _append_u16(b: PackedByteArray, v: int) -> void:
	b.append(v & 0xff)
	b.append((v >> 8) & 0xff)


static func _append_u32(b: PackedByteArray, v: int) -> void:
	b.append(v & 0xff)
	b.append((v >> 8) & 0xff)
	b.append((v >> 16) & 0xff)
	b.append((v >> 24) & 0xff)
