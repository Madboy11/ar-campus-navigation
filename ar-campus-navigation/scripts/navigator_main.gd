extends Control

## AR Campus Navigation — Clean, zero-preconfigured-data mobile navigator.
## Flow:
##   1. User imports campus_graph.json exported from Campus Mapper (starts 100% empty).
##   2. Building-to-building navigation runs in clean Camera AR using the original Navigation Arrow.fbx.
##   3. Indoor 360° mode opens ONLY when navigating to a building that has 360° panoramas
##      and the user taps "Next Step / Enter 360°". Arrow-free, gyro + motion driven.

const BUNDLED_GRAPH_PATH := "res://data/campus_graph.json"
const USER_GRAPH_PATH := "user://campus_graph.json"
const MIN_DATA_VERSION := 3

var graph: GraphModel
var sensors := SensorBridge.new()
var pano_cache := PanoCacheManager.new()

# Navigation state
var active_mode: String = "ar" # "ar", "map", or "360" (only entered on-demand!)
var route_result: Dictionary = {}
var route_path: Array = []
var route_idx: int = 0
var current_node_id: String = ""
var destination_id: String = ""
var nav_active: bool = false
var arrived: bool = false
var is_off_route: bool = false
var accessible_only: bool = false
var sim_auto_walk: bool = false
var _sim_timer: float = 0.0
var _debug_visible: bool = false

# Filters
var _cat_filter: String = "All"
var _floor_filter: Variant = null

# Views
var _ar_view: ArArrowView
var _pano_view: PanoViewer3D
var _map_view: FloorplanView
var _map_floor_bar: HBoxContainer

# HUD & Sheets
var _phase_lbl: Label
var _dist_lbl: Label
var _mode_btns: Dictionary = {}
var _bottom_card: PanelContainer
var _card_title: Label
var _card_sub: Label
var _card_actions: HBoxContainer
var _search_sheet: PanelContainer
var _search_input: LineEdit
var _search_results: VBoxContainer
var _floor_pill_row: HBoxContainer
var _cat_pill_row: HBoxContainer
var _settings_sheet: PanelContainer
var _settings_info: Label
var _import_path_edit: LineEdit
var _debug_panel: PanelContainer
var _debug_lbl: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = NavTheme.build_theme()
	if OS.get_name() == "Android":
		OS.request_permissions()
	_load_graph()
	_build_ui()
	_select_initial_position()
	_switch_mode("ar")
	_refresh_bottom_card()


func _load_graph() -> void:
	# Drop stale pre-configured data saved by earlier builds (data_version < 3)
	if FileAccess.file_exists(USER_GRAPH_PATH):
		var candidate := GraphModel.load_from_file(USER_GRAPH_PATH)
		if candidate != null and int(candidate.data.get("data_version", 0)) >= MIN_DATA_VERSION:
			graph = candidate
		else:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(USER_GRAPH_PATH))
	if graph == null and FileAccess.file_exists(BUNDLED_GRAPH_PATH):
		graph = GraphModel.load_from_file(BUNDLED_GRAPH_PATH)
	if graph == null:
		graph = GraphModel.new()


func _select_initial_position() -> void:
	var nodes := graph.get_nodes()
	if nodes.is_empty():
		current_node_id = ""
		return
	for n: Dictionary in nodes:
		if str(n.get("node_type", "")) == "gate":
			_set_node_position(str(n["id"]), false)
			return
	_set_node_position(str(nodes[0]["id"]), false)


