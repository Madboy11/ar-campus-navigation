class_name GraphModel
extends RefCounted

## Load, query, mutate, and save Campus Navigation Graph v1 JSON.

const DEFAULT_SCHEMA_VERSION := 1

var data: Dictionary = {}
var nodes_by_id: Dictionary = {}
var buildings_by_id: Dictionary = {}
var adj: Dictionary = {} # id -> Array of edge dicts {"to", "kind", "weight_m", "accessible", "instruction"}


func _init(initial_data: Dictionary = {}) -> void:
	if initial_data.is_empty():
		data = make_empty()
	else:
		data = initial_data.duplicate(true)
	rebuild_index()


static func make_empty(campus_id: String = "parul_university", campus_name: String = "Parul University") -> Dictionary:
	return {
		"schema_version": DEFAULT_SCHEMA_VERSION,
		"campus_id": campus_id,
		"campus_name": campus_name,
		"data_version": 3,
		"updated_at": Time.get_datetime_string_from_system(true),
		"origin_lat": 22.289500,
		"origin_lon": 73.363500,
		"buildings": [],
		"nodes": [],
		"edges": []
	}


static func load_from_file(path: String) -> GraphModel:
	if not FileAccess.file_exists(path):
		push_warning("GraphModel: file not found: %s" % path)
		return null
	var text := FileAccess.get_file_as_string(path)
	return load_from_json_string(text)


static func load_from_json_string(text: String) -> GraphModel:
	var parser := JSON.new()
	var err := parser.parse(text)
	if err != OK or not (parser.data is Dictionary):
		push_error("GraphModel: invalid JSON (%s)" % parser.get_error_message())
		return null
	return GraphModel.new(parser.data as Dictionary)


func save_to_file(path: String) -> Error:
	data["updated_at"] = Time.get_datetime_string_from_system(true)
	var parent_dir := path.get_base_dir()
	if not parent_dir.is_empty() and not DirAccess.dir_exists_absolute(parent_dir):
		DirAccess.make_dir_recursive_absolute(parent_dir)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(data, "\t", false))
	file.close()
	return OK


func to_json_string() -> String:
	return JSON.stringify(data, "\t", false)


func rebuild_index() -> void:
	nodes_by_id.clear()
	buildings_by_id.clear()
	adj.clear()

	for b in data.get("buildings", []):
		if b is Dictionary and b.has("id"):
			buildings_by_id[str(b["id"])] = b

	for n in data.get("nodes", []):
		if n is Dictionary and n.has("id"):
			var nid := str(n["id"])
			nodes_by_id[nid] = n
			adj[nid] = []

	for e in data.get("edges", []):
		if not (e is Dictionary):
			continue
		var from_id := str(e.get("from", ""))
		var to_id := str(e.get("to", ""))
		if not nodes_by_id.has(from_id) or not nodes_by_id.has(to_id):
			continue
		var w := float(e.get("weight_m", -1.0))
		if w <= 0.0:
			w = compute_edge_distance_m(nodes_by_id[from_id], nodes_by_id[to_id], str(e.get("kind", "walk")))
		var kind := str(e.get("kind", "walk"))
		var default_acc := not (kind in ["stair", "stairs_up", "stairs_down"])
		var acc := bool(e.get("accessible", default_acc))
		var instr := str(e.get("instruction", ""))
		var edge_entry := {
			"to": to_id,
			"kind": kind,
			"weight_m": w,
			"accessible": acc,
			"instruction": instr,
			"has_yaw": e.has("yaw_deg") and e["yaw_deg"] != null,
			"yaw_deg": float(e.get("yaw_deg", 0.0)) if e.get("yaw_deg", null) != null else 0.0,
			"pitch_deg": float(e.get("pitch_deg", -15.0)) if e.get("pitch_deg", null) != null else -15.0,
			"target_yaw_deg": float(e.get("target_yaw_deg", 0.0)) if e.get("target_yaw_deg", null) != null else 0.0
		}
		adj[from_id].append(edge_entry)
		if bool(e.get("bidirectional", true)):
			var rev_yaw: float = GeoMath.wrap_deg_360(float(edge_entry["target_yaw_deg"]) + 180.0) if bool(edge_entry["has_yaw"]) else 0.0
			var rev_target: float = GeoMath.wrap_deg_360(float(edge_entry["yaw_deg"]) + 180.0) if bool(edge_entry["has_yaw"]) else 0.0
			adj[to_id].append({
				"to": from_id,
				"kind": kind,
				"weight_m": w,
				"accessible": acc,
				"instruction": instr,
				"has_yaw": bool(edge_entry["has_yaw"]),
				"yaw_deg": rev_yaw,
				"pitch_deg": float(edge_entry["pitch_deg"]),
				"target_yaw_deg": rev_target
			})


