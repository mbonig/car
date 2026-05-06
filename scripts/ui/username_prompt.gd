class_name UsernamePrompt extends Control

@onready var _input: LineEdit = $Center/Card/VBox/Input
@onready var _btn: Button = $Center/Card/VBox/Btn


func _ready() -> void:
	theme = AppTheme.MAIN
	ButtonFx.attach_recursive(self)
	_btn.pressed.connect(_on_submit)
	_input.text_submitted.connect(func(_t): _on_submit())


func _on_submit() -> void:
	var n: String = _input.text.strip_edges()
	if n == "":
		return
	Username.set_username(n)
	Transitions.go("res://scenes/menu/main_menu.tscn")
