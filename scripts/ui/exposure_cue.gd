class_name ExposureCue extends Control

## Translucent banner that announces an exposure round (spec §5.3): the rounds
## on which the Robber's location is revealed to the cops. Fades in, holds,
## fades out — same rhythm as TurnCue. Mounted on the GameBoard's UI
## CanvasLayer; doesn't block board input (mouse_filter = IGNORE everywhere).

const FADE_IN: float = 0.25
const HOLD: float = 1.4
const FADE_OUT: float = 0.75
const FONT_SIZE: int = 64
const COP_TEXT: String = "Robber exposed!"
const ROBBER_TEXT: String = "You're exposed!"

var _pill: PanelContainer
var _label: Label
var _tween: Tween = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	anchor_right = 1.0
	anchor_bottom = 1.0
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.anchor_right = 1.0
	center.anchor_bottom = 1.0
	# Sit a bit lower than TurnCue so the two can coexist on a turn that also
	# happens to be an exposure round.
	center.anchor_top = 0.30
	center.anchor_bottom = 0.78
	add_child(center)

	_pill = PanelContainer.new()
	_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	var bg: Color = Palette.PANEL.lerp(Palette.ROBBER, 0.16)
	bg.a = 0.88
	sb.bg_color = bg
	sb.border_color = Palette.ROBBER
	sb.border_color.a = 0.55
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(24)
	sb.content_margin_left = 40
	sb.content_margin_right = 40
	sb.content_margin_top = 16
	sb.content_margin_bottom = 16
	sb.shadow_color = Palette.PANEL_SHADOW
	sb.shadow_size = 0
	sb.shadow_offset = Vector2(0, 6)
	_pill.add_theme_stylebox_override("panel", sb)
	center.add_child(_pill)

	_label = Label.new()
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.text = COP_TEXT
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var font: Font = AppTheme.fraunces_semibold if AppTheme != null and AppTheme.fraunces_semibold != null else null
	if font != null:
		_label.add_theme_font_override("font", font)
	_label.add_theme_font_size_override("font_size", FONT_SIZE)
	_label.add_theme_color_override("font_color", Palette.ROBBER)
	_pill.add_child(_label)

	modulate.a = 0.0
	visible = false


func flash(local_is_robber: bool) -> void:
	if _label != null:
		_label.text = ROBBER_TEXT if local_is_robber else COP_TEXT
	if _tween != null and _tween.is_valid():
		_tween.kill()
	visible = true
	modulate.a = 0.0
	_pill.pivot_offset = _pill.size / 2.0
	_pill.scale = Vector2(0.92, 0.92)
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
