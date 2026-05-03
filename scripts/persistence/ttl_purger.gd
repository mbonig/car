class_name TtlPurger extends Node

## Periodic cleanup of finished games whose ttl_unix has passed. Runs on the
## server only. Add as a child of ServerLobby in server mode.

@export var check_interval_seconds: float = 60.0

var _timer: Timer


func _ready() -> void:
	_timer = Timer.new()
	_timer.wait_time = check_interval_seconds
	_timer.autostart = true
	add_child(_timer)
	_timer.timeout.connect(_purge_pass)


func _purge_pass() -> void:
	var now: int = int(Time.get_unix_time_from_system())
	# Iterate live games in ServerLobby first; those are the source of truth.
	var to_kill: Array = []
	for g_id in ServerLobby.games:
		var sg: ServerGame = ServerLobby.games[g_id]
		if sg.game.status == Const.STATUS_FINISHED and sg.game.ttl_unix > 0 and sg.game.ttl_unix <= now:
			to_kill.append(g_id)
	for g_id in to_kill:
		print("[TtlPurger] Removing expired game %s" % g_id)
		var sg: ServerGame = ServerLobby.games[g_id]
		ServerLobby.games.erase(g_id)
		sg.queue_free()
		ServerStore.purge_game(g_id)
	# Also sweep on-disk game dirs whose game.json says expired but aren't in memory.
	for g_id in ServerStore.list_game_ids():
		if ServerLobby.games.has(g_id):
			continue
		var loaded: Dictionary = ServerStore.load_game(g_id)
		if loaded.is_empty():
			continue
		var rec: GameRecord = loaded["game"]
		if rec.status == Const.STATUS_FINISHED and rec.ttl_unix > 0 and rec.ttl_unix <= now:
			ServerStore.purge_game(g_id)
