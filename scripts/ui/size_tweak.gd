class_name SizeTweak extends PanelContainer

## TEMP: bottom-right floating slider for tuning GameSize.multiplier live in
## game. Once a final size is chosen, lock the value into GameSize defaults
## (or inline back into the per-file constants) and delete this script + its
## node in game_board.tscn.

const SLIDER_STEP: float = 0.05
const PANEL_MARGIN: int = 16
const SLIDER_MIN_WIDTH: int = 200

var _slider: HSlider
var _value_label: Label


func _ready() -> void:
	theme = AppTheme.MAIN
	mouse_filter = Control.MOUSE_FILTER_STOP
	# Anchor to bottom-right of parent CanvasLayer.
	anchor_left = 1.0
	anchor_top = 1.0
	anchor_right = 1.0
	anchor_bottom = 1.0
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	offset_right = -PANEL_MARGIN
	offset_bottom = -PANEL_MARGIN
	offset_left = 0
	offset_top = 0

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 10)
	add_child(hbox)

	var prefix := Label.new()
	prefix.text = "Size"
	prefix.add_theme_color_override("font_color", Palette.INK_MUTED)
	hbox.add_child(prefix)

	_slider = HSlider.new()
	_slider.min_value = GameSize.MIN_MULTIPLIER
	_slider.max_value = GameSize.MAX_MULTIPLIER
	_slider.step = SLIDER_STEP
	_slider.value = GameSize.multiplier
	_slider.custom_minimum_size = Vector2(SLIDER_MIN_WIDTH, 0)
	_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_slider.value_changed.connect(_on_slider_changed)
	hbox.add_child(_slider)

	_value_label = Label.new()
	_value_label.theme_type_variation = &"Mono"
	_value_label.custom_minimum_size = Vector2(48, 0)
	_value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_value_label.text = _format(GameSize.multiplier)
	hbox.add_child(_value_label)

	GameSize.multiplier_changed.connect(_on_external_change)


func _on_slider_changed(v: float) -> void:
	GameSize.multiplier = v
	_value_label.text = _format(v)


func _on_external_change(v: float) -> void:
	if not is_equal_approx(_slider.value, v):
		_slider.set_value_no_signal(v)
	_value_label.text = _format(v)


func _format(v: float) -> String:
	return "%.2fx" % v