func _build_ui() -> void:
	_ar_view = ArArrowView.new()
	_ar_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_ar_view)

	_pano_view = PanoViewer3D.new()
	_pano_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pano_view.neighbor_step_requested.connect(_on_pano_neighbor_step)
	_pano_view.look_yaw_changed.connect(func(_scene_yaw: float, map_heading: float) -> void:
		sensors.heading_deg = map_heading
		_map_view.user_heading_deg = map_heading
	)
	_pano_view.reroute_requested.connect(_on_reroute_from_current)
	_pano_view.exit_requested.connect(func() -> void:
		_switch_mode("ar")
		_refresh_bottom_card()
	)
	add_child(_pano_view)

	_map_view = FloorplanView.new()
	_map_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_map_view.configure(graph)
	_map_view.node_tapped.connect(_on_map_node_tapped)
	add_child(_map_view)

	_map_floor_bar = HBoxContainer.new()
	_map_floor_bar.visible = false
	_map_floor_bar.anchor_left = 0.04
	_map_floor_bar.anchor_right = 0.96
	_map_floor_bar.offset_top = 78
	_map_floor_bar.offset_bottom = 114
	_map_floor_bar.add_theme_constant_override("separation", 6)
	add_child(_map_floor_bar)
	_rebuild_map_floor_bar()

	# Clean top floating pill bar (NO permanent 360° tab!)
	var top_bar := PanelContainer.new()
	top_bar.add_theme_stylebox_override("panel", NavTheme.make_box(NavTheme.GLASS_STRONG, NavTheme.BORDER, 16, 1, 8))
	top_bar.anchor_left = 0.03
	top_bar.anchor_right = 0.97
	top_bar.offset_top = 12
	top_bar.offset_bottom = 70
	add_child(top_bar)

	var th := HBoxContainer.new()
	th.add_theme_constant_override("separation", 6)
	top_bar.add_child(th)

	var info_v := VBoxContainer.new()
	info_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	th.add_child(info_v)
	_phase_lbl = Label.new()
	_phase_lbl.text = "AR CAMPUS NAV"
	_phase_lbl.add_theme_font_size_override("font_size", 11)
	_phase_lbl.add_theme_color_override("font_color", NavTheme.ACCENT)
	info_v.add_child(_phase_lbl)
	_dist_lbl = Label.new()
	_dist_lbl.text = "No map loaded"
	_dist_lbl.add_theme_font_size_override("font_size", 14)
	info_v.add_child(_dist_lbl)

	for m in [["ar", "AR"], ["map", "Map"]]:
		var b := Button.new()
		b.text = m[1]
		b.custom_minimum_size = Vector2(56, 36)
		b.pressed.connect(_switch_mode.bind(m[0]))
		th.add_child(b)
		_mode_btns[m[0]] = b

	var gear_b := Button.new()
	gear_b.text = "⚙"
	gear_b.custom_minimum_size = Vector2(40, 36)
	gear_b.pressed.connect(func() -> void:
		_settings_sheet.visible = not _settings_sheet.visible
		if _settings_sheet.visible:
			_search_sheet.visible = false
			_refresh_settings()
	)
	th.add_child(gear_b)

	# Bottom card
	_bottom_card = PanelContainer.new()
	_bottom_card.add_theme_stylebox_override("panel", NavTheme.make_box(NavTheme.GLASS_STRONG, NavTheme.BORDER, 18, 1, 14))
	_bottom_card.anchor_left = 0.03
	_bottom_card.anchor_right = 0.97
	_bottom_card.anchor_top = 1.0
	_bottom_card.anchor_bottom = 1.0
	_bottom_card.offset_top = -170
	_bottom_card.offset_bottom = -14
	add_child(_bottom_card)

	var cv := VBoxContainer.new()
	cv.add_theme_constant_override("separation", 8)
	_bottom_card.add_child(cv)
	_card_title = Label.new()
	_card_title.text = "Ready"
	_card_title.add_theme_font_size_override("font_size", 17)
	cv.add_child(_card_title)
	_card_sub = Label.new()
	_card_sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_card_sub.add_theme_font_size_override("font_size", 13)
	_card_sub.add_theme_color_override("font_color", NavTheme.TEXT_DIM)
	cv.add_child(_card_sub)
	_card_actions = HBoxContainer.new()
	_card_actions.add_theme_constant_override("separation", 8)
	cv.add_child(_card_actions)

	# Optional debug HUD (off by default)
	_debug_panel = PanelContainer.new()
	_debug_panel.visible = false
	_debug_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_debug_panel.add_theme_stylebox_override("panel", NavTheme.make_box(Color(0.02, 0.04, 0.07, 0.85), NavTheme.BORDER, 10, 1, 8))
	_debug_panel.anchor_left = 0.03
	_debug_panel.anchor_right = 0.78
	_debug_panel.offset_top = 122
	_debug_panel.offset_bottom = 290
	add_child(_debug_panel)
	_debug_lbl = Label.new()
	_debug_lbl.add_theme_font_size_override("font_size", 11)
	_debug_lbl.add_theme_color_override("font_color", NavTheme.ACCENT)
	_debug_panel.add_child(_debug_lbl)

	_build_search_sheet()
	_build_settings_sheet()


