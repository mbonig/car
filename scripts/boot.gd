extends Node

## Boot routes the launch into one of these paths:
##   --server (COPS_MODE=lobby)  →  lobby_main.tscn (cloud lobby task)
##   --server (COPS_MODE=game)   →  game_main.tscn (cloud per-game task)
##   --server (no COPS_MODE)     →  server_main.tscn (monolithic local dev)
##   first launch (no --server)  →  username prompt
##   normal launch               →  main menu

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
	var port: int = Const.server_listen_port()
	# CLI --port still overrides the env var. Useful for running two dev
	# servers side-by-side without unsetting the env first.
	for i in args.size():
		if args[i] == "--port" and i + 1 < args.size():
			port = int(args[i + 1])
			break

	var mode := Const.server_mode()
	match mode:
		Const.MODE_LOBBY:
			print("[Boot] Starting lobby task on port %d (health %d)" % [port, Const.health_port()])
			ServerMain.requested_port = port
			_go_to(preload("res://scenes/boot/lobby_main.tscn"))
		Const.MODE_GAME:
			print("[Boot] Starting game task game_id=%s on port %d (health %d)" % [Const.game_id_env(), port, Const.health_port()])
			ServerMain.requested_port = port
			_go_to(preload("res://scenes/boot/game_main.tscn"))
		_:
			print("[Boot] Starting headless server on port %d (dev)" % port)
			ServerMain.requested_port = port
			_go_to(preload("res://scenes/boot/server_main.tscn"))
