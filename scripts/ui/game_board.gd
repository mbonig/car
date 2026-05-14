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
@onready var _pass_label: Label = $UI/PassOverlay/Center/Card/VBox/Label
@onready var _pass_btn: Button = $UI/PassOverlay/Center/Card/VBox/Btn
@onready var _turn_cue: Control = $UI/TurnCue
@onready var _exposure_cue: Control = $UI/ExposureCue

var _mole_vote_modal: MoleVoteModal = null
var _mole_vote_banner: Label = null
var _last_seen_exposure_until: int = -1

const PlayerPieceScene := preload("res://scenes/game/player_piece.tscn")
const HighlighterScene := preload("res://scenes/game/highlighter.tscn")
const HIGHLIGHTER_SEND_HZ: float = 30.0

var _local_game: LocalGame = null
var _viewer: String = "" # whose view we're currently rendering (hot-seat)
var _pieces: Dictionary = {} # username -> PlayerPiece
# Tracks the last-rendered current_turn so we can flash a "Your turn" cue
# only on transitions into the local player's turn (not on every state push).
# "" before the first render keeps us from flashing on initial state load.
var _last_seen_turn: String = ""

# Networked mode state
var _net_game_id: String = ""
var _net_local_player: String = ""
var _net_game: GameRecord = null
var _net_players: Dictionary = {} # name -> GamePlayer
var _net_map: GameMap = null
var _voice_capture: VoiceCapture
var _voice_playback: VoicePlayback

# Highlighter state (spec §19). Cops broadcast their cursor; remote pointers
# are drawn under MapView's pieces root.
var _highlighters: Dictionary = {} # player_name -> Highlighter
var _hovered_node_id: String = ""
var _hl_send_accum: float = 0.0
var _hl_last_sent_pos: Vector2 = Vector2.INF
var _cursor_overridden: bool = false


func _ready() -> void:
	_pass_overlay.theme = AppTheme.MAIN
	ButtonFx.attach_recursive($UI)
	set_process(true)
	_winner_overlay.close_requested.connect(_on_back)
	_winner_overlay.replay_requested.connect(_on_replay)
	_pass_btn.pressed.connect(_on_pass_acknowledged)
	_pass_overlay.visible = false
	_map_view.node_clicked.connect(_on_node_clicked)
	_map_view.node_hovered.connect(_on_hl_node_hovered)
	_map_view.node_unhovered.connect(_on_hl_node_unhovered)
	_hud.exposed_chip_clicked.connect(_on_exposed_chip_clicked)
	_hud.exposed_chip_hovered.connect(_on_exposed_chip_hovered)
	_hud.player_name_clicked.connect(_on_player_name_clicked)
	_hud.player_name_hovered.connect(_on_player_name_hovered)
	_hud.call_mole_vote_pressed.connect(_on_call_mole_vote_pressed)
	_install_mole_vote_overlay()


func _exit_tree() -> void:
	if _net_game_id != "" and ClientNet.current_room_id == _net_game_id:
		ClientNet.current_room_id = ""
	if _cursor_overridden:
		Input.set_default_cursor_shape(Input.CURSOR_ARROW)
		_cursor_overridden = false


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
	ClientNet.voice_frame_signal.connect(_on_voice_frame)
	ClientNet.report_ack_signal.connect(_on_report_ack)
	ClientNet.highlighter_updated_signal.connect(_on_net_highlighter)
	ClientNet.mole_vote_resolved_signal.connect(_on_mole_vote_resolved)
	# Spec §18: voice continues from the waiting room into the game.
	ClientNet.current_room_id = game_id
	_voice_playback = VoicePlayback.new()
	add_child(_voice_playback)
	_voice_capture = VoiceCapture.new()
	_voice_capture.room_id = game_id
	add_child(_voice_capture)
	# Apply any cached state immediately.
	if ClientNet.games.has(game_id):
		_on_net_game_updated(game_id, ClientNet.games[game_id])
	if ClientNet.players_by_game.has(game_id):
		for name in (ClientNet.players_by_game[game_id] as Dictionary):
			_on_net_player_updated(game_id, ClientNet.players_by_game[game_id][name])


