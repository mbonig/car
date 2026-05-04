class_name PlayerRow extends RefCounted

## Builder for the standard "[Name button][MicIcon]" row used next to every
## player in the HUD's cop list, the HUD's robber line, and the waiting-room
## roster (spec §18). MicIcon self-wires to Voice + ClientNet signals; the
## host scene only has to wire the name button's `pressed` to its report
## modal handler (the report path is host-specific).

static func build(
	player_name: String,
	is_bot: bool,
	bg: Color,
	creator_name: String = "",
	on_name_pressed: Callable = Callable(),
) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row.add_child(_make_name_button(player_name, is_bot, bg, creator_name, on_name_pressed))
	row.add_child(_make_mic(player_name, is_bot))
	return row


static func _make_name_button(
	player_name: String,
	is_bot: bool,
	bg: Color,
	creator_name: String,
	on_name_pressed: Callable,
) -> Button:
	var btn := Button.new()
	var tag: String = " (bot)" if is_bot else ""
	var creator_tag: String = " (creator)" if (creator_name != "" and player_name == creator_name) else ""
	btn.text = "%s%s%s" % [player_name, tag, creator_tag]
	btn.flat = false
	btn.add_theme_color_override("font_color", Color.BLACK)
	btn.add_theme_color_override("font_hover_color", Color.BLACK)
	btn.add_theme_color_override("font_pressed_color", Color.BLACK)
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(4)
	sb.set_content_margin_all(4)
	btn.add_theme_stylebox_override("normal", sb)
	var sb_h := sb.duplicate() as StyleBoxFlat
	sb_h.bg_color = bg.lightened(0.15)
	btn.add_theme_stylebox_override("hover", sb_h)
	if on_name_pressed.is_valid() and not is_bot:
		btn.pressed.connect(func(): on_name_pressed.call(player_name))
	return btn


static func _make_mic(player_name: String, is_bot: bool) -> MicIcon:
	var mic := MicIcon.new()
	mic.player_name = player_name
	mic.is_bot = is_bot
	return mic
