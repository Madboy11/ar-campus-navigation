extends SceneTree

## Headless test suite for Campus Mapper + shared core.
## Run: godot --headless --path . --script res://tests/test_mapper.gd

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
	for t: String in ["test_plus_code", "test_weighted_gnss", "test_graph_validation", "test_mapper_scene_ui"]:
		var ok: Variant = await call(t)
		if ok != true:
			failed += 1
			push_error("FAIL %s: aborted early" % t)


func test_plus_code() -> bool:
	# Official OLC test vector (Zurich)
	var c10 := PlusCode.encode(47.365590, 8.524997, 10)
	assert_eq(c10, "8FVC9G8F+6X", "OLC 10-digit Zurich vector")
	var c11 := PlusCode.encode(22.292310, 73.363040, 11)
	assert_eq(c11.length(), 12, "OLC 11-digit length including '+'")
	assert_true(PlusCode.is_valid_full(c11), "OLC 11-digit valid")
	var dec := PlusCode.decode(c11)
	assert_true(bool(dec["valid"]), "OLC decode valid")
	assert_true(float(dec["cell_height_m"]) < 4.0 and float(dec["cell_width_m"]) < 4.0, "11-digit cell < 4m (got %.2fx%.2f)" % [float(dec["cell_width_m"]), float(dec["cell_height_m"])])
	var err_m := GeoMath.haversine_m(22.292310, 73.363040, float(dec["lat"]), float(dec["lon"]))
	assert_true(err_m < 3.0, "OLC roundtrip error < 3m (got %.2f)" % err_m)
	return true


func test_weighted_gnss() -> bool:
	var samples := [
		{"lat": 22.292246, "lon": 73.363148, "accuracy_m": 2.5},
		{"lat": 22.292248, "lon": 73.363146, "accuracy_m": 2.8},
		{"lat": 22.292245, "lon": 73.363149, "accuracy_m": 3.0},
		{"lat": 22.292247, "lon": 73.363147, "accuracy_m": 2.6},
		{"lat": 22.293500, "lon": 73.365000, "accuracy_m": 18.0}, # huge outlier!
	]
	var avg := GeoMath.weighted_gnss_average(samples)
	assert_true(bool(avg["valid"]), "GNSS avg valid")
	assert_true(int(avg["rejected_count"]) >= 1, "outlier rejected")
	var drift_m := GeoMath.haversine_m(22.292246, 73.363148, float(avg["lat"]), float(avg["lon"]))
	assert_true(drift_m < 2.0, "weighted avg resists outlier (drift=%.2fm)" % drift_m)
	return true


func test_graph_validation() -> bool:
	var g := GraphModel.load_from_file("res://data/campus_graph.json")
	assert_true(g != null, "sample graph loads")
	var v := GraphValidator.validate(g, "res://assets")
	assert_true(bool(v["ok"]), "sample graph valid (errors=%s)" % str(v["errors"]))
	assert_true((v["warnings"] as Array).is_empty(), "zero warnings incl. pano refs (warnings=%s)" % str(v["warnings"]))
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
		assert_true(scene.get("graph") != null, "mapper graph initialized at %s" % str(sz))
		vp.free()
	return true
