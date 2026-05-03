extends SceneTree

# Tiny test runner: discovers every res://tests/test_*.gd, instantiates it,
# and calls run(). Usage:
#   godot --headless --path . -s res://scripts/dev/run_tests.gd

func _initialize() -> void:
	print("Running tests...")
	var test_dir := "res://tests"
	var dir := DirAccess.open(test_dir)
	if dir == null:
		push_error("Could not open %s" % test_dir)
		quit(1)
		return
	var total_pass: int = 0
	var total_fail: int = 0
	var all_failures: Array = []
	for fname in dir.get_files():
		if not fname.begins_with("test_") or not fname.ends_with(".gd"):
			continue
		if fname == "test_base.gd":
			continue
		var path := "%s/%s" % [test_dir, fname]
		print("\n[%s]" % fname)
		var script: Script = load(path)
		if script == null:
			print("  (could not load)")
			total_fail += 1
			continue
		var instance: Object = script.new()
		var result: Array = instance.run()
		total_pass += result[0]
		total_fail += result[1]
		all_failures.append_array(result[2])
	print("\n----")
	print("Passed: %d   Failed: %d" % [total_pass, total_fail])
	if total_fail > 0:
		print("\nFailures:")
		for f in all_failures:
			print("  - %s" % f)
		quit(1)
	else:
		quit(0)