func _on_voice_frame(speaker: String, seq: int, pcm: PackedByteArray) -> void:
	if _voice_playback != null:
		_voice_playback.on_frame(speaker, seq, pcm)


func _on_report_ack(_report_id: String, ok: bool, message: String) -> void:
	if not ok:
		push_warning("Voice report failed: " + message)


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
		_map_view.fit_view_to_map()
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
	if _highlighters.has(name):
		(_highlighters[name] as Node).queue_free()
		_highlighters.erase(name)
	_render_networked()


func _on_net_turn_started(g_id: String, _current_turn: String, deadline_unix_ms: int) -> void:
	if g_id != _net_game_id:
		return
	_hud.set_turn_deadline(deadline_unix_ms)


func _on_net_error(_code: String, message: String) -> void:
	push_warning("Server error: " + message)


func _on_hl_node_hovered(node_id: String) -> void:
	_hovered_node_id = node_id


func _on_hl_node_unhovered(node_id: String) -> void:
	if _hovered_node_id == node_id:
		_hovered_node_id = ""


func _on_net_highlighter(player_name: String, world_pos: Vector2) -> void:
	if _net_game == null:
		return
	if player_name == _net_local_player:
		return
	var hl: Highlighter = _highlighters.get(player_name, null)
	if hl == null:
		hl = HighlighterScene.instantiate()
		hl.setup(player_name, _color_for(player_name, _net_game))
		_map_view.get_pieces_root().add_child(hl)
		_highlighters[player_name] = hl
	hl.position = world_pos


func _process(delta: float) -> void:
	if _net_game_id == "" or _net_game == null:
		return
	if _net_game.status == Const.STATUS_FINISHED:
		_set_cursor_override(false)
		return
	# Only cops produce a highlighter (spec §19).
	if _net_local_player == _net_game.robber:
		return
	if not _net_game.cops.has(_net_local_player):
		return
	# Suppress sending while hovered over a node during our own turn so the
	# user can click to move; switch the cursor to a pointing-hand affordance.
	var our_turn_over_node: bool = _net_game.current_turn == _net_local_player and _hovered_node_id != ""
	_set_cursor_override(our_turn_over_node)
	if our_turn_over_node:
		return
	# Don't send when our window isn't focused or the cursor is outside the
	# viewport — the reported mouse position is meaningless in those cases and
	# would teleport the remote highlighter offscreen.
	var win: Window = get_window()
	if win == null or not win.has_focus():
		return
	var vp: Viewport = get_viewport()
	if not vp.get_visible_rect().has_point(vp.get_mouse_position()):
		return
	_hl_send_accum += delta
	if _hl_send_accum < 1.0 / HIGHLIGHTER_SEND_HZ:
		return
	_hl_send_accum = 0.0
	var p: Vector2 = _map_view.get_camera().get_global_mouse_position()
	# No distance gate: unreliable_ordered drops packets, so emitting at the
	# steady throttle rate keeps the receiver's view from drifting when the
	# cursor stops or leaves the canvas.
	_hl_last_sent_pos = p
	ClientNet.send_update_highlighter(_net_game_id, p)


func _set_cursor_override(on: bool) -> void:
	if on == _cursor_overridden:
		return
	_cursor_overridden = on
	Input.set_default_cursor_shape(Input.CURSOR_POINTING_HAND if on else Input.CURSOR_ARROW)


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
	_maybe_flash_turn_cue(_net_game.current_turn, _net_local_player, _net_game.status, _net_game.round, _net_game.robber)
	_sync_mole_vote_modal()
	_maybe_flash_post_expulsion_exposure_cue()


