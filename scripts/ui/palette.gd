extends Node

const BG: Color = Color("#f5efe4")
const PANEL: Color = Color("#ffffff")
const PANEL_SHADOW: Color = Color("#e5dccb")
const INK: Color = Color("#1b1f2a")
const INK_MUTED: Color = Color("#5a6072")
const DIVIDER: Color = Color("#e8dfce")

const ROBBER: Color = Color("#e63946")

const COPS: Array[Color] = [
	Color("#2e5bff"),
	Color("#6b4fe0"),
	Color("#2ec4b6"),
	Color("#f4b12a"),
	Color("#3fb46a"),
	Color("#e68b3a"),
]

const PATH_SHORT: Color = Color("#3fb46a")
const PATH_MEDIUM: Color = Color("#f4b12a")
const PATH_LONG: Color = Color("#e63946")

const ACCENT_BLUE: Color = Color("#2e5bff")
const ACCENT_AMBER: Color = Color("#f4b12a")
const ACCENT_TEAL: Color = Color("#2ec4b6")


func cop_color(index: int) -> Color:
	if COPS.is_empty():
		return ACCENT_BLUE
	return COPS[index % COPS.size()]


func contrast_ink(bg_color: Color) -> Color:
	var luma: float = 0.2126 * bg_color.r + 0.7152 * bg_color.g + 0.0722 * bg_color.b
	return PANEL if luma < 0.55 else INK
