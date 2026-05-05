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
const DEFAULT_HEALTH_PORT: int = 4434
const DEFAULT_CONTROL_PORT: int = 8081
const DEFAULT_SIDECAR_URL: String = "http://127.0.0.1:8080"

const MODE_DEV: String = "dev"        # monolithic local server, lobby + games in one process
const MODE_LOBBY: String = "lobby"    # ECS lobby task, provisions game tasks via sidecar
const MODE_GAME: String = "game"      # ECS per-game task, single ServerGame loaded from env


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


# The mode the running server is in. Cloud task definitions set COPS_MODE; an
# unset env var means local dev (monolithic --server). The values are
# intentionally lowercase to match what the ECS task definition emits.
static func server_mode() -> String:
	var v := OS.get_environment("COPS_MODE")
	if v == MODE_LOBBY or v == MODE_GAME:
		return v
	return MODE_DEV


static func server_listen_port() -> int:
	# The server-side listen port. Cloud uses COPS_PORT; dev uses the same
	# default as the client config (24565) so a local round-trip works.
	var v := OS.get_environment("COPS_PORT")
	if v != "":
		return int(v)
	return DEFAULT_SERVER_PORT


static func health_port() -> int:
	var v := OS.get_environment("COPS_HEALTH_PORT")
	if v != "":
		return int(v)
	return DEFAULT_HEALTH_PORT


static func control_port() -> int:
	var v := OS.get_environment("COPS_CONTROL_PORT")
	if v != "":
		return int(v)
	return DEFAULT_CONTROL_PORT


static func sidecar_url() -> String:
	var v := OS.get_environment("COPS_SIDECAR_URL")
	return v if v != "" else DEFAULT_SIDECAR_URL


# Game-task bootstrap env vars. Set by the sidecar's RunTask container
# overrides; absent in lobby and dev modes.
static func game_id_env() -> String: return OS.get_environment("COPS_GAME_ID")
static func game_name_env() -> String: return OS.get_environment("COPS_GAME_NAME")
static func map_key_env() -> String: return OS.get_environment("COPS_MAP_KEY")
static func creator_env() -> String: return OS.get_environment("COPS_CREATOR")
static func expected_players_env() -> String: return OS.get_environment("COPS_EXPECTED_PLAYERS")
static func bots_env() -> String: return OS.get_environment("COPS_BOTS")
static func listener_arn_env() -> String: return OS.get_environment("COPS_LISTENER_ARN")
static func tg_arn_env() -> String: return OS.get_environment("COPS_TG_ARN")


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
