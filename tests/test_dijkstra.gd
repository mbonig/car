extends "res://tests/test_base.gd"

# Graph utilities — adjacency + shortest path.


func _node(id: String) -> MapNode:
	var n := MapNode.new()
	n.id = id
	return n


func _edge(a: String, b: String) -> MapEdge:
	var e := MapEdge.new()
	e.node_a_id = a
	e.node_b_id = b
	return e


func test_shortest_path_simple_chain() -> void:
	var nodes: Array = [_node("a"), _node("b"), _node("c"), _node("d")]
	var edges: Array = [_edge("a", "b"), _edge("b", "c"), _edge("c", "d")]
	var path := GraphUtils.dijkstra(nodes, edges, "a", "d")
	assert_eq(path, ["a", "b", "c", "d"])


func test_shortest_path_diamond_picks_shortest() -> void:
	var nodes: Array = [_node("a"), _node("b"), _node("c"), _node("d"), _node("e")]
	# a-b-d-e (length 3) vs a-c-e (length 2)
	var edges: Array = [
		_edge("a", "b"), _edge("b", "d"), _edge("d", "e"),
		_edge("a", "c"), _edge("c", "e"),
	]
	var path := GraphUtils.dijkstra(nodes, edges, "a", "e")
	assert_eq(path, ["a", "c", "e"])


func test_unreachable_returns_empty() -> void:
	var nodes: Array = [_node("a"), _node("b"), _node("c")]
	var edges: Array = [_edge("a", "b")]
	var path := GraphUtils.dijkstra(nodes, edges, "a", "c")
	assert_eq(path, [])


func test_same_node_returns_singleton() -> void:
	var nodes: Array = [_node("a")]
	var path := GraphUtils.dijkstra(nodes, [], "a", "a")
	assert_eq(path, ["a"])


func test_neighbors_unique_to_endpoint() -> void:
	var edges: Array = [_edge("a", "b"), _edge("a", "c"), _edge("b", "c")]
	var ns := GraphUtils.neighbors(edges, "a")
	ns.sort()
	assert_eq(ns, ["b", "c"])
