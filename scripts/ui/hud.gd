class_name HUD extends Control

## Top-bar UI. Shows round, current turn, optional turn timer, list of cops,
## the Robber line, and the move-log strip.

signal exposed_chip_clicked(node_id: String)

@onready var _round_label: Label = $Top/Margin/HBox/Round
@onready var _turn_label: Label = $Top/Margin/HBox/Turn
@onready var _timer_label: Label = $Top/Margin/HBox/Timer
@onready var _cops_box: HBoxContainer = $Top/Margin/HBox/Cops
@onready var _robber_label: Label = $Top/Margin/HBox/Robber
@onready var _strip: MoveLogStrip = $Bottom/Margin/Strip

var _deadline_unix_ms: int = 0


func _ready() -> void:
	_strip.exposed_chip_clicked.connect(func(id): exposed_chip_clicked.emit(id))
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

	# Cops list
	for c in _cops_box.get_children():
		c.queue_free()
	for i in game.cops.size():
		var swatch := ColorRect.new()
		swatch.custom_minimum_size = Vector2(14, 14)
		swatch.color = Const.cop_color(i)
		_cops_box.add_child(swatch)
		var l := Label.new()
		l.text = " " + game.cops[i] + " "
		_cops_box.add_child(l)

	if game.robber != "":
		_robber_label.text = "Robber: " + game.robber
		_robber_label.add_theme_color_override("font_color", Const.ROBBER_COLOR)
	else:
		_robber_label.text = ""

	_strip.set_entries(game.robber_moves)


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
