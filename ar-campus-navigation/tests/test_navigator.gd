extends SceneTree

## Headless test suite for AR Campus Navigation (with real 55-scene CV Raman Indoor 360° dataset).
## Run: godot --headless --path . --script res://tests/test_navigator.gd

var passed := 0
var failed := 0


func _initialize() -> void:
	await run_all()
	print("NAVIGATOR TESTS: %d passed, %d failed" % [passed, failed])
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
	for t: String in [
		"test_real_55_scene_graph",
		"test_stacked_rooms_same_plus_code",
		"test_multifloor_and_accessibility_routing",
		"test_ring_preload_and_lru_eviction",
		"test_step_detector",
		"test_arrow_free_motion_360"
	]:
		var ok: Variant = await call(t)
		if ok != true:
			failed += 1
			push_error("FAIL %s: aborted early" % t)


func test_real_55_scene_graph() -> bool:
	var g := GraphModel.load_from_file("res://data/campus_graph.json")
	assert_true(g != null, "graph loads")
	assert_true(g.nodes_by_id.has("cvr_g_scene1") and g.nodes_by_id.has("cvr_g_scene55"), "real scene1..scene55 imported")
	assert_eq(g.get_floor_labels("cvr", 0).size(), 12, "all 12 website map labels imported")
	var e12 := g.get_edge_between("cvr_g_scene1", "cvr_g_scene2")
	assert_true(not e12.is_empty() and bool(e12["has_yaw"]), "scene1->scene2 preserves exact yaw")
	assert_eq(float(e12["yaw_deg"]), 0.0, "scene1->scene2 yaw=0")
	var r_xr := GraphRouter.find_route(g, "main_gate", "cvr_g_scene31", false)
	assert_true(bool(r_xr["ok"]), "route Main Gate -> L-107 XR Lab (scene31) OK")
	var notes: Variant = g.get_node("cvr_g_scene36").get("info_notes", [])
	assert_true(notes is Array and (notes as Array).size() >= 10, "L-106 IoT lab info_notes preserved")
	return true


func test_stacked_rooms_same_plus_code() -> bool:
	var g := GraphModel.load_from_file("res://data/campus_graph.json")
	var r101 := g.get_node("cvr_f1_101")
	var r204 := g.get_node("cvr_f2_204")
	assert_eq(str(r101["plus_code"]), str(r204["plus_code"]), "Room 101 and Room 204 share exact Plus Code")
	assert_true(int(r101["floor"]) == 1 and int(r204["floor"]) == 2, "distinct floor integers")
	return true


func test_multifloor_and_accessibility_routing() -> bool:
	var g := GraphModel.load_from_file("res://data/campus_graph.json")
	var route_normal := GraphRouter.find_route(g, "main_gate", "cvr_f2_204", false)
	assert_true(bool(route_normal["ok"]), "route Main Gate -> Room 204 OK")
	assert_eq(int(route_normal["floor_changes"]), 2, "2 floor transitions (G->1F->2F)")

	var route_acc := GraphRouter.find_route(g, "main_gate", "cvr_f2_204", true)
	assert_true(bool(route_acc["ok"]), "accessible route OK")
	assert_true(bool(route_acc["uses_elevator"]) and not bool(route_acc["uses_stairs"]), "accessible route uses Lift, skips Stairs")
	return true


func test_ring_preload_and_lru_eviction() -> bool:
	var g := GraphModel.load_from_file("res://data/campus_graph.json")
	var route := GraphRouter.find_route(g, "cvr_g_scene1", "cvr_g_scene31", false)
	var path: Array = route["path"]
	var s3_idx := path.find("cvr_g_scene3")
	assert_true(s3_idx >= 0, "route passes through CVR entrance junction scene3")
	var ring := GraphRouter.compute_preload_ring(g, path, s3_idx, 2)
	assert_eq(str(ring["hot"]), "cvr_g_scene3", "Ring 0 hot = scene3")
	assert_true((ring["warm"] as Array).has("cvr_g_scene54"), "side branch scene54 preloaded in Ring 1!")

	var cache := PanoCacheManager.new(300 * 1024)
	cache.update_ring(g, path, s3_idx, 2)
	var misses_before := cache.cache_misses
	var tex := cache.get_texture(g, "cvr_g_scene54")
	assert_true(tex != null, "real scene54 WebP loaded from Ring-1 warm RAM")
	assert_eq(cache.cache_misses, misses_before, "wrong-turn branch scene54 was a RAM HIT!")

	cache.register_disk_entry("fake_a.webp", 200 * 1024)
	cache.register_disk_entry("fake_b.webp", 200 * 1024)
	assert_true(cache.evictions_disk >= 1, "LRU disk eviction fired over budget")
	cache.clear_all()
	return true


func test_step_detector() -> bool:
	var sd := StepDetector.new()
	var t := 0.0
	for _i in range(60):
		var a := Vector3(0.0, -9.81 + sin(t * 14.0) * 3.0, 0.0)
		sd.feed_accelerometer(a, 0.05)
		t += 0.05
	assert_true(sd.total_steps >= 2, "software step detector detected steps (got %d)" % sd.total_steps)
	return true


func test_arrow_free_motion_360() -> bool:
	for sz: Vector2i in [Vector2i(540, 960), Vector2i(540, 1200)]:
		var vp := SubViewport.new()
		vp.size = sz
		root.add_child(vp)
		var nav: Control = load("res://scenes/main.tscn").instantiate()
		vp.add_child(nav)
		await process_frame
		await process_frame
		nav.call("_set_node_position", "cvr_g_scene1", false)
		nav.call("_plan_route_to", "cvr_g_scene3")
		nav.call("start_navigation", false)
		nav.call("_switch_mode", "360")
		await process_frame
		var pv: PanoViewer3D = nav.get("_pano_view")
		# Trigger motion step straight ahead (facing yaw=0 -> scene2!)
		pv.set("_step_cooldown_t", 0.0)
		var moved := pv.trigger_forward_step()
		assert_true(moved, "motion step moved from scene1 at %s" % str(sz))
		assert_eq(str(nav.get("current_node_id")), "cvr_g_scene2", "motion step landed on scene2 via config.json yaw")
		# Jump to scene3 and trigger wrong turn into scene54
		nav.call("_on_pano_neighbor_step", "cvr_g_scene54", 120.0, false)
		assert_true(bool(nav.get("is_off_route")), "wrong turn triggers off-route state at %s" % str(sz))
		nav.call("_advance_route_step")
		assert_true(not bool(nav.get("is_off_route")), "return step clears off-route state at %s" % str(sz))
		nav.call("_switch_mode", "map")
		await process_frame
		vp.free()
	return true
