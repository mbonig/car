extends SceneTree

# Quick smoke test: connect to a running server, say hello, list games, create
# a game, quit. Run alongside a headless server.
# Note: when launched with -s, autoloads are still added to /root, but they
# aren't accessible by name from this script's parse context — we have to
# resolve them through get_root().get_node().

const HOST := "127.0.0.1"
const PORT := 24565

var _step: int = 0
var _t0: float = 0.0
var _client: Node


func _initialize() -> void:
	print("[smoke_client] Starting")
	_t0 = Time.get_unix_time_from_system()
	process_frame.connect(_tick)


func _tick() -> void:
	if _client == null:
		_client = root.get_node_or_null("ClientNet")
		if _client == null:
			# Autoload not yet present.
			return
		_client.connect("connection_state_changed", Callable(self, "_on_state"))
		_client.connect("hello_acked", Callable(self, "_on_hello"))
		_client.connect("games_listed", Callable(self, "_on_games"))
		_client.connect("game_created_signal", Callable(self, "_on_created"))
		_client.connect("error_received", Callable(self, "_on_err"))

	var elapsed: float = Time.get_unix_time_from_system() - _t0
	if _step == 0 and elapsed > 0.2:
		print("[smoke_client] Connecting to %s:%d" % [HOST, PORT])
		var err: int = _client.call("connect_to_server", HOST, PORT)
		if err != OK:
			print("[smoke_client] Connect error: %d" % err)
			quit(1)
			return
		_step = 1
	if elapsed > 6.0:
		print("[smoke_client] TIMEOUT at step %d" % _step)
		quit(1)


func _on_state(state: String) -> void:
	print("[smoke_client] state=%s" % state)
	if state == "connected":
		_client.call("send_hello", "tester")
		_step = 2


func _on_err(code: String, message: String) -> void:
	print("[smoke_client] error code=%s msg=%s" % [code, message])


func _on_hello(username: String) -> void:
	print("[smoke_client] hello_acked username=%s" % username)
	_step = 3
	_client.call("send_list_games")


func _on_games(games: Array) -> void:
	print("[smoke_client] games_listed count=%d" % games.size())
	if _step == 3:
		_step = 4
		_client.call("send_create_game", "smoke test", "sample_hex")
	elif _step == 5:
		# Confirm our created game appears.
		if games.size() >= 1:
			print("[smoke_client] OK — created game appears in listing")
			quit(0)
		else:
			print("[smoke_client] FAIL — created game not in listing")
			quit(1)


func _on_created(game_id: String) -> void:
	print("[smoke_client] game_created id=%s" % game_id)
	_step = 5
	_client.call("send_list_games")