# ───── Mole vote UI (openspec/specs/mole-vote) ─────

func _install_mole_vote_overlay() -> void:
	_mole_vote_modal = MoleVoteModal.new()
	_mole_vote_modal.vote_cast.connect(_on_vote_cast)
	$UI.add_child(_mole_vote_modal)
	# Result banner: a transient Label that the resolved signal fills in. Sits
	# at the top under the HUD so it doesn't fight for the exposure-cue slot.
	_mole_vote_banner = Label.new()
	_mole_vote_banner.anchor_left = 0.5
	_mole_vote_banner.anchor_right = 0.5
	_mole_vote_banner.anchor_top = 0.0
	_mole_vote_banner.offset_top = 76
	_mole_vote_banner.offset_left = -260
	_mole_vote_banner.offset_right = 260
	_mole_vote_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_mole_vote_banner.add_theme_font_size_override("font_size", 22)
	_mole_vote_banner.add_theme_color_override("font_color", Palette.ROBBER)
	_mole_vote_banner.visible = false
	_mole_vote_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	$UI.add_child(_mole_vote_banner)


func _sync_mole_vote_modal() -> void:
	if _net_game == null:
		return
	# `game.mole_vote` is a Resource on the typed record (or null). Convert to
	# Dictionary form for the modal (it expects a plain dict so it stays
	# decoupled from MoleVoteState).
	var mv_dict: Variant = null
	if _net_game.mole_vote != null:
		mv_dict = _net_game.mole_vote.to_dict()
	_mole_vote_modal.update_state(
		_net_local_player,
		_net_game.cops,
		_net_game.expelled_players,
		_net_game.robber,
		mv_dict,
	)


func _on_call_mole_vote_pressed() -> void:
	if _net_game_id == "":
		return
	ClientNet.send_call_mole_vote(_net_game_id)


# Flashes the exposure cue when the local view first observes a post-expulsion
# window — we don't want to flash on every state update, only when it actually
# starts (or expands).
func _maybe_flash_post_expulsion_exposure_cue() -> void:
	if _net_game == null:
		return
	var until: int = _net_game.robber_exposed_until_round
	if until <= 0:
		_last_seen_exposure_until = -1
		return
	if until == _last_seen_exposure_until:
		return
	_last_seen_exposure_until = until
	if _net_game.status != Const.STATUS_PLAYING:
		return
	if _net_game.round > until:
		return
	if _exposure_cue != null:
		_exposure_cue.flash(_net_local_player == _net_game.robber)


func _on_vote_cast(target: String) -> void:
	if _net_game_id == "":
		return
	ClientNet.send_cast_mole_vote(_net_game_id, target)


func _on_mole_vote_resolved(g_id: String, result: String, expelled: String, _votes: Dictionary, was_mole: bool) -> void:
	if g_id != _net_game_id:
		return
	var text: String = ""
	if result == "expelled":
		text = "%s was expelled — %s the Mole" % [expelled, "they were" if was_mole else "they were NOT"]
	else:
		text = "Vote inconclusive — no Mole found"
	_show_mole_vote_banner(text)


func _show_mole_vote_banner(text: String) -> void:
	if _mole_vote_banner == null:
		return
	_mole_vote_banner.text = text
	_mole_vote_banner.modulate.a = 1.0
	_mole_vote_banner.visible = true
	var t: Tween = create_tween()
	t.tween_interval(3.0)
	t.tween_property(_mole_vote_banner, "modulate:a", 0.0, 0.6)
	t.tween_callback(func(): _mole_vote_banner.visible = false)


# Hot-seat entry point.
func start_hotseat(g: GameRecord, p_list: Array, m: GameMap) -> void:
	_local_game = LocalGame.new()
	add_child(_local_game)
	_local_game.setup(g, p_list, m)
	_local_game.move_resolved.connect(_on_move_resolved)
	_local_game.game_finished.connect(_on_game_finished)
	_map_view.set_map(m)
	_map_view.fit_view_to_map()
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
	_maybe_flash_turn_cue(g.current_turn, _viewer, g.status, g.round, g.robber)


