extends RefCounted

# Tiny test harness so the test scripts can be run with or without GUT.
# When GUT is installed (addons/gut), these tests can run via the GUT cmdline.
# Without GUT, scripts/dev/run_tests.gd in the repo invokes each test_* method.

var _failures: Array = []
var _current: String = ""


func assert_eq(actual: Variant, expected: Variant, msg: String = "") -> void:
	if not _equal(actual, expected):
		var detail: String = "expected %s, got %s" % [str(expected), str(actual)]
		if msg != "":
			detail = msg + " — " + detail
		_failures.append("%s: %s" % [_current, detail])


func assert_true(cond: bool, msg: String = "") -> void:
	if not cond:
		_failures.append("%s: %s" % [_current, msg if msg != "" else "expected true"])


func assert_false(cond: bool, msg: String = "") -> void:
	assert_true(not cond, msg if msg != "" else "expected false")


func _equal(a: Variant, b: Variant) -> bool:
	# Array comparison: element-wise.
	if a is Array and b is Array:
		if (a as Array).size() != (b as Array).size():
			return false
		for i in (a as Array).size():
			if not _equal(a[i], b[i]):
				return false
		return true
	return a == b


func run() -> Array:
	_failures = []
	var passed: int = 0
	var failed: int = 0
	for m in get_method_list():
		var name: String = m["name"]
		if name.begins_with("test_"):
			_current = name
			var before := _failures.size()
			call(name)
			if _failures.size() == before:
				passed += 1
				print("  ✓ %s" % name)
			else:
				failed += 1
				print("  ✗ %s" % name)
	return [passed, failed, _failures.duplicate()]
