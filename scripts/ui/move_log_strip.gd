class_name MoveLogStrip extends HBoxContainer

## Renders game.robber_moves as a horizontal strip of chips.
## - path-type chip: "S"/"M"/"L" via Chip{Short,Medium,Long} theme variation
## - exposed chip: a pin glyph with the node id; clicking emits node_clicked

const PIN_ICON: Texture2D = preload("res://assets/icons/pin.svg")

signal exposed_chip_clicked(node_id: String)
signal exposed_chip_hovered(node_id: String, is_hovered: bool)


func set_entries(entries: Array) -> void:
	for child in get_children():
		child.queue_free()
	for e in entries:
		add_child(_make_chip(e))


func _make_chip(entry: RobberMoveEntry) -> Control:
	var chip := Button.new()
	chip.custom_minimum_size = Vector2(36, 0)
	if entry.is_exposed():
		var node_id := entry.exposed_node_id
		chip.theme_type_variation = "ChipExposed"
		chip.icon = PIN_ICON
		chip.text = node_id.substr(0, 2)
		chip.tooltip_text = "Robber was at " + node_id
		chip.pressed.connect(func(): exposed_chip_clicked.emit(node_id))
		chip.mouse_entered.connect(func(): exposed_chip_hovered.emit(node_id, true))
		chip.mouse_exited.connect(func(): exposed_chip_hovered.emit(node_id, false))
	else:
		chip.text = PathType.short_label(entry.path_type)
		chip.tooltip_text = entry.path_type.capitalize() + " line"
		match entry.path_type:
			Const.PATH_LONG: chip.theme_type_variation = "ChipLong"
			Const.PATH_MEDIUM: chip.theme_type_variation = "ChipMedium"
			_: chip.theme_type_variation = "ChipShort"
	return chip