func _build_search_sheet() -> void:
	_search_sheet = PanelContainer.new()
	_search_sheet.visible = false
	_search_sheet.add_theme_stylebox_override("panel", NavTheme.make_box(NavTheme.GLASS_STRONG, NavTheme.BORDER, 20, 1, 14))
	_search_sheet.anchor_left = 0.02
	_search_sheet.anchor_right = 0.98
	_search_sheet.anchor_top = 0.11
	_search_sheet.anchor_bottom = 0.97
	add_child(_search_sheet)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	_search_sheet.add_child(v)

	var head := HBoxContainer.new()
	v.add_child(head)
	var title := Label.new()
	title.text = "Select Destination"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 18)
	head.add_child(title)
	var close_b := Button.new()
	close_b.text = "Close"
	close_b.pressed.connect(func() -> void: _search_sheet.visible = false)
	head.add_child(close_b)

	_search_input = LineEdit.new()
	_search_input.placeholder_text = "Search building, room, lab, or Plus Code..."
	_search_input.text_changed.connect(func(_t: String) -> void: _rebuild_search_results())
	v.add_child(_search_input)

	var acc_toggle := CheckButton.new()
	acc_toggle.text = "Accessible route (Lift / Ramp only — skip stairs)"
	acc_toggle.button_pressed = accessible_only
	acc_toggle.toggled.connect(func(on: bool) -> void:
		accessible_only = on
		if not destination_id.is_empty():
			_plan_route_to(destination_id)
	)
	v.add_child(acc_toggle)

	_floor_pill_row = HBoxContainer.new()
	_floor_pill_row.add_theme_constant_override("separation", 6)
	v.add_child(_floor_pill_row)
	for pair in [[null, "All"], [0, "G"], [1, "1F"], [2, "2F"], [3, "3F"]]:
		var fb := Button.new()
		fb.text = str(pair[1])
		fb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var fval: Variant = pair[0]
		fb.pressed.connect(func() -> void:
			_floor_filter = fval
			_rebuild_search_filters()
			_rebuild_search_results()
		)
		_floor_pill_row.add_child(fb)

	var cat_sc := ScrollContainer.new()
	cat_sc.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	cat_sc.custom_minimum_size.y = 38
	v.add_child(cat_sc)
	_cat_pill_row = HBoxContainer.new()
	_cat_pill_row.add_theme_constant_override("separation", 6)
	cat_sc.add_child(_cat_pill_row)
	_rebuild_search_filters()

	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(sc)
	_search_results = VBoxContainer.new()
	_search_results.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_results.add_theme_constant_override("separation", 6)
	sc.add_child(_search_results)
	_rebuild_search_results()


func _build_settings_sheet() -> void:
	_settings_sheet = PanelContainer.new()
	_settings_sheet.visible = false
	_settings_sheet.add_theme_stylebox_override("panel", NavTheme.make_box(NavTheme.GLASS_STRONG, NavTheme.BORDER, 18, 1, 14))
	_settings_sheet.anchor_left = 0.04
	_settings_sheet.anchor_right = 0.96
	_settings_sheet.anchor_top = 0.11
	_settings_sheet.anchor_bottom = 0.92
	add_child(_settings_sheet)

	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_settings_sheet.add_child(sc)

	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 10)
	sc.add_child(v)

	var head := HBoxContainer.new()
	v.add_child(head)
	var title := Label.new()
	title.text = "Settings & Map Import"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 18)
	head.add_child(title)
	var close_b := Button.new()
	close_b.text = "Close"
	close_b.pressed.connect(func() -> void: _settings_sheet.visible = false)
	head.add_child(close_b)

	_settings_info = Label.new()
	_settings_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_settings_info.add_theme_color_override("font_color", NavTheme.TEXT_DIM)
	v.add_child(_settings_info)

	var gyro_toggle := CheckButton.new()
	gyro_toggle.text = "Gyroscope 360° look-around"
	gyro_toggle.button_pressed = _pano_view.gyro_look_enabled
	gyro_toggle.toggled.connect(func(on: bool) -> void: _pano_view.gyro_look_enabled = on)
	v.add_child(gyro_toggle)

	var tilt_toggle := CheckButton.new()
	tilt_toggle.text = "Tilt-to-Walk (lean forward inside 360°)"
	tilt_toggle.button_pressed = _pano_view.tilt_walk_enabled
	tilt_toggle.toggled.connect(func(on: bool) -> void: _pano_view.tilt_walk_enabled = on)
	v.add_child(tilt_toggle)

	var dbg_toggle := CheckButton.new()
	dbg_toggle.text = "Show Sensor & Debug Overlay"
	dbg_toggle.button_pressed = _debug_visible
	dbg_toggle.toggled.connect(func(on: bool) -> void:
		_debug_visible = on
		_debug_panel.visible = on
	)
	v.add_child(dbg_toggle)

	var cam_row := HBoxContainer.new()
	cam_row.add_theme_constant_override("separation", 6)
	v.add_child(cam_row)
	var rot_btn := Button.new()
	rot_btn.text = "Rotate Camera 90°"
	rot_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rot_btn.pressed.connect(func() -> void: _ar_view.cycle_camera_rotation())
	cam_row.add_child(rot_btn)
	var uv_btn := Button.new()
	uv_btn.text = "Swap Cam Colors (UV)"
	uv_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	uv_btn.pressed.connect(func() -> void: _ar_view.toggle_camera_uv_swap())
	cam_row.add_child(uv_btn)

	var import_lbl := Label.new()
	import_lbl.text = "Import campus_graph.json (exported from Campus Mapper)"
	import_lbl.add_theme_font_size_override("font_size", 12)
	import_lbl.add_theme_color_override("font_color", NavTheme.TEXT_DIM)
	v.add_child(import_lbl)

	_import_path_edit = LineEdit.new()
	_import_path_edit.text = USER_GRAPH_PATH
	v.add_child(_import_path_edit)

	var imp_dl_btn := Button.new()
	imp_dl_btn.text = "Import from Downloads (CampusNav)"
	NavTheme.style_pill_button(imp_dl_btn, NavTheme.GOOD, true)
	imp_dl_btn.pressed.connect(_on_import_from_downloads)
	v.add_child(imp_dl_btn)

	var imp_btn := Button.new()
	imp_btn.text = "Validate & Import Path Above"
	NavTheme.style_pill_button(imp_btn, NavTheme.ACCENT, true)
	imp_btn.pressed.connect(_on_import_graph)
	v.add_child(imp_btn)

	var clear_map_btn := Button.new()
	clear_map_btn.text = "Clear Loaded Map Data (Start Empty)"
	clear_map_btn.pressed.connect(func() -> void:
		stop_navigation()
		graph = GraphModel.new()
		if FileAccess.file_exists(USER_GRAPH_PATH):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(USER_GRAPH_PATH))
		current_node_id = ""
		_map_view.configure(graph)
		_rebuild_map_floor_bar()
		_rebuild_search_filters()
		_rebuild_search_results()
		_refresh_settings()
		_refresh_bottom_card()
	)
	v.add_child(clear_map_btn)

	var clear_cache_btn := Button.new()
	clear_cache_btn.text = "Clear 360° Panorama Cache"
	clear_cache_btn.pressed.connect(func() -> void:
		pano_cache.clear_all()
		_refresh_settings()
	)
	v.add_child(clear_cache_btn)


