class_name ServerMain extends Node

## Headless server entry point. Held by `scenes/boot/server_main.tscn`.
##
## Responsible for: creating the ENet listener, wiring multiplayer signals
## into ServerLobby, and announcing readiness in the log.
##
## The boot script sets `ServerMain.requested_port` before this scene is
## instantiated; we read it in _ready.

# Shared via the autoload name "ServerMain" registered in project.godot.
static var requested_port: int = 24565
static var running: bool = false


func _ready() -> void:
	var port: int = requested_port
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, 128)
	if err != OK:
		push_error("Failed to start server on port %d: %d" % [port, err])
		get_tree().quit(1)
		return
	multiplayer.multiplayer_peer = peer
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	running = true
	print("[Server] Listening on ENet port %d" % port)


func _on_peer_connected(peer_id: int) -> void:
	print("[Server] Peer connected: %d" % peer_id)
	ServerLobby.on_peer_connected(peer_id)


func _on_peer_disconnected(peer_id: int) -> void:
	print("[Server] Peer disconnected: %d" % peer_id)
	ServerLobby.on_peer_disconnected(peer_id)
