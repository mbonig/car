class_name TurnCue extends Control

## Translucent "Your turn" interstitial. Fades in, holds, fades out — total
## ~2 seconds. Mounted on the GameBoard's UI CanvasLayer; doesn't block board
## input (mouse_filter = IGNORE on every child).

const FADE_IN: float = 0.25
const HOLD: float = 1.0
const FADE_OUT: float = 0.75
const FONT_SIZE: int = 96

var _pill: PanelContainer
var _tween: Tween = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	anchor_right = 1.0
	anchor_bottom = 1.0
	# Build the centered pill child.
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.anchor_right = 1.0
	center.anchor_bottom = 1.0
	# Place the pill ~25% down from the top so it doesn't sit over pieces.
	center.anchor_top = 0.0
	center.anchor_bottom = 0.5
	add_child(center)

	_pill = PanelContainer.new()
	_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	var bg: Color = Palette.PANEL.lerp(Palette.ACCENT_BLUE, 0.10)
	bg.a = 0.85
	sb.bg_color = bg
	sb.border_color = Palette.ACCENT_BLUE
	sb.border_color.a = 0.45
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(28)
	sb.content_margin_left = 48
	sb.content_margin_right = 48
	sb.content_margin_top = 18
	sb.content_margin_bottom = 18
	sb.shadow_color = Palette.PANEL_SHADOW
	sb.shadow_size = 0
	sb.shadow_offset = Vector2(0, 6)
	_pill.add_theme_stylebox_override("panel", sb)
	center.add_child(_pill)

	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.text = "Your turn"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var font: Font = AppTheme.fraunces_semibold if AppTheme != null and AppTheme.fraunces_semibold != null else null
	if font != null:
		label.add_theme_font_override("font", font)
	label.add_theme_font_size_override("font_size", FONT_SIZE)
	label.add_theme_color_override("font_color", Palette.INK)
	_pill.add_child(label)

	modulate.a = 0.0
	visible = false


func flash() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	visible = true
	modulate.a = 0.0
	_pill.pivot_offset = _pill.size / 2.0
	_pill.scale = Vector2(0.92, 0.92)
	# resized fires after the first layout pass with real size — re-center pivot.
	if not _pill.resized.is_connected(_recenter_pivot):
		_pill.resized.connect(_recenter_pivot)
	_tween = create_tween()
	_tween.set_parallel(true)
	_tween.tween_property(self, "modulate:a", 1.0, FADE_IN).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_tween.tween_property(_pill, "scale", Vector2.ONE, FADE_IN).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.set_parallel(false)
	_tween.tween_interval(HOLD)
	_tween.tween_property(self, "modulate:a", 0.0, FADE_OUT).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	_tween.tween_callback(func(): visible = false)


func _recenter_pivot() -> void:
	if _pill != null:
		_pill.pivot_offset = _pill.size / 2.0
