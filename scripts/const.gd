extends Node

const MAX_ROUNDS: int = 15
const EXPOSURE_ROUNDS: Array[int] = [3, 7, 12, 16]
const MIN_PLAYERS: int = 3
const EDGE_COST: int = 1
const FINISHED_TTL_SECONDS: int = 30 * 60
const TURN_SECONDS: float = 30.0
const TURN_FLASH_SECONDS: float = 5.0

const STATUS_WAITING_ROOM: String = "waiting-room"
const STATUS_SETUP: String = "setup"
const STATUS_PLAYING: String = "playing"
const STATUS_FINISHED: String = "finished"

const WINNER_ROBBER: String = "robber"
const WINNER_COPS: String = "cops"

const PATH_SHORT: String = "short"
const PATH_MEDIUM: String = "medium"
const PATH_LONG: String = "long"

const ROBBER_COLOR: Color = Color("#e74c3c")
const COP_COLORS: Array[Color] = [
	Color("#3498db"),
	Color("#9b59b6"),
	Color("#1abc9c"),
	Color("#f39c12"),
	Color("#2ecc71"),
	Color("#e67e22"),
]
const SHORT_LINE_COLOR: Color = Color("#2ecc71")
const MEDIUM_LINE_COLOR: Color = Color("#f39c12")
const LONG_LINE_COLOR: Color = Color("#e74c3c")

const DEFAULT_SERVER_HOST: String = "127.0.0.1"
const DEFAULT_SERVER_PORT: int = 24565


# The server endpoint is not a per-player choice — it's baked at build time so
# every client in a build hits the same server. Override priority:
#   1. environment variable COPS_SERVER_HOST / COPS_SERVER_PORT
#   2. project setting application/network/server_host / server_port
#   3. localhost defaults (used by `godot --editor` / dev runs).
# Cloud builds set the project settings via the export preset's
# "feature_overrides" or by editing project.godot before exporting.
static func server_host() -> String:
	var env_v := OS.get_environment("COPS_SERVER_HOST")
	if env_v != "":
		return env_v
	var setting_v: Variant = ProjectSettings.get_setting("application/network/server_host", "")
	if typeof(setting_v) == TYPE_STRING and (setting_v as String) != "":
		return setting_v as String
	return DEFAULT_SERVER_HOST


static func server_port() -> int:
	var env_v := OS.get_environment("COPS_SERVER_PORT")
	if env_v != "":
		return int(env_v)
	var setting_v: Variant = ProjectSettings.get_setting("application/network/server_port", 0)
	if typeof(setting_v) == TYPE_INT and int(setting_v) > 0:
		return int(setting_v)
	return DEFAULT_SERVER_PORT


static func cop_color(index: int) -> Color:
	return COP_COLORS[index % COP_COLORS.size()]

static func is_exposure_round(round_value: int) -> bool:
	return EXPOSURE_ROUNDS.has(round_value)

static func balance_hint(player_count: int) -> String:
	if player_count <= 4:
		return "Robber advantage"
	if player_count == 5:
		return "Balanced"
	return "Cop advantage"
