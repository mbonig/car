extends Node

## Builds the master Theme + variations programmatically and exposes it as
## AppTheme.MAIN. Autoloads after Palette. Scene roots assign:
##     theme = AppTheme.MAIN
## in _ready(). Variations (e.g. Button/Primary) are addressed via
## `node.theme_type_variation = "Primary"` etc.

const FONT_DISPLAY_XL: int = 48
const FONT_DISPLAY_LG: int = 32
const FONT_DISPLAY_MD: int = 22
const FONT_BODY_LG: int = 18
const FONT_BODY_MD: int = 16
const FONT_BODY_SM: int = 13

const RADIUS_SM: int = 8
const RADIUS_MD: int = 14
const RADIUS_LG: int = 16
const RADIUS_XL: int = 20

var MAIN: Theme
var BOARD: Theme

var inter_regular: FontVariation
var inter_medium: FontVariation
var inter_semibold: FontVariation
var inter_mono: FontVariation
var fraunces_semibold: FontVariation
var fraunces_bold: FontVariation


func _ready() -> void:
	inter_regular = load("res://assets/fonts/inter_regular.tres")
	inter_medium = load("res://assets/fonts/inter_medium.tres")
	inter_semibold = load("res://assets/fonts/inter_semibold.tres")
	inter_mono = load("res://assets/fonts/inter_mono.tres")
	fraunces_semibold = load("res://assets/fonts/fraunces_semibold.tres")
	fraunces_bold = load("res://assets/fonts/fraunces_bold.tres")
	MAIN = _build_main_theme()
	BOARD = _build_board_theme()


func _build_main_theme() -> Theme:
	var t := Theme.new()
	t.default_font = inter_regular
	t.default_font_size = FONT_BODY_MD

	# --- Label defaults + variations ---
	t.set_color("font_color", "Label", Palette.INK)
	t.set_font_size("font_size", "Label", FONT_BODY_MD)

	_add_label_variation(t, "DisplayXL", fraunces_bold, FONT_DISPLAY_XL, Palette.INK)
	_add_label_variation(t, "DisplayLG", fraunces_semibold, FONT_DISPLAY_LG, Palette.INK)
	_add_label_variation(t, "DisplayMD", fraunces_semibold, FONT_DISPLAY_MD, Palette.INK)
	_add_label_variation(t, "BodyLG", inter_regular, FONT_BODY_LG, Palette.INK)
	_add_label_variation(t, "BodySM", inter_medium, FONT_BODY_SM, Palette.INK_MUTED)
	_add_label_variation(t, "Mono", inter_mono, FONT_BODY_MD, Palette.INK)
	_add_label_variation(t, "InspectorTitle", fraunces_semibold, FONT_DISPLAY_MD, Palette.INK)

	# --- RichTextLabel ---
	t.set_color("default_color", "RichTextLabel", Palette.INK)
	t.set_font_size("normal_font_size", "RichTextLabel", FONT_BODY_MD)
	t.set_font("normal_font", "RichTextLabel", inter_regular)
	t.set_font("bold_font", "RichTextLabel", inter_semibold)

	# --- Button defaults + variations ---
	_install_button_default(t, "Button")

	# Primary: filled cop-blue
	_install_button_filled(t, "Primary", Palette.cop_color(0), Palette.PANEL,
			Palette.cop_color(0).darkened(0.18), Palette.cop_color(0).darkened(0.05))

	# Danger: filled robber-red
	_install_button_filled(t, "Danger", Palette.ROBBER, Palette.PANEL,
			Palette.ROBBER.darkened(0.20), Palette.ROBBER.darkened(0.06))

	# Ghost: transparent w/ divider border
	_install_button_ghost(t, "Ghost")

	# Chip: small rounded, no lift
	_install_button_chip(t, "Chip", Palette.PANEL, Palette.INK)
	_install_button_chip(t, "ChipShort", Palette.PATH_SHORT, Palette.PANEL)
	_install_button_chip(t, "ChipMedium", Palette.PATH_MEDIUM, Palette.INK)
	_install_button_chip(t, "ChipLong", Palette.PATH_LONG, Palette.PANEL)
	_install_button_chip(t, "ChipExposed", Palette.cop_color(0), Palette.PANEL)

	# ListItem: full-width row, transparent until hover
	_install_button_listitem(t, "ListItem")

	# Icon: square 40x40
	_install_button_icon(t, "Icon")

	# Toggle: ghost when off, filled cop-blue when pressed
	_install_button_toggle(t, "Toggle")

	# --- LineEdit ---
	_install_lineedit(t, "LineEdit")

	# --- PanelContainer / Panel variations ---
	_install_panel(t, "PanelContainer", _make_card_box(Palette.PANEL, RADIUS_LG, 6, 20))
	_install_panel_variation(t, "Card", _make_card_box(Palette.PANEL, RADIUS_LG, 6, 20))
	_install_panel_variation(t, "Elevated", _make_card_box(Palette.PANEL, RADIUS_XL, 12, 24))
	_install_panel_variation(t, "HudBar", _make_hudbar_box())
	_install_panel_variation(t, "Toolbar", _make_hudbar_box())

	# --- Separator ---
	t.set_color("color", "VSeparator", Palette.DIVIDER)
	t.set_color("color", "HSeparator", Palette.DIVIDER)
	t.set_constant("separation", "VSeparator", 8)
	t.set_constant("separation", "HSeparator", 8)

	# --- HSlider (replay scrubber) ---
	_install_hslider(t)

	# --- AcceptDialog (lobby Create dialog) ---
	t.set_stylebox("panel", "AcceptDialog", _make_card_box(Palette.PANEL, RADIUS_XL, 12, 24))
	t.set_color("title_color", "Window", Palette.INK)
	t.set_font("title_font", "Window", fraunces_semibold)
	t.set_font_size("title_font_size", "Window", FONT_DISPLAY_MD)

	return t