func _rebuild_map_floor_bar() -> void:
	for c in _map_floor_bar.get_children():
		c.queue_free()
	var choices: Array = [["campus", "campus", 0, "Campus"]]
	for b: Dictionary in graph.get_buildings():
		var bid := str(b["id"])
		var code := str(b.get("short_code", bid.to_upper())).left(5)
		for f: Dictionary in b.get("floors", []):
			var fl := int(f.get("floor", 0))
			var fl_lbl := str(f.get("label", GeoMath.format_floor(fl)))
			choices.append(["building", bid, fl, "%s %s" % [code, fl_lbl]])
	for ch: Array in choices:
		var b_btn := Button.new()
		b_btn.text = str(ch[3])
		b_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var mode_s: String = str(ch[0])
		var bid_s: String = str(ch[1])
		var fl_i: int = int(ch[2])
		var is_active: bool = (_map_view.mode == mode_s and (mode_s == "campus" or (_map_view.building_id == bid_s and _map_view.floor_num == fl_i)))
		NavTheme.style_pill_button(b_btn, NavTheme.ACCENT, is_active)
		b_btn.pressed.connect(func() -> void:
			_map_view.set_view(mode_s, bid_s, fl_i)
			_rebuild_map_floor_bar()
		)
		_map_floor_bar.add_child(b_btn)


func _rebuild_search_filters() -> void:
	var floor_vals := [null, 0, 1, 2, 3]
	for i in _floor_pill_row.get_child_count():
		var b := _floor_pill_row.get_child(i) as Button
		NavTheme.style_pill_button(b, NavTheme.ACCENT, _floor_filter == floor_vals[i])

	for c in _cat_pill_row.get_children():
		c.queue_free()
	for cat in graph.get_categories():
		var cb := Button.new()
		cb.text = cat
		NavTheme.style_pill_button(cb, NavTheme.category_color(cat) if cat != "All" else NavTheme.ACCENT, _cat_filter == cat)
		cb.pressed.connect(func() -> void:
			_cat_filter = cat
			_rebuild_search_filters()
			_rebuild_search_results()
		)
		_cat_pill_row.add_child(cb)


func _rebuild_search_results() -> void:
	for c in _search_results.get_children():
		c.queue_free()
	if graph.get_nodes().is_empty():
		var empty_m := Label.new()
		empty_m.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty_m.text = "No campus points mapped yet.\nMap your campus in Campus Mapper, export campus_graph.json, and import it in Settings."
		empty_m.add_theme_color_override("font_color", NavTheme.TEXT_DIM)
		_search_results.add_child(empty_m)
		return
	var list := graph.get_destinations(_search_input.text, _cat_filter, "All", _floor_filter)
	if list.is_empty():
		var empty := Label.new()
		empty.text = "No matching buildings or rooms."
		empty.add_theme_color_override("font_color", NavTheme.TEXT_DIM)
		_search_results.add_child(empty)
		return
	for n: Dictionary in list:
		var nid := str(n["id"])
		var b := Button.new()
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.custom_minimum_size.y = 58
		var fl := GeoMath.format_floor(int(n.get("floor", 0)))
		var cat := str(n.get("category", ""))
		var bid := str(n.get("building_id", ""))
		var pano_mark := " • 360°" if graph.building_has_360(bid) else ""
		b.text = "[%s] %s\n%s • %s%s" % [fl, str(n["label"]), cat, str(n.get("plus_code", "")), pano_mark]
		b.pressed.connect(func() -> void:
			_search_sheet.visible = false
			_plan_route_to(nid)
		)
		_search_results.add_child(b)