func _redraw_pieces(player_dicts: Array, g: GameRecord) -> void:
	var seen: Dictionary = {}
	# Group visible players by location, sorted by name for stable slot assignment.
	var by_loc: Dictionary = {} # loc -> Array[name]
	for pd in player_dicts:
		var loc_for_group: String = pd["location"]
		if loc_for_group == "":
			continue
		if not by_loc.has(loc_for_group):
			by_loc[loc_for_group] = []
		(by_loc[loc_for_group] as Array).append(pd["player_name"])
	for loc_key in by_loc:
		(by_loc[loc_key] as Array).sort()
	for pd in player_dicts:
		var name: String = pd["player_name"]
		var loc: String = pd["location"]
		seen[name] = true
		if loc == "":
			# Hidden or unplaced; remove any visible piece (no animation —
			# this is a redaction, not a move).
			if _pieces.has(name):
				_pieces[name].queue_free()
				_pieces.erase(name)
			continue
		var is_new := false
		var piece: PlayerPiece = _pieces.get(name)
		if piece == null:
			piece = PlayerPieceScene.instantiate()
			piece.setup(name.substr(0, 1).to_upper(), _color_for(name, g))
			_map_view.get_pieces_root().add_child(piece)
			_pieces[name] = piece
			is_new = true
		var node: MapNode = g.find_node(loc)
		if node == null:
			continue
		var group: Array = by_loc[loc]
		var layout: Dictionary = PlayerPiece.layout_for(group.size())
		var target_radius: float = float(layout.radius)
		var target_offset: Vector2 = PlayerPiece.offset_for(group.find(name), group.size())
		var target_pos: Vector2 = node.position + target_offset
		var prev_loc: String = piece.anim_location
		var prev_offset: Vector2 = piece.anim_offset
		if is_new or prev_loc == "":
			piece.snap_to(target_pos, target_radius)
		elif prev_loc == loc:
			# Same node — only re-tween if the slot offset actually changed
			# (group resized). Skipping the no-op tween matters because the
			# server sends one player_updated per player after a move; without
			# this guard, those follow-up redraws would kill the moving
			# player's still-running cross-edge animation.
			if not prev_offset.is_equal_approx(target_offset):
				piece.animate_to(node.position, node.position, prev_offset, target_offset, target_radius, PackedVector2Array())
		else:
			var prev_node: MapNode = g.find_node(prev_loc)
			var edge: MapEdge = GraphUtils.find_edge_between(g.edges, prev_loc, loc)
			var curve: PackedVector2Array = PackedVector2Array()
			if edge != null and prev_node != null:
				curve = GraphUtils.sample_edge_curve(edge, prev_node, node)
			var from_pos: Vector2 = prev_node.position if prev_node != null else target_pos
			piece.animate_to(from_pos, node.position, prev_offset, target_offset, target_radius, curve)
		piece.anim_location = loc
		piece.anim_offset = target_offset
	# Drop pieces for any player no longer present.
	for k in _pieces.keys():
		if not seen.has(k):
			_pieces[k].queue_free()
			_pieces.erase(k)


func _maybe_flash_turn_cue(current_turn: String, local_player: String, status: String, round_value: int, robber: String) -> void:
	if status == Const.STATUS_FINISHED:
		_last_seen_turn = current_turn
		return
	if local_player == "" or current_turn == "":
		return
	# Only flash on real transitions (skip the initial state load) and only
	# when control just landed on the local player.
	var transition: bool = current_turn != _last_seen_turn
	var is_first_observation: bool = _last_seen_turn == ""
	_last_seen_turn = current_turn
	if is_first_observation or not transition:
		return
	if current_turn != local_player:
		return
	if _turn_cue != null:
		_turn_cue.flash()
	# Spec §5.3: on exposure rounds the cops can see the Robber's location, so
	# call it out for everyone whose turn it is this round.
	_flash_exposure_cue_if_needed(round_value, status, local_player == robber)


