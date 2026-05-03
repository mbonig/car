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

var _snapshot: GameRecord = null
var _moves: Array = [] # Array[MoveAction]
var _state: GameRecord = null
var _state_players: Array = []
var _step: int = 0
var _viewer: String = "" # who we render the view as; "" → cops view


func _ready() -> void:
	_slider.value_changed.connect(_on_slider_changed)
	_prev_btn.pressed.connect(_on_prev)
	_next_btn.pressed.connect(_on_next)
	_back_btn.pressed.connect(_on_back)


func load_replay(game_record_dict: Dictionary, moves_array: Array) -> void:
	_snapshot = GameRecord.from_dict(game_record_dict)
	_moves.clear()
	for m in moves_array:
		_moves.append(MoveAction.from_dict(m))
	# Pick a "cops view" recipient: any cop username, falling back to "" which
	# the filter treats as a non-Robber non-finished recipient.
	_viewer = _snapshot.cops[0] if _snapshot.cops.size() > 0 else ""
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
	# Apply moves up to target_step.
	for i in target_step:
		var m: MoveAction = _moves[i]
		GameLogic.apply_move(_state, _state_players, m.username, m.location)
	_step = target_step
	if _map_view.get_map() == null:
		var gm := GameMap.new()
		gm.nodes = _state.nodes
		gm.edges = _state.edges
		_map_view.set_map(gm)
	_render()
	emit_signal("step_changed", _step)


func _render() -> void:
	# At final step, show full reveal (recipient = robber unfilters Robber's view).
	# Mid-game, show cop perspective via a cop username.
	var recipient: String = _viewer
	if _step == _moves.size() and _state.status == Const.STATUS_FINISHED:
		recipient = _state.robber
	# HUD: build a "rendered" GameRecord that has filtered robber_moves
	# (no-op when not finished).
	var robber_actions: Array = []
	if _state.status == Const.STATUS_FINISHED:
		for m in _moves:
			if m.username == _state.robber:
				robber_actions.append(m)
	var game_view_dict: Dictionary = ViewFilter.filter_game(_state, recipient, robber_actions)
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
	for k in _pieces.keys():
		_pieces[k].queue_free()
	_pieces.clear()
	for p in _state_players:
		var pv := ViewFilter.filter_player(p, recipient, _state)
		var loc: String = pv["location"]
		if loc == "":
			continue
		var piece: PlayerPiece = PlayerPieceScene.instantiate()
		piece.setup(p.player_name.substr(0, 1).to_upper(), _color_for(p.player_name))
		pieces_root.add_child(piece)
		var node: MapNode = _state.find_node(loc)
		if node != null:
			piece.position = node.position
		_pieces[p.player_name] = piece


func _color_for(username: String) -> Color:
	if username == _state.robber:
		return Const.ROBBER_COLOR
	for i in _state.cops.size():
		if _state.cops[i] == username:
			return Const.cop_color(i)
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
	get_tree().change_scene_to_file("res://scenes/menu/main_menu.tscn")
