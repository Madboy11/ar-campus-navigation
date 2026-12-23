extends SceneTree

## Headless tests for Campus Mapper (empty-start workspace, rich types, edge delete, unconnected audit).

var passed := 0
var failed := 0


func _initialize() -> void:
	await run_all()
	print("MAPPER TESTS: %d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 else 0)


func assert_true(cond: bool, label: String) -> void:
	if cond:
		passed += 1
	else:
		failed += 1
		push_error("FAIL: %s" % label)


func assert_eq(actual: Variant, expected: Variant, label: String) -> void:
	if actual == expected:
		passed += 1
	else:
		failed += 1
		push_error("FAIL %s: expected=%s actual=%s" % [label, str(expected), str(actual)])


func run_all() -> void:
	await process_frame
	for t: String in ["test_plus_code", "test_weighted_gnss", "test_empty_start_graph", "test_rich_types_edges_and_isolated", "test_mapper_scene_ui"]:
		var ok: Variant = await call(t)
		if ok != true:
			failed += 1
			push_error("FAIL %s: aborted early" % t)


func test_plus_code() -> bool:
	assert_eq(PlusCode.encode(47.365590, 8.524997, 10), "8FVC9G8F+6X", "OLC 10-digit vector")
	var c11 := PlusCode.encode(22.292310, 73.363040, 11)
	var dec := PlusCode.decode(c11)
	assert_true(bool(dec["valid"]) and float(dec["cell_width_m"]) < 4.0 and float(dec["cell_height_m"]) < 4.0, "11-digit < 4m")
	return true


func test_weighted_gnss() -> bool:
	var samples := [
		{"lat": 22.292246, "lon": 73.363148, "accuracy_m": 2.5},
		{"lat": 22.292248, "lon": 73.363146, "accuracy_m": 2.8},
		{"lat": 22.292245, "lon": 73.363149, "accuracy_m": 3.0},
		{"lat": 22.292247, "lon": 73.363147, "accuracy_m": 2.6},
		{"lat": 22.293500, "lon": 73.365000, "accuracy_m": 18.0},
	]
	var avg := GeoMath.weighted_gnss_average(samples)
	assert_true(int(avg["rejected_count"]) >= 1, "MAD rejects outlier")
	return true


func test_empty_start_graph() -> bool:
	var g := GraphModel.load_from_file("res://data/campus_graph.json")
	assert_true(g != null, "empty graph loads")
	assert_eq(g.get_nodes().size(), 0, "zero preconfigured nodes")
	assert_eq(g.get_buildings().size(), 0, "zero preconfigured buildings")
	assert_eq(g.get_edges().size(), 0, "zero preconfigured edges")
	assert_true(int(g.data.get("data_version", 0)) >= 3, "data_version >= 3")
	return true


func test_rich_types_edges_and_isolated() -> bool:
	var g := GraphModel.new()
	g.add_or_update_building({"id": "blk_a", "name": "Block A", "short_code": "A", "category": "Academic", "center_lat": 22.29, "center_lon": 73.36, "floors": [{"floor": 0, "label": "G"}]})
	g.add_floor_to_building("blk_a", 1, "1F", null)
	assert_eq((g.get_building("blk_a")["floors"] as Array).size(), 2, "building has G and 1F")

	var pc := PlusCode.encode(22.2900, 73.3600, 11)
	g.add_or_update_node({"id": "a_gate", "label": "Gate", "building_id": "campus", "floor": 0, "node_type": "gate", "lat": 22.2900, "lon": 73.3600, "plus_code": pc, "is_destination": true})
	g.add_or_update_node({"id": "a_turn", "label": "Left Turn", "building_id": "blk_a", "floor": 0, "node_type": "turn_left", "lat": 22.2901, "lon": 73.3600, "plus_code": pc, "is_destination": false})
	g.add_or_update_node({"id": "a_up", "label": "Stairs Up", "building_id": "blk_a", "floor": 0, "node_type": "stairs_up", "lat": 22.2902, "lon": 73.3600, "plus_code": pc, "is_destination": false})
	g.add_or_update_node({"id": "a_down", "label": "Stairs Down", "building_id": "blk_a", "floor": 1, "node_type": "stairs_down", "lat": 22.2902, "lon": 73.3600, "plus_code": pc, "is_destination": false})
	g.add_or_update_node({"id": "a_lift", "label": "Lift A", "building_id": "blk_a", "floor": 0, "node_type": "lift", "lat": 22.2902, "lon": 73.3601, "plus_code": pc, "is_destination": false})
	g.add_or_update_node({"id": "orphan", "label": "Unlinked Room", "building_id": "blk_a", "floor": 1, "node_type": "classroom", "lat": 22.2903, "lon": 73.3601, "plus_code": pc, "is_destination": true})

	g.add_edge("a_gate", "a_turn", "walk", true, true)
	g.add_edge("a_turn", "a_up", "turn", true, true)
	g.add_edge("a_up", "a_down", "stairs_up", false, true)
	assert_eq(g.get_isolated_nodes().size(), 2, "isolated nodes detected (lift + orphan)")

	# Delete a false edge cleanly by index
	g.remove_edge_at_index(0)
	assert_eq(g.get_edges().size(), 2, "deleted 1 edge cleanly")
	var v := GraphValidator.validate(g)
	assert_true(bool(v["ok"]), "validation passes with rich types")
	assert_true((v["isolated"] as Array).has("a_gate"), "gate flagged isolated after deleting edge")
	return true


func test_mapper_scene_ui() -> bool:
	for sz: Vector2i in [Vector2i(540, 960), Vector2i(540, 1200)]:
		var vp := SubViewport.new()
		vp.size = sz
		root.add_child(vp)
		var scene: Control = load("res://scenes/main.tscn").instantiate()
		vp.add_child(scene)
		await process_frame
		await process_frame
		var g: GraphModel = scene.get("graph")
		assert_eq(g.get_nodes().size(), 0, "mapper starts clean & empty at %s" % str(sz))
		vp.free()
	return true
