class_name MoleVoteState extends Resource

## Live state of an open mole vote. Held on GameRecord.mole_vote while a vote
## is in progress; null otherwise. Persisted into the move log as part of
## MoleVoteOpenAction / MoleVoteCloseAction for replay.

@export var caller: String = ""
@export var deadline_ms: int = 0
# voter_username -> target_username
@export var votes: Dictionary = {}


static func make(caller_name: String, deadline_unix_ms: int) -> MoleVoteState:
	var s := MoleVoteState.new()
	s.caller = caller_name
	s.deadline_ms = deadline_unix_ms
	s.votes = {}
	return s


func to_dict() -> Dictionary:
	return {
		"caller": caller,
		"deadline_ms": deadline_ms,
		"votes": votes.duplicate(),
	}


static func from_dict(d: Dictionary) -> MoleVoteState:
	var s := MoleVoteState.new()
	s.caller = String(d.get("caller", ""))
	s.deadline_ms = int(d.get("deadline_ms", 0))
	var raw: Variant = d.get("votes", {})
	var out: Dictionary = {}
	if typeof(raw) == TYPE_DICTIONARY:
		for k in (raw as Dictionary):
			out[String(k)] = String((raw as Dictionary)[k])
	s.votes = out
	return s
