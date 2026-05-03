class_name GameBoard extends Node2D

## Integrates MapView + HUD + WinnerOverlay + (optional) LocalGame for hot-seat.
##
## In Phase 2 (no networking), GameBoard owns a LocalGame and renders the
## current turn-holder's view. Between turns, a "Pass device to <next>"
## interlude blocks input until the next player taps to start their turn.
##
## In Phase 3, GameBoard will be reused by the networked client with a
## fixed local_player; it just listens for state from ClientNet.

signal back_to_menu
signal replay_requested(game_id: String)

@onready var _map_view: MapView = $MapView
@onready var _hud: HUD = $UI/HUD
@onready var _winner_overlay: WinnerOverlay = $UI/WinnerOverlay
@onready var _pass_overlay: Control = $UI/PassOverlay
@onready var _pass_label: Label = $UI/PassOverlay/Center/VBox/Label
@onready var _pass_btn: Button = $UI/PassOverlay/Center/VBox/Btn

const PlayerPieceScene := preload("res://scenes/game/player_piece.tscn")

var _local_game: LocalGame = null
var _viewer: String = "" # whose view we're currently rendering (hot-seat)
var _pieces: Dictionary = {} # username -> PlayerPiece

# Networked mode state
var _net_game_id: String = ""
var _net_local_player: String = ""
var _net_game: GameRecord = null
var _net_players: Dictionary = {} # name -> GamePlayer
var _net_map: GameMap = null


func _ready() -> void:
	print("[GB] _ready: $UI=%s _winner_overlay=%s" % [$UI, _winner_overlay])
	_winner_overlay.close_requested.connect(_on_back)
	_winner_overlay.replay_requested.connect(_on_replay)
	_pass_btn.pressed.connect(_on_pass_acknowledged)
	_pass_overlay.visible = false
	_map_view.node_clicked.connect(_on_node_clicked)
	_hud.exposed_chip_clicked.connect(_on_exposed_chip_clicked)
	print("[GB] _ready: connections wired (close_requested → _on_back, replay_requested → _on_replay)")


# Networked entry point. The MapView is built from nodes/edges that arrive
# in the first game_updated payload (server snapshots the map into the
# GameRecord at start time).
func start_networked(game_id: String, local_player: String) -> void:
	_net_game_id = game_id
	_net_local_player = local_player
	ClientNet.game_updated_signal.connect(_on_net_game_updated)
	ClientNet.player_updated_signal.connect(_on_net_player_updated)
	ClientNet.player_added_signal.connect(_on_net_player_added)
	ClientNet.player_removed_signal.connect(_on_net_player_removed)
	ClientNet.turn_started_signal.connect(_on_net_turn_started)
	ClientNet.error_received.connect(_on_net_error)
	# Apply any cached state immediately.
	if ClientNet.games.has(game_id):
		_on_net_game_updated(game_id, ClientNet.games[game_id])
	if ClientNet.players_by_game.has(game_id):
		for name in (ClientNet.players_by_game[game_id] as Dictionary):
			_on_net_player_updated(game_id, ClientNet.players_by_game[game_id][name])


func _on_net_game_updated(g_id: String, data: Dictionary) -> void:
	if g_id != _net_game_id:
		return
	_net_game = GameRecord.from_dict(data)
	# First time? Build the map view.
	if _net_map == null:
		_net_map = GameMap.new()
		_net_map.nodes = _net_game.nodes
		_net_map.edges = _net_game.edges
		_map_view.set_map(_net_map)
	_render_networked()
	if _net_game.status == Const.STATUS_FINISHED:
		_winner_overlay.show_winner(_net_game.winner)


func _on_net_player_updated(g_id: String, p: Dictionary) -> void:
	if g_id != _net_game_id:
		return
	var gp := GamePlayer.from_dict(p)
	_net_players[gp.player_name] = gp
	_render_networked()


func _on_net_player_added(g_id: String, p: Dictionary) -> void:
	_on_net_player_updated(g_id, p)


func _on_net_player_removed(g_id: String, name: String) -> void:
	if g_id != _net_game_id:
		return
	_net_players.erase(name)
	_render_networked()


func _on_net_turn_started(g_id: String, _current_turn: String, deadline_unix_ms: int) -> void:
	if g_id != _net_game_id:
		return
	_hud.set_turn_deadline(deadline_unix_ms)


func _on_net_error(_code: String, message: String) -> void:
	push_warning("Server error: " + message)


