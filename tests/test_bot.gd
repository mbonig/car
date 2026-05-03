extends "res://tests/test_base.gd"

# Bot strategy unit tests. We test the *core decision* (what node would
# Dijkstra-cop pick) without spinning up a ServerGame — just compute the
# Dijkstra result and confirm it matches what BotController would do.

func _node(id: String) -> MapNode:
	var n := MapNode.new()
	n.id = id
	return n


func _edge(a: String, b: String) -> MapEdge:
	var e := MapEdge.new()
	e.node_a_id = a
	e.node_b_id = b
	return e


func test_bot_picks_first_step_toward_robber_on_chain() -> void:
	# Chain a-b-c-d-e, bot at a, robber at e: bot should move to b (next on path).
	var nodes: Array = [_node("a"), _node("b"), _node("c"), _node("d"), _node("e")]
	var edges: Array = [_edge("a", "b"), _edge("b", "c"), _edge("c", "d"), _edge("d", "e")]
	var path := GraphUtils.dijkstra(nodes, edges, "a", "e")
	assert_eq(path[1], "b")


func test_bot_picks_correct_branch_on_diamond() -> void:
	# a connects to b and c; b->d, c->e; d->f, e->f; bot at a, robber at f.
	# Both paths a-b-d-f and a-c-e-f have length 3; bot picks the first one
	# Dijkstra returns. We just check that path[1] is one of the two valid
	# first-steps and that the path length is 3 edges.
	var nodes: Array = [_node("a"), _node("b"), _node("c"), _node("d"), _node("e"), _node("f")]
	var edges: Array = [
		_edge("a", "b"), _edge("a", "c"),
		_edge("b", "d"), _edge("c", "e"),
		_edge("d", "f"), _edge("e", "f"),
	]
	var path := GraphUtils.dijkstra(nodes, edges, "a", "f")
	assert_eq(path.size(), 4)  # a + 3 intermediate-or-end nodes
	assert_true(path[1] in ["b", "c"], "first step should be b or c, got %s" % path[1])


func test_bot_returns_path_length_two_when_already_adjacent() -> void:
	var nodes: Array = [_node("a"), _node("b")]
	var edges: Array = [_edge("a", "b")]
	var path := GraphUtils.dijkstra(nodes, edges, "a", "b")
	assert_eq(path, ["a", "b"])
