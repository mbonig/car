class_name HUD extends Control

## Top-bar UI. Shows round, current turn, optional turn timer, list of cops,
## the Robber line (with mic icon, spec §18), and the move-log strip.

signal exposed_chip_clicked(node_id: String)
signal exposed_chip_hovered(node_id: String, is_hovered: bool)
signal player_name_clicked(name: String)
signal player_name_hovered(name: String, is_hovered: bool)
signal call_mole_vote_pressed

@onready var _round_label: Label = $Top/Margin/HBox/Round
@onready var _turn_label: Label = $Top/Margin/HBox/Turn
@onready var _timer_label: Label = $Top/Margin/HBox/Timer
@onready var _cops_box: HBoxContainer = $Top/Margin/HBox/Cops
@onready var _robber_box: HBoxContainer = $Top/Margin/HBox/Robber
@onready var _strip: MoveLogStrip = $Bottom/Margin/Strip
@onready var _top_hbox: HBoxContainer = $Top/Margin/HBox

var _deadline_unix_ms: int = 0
var _flashing: bool = false
var _pulse_tween: Tween = null
var _mole_badge: Label = null
var _call_vote_btn: Button = null


func _ready() -> void:
	theme = AppTheme.BOARD
	_round_label.theme_type_variation = &"Mono"
	_timer_label.theme_type_variation = &"Mono"
	_strip.exposed_chip_clicked.connect(func(id): exposed_chip_clicked.emit(id))
	_strip.exposed_chip_hovered.connect(func(id, on): exposed_chip_hovered.emit(id, on))
	# Mole badge sits next to the local-player "Turn" label so it unambiguously
	# refers to the viewer, not whichever player happens to be drawn next to it.
	# The Call Mole Vote button lives at the far right of the top bar.
	_mole_badge = Label.new()
	_mole_badge.text = "You are the Mole"
	_mole_badge.theme_type_variation = &"Mono"
	_mole_badge.add_theme_color_override("font_color", Palette.ROBBER)
	_mole_badge.visible = false
	# Index 3 = right after the Turn label (Round, VSep1, Turn, [here], VSep2, …).
	_top_hbox.add_child(_mole_badge)
	_top_hbox.move_child(_mole_badge, 3)
	_call_vote_btn = Button.new()
	_call_vote_btn.text = "Call Mole Vote"
	_call_vote_btn.visible = false
	_call_vote_btn.pressed.connect(func(): call_mole_vote_pressed.emit())
	_top_hbox.add_child(_call_vote_btn)
	set_process(true)


