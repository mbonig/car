class_name WinnerOverlay extends Control

signal close_requested
signal replay_requested

@onready var _label: Label = $Center/Card/VBox/Label
@onready var _close_btn: Button = $Center/Card/VBox/HBox/CloseBtn
@onready var _replay_btn: Button = $Center/Card/VBox/HBox/ReplayBtn
@onready var _headline: Label = $Center/Card/VBox/Headline
@onready var _backdrop: ColorRect = $Backdrop
@onready var _card: PanelContainer = $Center/Card

var _enter_tween: Tween = null


func _ready() -> void:
	visible = false
	theme = AppTheme.MAIN
	ButtonFx.attach(_close_btn)
	ButtonFx.attach(_replay_btn)
	_card.pivot_offset = _card.size / 2.0
	_card.resized.connect(func(): _card.pivot_offset = _card.size / 2.0)
	_close_btn.pressed.connect(func(): close_requested.emit())
	_replay_btn.pressed.connect(func(): replay_requested.emit())


func show_winner(winner: String) -> void:
	if winner == Const.WINNER_COPS:
		_headline.text = "Cops Win"
		_headline.add_theme_color_override("font_color", Palette.cop_color(0))
		_label.text = "They caught the Robber."
	else:
		_headline.text = "Robber Wins"
		_headline.add_theme_color_override("font_color", Palette.ROBBER)
		_label.text = "Escaped for 15 rounds."
	visible = true
	_play_enter()


func _play_enter() -> void:
	if _enter_tween != null and _enter_tween.is_valid():
		_enter_tween.kill()
	_card.scale = Vector2(0.92, 0.92)
	_card.modulate.a = 0.0
	_backdrop.modulate.a = 0.0
	_enter_tween = create_tween().set_parallel(true)
	_enter_tween.tween_property(_backdrop, "modulate:a", 1.0, 0.18).set_trans(Tween.TRANS_SINE)
	_enter_tween.tween_property(_card, "modulate:a", 1.0, 0.22).set_trans(Tween.TRANS_SINE)
	_enter_tween.tween_property(_card, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