func _switch_mode(mode: String) -> void:
	active_mode = mode
	_ar_view.visible = (mode == "ar")
	_pano_view.visible = (mode == "360")
	_map_view.visible = (mode == "map")
	_map_floor_bar.visible = (mode == "map")
	for k in _mode_btns.keys():
		NavTheme.style_pill_button(_mode_btns[k] as Button, NavTheme.ACCENT, k == mode)
	if mode == "360":
		_sync_pano_view()
	elif mode == "map":
		var cn := graph.get_node(current_node_id)
		if not cn.is_empty() and bool(cn.get("is_indoor", false)):
			_map_view.set_view("building", str(cn.get("building_id", "")), int(cn.get("floor", 0)))
		else:
			_map_view.set_view("campus", "campus", 0)
		_rebuild_map_floor_bar()
		_map_view.queue_redraw()


func _can_enter_360_for_step(node_id: String) -> bool:
	var n := graph.get_node(node_id)
	if n.is_empty():
		return false
	var pf: Variant = n.get("pano_file", null)
	if pf == null or str(pf).is_empty():
		return false
	# Only enter 360° when the destination building actually has 360° content
	var dest_n := graph.get_node(destination_id)
	if dest_n.is_empty():
		return false
	return graph.building_has_360(str(dest_n.get("building_id", "")))


func _set_node_position(nid: String, auto_switch_to_360: bool = false) -> void:
	var n := graph.get_node(nid)
	if n.is_empty():
		return
	current_node_id = nid
	var indoor := bool(n.get("is_indoor", false))
	sensors.set_position_latlon(float(n["lat"]), float(n["lon"]), int(n.get("floor", 0)), indoor)
	_map_view.active_node_id = nid
	_map_view.user_lat = sensors.lat
	_map_view.user_lon = sensors.lon
	_map_view.user_heading_deg = sensors.heading_deg
	_map_view.is_off_route = is_off_route

	if not route_path.is_empty():
		var idx := route_path.find(nid)
		if idx >= 0:
			route_idx = idx
			is_off_route = false
			pano_cache.update_ring(graph, route_path, route_idx, 2)
		else:
			pano_cache.update_ring(graph, [nid], 0, 1)
	else:
		pano_cache.update_ring(graph, [nid], 0, 1)

	if auto_switch_to_360 and _can_enter_360_for_step(nid):
		_switch_mode("360")
	elif active_mode == "360":
		if n.get("pano_file", null) != null and not str(n["pano_file"]).is_empty():
			_sync_pano_view()
		else:
			_switch_mode("ar")
	_map_view.queue_redraw()


func _sync_pano_view(entry_yaw_deg: Variant = null) -> void:
	var cur := graph.get_node(current_node_id)
	if cur.is_empty():
		return
	var tex := pano_cache.get_texture(graph, current_node_id)
	var next_id := ""
	var prev_id := ""
	if is_off_route and route_idx >= 0 and route_idx < route_path.size():
		prev_id = str(route_path[route_idx])
	elif nav_active and route_idx + 1 < route_path.size():
		next_id = str(route_path[route_idx + 1])
	_pano_view.show_node(graph, cur, tex, next_id, prev_id, is_off_route, entry_yaw_deg)


func _plan_route_to(dest_id: String) -> void:
	if current_node_id.is_empty():
		_select_initial_position()
	destination_id = dest_id
	route_result = GraphRouter.find_route(graph, current_node_id, dest_id, accessible_only)
	nav_active = false
	arrived = false
	is_off_route = false
	if bool(route_result.get("ok", false)):
		route_path = route_result["path"]
		route_idx = 0
		_map_view.route_path = route_path
		pano_cache.update_ring(graph, route_path, 0, 2)
	else:
		route_path = []
		_map_view.route_path = []
	_map_view.queue_redraw()
	_refresh_bottom_card()


func start_navigation(auto_walk: bool = false) -> void:
	if route_path.is_empty():
		return
	nav_active = true
	arrived = false
	is_off_route = false
	sim_auto_walk = auto_walk
	_sim_timer = 0.0
	# Stay in outdoor AR mode until user clicks Next Step into a building with 360°!
	_set_node_position(str(route_path[route_idx]), false)
	_switch_mode("ar")
	_refresh_bottom_card()


