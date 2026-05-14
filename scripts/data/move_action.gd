class_name MoveAction extends Resource

@export var ts_ms: int = 0
@export var username: String = ""
@export var location: String = ""
@export var prev_location: String = ""


func to_dict() -> Dictionary:
	# `_type` lets a heterogeneous moves.log (MoveAction + VoteAction) dispatch
	# correctly when read back. Missing `_type` reads as "move" by default.
	return {
		"_type": "move",
		"ts_ms": ts_ms,
		"username": username,
		"location": location,
		"prev_location": prev_location,
	}


static func from_dict(d: Dictionary) -> MoveAction:
	var a := MoveAction.new()
	a.ts_ms = int(d.get("ts_ms", 0))
	a.username = String(d.get("username", ""))
	a.location = String(d.get("location", ""))
	a.prev_location = String(d.get("prev_location", ""))
	return a
