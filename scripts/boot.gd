extends Node

## Boot routes the launch into one of three paths:
##   --server [--port N]   →  start the headless server (no UI)
##   first launch          →  username prompt
##   normal launch         →  main menu

const DEFAULT_PORT := 24565


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.has("--server"):
		_start_server(args)
		return

	if Username.has_name():
		_go_to(preload("res://scenes/menu/main_menu.tscn"))
	else:
		_go_to(preload("res://scenes/boot/username_prompt.tscn"))


func _go_to(scene: PackedScene) -> void:
	call_deferred("_do_change_scene", scene)


func _do_change_scene(scene: PackedScene) -> void:
	get_tree().change_scene_to_packed(scene)


func _start_server(args: PackedStringArray) -> void:
	var port: int = DEFAULT_PORT
	for i in args.size():
		if args[i] == "--port" and i + 1 < args.size():
			port = int(args[i + 1])
			break
	print("[Boot] Starting headless server on port %d" % port)
	# The ServerMain script in the server scene reads the port from a static
	# field. Set BEFORE swapping scenes so it's visible during _ready.
	ServerMain.requested_port = port
	var server_scene: PackedScene = preload("res://scenes/boot/server_main.tscn")
	call_deferred("_do_change_scene", server_scene)
