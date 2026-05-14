class_name ReplayPlayer extends Node2D

## Replay viewer. Takes a finished GameRecord snapshot + the full MoveAction
## log and renders state at each step using the same GameLogic engine the
## server uses for live moves — keeping the replay deterministic.
##
## Usage:
##   var rp = ReplayPlayer scene instance
##   rp.load_replay(game_record_dict, moves_array)
##   rp.seek_to(step)   # 0..moves_array.size()
##
## Step 0 = fresh empty state (status=setup, no placements).
## Each subsequent step applies one MoveAction.

signal step_changed(step: int)

const PlayerPieceScene := preload("res://scenes/game/player_piece.tscn")

@onready var _map_view: MapView = $MapView
@onready var _hud: HUD = $UI/HUD
@onready var _slider: HSlider = $UI/Controls/Margin/HBox/Slider
@onready var _step_label: Label = $UI/Controls/Margin/HBox/StepLabel
@onready var _prev_btn: Button = $UI/Controls/Margin/HBox/PrevBtn
@onready var _next_btn: Button = $UI/Controls/Margin/HBox/NextBtn
@onready var _back_btn: Button = $UI/Controls/Margin/HBox/BackBtn
@onready var _controls: PanelContainer = $UI/Controls

var _snapshot: GameRecord = null
var _moves: Array = [] # Array[MoveAction]
var _state: GameRecord = null
var _state_players: Array = []
var _step: int = 0
var _viewer: String = "" # who we render the view as; "" → cops view


func _ready() -> void:
	_controls.theme = AppTheme.MAIN
	ButtonFx.attach_recursive(_controls)
	_slider.value_changed.connect(_on_slider_changed)
	_prev_btn.pressed.connect(_on_prev)
	_next_btn.pressed.connect(_on_next)
	_back_btn.pressed.connect(_on_back)
	_hud.player_name_hovered.connect(_on_player_name_hovered)
	_hud.player_name_clicked.connect(_on_player_name_clicked)


func load_replay(game_record_dict: Dictionary, moves_array: Array) -> void:
	_snapshot = GameRecord.from_dict(game_record_dict)
	_moves.clear()
	# Heterogeneous log: MoveAction and VoteAction. Dispatch on `_type`.
	for m in moves_array:
		if typeof(m) != TYPE_DICTIONARY:
			continue
		if VoteAction.is_vote_dict(m):
			_moves.append(VoteAction.from_dict(m))
		else:
			_moves.append(MoveAction.from_dict(m))
	# Always render as the Robber so the Robber's location is visible at every step.
	_viewer = _snapshot.robber
	_slider.min_value = 0
	_slider.max_value = _moves.size()
	_slider.step = 1
	# Build the empty starting state, then jump to the final step (most useful
	# default — full reveal of finished game).
	_rebuild_to_step(_moves.size())


func seek_to(step: int) -> void:
	_rebuild_to_step(step)


func _rebuild_to_step(target_step: int) -> void:
	target_step = clampi(target_step, 0, _moves.size())
	# Rebuild from scratch — graphs are small, replays short.
	_state = GameRecord.new()
	_state.id = _snapshot.id
	_state.name = _snapshot.name
	_state.map_key = _snapshot.map_key
	_state.creator = _snapshot.creator
	_state.nodes = _snapshot.nodes.duplicate()
	_state.edges = _snapshot.edges.duplicate()
	_state.cops = _snapshot.cops.duplicate()
	_state.robber = _snapshot.robber
	_state.status = Const.STATUS_SETUP
	_state.round = 0
	_state.current_turn = _state.cops[0] if _state.cops.size() > 0 else _state.robber
	_state_players.clear()
	# Build player list from cops + robber. (No bots distinction needed here;
	# we don't apply bot turn deferral in replay.)
	for cop in _state.cops:
		var p := GamePlayer.new()
		p.player_name = cop
		_state_players.append(p)
	if _state.robber != "":
		var r := GamePlayer.new()
		r.player_name = _state.robber
		_state_players.append(r)
	# Apply moves up to target_step. VoteAction entries get applied by hand;
	# MoveAction entries route through the same engine the server uses.
	for i in target_step:
		var entry: Resource = _moves[i]
		if entry is VoteAction:
			_apply_vote_action(entry as VoteAction)
		elif entry is MoveAction:
			var m: MoveAction = entry
			GameLogic.apply_move(_state, _state_players, m.username, m.location)
	_step = target_step
	if _map_view.get_map() == null:
		var gm := GameMap.new()
		gm.nodes = _state.nodes
		gm.edges = _state.edges
		_map_view.set_map(gm)
		_map_view.fit_view_to_map()
	_render()
	emit_signal("step_changed", _step)


func _render() -> void:
	# Replay always renders as the Robber so their piece stays visible at every
	# step. The move-log strip, however, mirrors what cops saw during the live
	# game — path-type chips for non-exposure rounds, exposed pins only on the
	# rounds where the rules actually exposed the Robber. Skipping
	# robber_actions keeps filter_game from re-expanding everything to exposed.
	var recipient: String = _viewer
	var game_view_dict: Dictionary = ViewFilter.filter_game(_state, recipient, [])
	var rendered_game: GameRecord = GameRecord.from_dict(game_view_dict)
	_hud.update_state(rendered_game, recipient)
	# Pieces.
	_redraw_pieces(recipient)
	# Slider + label.
	_step_label.text = "Step %d / %d" % [_step, _moves.size()]
	if not _slider.value_changed.is_connected(_on_slider_changed):
		pass
	# Avoid feedback loop while we set the slider value programmatically.
	_slider.set_block_signals(true)
	_slider.value = _step
	_slider.set_block_signals(false)


