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
		return current
	return order[(idx + 1) % order.size()]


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
	return g