func _build_board_theme() -> Theme:
	var t := _build_main_theme()
	# Override only what differs for the in-game HUD: translucent bars instead
	# of card panels, since the HUD sits on top of the live board.
	t.set_stylebox("panel", "PanelContainer", _make_hudbar_box())
	# Default Label color on board — keep ink for readability over white HUD.
	t.set_color("font_color", "Label", Palette.INK)
	return t


# --- Helpers ---------------------------------------------------------------

func _add_label_variation(t: Theme, variation: String, font: FontVariation, size: int, color: Color) -> void:
	t.set_type_variation(variation, "Label")
	t.set_color("font_color", variation, color)
	t.set_font("font", variation, font)
	t.set_font_size("font_size", variation, size)


func _install_button_default(t: Theme, type_name: String) -> void:
	if type_name != "Button":
		t.set_type_variation(type_name, "Button")
	t.set_color("font_color", type_name, Palette.INK)
	t.set_color("font_hover_color", type_name, Palette.INK)
	t.set_color("font_pressed_color", type_name, Palette.INK)
	t.set_color("font_disabled_color", type_name, Palette.INK_MUTED.lerp(Palette.PANEL_SHADOW, 0.3))
	t.set_color("font_focus_color", type_name, Palette.INK)
	t.set_font("font", type_name, inter_semibold)
	t.set_font_size("font_size", type_name, FONT_BODY_MD)
	t.set_stylebox("normal", type_name, _make_button_normal(Palette.PANEL, Palette.PANEL_SHADOW))
	t.set_stylebox("hover", type_name, _make_button_normal(Palette.PANEL.lerp(Palette.ACCENT_AMBER, 0.06), Palette.PANEL_SHADOW))
	t.set_stylebox("pressed", type_name, _make_button_pressed(Palette.BG))
	t.set_stylebox("disabled", type_name, _make_button_disabled())
	t.set_stylebox("focus", type_name, _make_focus_ring())


func _install_button_filled(t: Theme, variation: String, fill: Color, ink: Color, edge: Color, hover_fill: Color) -> void:
	t.set_type_variation(variation, "Button")
	t.set_color("font_color", variation, ink)
	t.set_color("font_hover_color", variation, ink)
	t.set_color("font_pressed_color", variation, ink)
	t.set_color("font_disabled_color", variation, ink.lerp(fill, 0.5))
	t.set_color("font_focus_color", variation, ink)
	t.set_font("font", variation, inter_semibold)
	t.set_font_size("font_size", variation, FONT_BODY_MD)
	t.set_stylebox("normal", variation, _make_button_normal(fill, edge))
	t.set_stylebox("hover", variation, _make_button_normal(hover_fill, edge))
	t.set_stylebox("pressed", variation, _make_button_pressed(fill.darkened(0.06)))
	t.set_stylebox("disabled", variation, _make_button_disabled())
	t.set_stylebox("focus", variation, _make_focus_ring())


