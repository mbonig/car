class_name LobbyMain extends Node

## Cloud lobby-task entry point. Held by `scenes/boot/lobby_main.tscn`.
##
## Differs from `server_main.gd` only in adding a TCP health server for the
## NLB target group health check. ServerLobby still owns lobby state; the
## refactor in handle_start_game routes game start through the sidecar
## instead of constructing a local ServerGame.

var _health_tcp: TCPServer = null


func _ready() -> void:
	var port: int = ServerMain.requested_port
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, 128)
	if err != OK:
		push_error("Failed to start lobby on port %d: %d" % [port, err])
		get_tree().quit(1)
		return
	multiplayer.multiplayer_peer = peer
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	ServerMain.running = true
	print("[Lobby] Listening on ENet UDP port %d" % port)

	_health_tcp = TCPServer.new()
	var hp: int = Const.health_port()
	var herr := _health_tcp.listen(hp)
	if herr == OK:
		print("[Lobby] Healthcheck on TCP port %d" % hp)
	else:
		push_warning("[Lobby] Health TCP bind failed on %d: %d" % [hp, herr])


func _process(_dt: float) -> void:
	# NLB health check is a plain TCP open/close. We accept the connection then
	# disconnect immediately — no handshake, no payload — so the NLB observes
	# a successful 3-way handshake within the health-check interval.
	if _health_tcp == null:
		return
	while _health_tcp.is_connection_available():
		var conn := _health_tcp.take_connection()
		if conn:
			conn.disconnect_from_host()


func _on_peer_connected(peer_id: int) -> void:
	print("[Lobby] Peer connected: %d" % peer_id)
	ServerLobby.on_peer_connected(peer_id)


func _on_peer_disconnected(peer_id: int) -> void:
	print("[Lobby] Peer disconnected: %d" % peer_id)
	ServerLobby.on_peer_disconnected(peer_id)
