class_name GameRecord extends Resource

@export var id: String = ""
@export var name: String = ""
@export var map_key: String = ""
@export var creator: String = ""
@export var status: String = "waiting-room"
@export var started_at: int = 0
@export var nodes: Array[MapNode] = []
@export var edges: Array[MapEdge] = []
@export var cops: PackedStringArray = PackedStringArray()
@export var robber: String = ""
@export var current_turn: String = ""
@export var round: int = 0
@export var max_moves: int = 15
@export var robber_moves: Array[RobberMoveEntry] = []
@export var winner: String = ""
@export var ttl_unix: int = 0

# Mole role / vote state (see openspec/specs/mole-role, openspec/specs/mole-vote).
# `mole_enabled` is a creator-set waiting-room toggle. When true at start_game,
# the server picks one non-bot, non-Robber player and stores them in `mole`.
# `mole` is per-recipient redacted by ViewFilter: only the Robber and the
# Mole themselves ever receive the populated value. Cops always see "".
@export var mole_enabled: bool = false
@export var mole: String = ""
@export var mole_expelled: bool = false
@export var expelled_players: PackedStringArray = PackedStringArray()
@export var mole_vote: Resource = null  # MoleVoteState; null when no vote open
# Exposure window after a successful Mole expulsion. The Robber's location is
# visible to all peers while game.round <= robber_exposed_until_round.
@export var robber_exposed_until_round: int = 0
# Remaining ms left on the turn timer when a mole vote paused it. 0 = no pause.
@export var turn_timer_paused_ms: int = 0


func find_node(node_id: String) -> MapNode:
	for n in nodes:
		if n.id == node_id:
			return n
	return null


func has_edge_between(a_id: String, b_id: String) -> bool:
	for e in edges:
		if e.connects(a_id, b_id):
			return true
	return false


func turn_order() -> PackedStringArray:
	# `cops` is the source of truth for cop turn order; expelled players are
	# removed from `cops` at expulsion time, so this naturally skips them.
	var order := PackedStringArray()
	for c in cops:
		order.append(c)
	if robber != "":
		order.append(robber)
	return order


func next_turn(current: String) -> String:
	var order := turn_order()
	var idx := -1
	for i in order.size():
		if order[i] == current:
			idx = i
			break
	if idx < 0:
		# `current` is not in the order (e.g., they were just expelled). Fall
		# back to the first eligible turn-taker.
		if order.size() > 0:
			return order[0]
		return current
	return order[(idx + 1) % order.size()]


func is_expelled(username: String) -> bool:
	for n in expelled_players:
		if n == username:
			return true
	return false


func has_mole() -> bool:
	return mole != ""


func to_dict() -> Dictionary:
	var ns: Array = []
	for n in nodes:
		ns.append(n.to_dict())
	var es: Array = []
	for e in edges:
		es.append(e.to_dict())
	var rms: Array = []
	for r in robber_moves:
		rms.append(r.to_dict())
	return {
		"id": id,
		"name": name,
		"map_key": map_key,
		"creator": creator,
		"status": status,
		"started_at": started_at,
		"nodes": ns,
		"edges": es,
		"cops": Array(cops),
		"robber": robber,
		"current_turn": current_turn,
		"round": round,
		"max_moves": max_moves,
		"robber_moves": rms,
		"winner": winner,
		"ttl_unix": ttl_unix,
		"mole_enabled": mole_enabled,
		"mole": mole,
		"mole_expelled": mole_expelled,
		"expelled_players": Array(expelled_players),
		"mole_vote": (mole_vote.to_dict() if mole_vote != null else null),
		"robber_exposed_until_round": robber_exposed_until_round,
		"turn_timer_paused_ms": turn_timer_paused_ms,
	}


static func from_dict(d: Dictionary) -> GameRecord:
	var g := GameRecord.new()
	g.id = String(d.get("id", ""))
	g.name = String(d.get("name", ""))
	g.map_key = String(d.get("map_key", ""))
	g.creator = String(d.get("creator", ""))
	g.status = String(d.get("status", "waiting-room"))
	g.started_at = int(d.get("started_at", 0))
	var ns: Array[MapNode] = []
	for nd in d.get("nodes", []):
		ns.append(MapNode.from_dict(nd))
	g.nodes = ns
	var es: Array[MapEdge] = []
	for ed in d.get("edges", []):
		es.append(MapEdge.from_dict(ed))
	g.edges = es
	var cops_arr: Array = d.get("cops", [])
	var packed := PackedStringArray()
	for c in cops_arr:
		packed.append(String(c))
	g.cops = packed
	g.robber = String(d.get("robber", ""))
	g.current_turn = String(d.get("current_turn", ""))
	g.round = int(d.get("round", 0))
	g.max_moves = int(d.get("max_moves", 15))
	var rms: Array[RobberMoveEntry] = []
	for rm in d.get("robber_moves", []):
		rms.append(RobberMoveEntry.from_dict(rm))
	g.robber_moves = rms
	g.winner = String(d.get("winner", ""))
	g.ttl_unix = int(d.get("ttl_unix", 0))
	g.mole_enabled = bool(d.get("mole_enabled", false))
	g.mole = String(d.get("mole", ""))
	g.mole_expelled = bool(d.get("mole_expelled", false))
	var exp_arr: Array = d.get("expelled_players", [])
	var exp_packed := PackedStringArray()
	for e_name in exp_arr:
		exp_packed.append(String(e_name))
	g.expelled_players = exp_packed
	var mv_raw: Variant = d.get("mole_vote", null)
	if typeof(mv_raw) == TYPE_DICTIONARY:
		g.mole_vote = MoleVoteState.from_dict(mv_raw)
	else:
		g.mole_vote = null
	g.robber_exposed_until_round = int(d.get("robber_exposed_until_round", 0))
	g.turn_timer_paused_ms = int(d.get("turn_timer_paused_ms", 0))
	return g
