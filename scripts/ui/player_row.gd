class_name PlayerRow extends RefCounted

## Builder for the standard "[Name button][MicIcon]" row used next to every
## player in the HUD's cop list, the HUD's robber line, and the waiting-room
## roster (spec §18). MicIcon self-wires to Voice + ClientNet signals; the
## host scene only has to wire the name button's `pressed` to its report
## modal handler (the report path is host-specific).
##
## Visual: white-fill button with a 4px colored left-border accent. The role
## color (robber red or cop slot color) becomes a vertical bar on the left
## edge — reads cleanly on cream where filled buttons would feel noisy. When
## `is_active` is true the row also wears a full role-colored border + tinted
## fill so the current turn-holder pops in the HUD.

static func build(
	player_name: String,
	is_bot: bool,
	accent: Color,
	creator_name: String = "",
	on_name_pressed: Callable = Callable(),
	on_remove_pressed: Callable = Callable(),
	is_active: bool = false,
) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row.add_child(_make_name_button(player_name, is_bot, accent, creator_name, on_name_pressed, is_active))
	row.add_child(_make_mic(player_name, is_bot))
	if on_remove_pressed.is_valid():
		row.add_child(_make_kick_button(player_name, on_remove_pressed))
	return row


static func _make_name_button(
	player_name: String,
	is_bot: bool,
	accent: Color,
	creator_name: String,
	on_name_pressed: Callable,
	is_active: bool,
) -> Button:
	var btn := Button.new()
	var tag: String = " (bot)" if is_bot else ""
	var creator_tag: String = " (creator)" if (creator_name != "" and player_name == creator_name) else ""
	btn.text = "%s%s%s" % [player_name, tag, creator_tag]
	var fill: Color = Palette.PANEL.lerp(accent, 0.18) if is_active else Palette.PANEL
	var hover_fill: Color = fill.lerp(Palette.BG, 0.6)
	var sb := _make_row_box(fill, accent, is_active)
	btn.add_theme_stylebox_override("normal", sb)
	var sb_h := _make_row_box(hover_fill, accent, is_active)
	btn.add_theme_stylebox_override("hover", sb_h)
	btn.add_theme_stylebox_override("pressed", sb_h)
	btn.add_theme_color_override("font_color", Palette.INK)
	btn.add_theme_color_override("font_hover_color", Palette.INK)
	btn.add_theme_color_override("font_pressed_color", Palette.INK)
	if on_name_pressed.is_valid() and not is_bot:
		btn.pressed.connect(func(): on_name_pressed.call(player_name))
	return btn


static func _make_row_box(fill: Color, accent: Color, is_active: bool = false) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.border_color = accent
	sb.border_width_left = 4
	if is_active:
		sb.border_width_top = 2
		sb.border_width_right = 2
		sb.border_width_bottom = 2
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 12
	sb.content_margin_right = 10
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	return sb


static func _make_mic(player_name: String, is_bot: bool) -> MicIcon:
	var mic := MicIcon.new()
	mic.player_name = player_name
	mic.is_bot = is_bot
	return mic


static func _make_kick_button(player_name: String, on_remove_pressed: Callable) -> TextureButton:
	var btn := TextureButton.new()
	btn.texture_normal = preload("res://assets/icons/boot.svg")
	btn.tooltip_text = "Kick player"
	btn.ignore_texture_size = true
	btn.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
	btn.custom_minimum_size = Vector2(28, 28)
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.modulate = Palette.INK_MUTED
	btn.mouse_entered.connect(func(): btn.modulate = Palette.ROBBER)
	btn.mouse_exited.connect(func(): btn.modulate = Palette.INK_MUTED)
	btn.pressed.connect(func(): on_remove_pressed.call(player_name))
	return btn
