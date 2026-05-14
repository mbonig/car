class_name MoleVoteModal extends Control

## Modal panel shown while a mole vote is open (openspec/specs/mole-vote).
## Each eligible voter sees:
##   - countdown to the 60-second deadline
##   - radio buttons listing every votable cop username
##   - per-candidate tally (visible to all voters)
##   - "Cast" button — sendable repeatedly to change one's vote until close
##
## Built procedurally so the scene tree doesn't need a .tscn.

signal vote_cast(target: String)

const FONT_SIZE_TITLE: int = 22
const FONT_SIZE_BODY: int = 18

var _backdrop: ColorRect
var _card: PanelContainer
var _title: Label
var _countdown: Label
var _candidates_box: VBoxContainer
var _cast_btn: Button
var _info: Label

var _local_player: String = ""
var _selected_target: String = ""
var _candidates: Array = []          # Array[String]
var _votes: Dictionary = {}          # voter -> target (visible tally)
var _deadline_ms: int = 0
var _local_can_vote: bool = false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	anchor_right = 1.0
	anchor_bottom = 1.0
	visible = false

	_backdrop = ColorRect.new()
	_backdrop.color = Color(0, 0, 0, 0.55)
	_backdrop.anchor_right = 1.0
	_backdrop.anchor_bottom = 1.0
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_backdrop)

	var center := CenterContainer.new()
	center.anchor_right = 1.0
	center.anchor_bottom = 1.0
	add_child(center)

	_card = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.PANEL
	sb.border_color = Palette.ROBBER
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(16)
	sb.content_margin_left = 24
	sb.content_margin_right = 24
	sb.content_margin_top = 18
	sb.content_margin_bottom = 18
	_card.add_theme_stylebox_override("panel", sb)
	_card.custom_minimum_size = Vector2(360, 0)
	center.add_child(_card)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	_card.add_child(v)

	_title = Label.new()
	_title.text = "Mole Vote"
	_title.add_theme_font_size_override("font_size", FONT_SIZE_TITLE)
	_title.add_theme_color_override("font_color", Palette.INK)
	v.add_child(_title)

	_countdown = Label.new()
	_countdown.text = "60 s"
	_countdown.add_theme_font_size_override("font_size", FONT_SIZE_BODY)
	v.add_child(_countdown)

	_info = Label.new()
	_info.text = ""
	_info.add_theme_font_size_override("font_size", FONT_SIZE_BODY)
	_info.add_theme_color_override("font_color", Palette.INK_MUTED)
	v.add_child(_info)

	_candidates_box = VBoxContainer.new()
	_candidates_box.add_theme_constant_override("separation", 4)
	v.add_child(_candidates_box)

	_cast_btn = Button.new()
	_cast_btn.text = "Cast vote"
	_cast_btn.disabled = true
	_cast_btn.pressed.connect(_on_cast_pressed)
	v.add_child(_cast_btn)

	set_process(true)


# Show / update the modal from the latest game state. Pass `null` for
# `mole_vote_dict` to close. `local_player` is the viewer's username; we only
# show vote controls if they are in `cops` (and not expelled).
func update_state(local_player: String, cops: PackedStringArray, expelled: PackedStringArray, robber: String, mole_vote_dict: Variant) -> void:
	_local_player = local_player
	if typeof(mole_vote_dict) != TYPE_DICTIONARY:
		_close()
		return
	var mv: Dictionary = mole_vote_dict as Dictionary
	_deadline_ms = int(mv.get("deadline_ms", 0))
	var raw_votes: Variant = mv.get("votes", {})
	_votes = (raw_votes as Dictionary).duplicate() if typeof(raw_votes) == TYPE_DICTIONARY else {}
	# Eligible candidates = current cops (cops list already excludes expelled).
	_candidates = []
	for c in cops:
		_candidates.append(c)
	# Caller can vote if they're in cops and not the Robber.
	_local_can_vote = false
	for c in cops:
		if c == local_player:
			_local_can_vote = true
			break
	if local_player == robber:
		_local_can_vote = false
	_rebuild_candidate_rows()
	# Restore selection if the local player already voted.
	if _votes.has(local_player):
		_selected_target = String(_votes[local_player])
	_apply_selection_to_radio()
	_cast_btn.disabled = not _local_can_vote or _selected_target == ""
	if not _local_can_vote:
		_info.text = "You cannot vote (waiting for cops to decide)."
	elif _votes.has(local_player):
		_info.text = "Your current vote: %s — you can change it." % String(_votes[local_player])
	else:
		_info.text = "Pick one cop to expel as the Mole."
	_open()


func _open() -> void:
	if visible:
		return
	visible = true
	modulate.a = 0.0
	var t: Tween = create_tween()
	t.tween_property(self, "modulate:a", 1.0, 0.18)


func _close() -> void:
	if not visible:
		return
	var t: Tween = create_tween()
	t.tween_property(self, "modulate:a", 0.0, 0.18)
	t.tween_callback(func(): visible = false)


func _rebuild_candidate_rows() -> void:
	for c in _candidates_box.get_children():
		c.queue_free()
	# Tally counts per candidate
	var counts: Dictionary = {}
	for voter in _votes:
		var target: String = String(_votes[voter])
		counts[target] = int(counts.get(target, 0)) + 1
	for name in _candidates:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var btn := CheckBox.new()
		btn.text = name
		btn.disabled = not _local_can_vote
		btn.button_pressed = (_selected_target == name)
		btn.toggled.connect(func(p): _on_candidate_toggled(name, p))
		row.add_child(btn)
		var tally := Label.new()
		var count: int = int(counts.get(name, 0))
		tally.text = "%d vote%s" % [count, "" if count == 1 else "s"]
		tally.add_theme_color_override("font_color", Palette.INK_MUTED)
		row.add_child(tally)
		_candidates_box.add_child(row)


func _on_candidate_toggled(name: String, pressed: bool) -> void:
	if not pressed:
		# A radio behavior: clicking the same box again leaves it unselected
		# until they pick another, but Cast remains disabled.
		if _selected_target == name:
			_selected_target = ""
			_cast_btn.disabled = true
		return
	_selected_target = name
	_cast_btn.disabled = false
	_apply_selection_to_radio()


func _apply_selection_to_radio() -> void:
	# Enforce single-select across the CheckBox group.
	for row in _candidates_box.get_children():
		if row.get_child_count() == 0:
			continue
		var cb: CheckBox = row.get_child(0)
		var is_selected: bool = (cb.text == _selected_target)
		if cb.button_pressed != is_selected:
			cb.set_pressed_no_signal(is_selected)


func _on_cast_pressed() -> void:
	if _selected_target == "":
		return
	emit_signal("vote_cast", _selected_target)


func _process(_dt: float) -> void:
	if not visible:
		return
	if _deadline_ms <= 0:
		_countdown.text = ""
		return
	var now_ms: int = int(Time.get_unix_time_from_system() * 1000.0)
	var remaining_s: float = max(0.0, (_deadline_ms - now_ms) / 1000.0)
	_countdown.text = "%0.0f s remaining" % remaining_s