var _pieces: Dictionary = {} # name -> PlayerPiece
func _redraw_pieces(recipient: String) -> void:
	var pieces_root: Node2D = _map_view.get_pieces_root()
	# Resolve filtered locations once, then group co-located players (sorted by
	# name for stable slot assignment) so we can offset overlapping pieces.
	var locs: Dictionary = {} # name -> location
	var by_loc: Dictionary = {} # loc -> Array[name]
	for p in _state_players:
		var pv := ViewFilter.filter_player(p, recipient, _state)
		var loc: String = pv["location"]
		locs[p.player_name] = loc
		if loc == "":
			continue
		if not by_loc.has(loc):
			by_loc[loc] = []
		(by_loc[loc] as Array).append(p.player_name)
	for loc_key in by_loc:
		(by_loc[loc_key] as Array).sort()
	var seen: Dictionary = {}
	for p in _state_players:
		var loc: String = locs[p.player_name]
		seen[p.player_name] = true
		if loc == "":
			if _pieces.has(p.player_name):
				_pieces[p.player_name].queue_free()
				_pieces.erase(p.player_name)
			continue
		var is_new := false
		var piece: PlayerPiece = _pieces.get(p.player_name)
		if piece == null:
			piece = PlayerPieceScene.instantiate()
			piece.setup(p.player_name.substr(0, 1).to_upper(), _color_for(p.player_name))
			pieces_root.add_child(piece)
			_pieces[p.player_name] = piece
			is_new = true
		var node: MapNode = _state.find_node(loc)
		if node == null:
			continue
		var group: Array = by_loc[loc]
		var layout: Dictionary = PlayerPiece.layout_for(group.size())
		var target_radius: float = float(layout.radius)
		var target_offset: Vector2 = PlayerPiece.offset_for(group.find(p.player_name), group.size())
		var target_pos: Vector2 = node.position + target_offset
		var prev_loc: String = piece.anim_location
		var prev_offset: Vector2 = piece.anim_offset
		if is_new or prev_loc == "":
			piece.snap_to(target_pos, target_radius)
		elif prev_loc == loc:
			piece.animate_to(node.position, node.position, prev_offset, target_offset, target_radius, PackedVector2Array())
		else:
			var prev_node: MapNode = _state.find_node(prev_loc)
			var edge: MapEdge = GraphUtils.find_edge_between(_state.edges, prev_loc, loc)
			var curve: PackedVector2Array = PackedVector2Array()
			if edge != null and prev_node != null:
				curve = GraphUtils.sample_edge_curve(edge, prev_node, node)
			var from_pos: Vector2 = prev_node.position if prev_node != null else target_pos
			piece.animate_to(from_pos, node.position, prev_offset, target_offset, target_radius, curve)
		piece.anim_location = loc
		piece.anim_offset = target_offset
	for k in _pieces.keys():
		if not seen.has(k):
			_pieces[k].queue_free()
			_pieces.erase(k)


func _color_for(username: String) -> Color:
	if username == _state.robber:
		return Palette.ROBBER
	for i in _state.cops.size():
		if _state.cops[i] == username:
			return Palette.cop_color(i)
	return Color.WHITE


func _on_slider_changed(value: float) -> void:
	_rebuild_to_step(int(value))


func _on_prev() -> void:
	if _step > 0:
		_rebuild_to_step(_step - 1)


func _on_next() -> void:
	if _step < _moves.size():
		_rebuild_to_step(_step + 1)


func _on_back() -> void:
	Transitions.go("res://scenes/menu/main_menu.tscn")


# Apply a single VoteAction to the replay state. Open sets mole_vote; Close
# tallies (using the persisted ballots), expels if applicable, and applies
# the exposure window — same machinery the live server uses, so replays match.
func _apply_vote_action(va: VoteAction) -> void:
	if va.kind == VoteAction.KIND_OPEN:
		_state.mole_vote = MoleVoteState.make(va.caller, va.deadline_ms)
		return
	if va.kind == VoteAction.KIND_CLOSE:
		_state.mole_vote = null
		if va.result == VoteAction.RESULT_EXPELLED and va.expelled != "":
			GameLogic.expel_player(_state, va.expelled)
			if va.was_mole:
				_state.mole_expelled = true
				_state.robber_exposed_until_round = max(
					_state.robber_exposed_until_round,
					_state.round + 2,
				)


func _on_player_name_hovered(name: String, is_hovered: bool) -> void:
	var loc: String = _location_of(name)
	if loc != "":
		_map_view.highlight_node(loc, is_hovered)


func _on_player_name_clicked(name: String) -> void:
	var loc: String = _location_of(name)
	if loc == "":
		return
	var n: MapNode = _state.find_node(loc)
	if n != null:
		_map_view.center_on(n.position)
		_map_view.highlight_node(loc, true)


func _location_of(name: String) -> String:
	for p in _state_players:
		if p.player_name == name:
			return p.location
	return ""