func _render_networked() -> void:
	if _net_game == null:
		return
	_hud.update_state(_net_game, _net_local_player)
	# Build a list of player dicts for the renderer (already filtered by server).
	var pdicts: Array = []
	for name in _net_players:
		pdicts.append((_net_players[name] as GamePlayer).to_dict())
	_redraw_pieces(pdicts, _net_game)
	# Highlight legal targets if it's our turn.
	_map_view.clear_highlights()
	if _net_game.current_turn == _net_local_player and _net_game.status != Const.STATUS_FINISHED:
		var me: GamePlayer = _net_players.get(_net_local_player, null)
		if me != null:
			if _net_game.status == Const.STATUS_SETUP:
				for n in _net_game.nodes:
					_map_view.highlight_node(n.id, true)
			elif _net_game.status == Const.STATUS_PLAYING and me.location != "":
				for nid in GraphUtils.neighbors(_net_game.edges, me.location):
					_map_view.highlight_node(nid, true)


# Hot-seat entry point.
func start_hotseat(g: GameRecord, p_list: Array, m: GameMap) -> void:
	_local_game = LocalGame.new()
	add_child(_local_game)
	_local_game.setup(g, p_list, m)
	_local_game.move_resolved.connect(_on_move_resolved)
	_local_game.game_finished.connect(_on_game_finished)
	_map_view.set_map(m)
	_viewer = g.current_turn
	_render_for_viewer()


func _render_for_viewer() -> void:
	if _local_game == null or _viewer == "":
		return
	var view: Dictionary = _local_game.get_view_for(_viewer)
	var game_dict: Dictionary = view["game"]
	var player_dicts: Array = view["players"]
	# Reconstruct typed objects for the HUD (cheap; these are tiny).
	var g: GameRecord = GameRecord.from_dict(game_dict)
	# Update HUD.
	_hud.update_state(g, _viewer)
	# Update player pieces.
	_redraw_pieces(player_dicts, g)
	# Highlight legal targets for the local viewer if it's their turn.
	_map_view.clear_highlights()
	if g.current_turn == _viewer and g.status != Const.STATUS_FINISHED:
		for target_id in _local_game.legal_targets_for_current_turn():
			_map_view.highlight_node(target_id, true)


func _redraw_pieces(player_dicts: Array, g: GameRecord) -> void:
	var seen: Dictionary = {}
	for pd in player_dicts:
		var name: String = pd["player_name"]
		var loc: String = pd["location"]
		seen[name] = true
		if loc == "":
			# Hidden or unplaced; remove any visible piece.
			if _pieces.has(name):
				_pieces[name].queue_free()
				_pieces.erase(name)
			continue
		var piece: PlayerPiece = _pieces.get(name)
		if piece == null:
			piece = PlayerPieceScene.instantiate()
			piece.setup(name.substr(0, 1).to_upper(), _color_for(name, g))
			_map_view.get_pieces_root().add_child(piece)
			_pieces[name] = piece
		var node: MapNode = g.find_node(loc)
		if node != null:
			piece.position = node.position
	# Drop pieces for any player no longer present.
	for k in _pieces.keys():
		if not seen.has(k):
			_pieces[k].queue_free()
			_pieces.erase(k)


static func _color_for(username: String, g: GameRecord) -> Color:
	if username == g.robber:
		return Const.ROBBER_COLOR
	for i in g.cops.size():
		if g.cops[i] == username:
			return Const.cop_color(i)
	return Color.WHITE


func _on_node_clicked(node_id: String) -> void:
	# Networked mode: dispatch via ClientNet; server validates.
	if _net_game_id != "":
		if _net_game == null or _net_game.status == Const.STATUS_FINISHED:
			return
		if _net_game.current_turn != _net_local_player:
			return
		ClientNet.send_move_to_node(_net_game_id, node_id)
		return
	# Hot-seat mode.
	if _local_game == null:
		return
	if _viewer != _local_game.game.current_turn:
		return
	if _local_game.game.status == Const.STATUS_FINISHED:
		return
	var legal: Array = _local_game.legal_targets_for_current_turn()
	if not legal.has(node_id):
		return
	_local_game.try_move(_viewer, node_id)


func _on_move_resolved(username: String, _prev: String, _target: String, _is_robber: bool) -> void:
	# In hot-seat, if there's a next turn that belongs to a different player,
	# show the "pass device" interlude. Otherwise just rerender.
	if _local_game.game.status == Const.STATUS_FINISHED:
		_render_for_viewer()
		return
	var next_player: String = _local_game.game.current_turn
	if next_player == _viewer:
		_render_for_viewer()
		return
	# Show pass-device overlay; clear pieces from screen so the next player
	# doesn't see the previous viewer's secrets in transition.
	_clear_pieces()
	_pass_label.text = "Pass device to %s" % next_player
	_pass_overlay.visible = true
	_pass_btn.text = "Tap to begin %s's turn" % next_player


