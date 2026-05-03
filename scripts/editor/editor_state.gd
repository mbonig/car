class_name EditorState extends RefCounted

# Holds the GameMap currently being edited and an undo/redo stack of inverse-op
# closures. Cap depth at 100 per the plan.

const MAX_UNDO: int = 100

var map: GameMap
var _undo: Array = [] # Array[Callable]
var _redo: Array = [] # Array[Callable]

var selected_node_id: String = ""
var selected_edge_index: int = -1


func _init(initial_map: GameMap = null) -> void:
	map = initial_map if initial_map != null else GameMap.new()


func push_undo(undo_op: Callable, redo_op: Callable) -> void:
	_undo.append({"undo": undo_op, "redo": redo_op})
	if _undo.size() > MAX_UNDO:
		_undo.pop_front()
	_redo.clear()


func can_undo() -> bool:
	return not _undo.is_empty()


func can_redo() -> bool:
	return not _redo.is_empty()


func undo() -> void:
	if _undo.is_empty():
		return
	var op: Dictionary = _undo.pop_back()
	(op["undo"] as Callable).call()
	_redo.append(op)


func redo() -> void:
	if _redo.is_empty():
		return
	var op: Dictionary = _redo.pop_back()
	(op["redo"] as Callable).call()
	_undo.append(op)


# id generator: prefix + 5 random hex chars; collision-checked against the map.
func generate_node_id() -> String:
	while true:
		var id: String = "n_" + _random_hex(6)
		if map.find_node(id) == null:
			return id
	return ""


static func _random_hex(n: int) -> String:
	const HEX = "0123456789abcdef"
	var s := ""
	for i in n:
		s += HEX[randi() % 16]
	return s