func stop_navigation() -> void:
	nav_active = false
	arrived = false
	is_off_route = false
	sim_auto_walk = false
	route_path = []
	destination_id = ""
	_map_view.route_path = []
	_map_view.is_off_route = false
	_ar_view.update_guidance(false, 0.0, sensors.heading_deg, 0.0, "", "")
	if active_mode == "360":
		_switch_mode("ar")
	_map_view.queue_redraw()
	_refresh_bottom_card()


func _advance_route_step() -> void:
	if not nav_active or route_path.is_empty():
		return
	if is_off_route:
		is_off_route = false
		_set_node_position(str(route_path[route_idx]), false)
		_refresh_bottom_card()
		return
	if route_idx + 1 < route_path.size():
		route_idx += 1
		var next_id := str(route_path[route_idx])
		# Only transition into 360° when clicking Next Step into a node with 360° inside a 360°-enabled destination building!
		var enter_360 := _can_enter_360_for_step(next_id)
		_set_node_position(next_id, enter_360)
		if route_idx == route_path.size() - 1:
			arrived = true
			nav_active = false
			sim_auto_walk = false
		_refresh_bottom_card()


func _on_pano_neighbor_step(neighbor_id: String, target_yaw_deg: float, _is_on_route: bool) -> void:
	if nav_active and route_path.size() > 0:
		var idx := route_path.find(neighbor_id)
		if idx >= 0:
			is_off_route = false
			route_idx = idx
			_set_node_position(neighbor_id, false)
			if active_mode == "360":
				_sync_pano_view(target_yaw_deg)
			if route_idx == route_path.size() - 1:
				arrived = true
				nav_active = false
				sim_auto_walk = false
		else:
			is_off_route = true
			current_node_id = neighbor_id
			var wn := graph.get_node(neighbor_id)
			sensors.set_position_latlon(float(wn["lat"]), float(wn["lon"]), int(wn.get("floor", 0)), bool(wn.get("is_indoor", false)))
			_map_view.active_node_id = neighbor_id
			_map_view.is_off_route = true
			pano_cache.update_ring(graph, [neighbor_id], 0, 1)
			_sync_pano_view(target_yaw_deg)
	else:
		_set_node_position(neighbor_id, false)
		if active_mode == "360":
			_sync_pano_view(target_yaw_deg)
	_refresh_bottom_card()


func _on_reroute_from_current() -> void:
	if destination_id.is_empty():
		return
	_plan_route_to(destination_id)
	if not route_path.is_empty():
		start_navigation(false)


func _on_map_node_tapped(nid: String) -> void:
	var n := graph.get_node(nid)
	if n.is_empty():
		return
	if bool(n.get("is_destination", false)) and nid != current_node_id:
		_plan_route_to(nid)
	else:
		_set_node_position(nid, false)
		_refresh_bottom_card()


func _on_import_from_downloads() -> void:
	var txt := sensors.read_from_downloads("campus_graph.json")
	if txt.is_empty():
		_settings_info.text = "No campus_graph.json found in Downloads/CampusNav yet.\nExport it from Campus Mapper first."
		return
	var loaded := GraphModel.load_from_json_string(txt)
	if loaded == null:
		_settings_info.text = "ERROR: Downloads/CampusNav/campus_graph.json is invalid JSON."
		return
	var vres := GraphValidator.validate(loaded)
	if not bool(vres["ok"]):
		_settings_info.text = "Validation failed: %s" % ", ".join(PackedStringArray(vres["errors"]))
		return
	graph = loaded
	graph.save_to_file(USER_GRAPH_PATH)
	_map_view.configure(graph)
	_select_initial_position()
	_rebuild_map_floor_bar()
	_rebuild_search_filters()
	_rebuild_search_results()
	_refresh_settings()
	_refresh_bottom_card()
	_settings_info.text = "Imported from Downloads OK: %d buildings, %d nodes, %d edges." % [int(vres["building_count"]), int(vres["node_count"]), int(vres["edge_count"])]


func _on_import_graph() -> void:
	var path := _import_path_edit.text.strip_edges()
	var loaded := GraphModel.load_from_file(path)
	if loaded == null:
		_settings_info.text = "ERROR: Could not parse JSON at %s" % path
		return
	var vres := GraphValidator.validate(loaded)
	if not bool(vres["ok"]):
		_settings_info.text = "Validation failed: %s" % ", ".join(PackedStringArray(vres["errors"]))
		return
	graph = loaded
	graph.save_to_file(USER_GRAPH_PATH)
	_map_view.configure(graph)
	_select_initial_position()
	_rebuild_map_floor_bar()
	_rebuild_search_filters()
	_rebuild_search_results()
	_refresh_settings()
	_refresh_bottom_card()
	_settings_info.text = "Imported OK: %d buildings, %d nodes, %d edges." % [int(vres["building_count"]), int(vres["node_count"]), int(vres["edge_count"])]


