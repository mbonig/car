class_name UsernamePrompt extends Control

@onready var _input: LineEdit = $Center/VBox/Input
@onready var _btn: Button = $Center/VBox/Btn


func _ready() -> void:
	_btn.pressed.connect(_on_submit)
	_input.text_submitted.connect(func(_t): _on_submit())


func _on_submit() -> void:
	var n: String = _input.text.strip_edges()
	if n == "":
		return
	Username.set_username(n)
	get_tree().change_scene_to_file("res://scenes/menu/main_menu.tscn")