static func compute_edge_distance_m(a: Dictionary, b: Dictionary, kind: String = "walk") -> float:
	if kind in ["stair", "stairs_up", "stairs_down"]:
		var df := absi(int(a.get("floor", 0)) - int(b.get("floor", 0)))
		return maxf(6.0, float(df) * 9.0) # ~3.5m rise + landing effort
	if kind in ["elevator", "lift"]:
		var df := absi(int(a.get("floor", 0)) - int(b.get("floor", 0)))
		return maxf(4.0, float(df) * 5.0)
	if a.get("indoor_xy") is Array and b.get("indoor_xy") is Array and int(a.get("floor", 0)) == int(b.get("floor", 0)) and str(a.get("building_id", "")) == str(b.get("building_id", "")):
		var pa: Array = a["indoor_xy"]
		var pb: Array = b["indoor_xy"]
		if pa.size() == 2 and pb.size() == 2:
			return Vector2(float(pa[0]), float(pa[1])).distance_to(Vector2(float(pb[0]), float(pb[1])))
	return maxf(1.0, GeoMath.haversine_m(float(a["lat"]), float(a["lon"]), float(b["lat"]), float(b["lon"])))


func get_node(id: String) -> Dictionary:
	return nodes_by_id.get(id, {})


func get_building(id: String) -> Dictionary:
	return buildings_by_id.get(id, {})


func get_buildings() -> Array:
	return data.get("buildings", [])


func get_nodes() -> Array:
	return data.get("nodes", [])


func get_edges() -> Array:
	return data.get("edges", [])


func get_neighbors(id: String) -> Array:
	return adj.get(id, [])


func get_edge_between(from_id: String, to_id: String) -> Dictionary:
	for e: Dictionary in adj.get(from_id, []):
		if str(e["to"]) == to_id:
			return e
	return {}


## Returns the pano-local yaw (0=image center, +90=right) pointing from node A to neighbor B.
func edge_yaw_deg(from_id: String, to_id: String) -> float:
	var e := get_edge_between(from_id, to_id)
	if not e.is_empty() and bool(e.get("has_yaw", false)):
		return float(e["yaw_deg"])
	var a := get_node(from_id)
	var b := get_node(to_id)
	if a.is_empty() or b.is_empty():
		return 0.0
	return GeoMath.angle_diff_deg(bearing_between_nodes(a, b), float(a.get("pano_yaw_offset", 0.0)))


func get_floor_labels(building_id: String, floor_num: int) -> Array:
	var finfo := get_floor_info(building_id, floor_num)
	var labels: Variant = finfo.get("labels", [])
	return labels as Array if labels is Array else []


func building_has_360(building_id: String) -> bool:
	if building_id.is_empty():
		return false
	for n: Dictionary in get_nodes():
		if str(n.get("building_id", "")) == building_id:
			var pf: Variant = n.get("pano_file", null)
			if pf != null and not str(pf).is_empty():
				return true
	return false


func get_isolated_nodes() -> Array:
	var out: Array = []
	for n: Dictionary in get_nodes():
		var nid := str(n.get("id", ""))
		if get_neighbors(nid).is_empty():
			out.append(n)
	return out


