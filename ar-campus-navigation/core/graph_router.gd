class_name GraphRouter
extends RefCounted

## Multi-floor A* pathfinder over GraphModel.
## Supports outdoor paths, indoor corridors, stairs, elevators, ramps, and accessible_only filtering.


static func find_route(graph: GraphModel, start_id: String, goal_id: String, accessible_only: bool = false) -> Dictionary:
	if not graph.nodes_by_id.has(start_id) or not graph.nodes_by_id.has(goal_id):
		return {"ok": false, "reason": "Start or destination node missing", "path": [], "edges": [], "total_m": 0.0}

	if start_id == goal_id:
		var n := graph.get_node(start_id)
		return {
			"ok": true,
			"path": [start_id],
			"nodes": [n],
			"edges": [],
			"total_m": 0.0,
			"floor_changes": 0,
			"uses_stairs": false,
			"uses_elevator": false,
			"has_indoor": bool(n.get("is_indoor", false))
		}

	var goal_node := graph.get_node(goal_id)
	var open_set: Array[String] = [start_id]
	var in_open := {start_id: true}
	var came_from := {}
	var came_edge := {}
	var g_score := {start_id: 0.0}
	var f_score := {start_id: _heuristic(graph.get_node(start_id), goal_node)}

	while not open_set.is_empty():
		var best_idx := 0
		var best_f := float(f_score.get(open_set[0], INF))
		for i in range(1, open_set.size()):
			var f := float(f_score.get(open_set[i], INF))
			if f < best_f:
				best_f = f
				best_idx = i

		var current := open_set[best_idx]
		if current == goal_id:
			return _reconstruct(graph, start_id, goal_id, came_from, came_edge, float(g_score[goal_id]))

		open_set.remove_at(best_idx)
		in_open.erase(current)

		for edge: Dictionary in graph.get_neighbors(current):
			if accessible_only and not bool(edge.get("accessible", true)):
				continue
			var nbr := str(edge["to"])
			var tentative := float(g_score.get(current, INF)) + float(edge.get("weight_m", 1.0))
			if tentative < float(g_score.get(nbr, INF)):
				came_from[nbr] = current
				came_edge[nbr] = edge
				g_score[nbr] = tentative
				f_score[nbr] = tentative + _heuristic(graph.get_node(nbr), goal_node)
				if not in_open.has(nbr):
					open_set.append(nbr)
					in_open[nbr] = true

	var reason := "No accessible path found (try disabling Elevator/Ramp only)" if accessible_only else "No connected path found"
	return {"ok": false, "reason": reason, "path": [], "edges": [], "total_m": 0.0}


static func _heuristic(a: Dictionary, b: Dictionary) -> float:
	var flat_m := GeoMath.haversine_m(float(a["lat"]), float(a["lon"]), float(b["lat"]), float(b["lon"]))
	var floor_m := float(absi(int(a.get("floor", 0)) - int(b.get("floor", 0)))) * 3.5
	return flat_m + floor_m


static func _reconstruct(graph: GraphModel, start_id: String, goal_id: String, came_from: Dictionary, came_edge: Dictionary, total_m: float) -> Dictionary:
	var path: Array[String] = []
	var edges: Array = []
	var cur := goal_id
	while cur != start_id:
		path.append(cur)
		edges.append(came_edge[cur])
		cur = str(came_from[cur])
	path.append(start_id)
	path.reverse()
	edges.reverse()

	var nodes: Array = []
	var floor_changes := 0
	var uses_stairs := false
	var uses_elevator := false
	var has_indoor := false
	var prev_floor := int(graph.get_node(path[0]).get("floor", 0))
	for i in path.size():
		var n := graph.get_node(path[i])
		nodes.append(n)
		if bool(n.get("is_indoor", false)):
			has_indoor = true
		var fl := int(n.get("floor", 0))
		if fl != prev_floor:
			floor_changes += 1
			prev_floor = fl

	for e: Dictionary in edges:
		var k := str(e.get("kind", "walk"))
		if k in ["stair", "stairs_up", "stairs_down"]:
			uses_stairs = true
		elif k in ["elevator", "lift"]:
			uses_elevator = true

	return {
		"ok": true,
		"path": path,
		"nodes": nodes,
		"edges": edges,
		"total_m": snappedf(total_m, 0.1),
		"floor_changes": floor_changes,
		"uses_stairs": uses_stairs,
		"uses_elevator": uses_elevator,
		"has_indoor": has_indoor
	}


## Collects the exact Ring-1 preload set for game-style 360° streaming:
## active node + next lookahead nodes on route + ALL 1-hop neighbor branches around active & next node.
static func compute_preload_ring(graph: GraphModel, route_path: Array, current_idx: int, lookahead: int = 2) -> Dictionary:
	var hot_id := ""
	var warm_ids: Array[String] = []
	var seen := {}
	if current_idx >= 0 and current_idx < route_path.size():
		hot_id = str(route_path[current_idx])
		seen[hot_id] = true

		# Lookahead along planned route
		for offset in range(1, lookahead + 1):
			var idx := current_idx + offset
			if idx < route_path.size():
				var nid := str(route_path[idx])
				if not seen.has(nid):
					seen[nid] = true
					warm_ids.append(nid)

		# All 1-hop neighbors of active node (so wrong turn loads instantly!)
		for e: Dictionary in graph.get_neighbors(hot_id):
			var nbr := str(e["to"])
			if not seen.has(nbr):
				seen[nbr] = true
				warm_ids.append(nbr)

		# Also include 1-hop neighbors of previous node? No, keep previous directly if valid
		if current_idx > 0:
			var prev_id := str(route_path[current_idx - 1])
			if not seen.has(prev_id):
				seen[prev_id] = true
				warm_ids.append(prev_id)

	return {"hot": hot_id, "warm": warm_ids}
