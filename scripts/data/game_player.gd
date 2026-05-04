class_name GamePlayer extends Resource

@export var player_name: String = ""
@export var joined_at: int = 0
@export var peer_id: int = 0
@export var location: String = ""
@export var is_bot: bool = false
@export var voice_self_muted: bool = false  # spec §18; broadcast via player_updated


func to_dict() -> Dictionary:
	return {
		"player_name": player_name,
		"joined_at": joined_at,
		"peer_id": peer_id,
		"location": location,
		"is_bot": is_bot,
		"voice_self_muted": voice_self_muted,
	}


static func from_dict(d: Dictionary) -> GamePlayer:
	var p := GamePlayer.new()
	p.player_name = String(d.get("player_name", ""))
	p.joined_at = int(d.get("joined_at", 0))
	p.peer_id = int(d.get("peer_id", 0))
	p.location = String(d.get("location", ""))
	p.is_bot = bool(d.get("is_bot", false))
	p.voice_self_muted = bool(d.get("voice_self_muted", false))
	return p


func duplicate_player() -> GamePlayer:
	return GamePlayer.from_dict(to_dict())