func add_or_update_building(building: Dictionary) -> void:
	var bid := str(building.get("id", ""))
	if bid.is_empty():
		return
	var arr: Array = data.get("buildings", [])
	for i in arr.size():
		if str(arr[i].get("id", "")) == bid:
			arr[i] = building
			data["buildings"] = arr
			rebuild_index()
			return
	arr.append(building)
	data["buildings"] = arr
	rebuild_index()


func remove_building(building_id: String) -> void:
	var kept: Array = []
	for b: Dictionary in data.get("buildings", []):
		if str(b.get("id", "")) != building_id:
			kept.append(b)
	data["buildings"] = kept
	rebuild_index()


func add_floor_to_building(bid: String, floor_num: int, label: String = "", floorplan_file: Variant = null) -> void:
	var b := get_building(bid)
	if b.is_empty():
		return
	var fl_label := label if not label.is_empty() else GeoMath.format_floor(floor_num)
	var floors: Array = b.get("floors", [])
	for i in floors.size():
		if int(floors[i].get("floor", 0)) == floor_num:
			floors[i]["label"] = fl_label
			if floorplan_file != null:
				floors[i]["floorplan_file"] = floorplan_file
			b["floors"] = floors
			add_or_update_building(b)
			return
	floors.append({
		"floor": floor_num,
		"label": fl_label,
		"floorplan_file": floorplan_file,
		"plan_width_m": 40.0,
		"plan_height_m": 30.0
	})
	floors.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return int(x["floor"]) < int(y["floor"]))
	b["floors"] = floors
	add_or_update_building(b)


func remove_edge_at_index(idx: int) -> void:
	var arr: Array = data.get("edges", [])
	if idx >= 0 and idx < arr.size():
		arr.remove_at(idx)
		data["edges"] = arr
		rebuild_index()


func get_destinations(query: String = "", category_filter: String = "All", building_filter: String = "All", floor_filter: Variant = null) -> Array:
	var q := query.strip_edges().to_lower()
	var results: Array = []
	for n: Dictionary in get_nodes():
		if not bool(n.get("is_destination", false)):
			continue
		if category_filter != "All" and str(n.get("category", "")) != category_filter:
			continue
		if building_filter != "All" and str(n.get("building_id", "")) != building_filter:
			continue
		if floor_filter != null and int(n.get("floor", 0)) != int(floor_filter):
			continue
		if not q.is_empty():
			var bname := str(get_building(str(n.get("building_id", ""))).get("name", ""))
			var hay := "%s %s %s %s %s %s" % [
				str(n.get("label", "")),
				str(n.get("id", "")),
				str(n.get("category", "")),
				str(n.get("description", "")),
				str(n.get("plus_code", "")),
				bname
			]
			if not hay.to_lower().contains(q):
				continue
		results.append(n)
	results.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.get("label", "")).naturalnocasecmp_to(str(b.get("label", ""))) < 0
	)
	return results


func get_categories() -> Array[String]:
	var seen := {}
	var list: Array[String] = ["All"]
	for n: Dictionary in get_nodes():
		if not bool(n.get("is_destination", false)):
			continue
		var c := str(n.get("category", "General"))
		if not c.is_empty() and not seen.has(c):
			seen[c] = true
			list.append(c)
	return list


func get_floor_info(building_id: String, floor_num: int) -> Dictionary:
	var b := get_building(building_id)
	for f: Dictionary in b.get("floors", []):
		if int(f.get("floor", 0)) == floor_num:
			return f
	return {}


func get_nodes_for_floor(building_id: String, floor_num: int) -> Array:
	var out: Array = []
	for n: Dictionary in get_nodes():
		if str(n.get("building_id", "")) == building_id and int(n.get("floor", 0)) == floor_num:
			out.append(n)
	return out


func find_nearest_node(lat: float, lon: float, floor_num: int = 0, outdoor_only: bool = false) -> Dictionary:
	var best: Dictionary = {}
	var best_dist := INF
	for n: Dictionary in get_nodes():
		if outdoor_only and bool(n.get("is_indoor", false)):
			continue
		var d := GeoMath.haversine_m(lat, lon, float(n["lat"]), float(n["lon"]))
		if int(n.get("floor", 0)) != floor_num:
			d += 25.0 # Prefer same floor when GPS matches stacked nodes
		if d < best_dist:
			best_dist = d
			best = n
	return {"node": best, "distance_m": best_dist if not best.is_empty() else -1.0}


