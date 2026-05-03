extends "res://tests/test_base.gd"

# Round-trip data resources through to_dict / from_dict.

func test_map_node_round_trip() -> void:
	var n := MapNode.new()
	n.id = "x_42"
	n.position = Vector2(123.5, -77.0)
	n.is_short = true
	n.is_long = true
	var n2 := MapNode.from_dict(n.to_dict())
	assert_eq(n2.id, n.id)
	assert_eq(n2.position, n.position)
	assert_eq(n2.is_short, true)
	assert_eq(n2.is_medium, false)
	assert_eq(n2.is_long, true)


func test_map_edge_round_trip() -> void:
	var e := MapEdge.new()
	e.node_a_id = "a"
	e.node_b_id = "b"
	e.is_bezier = true
	e.control_points = PackedVector2Array([Vector2(10, 20), Vector2(30, 40)])
	var e2 := MapEdge.from_dict(e.to_dict())
	assert_eq(e2.node_a_id, "a")
	assert_eq(e2.node_b_id, "b")
	assert_true(e2.is_bezier)
	assert_eq(e2.control_points.size(), 2)
	assert_eq(e2.control_points[0], Vector2(10, 20))


func test_map_edge_helpers() -> void:
	var e := MapEdge.new()
	e.node_a_id = "a"
	e.node_b_id = "b"
	assert_true(e.connects("a", "b"))
	assert_true(e.connects("b", "a"))
	assert_false(e.connects("a", "c"))
	assert_eq(e.other_end("a"), "b")
	assert_eq(e.other_end("b"), "a")
	assert_eq(e.other_end("z"), "")


func test_robber_move_entry_factories() -> void:
	var path := RobberMoveEntry.make_path_type(Const.PATH_LONG)
	assert_eq(path.kind, RobberMoveEntry.KIND_PATH_TYPE)
	assert_eq(path.path_type, Const.PATH_LONG)
	assert_false(path.is_exposed())

	var exp := RobberMoveEntry.make_exposed("n_3")
	assert_eq(exp.kind, RobberMoveEntry.KIND_EXPOSED)
	assert_eq(exp.exposed_node_id, "n_3")
	assert_true(exp.is_exposed())


func test_game_record_turn_order() -> void:
	var g := GameRecord.new()
	g.cops = PackedStringArray(["alice", "bob"])
	g.robber = "carol"
	var order := g.turn_order()
	assert_eq(Array(order), ["alice", "bob", "carol"])
	assert_eq(g.next_turn("alice"), "bob")
	assert_eq(g.next_turn("bob"), "carol")
	assert_eq(g.next_turn("carol"), "alice")


func test_game_map_round_trip_with_json() -> void:
	var m := GameMap.new()
	m.key = "test_map"
	m.display_name = "Test"
	var n1 := MapNode.new()
	n1.id = "n1"
	n1.position = Vector2(0, 0)
	n1.is_short = true
	var n2 := MapNode.new()
	n2.id = "n2"
	n2.position = Vector2(100, 0)
	n2.is_medium = true
	m.nodes = [n1, n2]
	var e := MapEdge.new()
	e.node_a_id = "n1"
	e.node_b_id = "n2"
	m.edges = [e]
	var json := MapIO.to_json(m)
	var m2 := MapIO.from_json(json)
	assert_eq(m2.key, "test_map")
	assert_eq(m2.nodes.size(), 2)
	assert_eq(m2.edges.size(), 1)
	assert_eq(m2.nodes[0].id, "n1")
	assert_true(m2.nodes[0].is_short)
	assert_true(m2.nodes[1].is_medium)
	assert_true(m2.has_edge_between("n1", "n2"))
