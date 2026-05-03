class_name WinnerOverlay extends Control

signal close_requested
signal replay_requested

@onready var _label: Label = $Center/VBox/Label
@onready var _close_btn: Button = $Center/VBox/HBox/CloseBtn
@onready var _replay_btn: Button = $Center/VBox/HBox/ReplayBtn


func _ready() -> void:
	visible = false
	_close_btn.pressed.connect(func(): close_requested.emit())
	_replay_btn.pressed.connect(func(): replay_requested.emit())


func show_winner(winner: String) -> void:
	if winner == Const.WINNER_COPS:
		_label.text = "Cops win — they caught the Robber."
		_label.add_theme_color_override("font_color", Color("#3498db"))
	else:
		_label.text = "Robber wins — escaped for 15 rounds."
		_label.add_theme_color_override("font_color", Const.ROBBER_COLOR)
	visible = true
