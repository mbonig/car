extends Node

## Centralized scene transition with a brief cream crossfade. Call:
##   Transitions.go("res://scenes/menu/main_menu.tscn")
## Falls back to plain change_scene_to_file if a transition is already running.

const FADE_OUT_SECONDS: float = 0.10
const FADE_IN_SECONDS: float = 0.10

var _layer: CanvasLayer = null
var _rect: ColorRect = null
var _busy: bool = false


func _ready() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = 128
	add_child(_layer)
	_rect = ColorRect.new()
	_rect.color = Palette.BG
	_rect.anchor_right = 1.0
	_rect.anchor_bottom = 1.0
	_rect.modulate = Color(1, 1, 1, 0)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(_rect)


func go(scene_path: String) -> void:
	if _busy:
		get_tree().change_scene_to_file(scene_path)
		return
	_busy = true
	var tween: Tween = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tween.tween_property(_rect, "modulate:a", 1.0, FADE_OUT_SECONDS)
	tween.tween_callback(func():
		get_tree().change_scene_to_file(scene_path))
	tween.tween_interval(0.0)
	tween.tween_property(_rect, "modulate:a", 0.0, FADE_IN_SECONDS)
	tween.tween_callback(func(): _busy = false)
