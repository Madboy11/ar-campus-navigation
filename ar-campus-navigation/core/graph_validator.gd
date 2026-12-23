class_name GraphValidator
extends RefCounted

## Validates campus_graph.json integrity before export or import.

const VALID_TYPES := [
	"gate",
	"building_entrance",
	"junction",
	"turn_left",
	"turn_right",
	"u_turn",
	"corridor",
	"stairs_up",
	"stairs_down",
	"stair",
	"stair_landing",
	"lift",
	"elevator",
	"ramp",
	"door",
	"room",
	"classroom",
	"office",
	"lab",
	"washroom",
	"water_cooler",
	"help_desk",
	"parking",
	"canteen",
	"amenity",
	"landmark"
]

const VALID_EDGE_KINDS := [
	"walk",
	"indoor_walk",
	"turn",
	"stairs_up",
	"stairs_down",
	"stair",
	"lift",
	"elevator",
	"ramp",
	"bridge"
]


static func validate(graph: GraphModel, check_assets_root: String = "") -> Dictionary:
	var errors: Array[String] = []
	var warnings: Array[String] = []

	var d := graph.data
	if int(d.get("schema_version", 0)) != 1:
		errors.append("schema_version must be 1")
	if str(d.get("campus_id", "")).is_empty():
		errors.append("campus_id is required")

	var building_ids := {}
	for b in d.get("buildings", []):
		if not (b is Dictionary):
			errors.append("building entry is not an object")
			continue
		var bid := str(b.get("id", ""))
		if bid.is_empty():
			errors.append("building missing id")
		elif building_ids.has(bid):
			errors.append("duplicate building id: %s" % bid)
		building_ids[bid] = true

	var node_ids := {}
	var plus_code_floors := {}
	for n in d.get("nodes", []):
		if not (n is Dictionary):
			errors.append("node entry is not an object")
			continue
		var nid := str(n.get("id", ""))
		if nid.is_empty():
			errors.append("node missing id")
			continue
		if node_ids.has(nid):
			errors.append("duplicate node id: %s" % nid)
			continue
		node_ids[nid] = n

		var nt := str(n.get("node_type", ""))
		if not VALID_TYPES.has(nt):
			errors.append("node %s has invalid node_type '%s'" % [nid, nt])

		var lat := float(n.get("lat", 999.0))
		var lon := float(n.get("lon", 999.0))
		if lat < -90.0 or lat > 90.0 or lon < -180.0 or lon > 180.0:
			errors.append("node %s has out-of-range lat/lon" % nid)

		var pc := str(n.get("plus_code", ""))
		if pc.is_empty() or not PlusCode.is_valid_full(pc):
			errors.append("node %s has invalid plus_code '%s'" % [nid, pc])
		else:
			var key := "%s@F%d" % [pc, int(n.get("floor", 0))]
			if plus_code_floors.has(key):
				var prev_n: Dictionary = node_ids[plus_code_floors[key]]
				if bool(n.get("is_destination", false)) and bool(prev_n.get("is_destination", false)):
					warnings.append("same-floor duplicate Plus Code %s on %s and %s (check if rooms are separate)" % [pc, plus_code_floors[key], nid])
			else:
				plus_code_floors[key] = nid

		var bid := str(n.get("building_id", ""))
		if not bid.is_empty() and bid != "campus" and not building_ids.has(bid):
			warnings.append("node %s references unknown building_id '%s'" % [nid, bid])

		var pano: Variant = n.get("pano_file", null)
		if pano != null and not str(pano).is_empty() and not check_assets_root.is_empty():
			var full := check_assets_root.path_join("panos").path_join(str(pano))
			if not FileAccess.file_exists(full):
				warnings.append("node %s references missing pano_file: %s" % [nid, pano])

	for e in d.get("edges", []):
		if not (e is Dictionary):
			errors.append("edge entry is not an object")
			continue
		var a := str(e.get("from", ""))
		var b := str(e.get("to", ""))
		if not node_ids.has(a):
			errors.append("edge references missing 'from' node: %s" % a)
		if not node_ids.has(b):
			errors.append("edge references missing 'to' node: %s" % b)
		if a == b:
			errors.append("self-loop edge on node: %s" % a)
		var kind := str(e.get("kind", ""))
		if not VALID_EDGE_KINDS.has(kind):
			errors.append("edge %s->%s has invalid kind '%s'" % [a, b, kind])

	# Connectivity + isolated nodes audit
	var isolated: Array[String] = []
	for nid in node_ids.keys():
		if graph.get_neighbors(str(nid)).is_empty():
			isolated.append(str(nid))
			warnings.append("unconnected node (0 edges): %s" % str(nid))

	if node_ids.size() >= 2:
		var all_ids := node_ids.keys()
		var visited := {all_ids[0]: true}
		var queue: Array[String] = [str(all_ids[0])]
		while not queue.is_empty():
			var cur: String = str(queue.pop_front())
			for edge: Dictionary in graph.get_neighbors(cur):
				var nbr := str(edge["to"])
				if not visited.has(nbr):
					visited[nbr] = true
					queue.append(nbr)
		if visited.size() < node_ids.size():
			for nid in all_ids:
				if not visited.has(nid) and not isolated.has(str(nid)):
					warnings.append("disconnected island node (unreachable from %s): %s" % [all_ids[0], nid])

	return {
		"ok": errors.is_empty(),
		"errors": errors,
		"warnings": warnings,
		"isolated": isolated,
		"node_count": node_ids.size(),
		"edge_count": d.get("edges", []).size(),
		"building_count": building_ids.size()
	}