# Flashes the "Robber exposed" banner when `round_value` is one of the exposure
# rounds and play is underway. Safe to call repeatedly — the cue ignores
# overlapping flashes by restarting its own tween.
func _flash_exposure_cue_if_needed(round_value: int, status: String, local_is_robber: bool) -> void:
	if status != Const.STATUS_PLAYING:
		return
	if not Const.is_exposure_round(round_value):
		return
	if _exposure_cue != null:
		_exposure_cue.flash(local_is_robber)


static func _color_for(username: String, g: GameRecord) -> Color:
	if username == g.robber:
		return Palette.ROBBER
	for i in g.cops.size():
		if g.cops[i] == username:
			return Palette.cop_color(i)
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
	# Always render first so the moving player sees their own piece animate
	# from origin to destination. _viewer is still the moving player at this
	# point (turns advance in LocalGame, but the on-screen viewer doesn't
	# switch until the pass-device overlay is acknowledged).
	_render_for_viewer()
	if _local_game.game.status == Const.STATUS_FINISHED:
		return
	var next_player: String = _local_game.game.current_turn
	if next_player == _viewer:
		return
	# Wait for the move animation to play out, then show pass-device overlay;
	# clear pieces from screen so the next player doesn't see the previous
	# viewer's secrets in transition.
	await get_tree().create_timer(PlayerPiece.ANIM_DURATION).timeout
	if not is_inside_tree() or _local_game == null:
		return
	# Re-check that the next-player handoff is still pending — if the user
	# already advanced the game some other way, don't stomp the new state.
	if _local_game.game.current_turn == _viewer:
		return
	_clear_pieces()
	_pass_label.text = "Pass device to %s" % next_player
	_pass_btn.text = "Tap to begin %s's turn" % next_player
	_show_pass_overlay()


