class_name GameMap extends Resource

@export var key: String = ""
@export var display_name: String = ""
@export var nodes: Array[MapNode] = []
@export var edges: Array[MapEdge] = []


func find_node(id: String) -> MapNode:
	for n in nodes:
		if n.id == id:
			return n
	return null


func has_node(id: String) -> bool:
	return find_node(id) != null


func has_edge_between(a_id: String, b_id: String) -> bool:
	for e in edges:
		if e.connects(a_id, b_id):
			return true
	return false


func to_dict() -> Dictionary:
	var ns: Array = []
	for n in nodes:
		ns.append(n.to_dict())
	var es: Array = []
	for e in edges:
		es.append(e.to_dict())
	return {
		"key": key,
		"display_name": display_name,
		"nodes": ns,
		"edges": es,
	}


static func from_dict(d: Dictionary) -> GameMap:
	var m := GameMap.new()
	m.key = String(d.get("key", ""))
	m.display_name = String(d.get("display_name", m.key))
	var ns: Array[MapNode] = []
	for nd in d.get("nodes", []):
		ns.append(MapNode.from_dict(nd))
	m.nodes = ns
	var es: Array[MapEdge] = []
	for ed in d.get("edges", []):
		es.append(MapEdge.from_dict(ed))
	m.edges = es
	return m
