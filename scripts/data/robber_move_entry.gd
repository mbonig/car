class_name RobberMoveEntry extends Resource

const KIND_PATH_TYPE: int = 0
const KIND_EXPOSED: int = 1

@export var kind: int = KIND_PATH_TYPE
@export var path_type: String = ""
@export var exposed_node_id: String = ""


static func make_path_type(p_type: String) -> RobberMoveEntry:
	var e := RobberMoveEntry.new()
	e.kind = KIND_PATH_TYPE
	e.path_type = p_type
	return e


static func make_exposed(node_id: String) -> RobberMoveEntry:
	var e := RobberMoveEntry.new()
	e.kind = KIND_EXPOSED
	e.exposed_node_id = node_id
	return e


func is_exposed() -> bool:
	return kind == KIND_EXPOSED


func to_dict() -> Dictionary:
	return {
		"kind": kind,
		"path_type": path_type,
		"exposed_node_id": exposed_node_id,
	}


static func from_dict(d: Dictionary) -> RobberMoveEntry:
	var e := RobberMoveEntry.new()
	e.kind = int(d.get("kind", 0))
	e.path_type = String(d.get("path_type", ""))
	e.exposed_node_id = String(d.get("exposed_node_id", ""))
	return e
