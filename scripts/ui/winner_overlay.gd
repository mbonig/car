class_name WinnerOverlay extends Control

signal close_requested
signal replay_requested

@onready var _label: Label = $Center/VBox/Label
@onready var _close_btn: Button = $Center/VBox/HBox/CloseBtn
@onready var _replay_btn: Button = $Center/VBox/HBox/ReplayBtn


func _ready() -> void:
	visible = false
	print("[WO] _ready: close_btn=%s replay_btn=%s" % [_close_btn, _replay_btn])
	_close_btn.pressed.connect(func():
		print("[WO] CloseBtn pressed → emit close_requested")
		close_requested.emit())
	_replay_btn.pressed.connect(func():
		print("[WO] ReplayBtn pressed → emit replay_requested")
		replay_requested.emit())


func show_winner(winner: String) -> void:
	if winner == Const.WINNER_COPS:
		_label.text = "Cops win — they caught the Robber."
		_label.add_theme_color_override("font_color", Color("#3498db"))
	else:
		_label.text = "Robber wins — escaped for 15 rounds."
		_label.add_theme_color_override("font_color", Const.ROBBER_COLOR)
	visible = true
	print("[WO] show_winner(%s): visible=%s mouse_filter=%d" % [winner, visible, mouse_filter])
