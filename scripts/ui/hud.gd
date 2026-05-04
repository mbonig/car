class_name HUD extends Control

## Top-bar UI. Shows round, current turn, optional turn timer, list of cops,
## the Robber line (with mic icon, spec §18), and the move-log strip.

signal exposed_chip_clicked(node_id: String)
signal exposed_chip_hovered(node_id: String, is_hovered: bool)
signal player_name_clicked(name: String)
signal player_name_hovered(name: String, is_hovered: bool)

@onready var _round_label: Label = $Top/Margin/HBox/Round
@onready var _turn_label: Label = $Top/Margin/HBox/Turn
@onready var _timer_label: Label = $Top/Margin/HBox/Timer
@onready var _cops_box: HBoxContainer = $Top/Margin/HBox/Cops
@onready var _robber_box: HBoxContainer = $Top/Margin/HBox/Robber
@onready var _strip: MoveLogStrip = $Bottom/Margin/Strip

var _deadline_unix_ms: int = 0


func _ready() -> void:
	_strip.exposed_chip_clicked.connect(func(id): exposed_chip_clicked.emit(id))
	_strip.exposed_chip_hovered.connect(func(id, on): exposed_chip_hovered.emit(id, on))
	set_process(true)


func update_state(game: GameRecord, local_player: String) -> void:
	_round_label.text = "Round %d / %d" % [max(0, game.round), Const.MAX_ROUNDS]
	if game.status == Const.STATUS_FINISHED:
		_turn_label.text = "Game over — winner: %s" % game.winner
	elif game.current_turn == local_player:
		_turn_label.text = "Your turn"
		_turn_label.add_theme_color_override("font_color", Color.YELLOW)
	else:
		_turn_label.text = "Waiting on %s" % game.current_turn
		_turn_label.add_theme_color_override("font_color", Color.WHITE)

	for c in _cops_box.get_children():
		c.queue_free()
	for i in game.cops.size():
		var name: String = game.cops[i]
		var is_bot: bool = _is_bot(game, name)
		_cops_box.add_child(_make_row(name, Const.cop_color(i), is_bot))

	for c in _robber_box.get_children():
		c.queue_free()
	if game.robber != "":
		var prefix := Label.new()
		prefix.text = "Robber: "
		prefix.add_theme_color_override("font_color", Const.ROBBER_COLOR)
		_robber_box.add_child(prefix)
		_robber_box.add_child(_make_row(game.robber, Const.ROBBER_COLOR, _is_bot(game, game.robber)))

	_strip.set_entries(game.robber_moves)


func _make_row(name: String, bg: Color, is_bot: bool) -> HBoxContainer:
	var on_click := func(n: String):
		player_name_clicked.emit(n)
	var row := PlayerRow.build(name, is_bot, bg, "", on_click)
	# Hover affordance: keep the existing map-highlight behavior tied to the
	# name button, not the mic icon.
	var btn: Button = row.get_child(0)
	btn.mouse_entered.connect(func(): player_name_hovered.emit(name, true))
	btn.mouse_exited.connect(func(): player_name_hovered.emit(name, false))
	return row


func _is_bot(game: GameRecord, name: String) -> bool:
	# We don't have direct access to the GamePlayer list from GameRecord — read
	# from ClientNet's per-game cache (waiting room + game both populate it).
	if not ClientNet.players_by_game.has(game.id):
		return false
	var dict: Dictionary = ClientNet.players_by_game[game.id]
	if not dict.has(name):
		return false
	return bool((dict[name] as Dictionary).get("is_bot", false))


func set_turn_deadline(deadline_unix_ms: int) -> void:
	_deadline_unix_ms = deadline_unix_ms


func clear_timer() -> void:
	_deadline_unix_ms = 0
	_timer_label.text = ""


func _process(_dt: float) -> void:
	if _deadline_unix_ms <= 0:
		return
	var now_ms: int = int(Time.get_unix_time_from_system() * 1000.0)
	var remaining_s: float = max(0.0, (_deadline_unix_ms - now_ms) / 1000.0)
	_timer_label.text = "%0.0f s" % remaining_s
	if remaining_s <= Const.TURN_FLASH_SECONDS:
		var pulse: float = 0.5 + 0.5 * sin(Time.get_ticks_msec() / 100.0)
		_timer_label.add_theme_color_override("font_color", Color(1, 0.3, 0.3, pulse))
	else:
		_timer_label.add_theme_color_override("font_color", Color.WHITE)