func _show_pass_overlay() -> void:
	var card: PanelContainer = $UI/PassOverlay/Center/Card
	var backdrop: ColorRect = $UI/PassOverlay/Backdrop
	_pass_overlay.visible = true
	card.pivot_offset = card.size / 2.0
	card.scale = Vector2(0.92, 0.92)
	card.modulate.a = 0.0
	backdrop.modulate.a = 0.0
	var t: Tween = create_tween().set_parallel(true)
	t.tween_property(backdrop, "modulate:a", 1.0, 0.18).set_trans(Tween.TRANS_SINE)
	t.tween_property(card, "modulate:a", 1.0, 0.22).set_trans(Tween.TRANS_SINE)
	t.tween_property(card, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _on_pass_acknowledged() -> void:
	_pass_overlay.visible = false
	_viewer = _local_game.game.current_turn
	_render_for_viewer()
	# Hot-seat never hits the turn-transition path in _maybe_flash_turn_cue
	# (the device hand-off overlay does that job), so surface the exposure cue
	# here as the new viewer begins their turn.
	var g: GameRecord = _local_game.game
	_flash_exposure_cue_if_needed(g.round, g.status, _viewer == g.robber)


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
	if _swapping:
		return
	_swapping = true
	call_deferred("_swap_to_main_menu")


func _swap_to_main_menu() -> void:
	var tree: SceneTree = get_tree()
	var parent: Node = get_parent()
	if parent != null:
		parent.remove_child(self)
	_purge_stale_scene_nodes(tree)
	var menu_scene: PackedScene = load("res://scenes/menu/main_menu.tscn")
	var menu: Node = menu_scene.instantiate()
	tree.root.add_child(menu)
	tree.current_scene = menu
	# Detached — queue_free is safe (we're inside our own method, so free()
	# would error with "Object is locked"). The next swap's
	# _purge_stale_scene_nodes is the safety net if queue_free leaks.
	queue_free()


func _on_replay() -> void:
	if _swapping:
		return
	_swapping = true
	if _local_game != null:
		_pending_replay_payload = [_local_game.game.to_dict(), _moves_to_dicts(_local_game)]
		call_deferred("_swap_to_replay")
		return
	if _net_game_id != "":
		ClientNet.replay_received.connect(_on_replay_received, CONNECT_ONE_SHOT)
		ClientNet.send_request_replay(_net_game_id)


var _pending_replay_payload: Array = []
var _swapping: bool = false


func _on_replay_received(_g_id: String, game_data: Dictionary, moves: Array) -> void:
	_pending_replay_payload = [game_data, moves]
	call_deferred("_swap_to_replay")


func _swap_to_replay() -> void:
	var tree: SceneTree = get_tree()
	var parent: Node = get_parent()
	if parent != null:
		parent.remove_child(self)
	_purge_stale_scene_nodes(tree)
	var scene: PackedScene = load("res://scenes/replay/replay.tscn")
	var rp: ReplayPlayer = scene.instantiate()
	tree.root.add_child(rp)
	tree.current_scene = rp
	rp.load_replay(_pending_replay_payload[0], _pending_replay_payload[1])
	# queue_free, not free — we're inside our own method, so free() errors
	# with "Object is locked".
	queue_free()


# Sweep root of any stray scene nodes left over from earlier transitions.
# Autoloads are identified via ProjectSettings so this never drifts from the
# real list — freeing an autoload here would tear down singletons like
# Palette/AppTheme and leave the next scene unstyled.
static func _purge_stale_scene_nodes(tree: SceneTree) -> void:
	var to_kill: Array = []
	for c in tree.root.get_children():
		if ProjectSettings.has_setting("autoload/" + str(c.name)):
			continue
		to_kill.append(c)
	for n in to_kill:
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
	var n: MapNode = _find_node_by_id(node_id)
	if n != null:
		_map_view.center_on(n.position)
		_map_view.highlight_node(node_id, true)


func _on_exposed_chip_hovered(node_id: String, is_hovered: bool) -> void:
	_map_view.highlight_node(node_id, is_hovered)


func _on_player_name_clicked(name: String) -> void:
	# Spec §18: clicking a player's name opens the report modal. Hover still
	# highlights the player on the map (see _on_player_name_hovered).
	if _net_game_id == "":
		# Hot-seat / replay — no voice room exists; fall back to the legacy
		# map-center behavior so the click still does something useful.
		var loc: String = _player_location(name)
		if loc == "":
			return
		var n: MapNode = _find_node_by_id(loc)
		if n != null:
			_map_view.center_on(n.position)
			_map_view.highlight_node(loc, true)
		return
	if name == _net_local_player:
		return
	var modal: ReportModal = preload("res://scenes/ui/report_modal.tscn").instantiate()
	add_child(modal)
	modal.open(_net_game_id, name)


func _on_player_name_hovered(name: String, is_hovered: bool) -> void:
	var loc: String = _player_location(name)
	if loc == "":
		return
	_map_view.highlight_node(loc, is_hovered)


# Resolves a player's currently-visible location for the active viewer.
# Returns "" if the player isn't placed or their location is hidden.
func _player_location(name: String) -> String:
	if _local_game != null and _local_game.game != null and _viewer != "":
		var view: Dictionary = _local_game.get_view_for(_viewer)
		for pd in (view["players"] as Array):
			if pd["player_name"] == name:
				return String(pd["location"])
		return ""
	if _net_players.has(name):
		return (_net_players[name] as GamePlayer).location
	return ""


func _find_node_by_id(node_id: String) -> MapNode:
	if _local_game != null and _local_game.game != null:
		return _local_game.game.find_node(node_id)
	if _net_game != null:
		return _net_game.find_node(node_id)
	return null
