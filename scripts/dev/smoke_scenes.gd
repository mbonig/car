extends SceneTree

# Headless instantiation smoke test for the scenes touched in ui-helpers:
# load each scene, instantiate it, advance a frame, free it. Catches script
# errors and missing node paths that wouldn't show up in pure logic tests.

func _initialize() -> void:
	var scenes := [
		"res://scenes/game/game_board.tscn",
		"res://scenes/replay/replay.tscn",
	]
	var ok := true
	for path in scenes:
		print("[smoke] loading %s" % path)
		var ps: PackedScene = load(path)
		if ps == null:
			print("  ✗ failed to load")
			ok = false
			continue
		var inst: Node = ps.instantiate()
		if inst == null:
			print("  ✗ failed to instantiate")
			ok = false
			continue
		root.add_child(inst)
		await process_frame
		inst.queue_free()
		await process_frame
		print("  ✓ ok")
	quit(0 if ok else 1)
