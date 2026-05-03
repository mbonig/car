extends "res://tests/test_base.gd"

# Path-type classification (§5.2 + §17 fallback rule).

func _make(is_short: bool, is_medium: bool, is_long: bool) -> MapNode:
	var n := MapNode.new()
	n.is_short = is_short
	n.is_medium = is_medium
	n.is_long = is_long
	return n


func test_long_when_both_endpoints_are_long() -> void:
	var a := _make(false, true, true)
	var b := _make(false, true, true)
	assert_eq(PathType.classify(a, b), Const.PATH_LONG)


func test_long_takes_precedence_over_medium() -> void:
	var a := _make(true, true, true)
	var b := _make(true, true, true)
	# Both nodes have all three; long wins (priority order).
	assert_eq(PathType.classify(a, b), Const.PATH_LONG)


func test_medium_when_both_medium_but_not_both_long() -> void:
	var a := _make(false, true, false)
	var b := _make(false, true, true)
	# b is long but a is not, so long fails; both medium → medium.
	assert_eq(PathType.classify(a, b), Const.PATH_MEDIUM)


func test_short_when_both_short() -> void:
	var a := _make(true, false, false)
	var b := _make(true, false, false)
	assert_eq(PathType.classify(a, b), Const.PATH_SHORT)


func test_short_fallback_when_neither_endpoint_is_short() -> void:
	# §17 quirk: "short" is the fallback even when neither endpoint has is_short.
	var a := _make(false, false, false)
	var b := _make(false, false, false)
	assert_eq(PathType.classify(a, b), Const.PATH_SHORT)


func test_short_fallback_when_one_endpoint_is_long() -> void:
	# Only one side is long; falls through to medium check (also fails); fallback short.
	var a := _make(false, false, true)
	var b := _make(false, false, false)
	assert_eq(PathType.classify(a, b), Const.PATH_SHORT)
