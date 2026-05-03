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