func _install_button_ghost(t: Theme, variation: String) -> void:
	t.set_type_variation(variation, "Button")
	t.set_color("font_color", variation, Palette.INK)
	t.set_color("font_hover_color", variation, Palette.INK)
	t.set_color("font_pressed_color", variation, Palette.INK)
	t.set_color("font_disabled_color", variation, Palette.INK_MUTED)
	t.set_color("font_focus_color", variation, Palette.INK)
	t.set_font("font", variation, inter_semibold)
	t.set_font_size("font_size", variation, FONT_BODY_MD)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0)
	sb.border_color = Palette.DIVIDER
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(RADIUS_MD)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	var sb_hover: StyleBoxFlat = sb.duplicate()
	sb_hover.bg_color = Palette.PANEL
	t.set_stylebox("normal", variation, sb)
	t.set_stylebox("hover", variation, sb_hover)
	var sb_pressed: StyleBoxFlat = sb.duplicate()
	sb_pressed.bg_color = Palette.BG
	t.set_stylebox("pressed", variation, sb_pressed)
	t.set_stylebox("disabled", variation, sb)
	t.set_stylebox("focus", variation, _make_focus_ring())


func _install_button_chip(t: Theme, variation: String, fill: Color, ink: Color) -> void:
	t.set_type_variation(variation, "Button")
	t.set_color("font_color", variation, ink)
	t.set_color("font_hover_color", variation, ink)
	t.set_color("font_pressed_color", variation, ink)
	t.set_color("font_focus_color", variation, ink)
	t.set_font("font", variation, inter_semibold)
	t.set_font_size("font_size", variation, FONT_BODY_SM)
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.set_corner_radius_all(RADIUS_SM)
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	t.set_stylebox("normal", variation, sb)
	var sb_hover: StyleBoxFlat = sb.duplicate()
	sb_hover.bg_color = fill.lightened(0.06)
	t.set_stylebox("hover", variation, sb_hover)
	t.set_stylebox("pressed", variation, sb)
	t.set_stylebox("disabled", variation, sb)
	t.set_stylebox("focus", variation, _make_focus_ring())


func _install_button_listitem(t: Theme, variation: String) -> void:
	t.set_type_variation(variation, "Button")
	t.set_color("font_color", variation, Palette.INK)
	t.set_color("font_hover_color", variation, Palette.INK)
	t.set_color("font_pressed_color", variation, Palette.INK)
	t.set_color("font_focus_color", variation, Palette.INK)
	t.set_font("font", variation, inter_semibold)
	t.set_font_size("font_size", variation, FONT_BODY_MD)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0)
	sb.border_color = Palette.DIVIDER
	sb.border_width_bottom = 1
	sb.set_corner_radius_all(0)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 12
	sb.content_margin_bottom = 12
	t.set_stylebox("normal", variation, sb)
	var sb_hover: StyleBoxFlat = sb.duplicate()
	sb_hover.bg_color = Palette.BG
	t.set_stylebox("hover", variation, sb_hover)
	t.set_stylebox("pressed", variation, sb_hover)
	t.set_stylebox("disabled", variation, sb)
	t.set_stylebox("focus", variation, _make_focus_ring())


func _install_button_icon(t: Theme, variation: String) -> void:
	t.set_type_variation(variation, "Button")
	t.set_color("font_color", variation, Palette.INK)
	t.set_color("font_hover_color", variation, Palette.INK)
	t.set_color("font_pressed_color", variation, Palette.INK)
	t.set_font("font", variation, inter_semibold)
	t.set_font_size("font_size", variation, FONT_BODY_MD)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.PANEL
	sb.border_color = Palette.PANEL_SHADOW
	sb.border_width_bottom = 4
	sb.set_corner_radius_all(RADIUS_MD)
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	sb.content_margin_top = 8
	sb.content_margin_bottom = 12
	t.set_stylebox("normal", variation, sb)
	var sb_hover: StyleBoxFlat = sb.duplicate()
	sb_hover.bg_color = Palette.BG
	t.set_stylebox("hover", variation, sb_hover)
	t.set_stylebox("pressed", variation, _make_button_pressed(Palette.BG))
	t.set_stylebox("disabled", variation, _make_button_disabled())
	t.set_stylebox("focus", variation, _make_focus_ring())