func _on_pass_acknowledged() -> void:
	_pass_overlay.visible = false
	_viewer = _local_game.game.current_turn
	_render_for_viewer()


func _clear_pieces() -> void:
	for piece in _pieces.values():
		piece.queue_free()
	_pieces.clear()


func _on_game_finished(winner: String) -> void:
	# Final reveal: render game state from the Robber's view (everything visible)
	# but only ever expose with `recipient = robber` so all-finished filtering
	# already gives the full picture. Use the actual robber name as recipient.
	if _local_game.game.robber != "":
		_viewer = _local_game.game.robber
	_render_for_viewer()
	_winner_overlay.show_winner(winner)


func _on_back() -> void:
	print("[GB] _on_back fired")
	if _swapping:
		print("[GB] _on_back: already swapping, ignoring")
		return
	_swapping = true
	call_deferred("_swap_to_main_menu")


func _swap_to_main_menu() -> void:
	print("[GB] _swap_to_main_menu running")
	var tree: SceneTree = get_tree()
	var parent: Node = get_parent()
	if parent != null:
		parent.remove_child(self)
		print("[GB] removed self from tree")
	_purge_stale_scene_nodes(tree)
	var menu_scene: PackedScene = load("res://scenes/menu/main_menu.tscn")
	var menu: Node = menu_scene.instantiate()
	tree.root.add_child(menu)
	tree.current_scene = menu
	print("[GB] root children after swap:")
	for c in tree.root.get_children():
		print("  - %s (%s)" % [c.name, c.get_class()])
	# Already detached; delete immediately rather than queue_free.
	free()


func _on_replay() -> void:
	print("[GB] _on_replay fired")
	if _swapping:
		print("[GB] _on_replay: already swapping, ignoring")
		return
	_swapping = true
	if _local_game != null:
		_pending_replay_payload = [_local_game.game.to_dict(), _moves_to_dicts(_local_game)]
		call_deferred("_swap_to_replay")
		return
	if _net_game_id != "":
		print("[GB] _on_replay: net path; requesting replay from server")
		ClientNet.replay_received.connect(_on_replay_received, CONNECT_ONE_SHOT)
		ClientNet.send_request_replay(_net_game_id)


var _pending_replay_payload: Array = []
var _swapping: bool = false


func _on_replay_received(_g_id: String, game_data: Dictionary, moves: Array) -> void:
	_pending_replay_payload = [game_data, moves]
	call_deferred("_swap_to_replay")


func _swap_to_replay() -> void:
	print("[GB] _swap_to_replay running")
	var tree: SceneTree = get_tree()
	var parent: Node = get_parent()
	if parent != null:
		parent.remove_child(self)
		print("[GB] removed self from tree")
	_purge_stale_scene_nodes(tree)
	var scene: PackedScene = load("res://scenes/replay/replay.tscn")
	var rp: ReplayPlayer = scene.instantiate()
	tree.root.add_child(rp)
	tree.current_scene = rp
	rp.load_replay(_pending_replay_payload[0], _pending_replay_payload[1])
	print("[GB] root children after replay swap:")
	for c in tree.root.get_children():
		print("  - %s (%s)" % [c.name, c.get_class()])
	free()


# Sweep root of any stray scene nodes left over from earlier transitions.
# Anything that isn't an autoload or the SceneTree's edited_scene_root is
# fair game — these are the leak targets.
const _AUTOLOAD_NAMES := ["Const", "Username", "Net", "ServerLobby", "ClientNet"]


static func _purge_stale_scene_nodes(tree: SceneTree) -> void:
	var to_kill: Array = []
	for c in tree.root.get_children():
		if c.name in _AUTOLOAD_NAMES:
			continue
		to_kill.append(c)
	for n in to_kill:
		print("[GB] purging stale root child: %s (%s)" % [n.name, n.get_class()])
		tree.root.remove_child(n)
		n.free()


func _launch_replay(game_dict: Dictionary, moves_arr: Array) -> void:
	# Legacy entry; route through the new swap path.
	_pending_replay_payload = [game_dict, moves_arr]
	call_deferred("_swap_to_replay")


static func _moves_to_dicts(lg: LocalGame) -> Array:
	var out: Array = []
	# LocalGame doesn't currently keep a MoveAction log — derive from the
	# game's robber_moves and the per-player current locations is insufficient.
	# Instead, we instrument LocalGame to keep a moves array. (See its update
	# below.)
	if lg.has_method("get_moves_log"):
		for m in lg.get_moves_log():
			out.append(m.to_dict())
	return out


func _on_exposed_chip_clicked(node_id: String) -> void:
	var n: MapNode = _local_game.game.find_node(node_id)
	if n != null:
		_map_view.center_on(n.position)