## Returns bearing in compass degrees (0=N, 90=E) from node A to node B.
func bearing_between_nodes(a: Dictionary, b: Dictionary) -> float:
	if (
		bool(a.get("is_indoor", false))
		and bool(b.get("is_indoor", false))
		and str(a.get("building_id", "")) == str(b.get("building_id", ""))
		and int(a.get("floor", 0)) == int(b.get("floor", 0))
		and a.get("indoor_xy") is Array
		and b.get("indoor_xy") is Array
	):
		var pa := Vector2(float(a["indoor_xy"][0]), float(a["indoor_xy"][1]))
		var pb := Vector2(float(b["indoor_xy"][0]), float(b["indoor_xy"][1]))
		if pa.distance_to(pb) > 0.1:
			# On floorplan image coordinates: +X is East, -Y is North (screen Y increases South)
			return GeoMath.wrap_deg_360(rad_to_deg(atan2(pb.x - pa.x, -(pb.y - pa.y))))
	return GeoMath.bearing_deg(float(a["lat"]), float(a["lon"]), float(b["lat"]), float(b["lon"]))


func add_or_update_node(node: Dictionary) -> void:
	var nid := str(node.get("id", ""))
	if nid.is_empty():
		return
	var nodes_arr: Array = data.get("nodes", [])
	for i in nodes_arr.size():
		if str(nodes_arr[i].get("id", "")) == nid:
			nodes_arr[i] = node
			data["nodes"] = nodes_arr
			rebuild_index()
			return
	nodes_arr.append(node)
	data["nodes"] = nodes_arr
	rebuild_index()


func remove_node(node_id: String) -> void:
	var kept_nodes: Array = []
	for n: Dictionary in data.get("nodes", []):
		if str(n.get("id", "")) != node_id:
			kept_nodes.append(n)
	data["nodes"] = kept_nodes

	var kept_edges: Array = []
	for e: Dictionary in data.get("edges", []):
		if str(e.get("from", "")) != node_id and str(e.get("to", "")) != node_id:
			kept_edges.append(e)
	data["edges"] = kept_edges
	rebuild_index()


func add_edge(from_id: String, to_id: String, kind: String = "walk", accessible: bool = true, bidirectional: bool = true, weight_m: float = -1.0, instruction: String = "") -> void:
	if from_id == to_id or not nodes_by_id.has(from_id) or not nodes_by_id.has(to_id):
		return
	var w := weight_m
	if w <= 0.0:
		w = compute_edge_distance_m(nodes_by_id[from_id], nodes_by_id[to_id], kind)
	var edges_arr: Array = data.get("edges", [])
	# Avoid exact duplicate edge
	for e: Dictionary in edges_arr:
		var same_dir := str(e["from"]) == from_id and str(e["to"]) == to_id
		var rev_dir := str(e["from"]) == to_id and str(e["to"]) == from_id and bool(e.get("bidirectional", true))
		if same_dir or rev_dir:
			e["kind"] = kind
			e["weight_m"] = snappedf(w, 0.1)
			e["accessible"] = accessible
			e["bidirectional"] = bidirectional
			if not instruction.is_empty():
				e["instruction"] = instruction
			data["edges"] = edges_arr
			rebuild_index()
			return
	edges_arr.append({
		"from": from_id,
		"to": to_id,
		"kind": kind,
		"weight_m": snappedf(w, 0.1),
		"accessible": accessible,
		"bidirectional": bidirectional,
		"instruction": instruction
	})
	data["edges"] = edges_arr
	rebuild_index()


func remove_edge(from_id: String, to_id: String) -> void:
	var kept: Array = []
	for e: Dictionary in data.get("edges", []):
		var hit := (str(e["from"]) == from_id and str(e["to"]) == to_id) or (str(e["from"]) == to_id and str(e["to"]) == from_id)
		if not hit:
			kept.append(e)
	data["edges"] = kept
	rebuild_index()