func _install_button_toggle(t: Theme, variation: String) -> void:
	t.set_type_variation(variation, "Button")
	t.set_color("font_color", variation, Palette.INK)
	t.set_color("font_hover_color", variation, Palette.INK)
	t.set_color("font_pressed_color", variation, Palette.PANEL)
	t.set_color("font_hover_pressed_color", variation, Palette.PANEL)
	t.set_color("font_focus_color", variation, Palette.INK)
	t.set_font("font", variation, inter_semibold)
	t.set_font_size("font_size", variation, FONT_BODY_MD)
	# Off (normal): ghost
	var off := StyleBoxFlat.new()
	off.bg_color = Color(0, 0, 0, 0)
	off.border_color = Palette.DIVIDER
	off.set_border_width_all(2)
	off.set_corner_radius_all(RADIUS_MD)
	off.content_margin_left = 14
	off.content_margin_right = 14
	off.content_margin_top = 10
	off.content_margin_bottom = 10
	t.set_stylebox("normal", variation, off)
	var off_hover: StyleBoxFlat = off.duplicate()
	off_hover.bg_color = Palette.PANEL
	t.set_stylebox("hover", variation, off_hover)
	# On (pressed): filled cop-blue
	var on := StyleBoxFlat.new()
	on.bg_color = Palette.cop_color(0)
	on.set_border_width_all(0)
	on.set_corner_radius_all(RADIUS_MD)
	on.content_margin_left = 14
	on.content_margin_right = 14
	on.content_margin_top = 10
	on.content_margin_bottom = 10
	t.set_stylebox("pressed", variation, on)
	t.set_stylebox("hover_pressed", variation, on)
	t.set_stylebox("disabled", variation, off)
	t.set_stylebox("focus", variation, _make_focus_ring())


func _install_lineedit(t: Theme, type_name: String) -> void:
	t.set_color("font_color", type_name, Palette.INK)
	t.set_color("font_placeholder_color", type_name, Palette.INK_MUTED)
	t.set_color("caret_color", type_name, Palette.INK)
	t.set_color("selection_color", type_name, Palette.cop_color(0).lerp(Palette.PANEL, 0.7))
	t.set_font("font", type_name, inter_regular)
	t.set_font_size("font_size", type_name, FONT_BODY_MD)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#fbf7ee")
	sb.border_color = Palette.DIVIDER
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(10)
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	t.set_stylebox("normal", type_name, sb)
	var sb_focus: StyleBoxFlat = sb.duplicate()
	sb_focus.border_color = Palette.cop_color(0)
	t.set_stylebox("focus", type_name, sb_focus)
	t.set_stylebox("read_only", type_name, sb)


func _install_panel(t: Theme, type_name: String, sb: StyleBoxFlat) -> void:
	t.set_stylebox("panel", type_name, sb)


func _install_panel_variation(t: Theme, variation: String, sb: StyleBoxFlat) -> void:
	t.set_type_variation(variation, "PanelContainer")
	t.set_stylebox("panel", variation, sb)


func _install_hslider(t: Theme) -> void:
	var track := StyleBoxFlat.new()
	track.bg_color = Palette.DIVIDER
	track.set_corner_radius_all(2)
	track.content_margin_top = 1
	track.content_margin_bottom = 1
	t.set_stylebox("slider", "HSlider", track)
	var grabber_area := StyleBoxFlat.new()
	grabber_area.bg_color = Palette.cop_color(0)
	grabber_area.set_corner_radius_all(2)
	t.set_stylebox("grabber_area", "HSlider", grabber_area)
	t.set_stylebox("grabber_area_highlight", "HSlider", grabber_area)


# --- StyleBox factories ----------------------------------------------------

func _make_button_normal(fill: Color, edge: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.border_color = edge
	sb.border_width_bottom = 4
	sb.set_corner_radius_all(RADIUS_MD)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	return sb


func _make_button_pressed(fill: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.border_width_bottom = 0
	sb.set_corner_radius_all(RADIUS_MD)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 14
	sb.content_margin_bottom = 6
	return sb


func _make_button_disabled() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.PANEL.lerp(Palette.BG, 0.5)
	sb.set_corner_radius_all(RADIUS_MD)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	return sb


func _make_focus_ring() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0)
	sb.border_color = Palette.cop_color(0)
	sb.border_color.a = 0.4
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(RADIUS_MD)
	return sb


func _make_card_box(fill: Color, radius: int, shadow_offset_y: int, content_margin: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.set_corner_radius_all(radius)
	sb.shadow_color = Palette.PANEL_SHADOW
	sb.shadow_size = 0
	sb.shadow_offset = Vector2(0, shadow_offset_y)
	sb.content_margin_left = content_margin
	sb.content_margin_right = content_margin
	sb.content_margin_top = content_margin
	sb.content_margin_bottom = content_margin
	return sb


func _make_hudbar_box() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.9)
	sb.border_color = Palette.DIVIDER
	sb.border_width_bottom = 1
	sb.border_width_top = 1
	sb.set_corner_radius_all(0)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	return sb