func _refresh_settings() -> void:
	var stats := pano_cache.get_stats()
	_settings_info.text = "%s\nCamera: %s\nGyro: %s • Compass: %s\nMap: %d buildings • %d nodes • %d edges\n360° Cache: %d in RAM, %d KB / %d MB disk" % [
		sensors.tier_label,
		_ar_view.camera_status,
		"OK" if sensors.has_gyro else "Pending/Missing",
		"OK" if sensors.has_compass else "Pending/Missing",
		graph.get_buildings().size(),
		graph.get_nodes().size(),
		graph.get_edges().size(),
		int(stats["ram_count"]),
		int(stats["disk_kb"]),
		int(stats["max_disk_mb"])
	]


func _refresh_bottom_card() -> void:
	for c in _card_actions.get_children():
		c.queue_free()

	# Clean empty state — zero preconfigured data!
	if graph.get_nodes().is_empty():
		_phase_lbl.text = "NO MAP DATA"
		_phase_lbl.add_theme_color_override("font_color", NavTheme.WARN)
		_dist_lbl.text = "Ready to import"
		_card_title.text = "No campus points yet"
		_card_sub.text = "Map your campus in Campus Mapper, export campus_graph.json, and import it in Settings."
		_add_card_btn("Import Map", NavTheme.ACCENT, true, func() -> void:
			_settings_sheet.visible = true
			_refresh_settings()
		)
		return

	var cur := graph.get_node(current_node_id)
	var cur_label := str(cur.get("label", current_node_id))
	var cur_fl := GeoMath.format_floor(int(cur.get("floor", 0)))

	if arrived:
		var dest := graph.get_node(destination_id)
		_phase_lbl.text = "ARRIVED"
		_dist_lbl.text = str(dest.get("label", "Destination"))
		_card_title.text = "You arrived at %s!" % str(dest.get("label", "Destination"))
		_card_sub.text = "Floor %s • Plus Code %s • Steps: %d" % [GeoMath.format_floor(int(dest.get("floor", 0))), str(dest.get("plus_code", "")), sensors.step_detector.total_steps]
		_add_card_btn("New Search", NavTheme.ACCENT, true, func() -> void:
			stop_navigation()
			_search_sheet.visible = true
		)
		_add_card_btn("Done", NavTheme.CARD, false, func() -> void: stop_navigation())
		return

	if nav_active and not route_path.is_empty():
		var dest := graph.get_node(destination_id)
		var next_id := str(route_path[mini(route_idx + 1, route_path.size() - 1)])
		var next_n := graph.get_node(next_id)
		var remaining_m := 0.0
		if route_result.has("edges"):
			for i in range(route_idx, (route_result["edges"] as Array).size()):
				remaining_m += float(route_result["edges"][i].get("weight_m", 0.0))

		var in_360 := (active_mode == "360")
		_phase_lbl.text = "OFF ROUTE" if is_off_route else ("INDOOR 360° • %s" % cur_fl if in_360 else "OUTDOOR AR • %s" % cur_fl)
		_phase_lbl.add_theme_color_override("font_color", NavTheme.WARN if is_off_route else (NavTheme.GOOD if in_360 else NavTheme.ACCENT))
		_dist_lbl.text = "%s • %s" % [GeoMath.format_distance(remaining_m), GeoMath.format_eta_min(remaining_m)]
		_card_title.text = ("Wrong turn: %s" % cur_label) if is_off_route else ("Next: %s (%s)" % [str(next_n.get("label", next_id)), GeoMath.format_floor(int(next_n.get("floor", 0)))])
		var instr := "Turn around and walk back." if is_off_route else "Heading to %s • WP %d/%d • Steps %d" % [str(dest.get("label", "")), route_idx + 1, route_path.size(), sensors.step_detector.total_steps]
		if not is_off_route and route_idx < (route_result.get("edges", []) as Array).size():
			var edge_instr := str(route_result["edges"][route_idx].get("instruction", ""))
			if not edge_instr.is_empty():
				instr = edge_instr
		_card_sub.text = instr

		var next_has_360 := _can_enter_360_for_step(next_id)
		var step_btn_txt := "Back" if is_off_route else ("Enter 360°" if (next_has_360 and not in_360) else "Next Step")
		_add_card_btn(step_btn_txt, NavTheme.WARN if is_off_route else NavTheme.GOOD, true, _advance_route_step)
		_add_card_btn("Stop", NavTheme.DANGER, false, func() -> void: stop_navigation())
		return

	if not destination_id.is_empty():
		if not bool(route_result.get("ok", false)):
			_card_title.text = "Route unavailable"
			_card_sub.text = str(route_result.get("reason", "No path"))
			_add_card_btn("Search Again", NavTheme.ACCENT, true, func() -> void: _search_sheet.visible = true)
			return
		var dest := graph.get_node(destination_id)
		var vert_note := ""
		if bool(route_result.get("uses_elevator", false)):
			vert_note = " • via Lift"
		elif bool(route_result.get("uses_stairs", false)):
			vert_note = " • via Stairs"
		var has_360_note := " • 360° inside" if graph.building_has_360(str(dest.get("building_id", ""))) else ""
		_phase_lbl.text = "ROUTE READY"
		_dist_lbl.text = "%s • %s" % [GeoMath.format_distance(float(route_result["total_m"])), GeoMath.format_eta_min(float(route_result["total_m"]))]
		_card_title.text = "[%s] %s" % [GeoMath.format_floor(int(dest.get("floor", 0))), str(dest.get("label", destination_id))]
		_card_sub.text = "%d stops • %d floor change(s)%s%s" % [route_path.size(), int(route_result["floor_changes"]), vert_note, has_360_note]
		_add_card_btn("Start Navigation", NavTheme.GOOD, true, func() -> void: start_navigation(false))
		_add_card_btn("Clear", NavTheme.CARD, false, func() -> void: stop_navigation())
		return

	# Idle with loaded map
	_phase_lbl.text = "AT %s • %s" % [cur_fl, "SIM" if sensors.sim_mode else "LIVE"]
	_phase_lbl.add_theme_color_override("font_color", NavTheme.ACCENT)
	_dist_lbl.text = cur_label.left(22)
	_card_title.text = "Where do you want to go?"
	_card_sub.text = "%d mapped points ready. Pick a building or room." % graph.get_nodes().size()
	_add_card_btn("Search Destination", NavTheme.ACCENT, true, func() -> void:
		_settings_sheet.visible = false
		_search_sheet.visible = true
	)


