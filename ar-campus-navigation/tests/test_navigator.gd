extends SceneTree

## Headless tests for AR Campus Navigation (empty-start UX, original FBX arrow,
## un-mirrored KEEP_WIDTH 360°, gated building-360° handoff, gyro config).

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
		"test_sensors_enabled_and_fbx_loaded",
		"test_empty_boot_state",
		"test_gated_360_handoff_and_mirror_fix",
		"test_step_detector"
	]:
		var ok: Variant = await call(t)
		if ok != true:
			failed += 1
			push_error("FAIL %s: aborted early" % t)


func test_sensors_enabled_and_fbx_loaded() -> bool:
	assert_true(bool(ProjectSettings.get_setting("input_devices/sensors/enable_gyroscope")), "gyroscope enabled in project.godot")
	assert_true(bool(ProjectSettings.get_setting("input_devices/sensors/enable_accelerometer")), "accelerometer enabled")
	assert_true(bool(ProjectSettings.get_setting("input_devices/sensors/enable_magnetometer")), "magnetometer enabled")
	assert_true(bool(ProjectSettings.get_setting("input_devices/sensors/enable_gravity")), "gravity enabled")
	var fbx := load("res://assets/models/navigation_arrow.fbx") as PackedScene
	assert_true(fbx != null, "original Navigation Arrow.fbx loads")
	return true


func test_empty_boot_state() -> bool:
	var g := GraphModel.load_from_file("res://data/campus_graph.json")
	assert_eq(g.get_nodes().size(), 0, "navigator starts with ZERO preconfigured nodes")
	var vp := SubViewport.new()
	vp.size = Vector2i(540, 1200)
	root.add_child(vp)
	var nav: Control = load("res://scenes/main.tscn").instantiate()
	vp.add_child(nav)
	await process_frame
	await process_frame
	var pv: PanoViewer3D = nav.get("_pano_view")
	var mat_a: StandardMaterial3D = pv.get("_mat_a")
	var cam: Camera3D = pv.get("_cam")
	assert_eq(mat_a.uv1_scale.x, -1.0, "360 sphere horizontally un-mirrored")
	assert_eq(cam.keep_aspect, Camera3D.KEEP_WIDTH, "360 camera uses KEEP_WIDTH for portrait")
	assert_true(not (nav.get("_mode_btns") as Dictionary).has("360"), "360 tab NOT cluttering top bar")
	vp.free()
	return true


func test_gated_360_handoff_and_mirror_fix() -> bool:
	# Construct a minimal 2-building test graph in memory (one WITH 360°, one WITHOUT)
	var g := GraphModel.new()
	g.add_or_update_building({"id": "plain", "name": "Plain Bldg", "short_code": "PL", "floors": [{"floor": 0, "label": "G"}]})
	g.add_or_update_building({"id": "cvr", "name": "CVR", "short_code": "CVR", "floors": [{"floor": 0, "label": "G"}]})
	var pc := PlusCode.encode(22.29, 73.36, 11)
	g.add_or_update_node({"id": "gate", "label": "Gate", "building_id": "campus", "floor": 0, "node_type": "gate", "lat": 22.289, "lon": 73.36, "plus_code": pc, "is_destination": true, "is_indoor": false})
	g.add_or_update_node({"id": "plain_room", "label": "Plain Room", "building_id": "plain", "floor": 0, "node_type": "room", "lat": 22.290, "lon": 73.36, "plus_code": pc, "is_destination": true, "is_indoor": true, "pano_file": null})
	g.add_or_update_node({"id": "cvr_s1", "label": "CVR Entry", "building_id": "cvr", "floor": 0, "node_type": "building_entrance", "lat": 22.291, "lon": 73.36, "plus_code": pc, "is_destination": true, "is_indoor": false, "pano_file": "cvr_g/scene1.webp"})
	g.add_or_update_node({"id": "cvr_s2", "label": "CVR Hall", "building_id": "cvr", "floor": 0, "node_type": "corridor", "lat": 22.2911, "lon": 73.36, "plus_code": pc, "is_destination": false, "is_indoor": true, "pano_file": "cvr_g/scene2.webp"})
	g.add_edge("gate", "plain_room", "walk", true, true)
	g.add_edge("gate", "cvr_s1", "walk", true, true)
	g.add_edge("cvr_s1", "cvr_s2", "indoor_walk", true, false, 4.0)

	assert_true(not g.building_has_360("plain"), "Plain Bldg has NO 360")
	assert_true(g.building_has_360("cvr"), "CVR has 360")

	var vp := SubViewport.new()
	vp.size = Vector2i(540, 1200)
	root.add_child(vp)
	var nav: Control = load("res://scenes/main.tscn").instantiate()
	vp.add_child(nav)
	await process_frame
	nav.set("graph", g)
	nav.call("_set_node_position", "gate", false)
	# Navigate to Plain Bldg -> stays in AR
	nav.call("_plan_route_to", "plain_room")
	nav.call("start_navigation", false)
	nav.call("_advance_route_step")
	assert_eq(str(nav.get("active_mode")), "ar", "no-360 building stays in AR mode")
	# Navigate to CVR -> starts in AR, opens 360° ONLY on Next Step into 360° node!
	nav.call("_set_node_position", "gate", false)
	nav.call("_plan_route_to", "cvr_s2")
	nav.call("start_navigation", false)
	assert_eq(str(nav.get("active_mode")), "ar", "route to 360 building starts in AR")
	nav.call("_advance_route_step")
	assert_eq(str(nav.get("active_mode")), "360", "clicking Next Step enters 360° mode!")
	vp.free()
	return true


func test_step_detector() -> bool:
	var sd := StepDetector.new()
	var t := 0.0
	for _i in range(60):
		sd.feed_accelerometer(Vector3(0.0, -9.81 + sin(t * 14.0) * 3.0, 0.0), 0.05)
		t += 0.05
	assert_true(sd.total_steps >= 2, "step detector works")
	return true