func update_state(game: GameRecord, local_player: String) -> void:
	var exposure_round: bool = game.status == Const.STATUS_PLAYING and Const.is_exposure_round(game.round)
	if exposure_round:
		var who: String = "You're exposed" if local_player == game.robber else "Robber exposed"
		_round_label.text = "Round %d / %d  ·  %s" % [max(0, game.round), Const.MAX_ROUNDS, who]
		_round_label.add_theme_color_override("font_color", Palette.ROBBER)
	else:
		_round_label.text = "Round %d / %d" % [max(0, game.round), Const.MAX_ROUNDS]
		_round_label.remove_theme_color_override("font_color")
	if game.status == Const.STATUS_FINISHED:
		_turn_label.text = "Game over — winner: %s" % game.winner
		_turn_label.add_theme_color_override("font_color", Palette.INK_MUTED)
	elif game.current_turn == local_player:
		_turn_label.text = "Your turn"
		_turn_label.add_theme_color_override("font_color", Palette.ACCENT_BLUE)
	else:
		_turn_label.text = "Waiting on %s" % game.current_turn
		_turn_label.add_theme_color_override("font_color", Palette.INK_MUTED)

	var active: bool = game.status != Const.STATUS_FINISHED
	for c in _cops_box.get_children():
		c.queue_free()
	for i in game.cops.size():
		var name: String = game.cops[i]
		var is_bot: bool = _is_bot(game, name)
		_cops_box.add_child(_make_row(name, Palette.cop_color(i), is_bot, active and name == game.current_turn))
	# Expelled cops keep their name visible but are visually muted; they sit
	# below the active cop list.
	for ex_name in game.expelled_players:
		_cops_box.add_child(_make_expelled_row(ex_name, _is_bot(game, ex_name)))
	# Mole badge: only ever shown to the local player when they themselves are
	# the Mole. `game.mole` is the (per-recipient-filtered) Mole identity —
	# non-Mole cops receive "" here, so this comparison is naturally safe.
	var local_is_mole: bool = (game.mole != "" and local_player == game.mole)
	_mole_badge.visible = local_is_mole
	# "Call Mole Vote" button — visible to every cop in the current turn order
	# (incl. the Mole; the Mole could rationally call a vote to redirect
	# suspicion). Cops do NOT know the Mole's identity, so we gate on the
	# public `mole_enabled` flag rather than the redacted `mole` field.
	var local_in_cops: bool = false
	for c in game.cops:
		if c == local_player:
			local_in_cops = true
			break
	_call_vote_btn.visible = (
		game.status == Const.STATUS_PLAYING
		and game.mole_enabled
		and not game.mole_expelled
		and game.mole_vote == null
		and local_in_cops
		and local_player != game.robber
	)
	# Pause the timer display while a mole vote is open — server pauses the
	# actual turn timer too, and clients otherwise keep ticking off the last
	# deadline (openspec/specs/mole-vote task 8.4).
	if game.mole_vote != null:
		_deadline_unix_ms = 0
		_timer_label.text = "(paused)"
		_stop_flash()

	for c in _robber_box.get_children():
		c.queue_free()
	if game.robber != "":
		var prefix := Label.new()
		prefix.text = "Robber: "
		prefix.add_theme_color_override("font_color", Palette.ROBBER)
		_robber_box.add_child(prefix)
		_robber_box.add_child(_make_row(game.robber, Palette.ROBBER, _is_bot(game, game.robber), active and game.robber == game.current_turn))

	_strip.set_entries(game.robber_moves)


func _make_expelled_row(name: String, is_bot: bool) -> HBoxContainer:
	var bg: Color = Palette.PANEL.lerp(Palette.INK_MUTED, 0.3)
	var row: HBoxContainer = PlayerRow.build(name + " (expelled)", is_bot, bg, "", Callable(), Callable(), false)
	row.modulate.a = 0.6
	return row


func _make_row(name: String, bg: Color, is_bot: bool, is_active: bool) -> HBoxContainer:
	var on_click := func(n: String):
		player_name_clicked.emit(n)
	var row := PlayerRow.build(name, is_bot, bg, "", on_click, Callable(), is_active)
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
	_stop_flash()


func _process(_dt: float) -> void:
	if _deadline_unix_ms <= 0:
		return
	var now_ms: int = int(Time.get_unix_time_from_system() * 1000.0)
	var remaining_s: float = max(0.0, (_deadline_unix_ms - now_ms) / 1000.0)
	_timer_label.text = "%0.0f s" % remaining_s
	if remaining_s <= Const.TURN_FLASH_SECONDS and remaining_s > 0.0:
		_start_flash()
	else:
		_stop_flash()


func _start_flash() -> void:
	if _flashing:
		return
	_flashing = true
	_timer_label.pivot_offset = _timer_label.size / 2.0
	_pulse_tween = create_tween().set_loops().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_pulse_tween.tween_property(_timer_label, "scale", Vector2(1.08, 1.08), 0.6)
	_pulse_tween.parallel().tween_method(_pulse_color, 0.0, 1.0, 0.6)
	_pulse_tween.tween_property(_timer_label, "scale", Vector2(1.0, 1.0), 0.6)
	_pulse_tween.parallel().tween_method(_pulse_color, 1.0, 0.0, 0.6)


func _pulse_color(t: float) -> void:
	_timer_label.add_theme_color_override("font_color", Palette.INK.lerp(Palette.ROBBER, t))


func _stop_flash() -> void:
	if not _flashing:
		return
	_flashing = false
	if _pulse_tween != null and _pulse_tween.is_valid():
		_pulse_tween.kill()
	_pulse_tween = null
	_timer_label.scale = Vector2.ONE
	_timer_label.remove_theme_color_override("font_color")
