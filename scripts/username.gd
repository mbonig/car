extends Node

## Autoload. Loads/saves the user's display name from user://profile.cfg.
## Property is `username` (not `name`, which would shadow Node.name).

const PROFILE_PATH := "user://profile.cfg"

var username: String = ""


func _ready() -> void:
	_load()


func has_name() -> bool:
	return username.strip_edges() != ""


func set_username(n: String) -> void:
	username = n.strip_edges()
	_save()


func _load() -> void:
	var cfg := ConfigFile.new()
	var err := cfg.load(PROFILE_PATH)
	if err != OK:
		return
	username = cfg.get_value("profile", "name", "")


func _save() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("profile", "name", username)
	cfg.save(PROFILE_PATH)
