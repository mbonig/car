class_name VoteAction extends Resource

## Per-game move-log entries for the mole-vote subsystem. Two flavors:
##   - kind = "open"   → caller opened a vote; the deadline is set
##   - kind = "close"  → vote resolved; expelled player + ballot map preserved
##
## Interleaved with MoveAction in the timestamped move log so the replay
## engine can reproduce the pause, expulsion, and exposure window.

const KIND_OPEN: String = "open"
const KIND_CLOSE: String = "close"
const RESULT_EXPELLED: String = "expelled"
const RESULT_NO_MAJORITY: String = "no-majority"

@export var ts_ms: int = 0
@export var kind: String = ""        # KIND_OPEN | KIND_CLOSE
@export var caller: String = ""      # open: who started the vote
@export var deadline_ms: int = 0     # open: the resolution deadline
@export var result: String = ""      # close: RESULT_EXPELLED | RESULT_NO_MAJORITY
@export var expelled: String = ""    # close: player name or ""
@export var votes: Dictionary = {}   # close: voter -> target
@export var was_mole: bool = false   # close: did the expelled player turn out to be the Mole?


static func make_open(ts_ms_v: int, caller_v: String, deadline_ms_v: int) -> VoteAction:
	var a := VoteAction.new()
	a.ts_ms = ts_ms_v
	a.kind = KIND_OPEN
	a.caller = caller_v
	a.deadline_ms = deadline_ms_v
	return a


static func make_close(ts_ms_v: int, result_v: String, expelled_v: String, votes_v: Dictionary, was_mole_v: bool) -> VoteAction:
	var a := VoteAction.new()
	a.ts_ms = ts_ms_v
	a.kind = KIND_CLOSE
	a.result = result_v
	a.expelled = expelled_v
	a.votes = votes_v.duplicate()
	a.was_mole = was_mole_v
	return a


func to_dict() -> Dictionary:
	# Tag with `_type: "vote"` so a heterogeneous move log can tell us apart
	# from MoveAction without inspecting fields.
	return {
		"_type": "vote",
		"ts_ms": ts_ms,
		"kind": kind,
		"caller": caller,
		"deadline_ms": deadline_ms,
		"result": result,
		"expelled": expelled,
		"votes": votes.duplicate(),
		"was_mole": was_mole,
	}


static func from_dict(d: Dictionary) -> VoteAction:
	var a := VoteAction.new()
	a.ts_ms = int(d.get("ts_ms", 0))
	a.kind = String(d.get("kind", ""))
	a.caller = String(d.get("caller", ""))
	a.deadline_ms = int(d.get("deadline_ms", 0))
	a.result = String(d.get("result", ""))
	a.expelled = String(d.get("expelled", ""))
	var raw: Variant = d.get("votes", {})
	var out: Dictionary = {}
	if typeof(raw) == TYPE_DICTIONARY:
		for k in (raw as Dictionary):
			out[String(k)] = String((raw as Dictionary)[k])
	a.votes = out
	a.was_mole = bool(d.get("was_mole", false))
	return a


# Heterogeneous-log helpers — used by ServerStore and ReplayPlayer to read a
# moves.log line and dispatch to the right Resource type.
static func is_vote_dict(d: Dictionary) -> bool:
	return String(d.get("_type", "")) == "vote"
