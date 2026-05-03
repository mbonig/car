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
