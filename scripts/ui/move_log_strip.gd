class_name MoveLogStrip extends HBoxContainer

## Renders game.robber_moves as a horizontal strip of chips.
## - path-type chip: "S"/"M"/"L" with green/orange/red bg
## - exposed chip: a pin glyph with the node id; clicking emits node_clicked

signal exposed_chip_clicked(node_id: String)
signal exposed_chip_hovered(node_id: String, is_hovered: bool)


func set_entries(entries: Array) -> void:
	for child in get_children():
		child.queue_free()
	for e in entries:
		add_child(_make_chip(e))


func _make_chip(entry: RobberMoveEntry) -> Control:
	var chip := Button.new()
	chip.custom_minimum_size = Vector2(36, 28)
	chip.flat = false
	if entry.is_exposed():
		var node_id := entry.exposed_node_id
		chip.text = "@" + node_id.substr(0, 2)
		chip.modulate = Color(1, 1, 1)
		chip.add_theme_color_override("font_color", Color.WHITE)
		chip.add_theme_color_override("font_pressed_color", Color.WHITE)
		chip.tooltip_text = "Robber was at " + node_id
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.2, 0.4, 0.8)
		sb.set_corner_radius_all(6)
		chip.add_theme_stylebox_override("normal", sb)
		chip.pressed.connect(func(): exposed_chip_clicked.emit(node_id))
		chip.mouse_entered.connect(func(): exposed_chip_hovered.emit(node_id, true))
		chip.mouse_exited.connect(func(): exposed_chip_hovered.emit(node_id, false))
	else:
		chip.text = PathType.short_label(entry.path_type)
		chip.tooltip_text = entry.path_type.capitalize() + " line"
		chip.add_theme_color_override("font_color", Color.BLACK)
		var sb := StyleBoxFlat.new()
		sb.bg_color = PathType.color_for(entry.path_type)
		sb.set_corner_radius_all(6)
		chip.add_theme_stylebox_override("normal", sb)
	return chip