func _add_card_btn(label_txt: String, col: Color, filled: bool, cb: Callable) -> void:
	var b := Button.new()
	b.text = label_txt
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.custom_minimum_size.y = 42
	NavTheme.style_pill_button(b, col, filled)
	b.pressed.connect(cb)
	_card_actions.add_child(b)


func _process(delta: float) -> void:
	var stepped := sensors.update(delta)
	if active_mode == "360":
		_pano_view.apply_motion(
			sensors.gyro_delta_yaw_deg,
			sensors.gyro_delta_pitch_deg,
			stepped,
			sensors.tilt_forward_strength,
			delta
		)
	if stepped and nav_active:
		_refresh_bottom_card()

	if sim_auto_walk and nav_active and not is_off_route:
		_sim_timer += delta
		if _sim_timer >= 2.2:
			_sim_timer = 0.0
			_advance_route_step()

	if nav_active and not route_path.is_empty():
		var cur := graph.get_node(current_node_id)
		var next_id := str(route_path[route_idx] if is_off_route else route_path[mini(route_idx + 1, route_path.size() - 1)])
		var nxt := graph.get_node(next_id)
		if not cur.is_empty() and not nxt.is_empty():
			var brg := graph.bearing_between_nodes(cur, nxt)
			var dist := GeoMath.haversine_m(float(cur["lat"]), float(cur["lon"]), float(nxt["lat"]), float(nxt["lon"]))
			if bool(cur.get("is_indoor", false)) and bool(nxt.get("is_indoor", false)):
				dist = GraphModel.compute_edge_distance_m(cur, nxt, "indoor_walk")
			if sensors.sim_mode and not sensors.has_compass:
				sensors.heading_deg = GeoMath.smooth_angle_deg(sensors.heading_deg, brg, clampf(delta * 1.4, 0.02, 0.2))
			_ar_view.update_guidance(true, brg, sensors.heading_deg, dist, str(nxt.get("label", next_id)))
			_map_view.user_heading_deg = sensors.heading_deg
			if active_mode == "map":
				_map_view.queue_redraw()
	else:
		var idle_txt := "Import a campus map in Settings to start" if graph.get_nodes().is_empty() else "Tap Search Destination to begin"
		_ar_view.update_guidance(false, 0.0, sensors.heading_deg, 0.0, "", idle_txt)

	if _debug_visible:
		var st := pano_cache.get_stats()
		_debug_lbl.text = "%s\nCam: %s\nGyro: %s | Compass: %s | Hdg: %.0f°\nNode: %s (F%d) | Steps: %d\nRAM: %d | Disk: %dKB | Hits/Miss: %d/%d" % [
			sensors.tier_label, _ar_view.camera_status,
			"OK" if sensors.has_gyro else "NO", "OK" if sensors.has_compass else "NO", sensors.heading_deg,
			current_node_id, sensors.floor_num, sensors.step_detector.total_steps,
			int(st["ram_count"]), int(st["disk_kb"]), int(st["hits"]), int(st["misses"])
		]
