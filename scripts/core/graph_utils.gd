class_name GraphUtils extends RefCounted

# Adjacency + shortest-path helpers. All edges are weight 1 (Const.EDGE_COST).


static func build_adjacency(edges: Array) -> Dictionary:
	var adj: Dictionary = {}
	for e in edges:
		var a: String = e.node_a_id
		var b: String = e.node_b_id
		if not adj.has(a):
			adj[a] = []
		if not adj.has(b):
			adj[b] = []
		(adj[a] as Array).append(b)
		(adj[b] as Array).append(a)
	return adj


static func neighbors(edges: Array, node_id: String) -> Array:
	var out: Array = []
	for e in edges:
		var other: String = e.other_end(node_id)
		if other != "":
			out.append(other)
	return out


static func has_edge_between(edges: Array, a_id: String, b_id: String) -> bool:
	for e in edges:
		if e.connects(a_id, b_id):
			return true
	return false


static func find_edge_between(edges: Array, a_id: String, b_id: String) -> MapEdge:
	for e in edges:
		if e.connects(a_id, b_id):
			return e
	return null


# Sample a bezier edge as a polyline ordered so index 0 is `from_node` and the
# last index is `to_node`. Returns an empty array for non-bezier edges (caller
# treats empty as "straight line, lerp endpoints").
static func sample_edge_curve(edge: MapEdge, from_node: MapNode, to_node: MapNode, samples: int = 32) -> PackedVector2Array:
	if edge == null or not edge.is_bezier or edge.control_points.size() == 0:
		return PackedVector2Array()
	# Edge control points are stored relative to (node_a -> node_b). When we're
	# traveling node_b -> node_a, reverse the control point order so the
	# polyline goes from→to.
	var pts := PackedVector2Array()
	pts.append(from_node.position)
	var reversed: bool = edge.node_a_id == to_node.id and edge.node_b_id == from_node.id
	if reversed:
		for i in range(edge.control_points.size() - 1, -1, -1):
			pts.append(edge.control_points[i])
	else:
		for cp in edge.control_points:
			pts.append(cp)
	pts.append(to_node.position)
	var poly := PackedVector2Array()
	for i in samples + 1:
		var t: float = float(i) / float(samples)
		poly.append(_de_casteljau(pts, t))
	return poly


static func _de_casteljau(pts: PackedVector2Array, t: float) -> Vector2:
	var working := pts.duplicate()
	while working.size() > 1:
		var next := PackedVector2Array()
		for i in working.size() - 1:
			next.append(working[i].lerp(working[i + 1], t))
		working = next
	return working[0]


# Returns an Array[String] of node ids representing the shortest path from
# `from_id` to `to_id`, including both endpoints. Empty array if unreachable.
static func dijkstra(nodes: Array, edges: Array, from_id: String, to_id: String) -> Array:
	if from_id == to_id:
		return [from_id]
	var adj: Dictionary = build_adjacency(edges)
	if not adj.has(from_id) or not adj.has(to_id):
		return []
	var dist: Dictionary = {}
	var prev: Dictionary = {}
	for n in nodes:
		dist[n.id] = INF
	dist[from_id] = 0
	# Simple priority-queue via an array sorted by distance. Graphs are small (<200 nodes).
	var queue: Array = [from_id]
	while not queue.is_empty():
		queue.sort_custom(func(a, b): return dist[a] < dist[b])
		var u: String = queue.pop_front()
		if u == to_id:
			break
		for v in adj.get(u, []):
			var alt: float = dist[u] + Const.EDGE_COST
			if alt < dist.get(v, INF):
				dist[v] = alt
				prev[v] = u
				if not queue.has(v):
					queue.append(v)
	if not prev.has(to_id):
		return []
	var path: Array = []
	var cur: String = to_id
	while cur != from_id:
		path.push_front(cur)
		cur = prev[cur]
	path.push_front(from_id)
	return path
