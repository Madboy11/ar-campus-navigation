extends Control

## Campus Mapper — Clean, zero-preconfigured-data field mapping & graph builder.
## Capture EVERY campus detail: gates, turns (left/right/u-turn), stairs up/down,
## stair landings, lifts, ramps, doors, rooms, classrooms, labs, washrooms, help desks, etc.
## Inspect unconnected nodes & delete any wrong edge with 1 tap!

const GRAPH_RES_PATH := "res://data/campus_graph.json"
const USER_SAVE_PATH := "user://campus_graph.json"
const MIN_DATA_VERSION := 3

var graph: GraphModel
var sampler := GpsSampler.new()
var _poll_timer: float = 0.0
var _active_tab: int = 0
var _selected_node_id: String = ""
var _pending_indoor_xy: Variant = null

# Shared chrome
var _toast_label: Label
var _stats_label: Label
var _tab_pages: Array[Control] = []
var _tab_buttons: Array[Button] = []

# Tab 0: Buildings & Floors
var _bld_id_edit: LineEdit
var _bld_name_edit: LineEdit
var _bld_code_edit: LineEdit
var _bld_cat_opt: OptionButton
var _fl_bld_opt: OptionButton
var _fl_num_spin: SpinBox
var _fl_label_edit: LineEdit
var _fl_plan_edit: LineEdit
var _buildings_list_box: VBoxContainer

# Tab 1: Capture Node
var _live_coord_lbl: Label
var _live_pc_lbl: Label
var _acc_lbl: Label
var _samples_lbl: Label
var _rec_btn: Button
var _lock_btn: Button
var _id_edit: LineEdit
var _label_edit: LineEdit
var _building_opt: OptionButton
var _floor_spin: SpinBox
var _type_opt: OptionButton
var _cat_opt: OptionButton
var _dest_check: CheckButton
var _indoor_check: CheckButton
var _heading_edit: LineEdit
var _pano_edit: LineEdit
var _desc_edit: LineEdit
var _lat_edit: LineEdit
var _lon_edit: LineEdit

# Tab 2: Map / Floorplan
var _map_canvas: MapCanvas
var _view_mode_opt: OptionButton
var _map_floor_opt: OptionButton
var _place_btn: Button
var _link_btn: Button
var _edge_kind_opt: OptionButton
var _map_sel_lbl: Label

# Tab 3: Edges & Unconnected Audit
var _edge_from_opt: OptionButton
var _edge_to_opt: OptionButton
var _edge_add_kind_opt: OptionButton
var _edge_acc_check: CheckButton
var _edge_bi_check: CheckButton
var _edge_yaw_edit: LineEdit
var _edge_tyaw_edit: LineEdit
var _edge_instr_edit: LineEdit
var _isolated_box: VBoxContainer
var _edges_list_box: VBoxContainer
var _nodes_list_box: VBoxContainer
var _search_edit: LineEdit
var _edges_summary_lbl: Label

# Tab 4: Export & Validate
var _val_output: RichTextLabel
var _export_path_edit: LineEdit
var _json_preview: TextEdit
var _shared_dir_edit: LineEdit


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = MapperTheme.build_theme()
	if OS.get_name() == "Android":
		OS.request_permissions()
	_load_initial_graph()
	_build_ui()
	_refresh_all()
	_show_tab(1) # Open right on Capture for fast field work


func _load_initial_graph() -> void:
	# Wipe stale pre-configured data saved by earlier builds (data_version < 3)
	if FileAccess.file_exists(USER_SAVE_PATH):
		var candidate := GraphModel.load_from_file(USER_SAVE_PATH)
		if candidate != null and int(candidate.data.get("data_version", 0)) >= MIN_DATA_VERSION:
			graph = candidate
		else:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(USER_SAVE_PATH))
	if graph == null and FileAccess.file_exists(GRAPH_RES_PATH):
		graph = GraphModel.load_from_file(GRAPH_RES_PATH)
	if graph == null:
		graph = GraphModel.new()


func _process(delta: float) -> void:
	_poll_timer += delta
	if _poll_timer >= 0.5:
		_poll_timer = 0.0
		_update_live_gps_ui(sampler.poll_fix())


func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = MapperTheme.BG_DARK
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var root_vbox := VBoxContainer.new()
	root_vbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root_vbox.add_theme_constant_override("separation", 0)
	add_child(root_vbox)

	# Header
	var header_panel := PanelContainer.new()
	header_panel.add_theme_stylebox_override("panel", MapperTheme.make_box(Color(0.07, 0.10, 0.15), MapperTheme.BORDER, 0, 1, 10))
	root_vbox.add_child(header_panel)
	var header_h := HBoxContainer.new()
	header_panel.add_child(header_h)
	var title_v := VBoxContainer.new()
	title_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_h.add_child(title_v)
	var title := Label.new()
	title.text = "Campus Mapper"
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", MapperTheme.ACCENT)
	title_v.add_child(title)
	_stats_label = Label.new()
	_stats_label.add_theme_font_size_override("font_size", 11)
	_stats_label.add_theme_color_override("font_color", MapperTheme.TEXT_DIM)
	title_v.add_child(_stats_label)

	var badge := Label.new()
	badge.text = "SIM" if sampler.use_simulator else "GNSS"
	badge.add_theme_font_size_override("font_size", 12)
	badge.add_theme_color_override("font_color", MapperTheme.WARN if sampler.use_simulator else MapperTheme.GOOD)
	header_h.add_child(badge)

	var body := Control.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_vbox.add_child(body)

	_tab_pages.append(_build_buildings_tab(body))
	_tab_pages.append(_build_capture_tab(body))
	_tab_pages.append(_build_map_tab(body))
	_tab_pages.append(_build_edges_tab(body))
	_tab_pages.append(_build_export_tab(body))

	_toast_label = Label.new()
	_toast_label.text = "Empty workspace — start mapping from scratch!"
	_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast_label.add_theme_font_size_override("font_size", 11)
	_toast_label.add_theme_color_override("font_color", MapperTheme.GOOD)
	_toast_label.custom_minimum_size.y = 22
	root_vbox.add_child(_toast_label)

	var nav_panel := PanelContainer.new()
	nav_panel.add_theme_stylebox_override("panel", MapperTheme.make_box(Color(0.07, 0.10, 0.15), MapperTheme.BORDER, 0, 1, 6))
	root_vbox.add_child(nav_panel)
	var nav_h := HBoxContainer.new()
	nav_h.add_theme_constant_override("separation", 4)
	nav_panel.add_child(nav_h)

	var names := ["Bldgs", "Capture", "Map", "Edges", "Export"]
	for i in names.size():
		var b := Button.new()
		b.text = names[i]
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size.y = 42
		b.pressed.connect(_show_tab.bind(i))
		nav_h.add_child(b)
		_tab_buttons.append(b)


func _make_scroll_vbox(parent: Control) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	parent.add_child(scroll)
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	scroll.add_child(margin)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	margin.add_child(vbox)
	return vbox


func _build_buildings_tab(parent: Control) -> Control:
	var vbox := _make_scroll_vbox(parent)

	var bcard := PanelContainer.new()
	vbox.add_child(bcard)
	var bv := VBoxContainer.new()
	bv.add_theme_constant_override("separation", 6)
	bcard.add_child(bv)
	_add_section_head(bv, "ADD / UPDATE BUILDING")
	_bld_id_edit = _add_labeled_input(bv, "Building ID", "e.g. cvr")
	_bld_name_edit = _add_labeled_input(bv, "Building Name", "e.g. C V Raman Center")
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	bv.add_child(row)
	_bld_code_edit = _add_labeled_input(row, "Short Code", "e.g. CVR", true)
	var cv := VBoxContainer.new()
	cv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(cv)
	var cl := Label.new()
	cl.text = "Category"
	cl.add_theme_font_size_override("font_size", 12)
	cv.add_child(cl)
	_bld_cat_opt = OptionButton.new()
	for c in ["Academic", "Admin", "Food", "Hostel", "Medical", "Sports", "Library", "Parking"]:
		_bld_cat_opt.add_item(c)
	cv.add_child(_bld_cat_opt)
	var add_b := Button.new()
	add_b.text = "Save Building (with G floor)"
	MapperTheme.make_accent_button(add_b, MapperTheme.GOOD)
	add_b.pressed.connect(_on_save_building)
	bv.add_child(add_b)

	var fcard := PanelContainer.new()
	vbox.add_child(fcard)
	var fv := VBoxContainer.new()
	fv.add_theme_constant_override("separation", 6)
	fcard.add_child(fv)
	_add_section_head(fv, "ADD FLOOR TO BUILDING")
	var fr := HBoxContainer.new()
	fr.add_theme_constant_override("separation", 8)
	fv.add_child(fr)
	_fl_bld_opt = OptionButton.new()
	_fl_bld_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fr.add_child(_fl_bld_opt)
	_fl_num_spin = SpinBox.new()
	_fl_num_spin.min_value = -3
	_fl_num_spin.max_value = 20
	_fl_num_spin.value = 1
	_fl_num_spin.custom_minimum_size.x = 90
	fr.add_child(_fl_num_spin)
	_fl_label_edit = _add_labeled_input(fv, "Floor Label (opt)", "e.g. 1F, B1, Terrace")
	_fl_plan_edit = _add_labeled_input(fv, "Floorplan File (opt)", "e.g. cvr/floor_0.jpg")
	var add_f := Button.new()
	add_f.text = "Add / Update Floor"
	MapperTheme.make_accent_button(add_f, MapperTheme.ACCENT)
	add_f.pressed.connect(_on_add_floor)
	fv.add_child(add_f)

	_add_section_head(vbox, "MAPPED BUILDINGS")
	_buildings_list_box = VBoxContainer.new()
	_buildings_list_box.add_theme_constant_override("separation", 6)
	vbox.add_child(_buildings_list_box)

	return vbox.get_parent().get_parent() as Control


func _build_capture_tab(parent: Control) -> Control:
	var vbox := _make_scroll_vbox(parent)

	var gps_card := PanelContainer.new()
	vbox.add_child(gps_card)
	var gv := VBoxContainer.new()
	gv.add_theme_constant_override("separation", 5)
	gps_card.add_child(gv)
	_add_section_head(gv, "LIVE GNSS & 11-DIGIT PLUS CODE (~2.8 × 3.5 m)")

	_live_pc_lbl = Label.new()
	_live_pc_lbl.text = "-------- + ---"
	_live_pc_lbl.add_theme_font_size_override("font_size", 22)
	_live_pc_lbl.add_theme_color_override("font_color", MapperTheme.ACCENT)
	gv.add_child(_live_pc_lbl)
	_live_coord_lbl = Label.new()
	_live_coord_lbl.add_theme_font_size_override("font_size", 12)
	gv.add_child(_live_coord_lbl)
	var sh := HBoxContainer.new()
	gv.add_child(sh)
	_acc_lbl = Label.new()
	_acc_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sh.add_child(_acc_lbl)
	_samples_lbl = Label.new()
	sh.add_child(_samples_lbl)

	var rec_row := HBoxContainer.new()
	rec_row.add_theme_constant_override("separation", 8)
	gv.add_child(rec_row)
	_rec_btn = Button.new()
	_rec_btn.text = "Start Averaging"
	_rec_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rec_btn.custom_minimum_size.y = 40
	MapperTheme.make_accent_button(_rec_btn, MapperTheme.ACCENT)
	_rec_btn.pressed.connect(_on_toggle_record)
	rec_row.add_child(_rec_btn)
	_lock_btn = Button.new()
	_lock_btn.text = "Use Live Fix"
	_lock_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lock_btn.custom_minimum_size.y = 40
	_lock_btn.pressed.connect(_on_lock_fix)
	rec_row.add_child(_lock_btn)

	var form_card := PanelContainer.new()
	vbox.add_child(form_card)
	var fv := VBoxContainer.new()
	fv.add_theme_constant_override("separation", 7)
	form_card.add_child(fv)
	_add_section_head(fv, "CAPTURE POINT (TURNS, STAIRS UP/DOWN, LIFT, DOORS, ROOMS)")

	_id_edit = _add_labeled_input(fv, "Unique Point ID", "e.g. cvr_f0_stairs_up_a")
	_label_edit = _add_labeled_input(fv, "Display Name", "e.g. Stairs A (Up to 1F)")

	var r_bf := HBoxContainer.new()
	r_bf.add_theme_constant_override("separation", 8)
	fv.add_child(r_bf)
	var bv := VBoxContainer.new()
	bv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r_bf.add_child(bv)
	var bl := Label.new()
	bl.text = "Building"
	bl.add_theme_font_size_override("font_size", 12)
	bv.add_child(bl)
	_building_opt = OptionButton.new()
	bv.add_child(_building_opt)

	var flv := VBoxContainer.new()
	flv.custom_minimum_size.x = 100
	r_bf.add_child(flv)
	var fll := Label.new()
	fll.text = "Floor (0=G)"
	fll.add_theme_font_size_override("font_size", 12)
	flv.add_child(fll)
	_floor_spin = SpinBox.new()
	_floor_spin.min_value = -3
	_floor_spin.max_value = 20
	flv.add_child(_floor_spin)

	var r_tc := HBoxContainer.new()
	r_tc.add_theme_constant_override("separation", 8)
	fv.add_child(r_tc)
	var tv := VBoxContainer.new()
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r_tc.add_child(tv)
	var tl := Label.new()
	tl.text = "Point Type"
	tl.add_theme_font_size_override("font_size", 12)
	tv.add_child(tl)
	_type_opt = OptionButton.new()
	for t in GraphValidator.VALID_TYPES:
		_type_opt.add_item(t)
	tv.add_child(_type_opt)

	var cv := VBoxContainer.new()
	cv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r_tc.add_child(cv)
	var cl := Label.new()
	cl.text = "Category"
	cl.add_theme_font_size_override("font_size", 12)
	cv.add_child(cl)
	_cat_opt = OptionButton.new()
	for c in ["Academic", "Admin", "Food", "Hostel", "Entrance", "Landmark", "Medical", "Utility", "Parking"]:
		_cat_opt.add_item(c)
	cv.add_child(_cat_opt)

	var r_ll := HBoxContainer.new()
	r_ll.add_theme_constant_override("separation", 8)
	fv.add_child(r_ll)
	_lat_edit = _add_labeled_input(r_ll, "Latitude", "22.292246", true)
	_lon_edit = _add_labeled_input(r_ll, "Longitude", "73.363148", true)

	var fh := HBoxContainer.new()
	fv.add_child(fh)
	_dest_check = CheckButton.new()
	_dest_check.text = "Searchable Dest"
	_dest_check.button_pressed = true
	_dest_check.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fh.add_child(_dest_check)
	_indoor_check = CheckButton.new()
	_indoor_check.text = "Indoor"
	fh.add_child(_indoor_check)

	var r_hp := HBoxContainer.new()
	r_hp.add_theme_constant_override("separation", 8)
	fv.add_child(r_hp)
	_heading_edit = _add_labeled_input(r_hp, "Yaw / Heading°", "0", true)
	_pano_edit = _add_labeled_input(r_hp, "360° Pano (opt)", "cvr_g/scene1.webp", true)
	_desc_edit = _add_labeled_input(fv, "Landmark Note", "e.g. Left of glass door before stairs")

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 8)
	fv.add_child(btn_row)
	var save_btn := Button.new()
	save_btn.text = "Save Point"
	save_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	save_btn.custom_minimum_size.y = 42
	MapperTheme.make_accent_button(save_btn, MapperTheme.GOOD)
	save_btn.pressed.connect(_on_save_node)
	btn_row.add_child(save_btn)
	var clear_btn := Button.new()
	clear_btn.text = "Clear"
	clear_btn.custom_minimum_size = Vector2(88, 42)
	clear_btn.pressed.connect(_on_clear_form)
	btn_row.add_child(clear_btn)

	return vbox.get_parent().get_parent() as Control


func _build_map_tab(parent: Control) -> Control:
	var vbox := VBoxContainer.new()
	vbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vbox.add_theme_constant_override("separation", 4)
	parent.add_child(vbox)

	var top_bar := PanelContainer.new()
	top_bar.add_theme_stylebox_override("panel", MapperTheme.make_box(MapperTheme.BG_PANEL, MapperTheme.BORDER, 0, 1, 6))
	vbox.add_child(top_bar)
	var th := HBoxContainer.new()
	th.add_theme_constant_override("separation", 6)
	top_bar.add_child(th)
	_view_mode_opt = OptionButton.new()
	_view_mode_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_view_mode_opt.item_selected.connect(_on_map_view_changed)
	th.add_child(_view_mode_opt)
	_map_floor_opt = OptionButton.new()
	_map_floor_opt.custom_minimum_size.x = 76
	_map_floor_opt.item_selected.connect(_on_map_floor_changed)
	th.add_child(_map_floor_opt)
	var fit_btn := Button.new()
	fit_btn.text = "Fit"
	fit_btn.pressed.connect(func() -> void: _map_canvas.fit_view())
	th.add_child(fit_btn)

	_map_canvas = MapCanvas.new()
	_map_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_map_canvas.node_selected.connect(_on_canvas_node_selected)
	_map_canvas.edge_link_requested.connect(_on_canvas_edge_link)
	_map_canvas.place_node_requested.connect(_on_canvas_place_node)
	vbox.add_child(_map_canvas)

	var bottom_bar := PanelContainer.new()
	bottom_bar.add_theme_stylebox_override("panel", MapperTheme.make_box(MapperTheme.BG_PANEL, MapperTheme.BORDER, 0, 1, 6))
	vbox.add_child(bottom_bar)
	var bv := VBoxContainer.new()
	bv.add_theme_constant_override("separation", 5)
	bottom_bar.add_child(bv)
	_map_sel_lbl = Label.new()
	_map_sel_lbl.text = "Selected: none"
	_map_sel_lbl.add_theme_font_size_override("font_size", 11)
	_map_sel_lbl.add_theme_color_override("font_color", MapperTheme.TEXT_DIM)
	bv.add_child(_map_sel_lbl)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 5)
	bv.add_child(actions)
	_place_btn = Button.new()
	_place_btn.text = "Place"
	_place_btn.toggle_mode = true
	_place_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_place_btn.toggled.connect(func(on: bool) -> void:
		_map_canvas.place_mode = on
		if on:
			_link_btn.button_pressed = false
		_map_canvas.queue_redraw()
	)
	actions.add_child(_place_btn)
	_link_btn = Button.new()
	_link_btn.text = "Link"
	_link_btn.toggle_mode = true
	_link_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_link_btn.toggled.connect(func(on: bool) -> void:
		_map_canvas.link_mode = on
		if on:
			_place_btn.button_pressed = false
		_map_canvas.queue_redraw()
	)
	actions.add_child(_link_btn)
	_edge_kind_opt = OptionButton.new()
	for k in GraphValidator.VALID_EDGE_KINDS:
		_edge_kind_opt.add_item(k)
	actions.add_child(_edge_kind_opt)
	var edit_btn := Button.new()
	edit_btn.text = "Edit"
	edit_btn.pressed.connect(func() -> void:
		if not _selected_node_id.is_empty():
			_populate_form(_selected_node_id)
			_show_tab(1)
	)
	actions.add_child(edit_btn)
	return vbox


func _build_edges_tab(parent: Control) -> Control:
	var vbox := _make_scroll_vbox(parent)

	# Connect Edge Card
	var ec := PanelContainer.new()
	vbox.add_child(ec)
	var ev := VBoxContainer.new()
	ev.add_theme_constant_override("separation", 6)
	ec.add_child(ev)
	_add_section_head(ev, "CONNECT TWO POINTS (WALK / TURN / STAIRS UP-DOWN / LIFT)")
	var r1 := HBoxContainer.new()
	r1.add_theme_constant_override("separation", 6)
	ev.add_child(r1)
	_edge_from_opt = OptionButton.new()
	_edge_from_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r1.add_child(_edge_from_opt)
	_edge_to_opt = OptionButton.new()
	_edge_to_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r1.add_child(_edge_to_opt)

	var r2 := HBoxContainer.new()
	r2.add_theme_constant_override("separation", 6)
	ev.add_child(r2)
	_edge_add_kind_opt = OptionButton.new()
	for k in GraphValidator.VALID_EDGE_KINDS:
		_edge_add_kind_opt.add_item(k)
	r2.add_child(_edge_add_kind_opt)
	_edge_acc_check = CheckButton.new()
	_edge_acc_check.text = "Accessible"
	_edge_acc_check.button_pressed = true
	r2.add_child(_edge_acc_check)
	_edge_bi_check = CheckButton.new()
	_edge_bi_check.text = "2-Way"
	_edge_bi_check.button_pressed = true
	r2.add_child(_edge_bi_check)

	var r3 := HBoxContainer.new()
	r3.add_theme_constant_override("separation", 6)
	ev.add_child(r3)
	_edge_yaw_edit = _add_labeled_input(r3, "From Yaw°", "opt", true)
	_edge_tyaw_edit = _add_labeled_input(r3, "Target Yaw°", "opt", true)
	_edge_instr_edit = _add_labeled_input(ev, "Step Instruction (opt)", "e.g. Take stairs up to 1F")

	var conn_btn := Button.new()
	conn_btn.text = "Connect Edge"
	MapperTheme.make_accent_button(conn_btn, MapperTheme.ACCENT)
	conn_btn.pressed.connect(_on_manual_connect_edge)
	ev.add_child(conn_btn)

	# Unconnected / Isolated audit
	_add_section_head(vbox, "NOT CONNECTED YET (0 EDGES)")
	_isolated_box = VBoxContainer.new()
	_isolated_box.add_theme_constant_override("separation", 4)
	vbox.add_child(_isolated_box)

	# All connected edges with 1-tap Delete!
	_edges_summary_lbl = Label.new()
	_edges_summary_lbl.add_theme_font_size_override("font_size", 11)
	_edges_summary_lbl.add_theme_color_override("font_color", MapperTheme.TEXT_DIM)
	vbox.add_child(_edges_summary_lbl)
	_edges_list_box = VBoxContainer.new()
	_edges_list_box.add_theme_constant_override("separation", 4)
	vbox.add_child(_edges_list_box)

	# Searchable Nodes List
	_add_section_head(vbox, "ALL POINTS")
	_search_edit = LineEdit.new()
	_search_edit.placeholder_text = "Filter points..."
	_search_edit.text_changed.connect(func(_t: String) -> void: _rebuild_nodes_list())
	vbox.add_child(_search_edit)
	_nodes_list_box = VBoxContainer.new()
	_nodes_list_box.add_theme_constant_override("separation", 4)
	vbox.add_child(_nodes_list_box)

	return vbox.get_parent().get_parent() as Control


func _build_export_tab(parent: Control) -> Control:
	var vbox := _make_scroll_vbox(parent)

	var val_card := PanelContainer.new()
	vbox.add_child(val_card)
	var vv := VBoxContainer.new()
	vv.add_theme_constant_override("separation", 6)
	val_card.add_child(vv)
	_add_section_head(vv, "GRAPH VALIDATION")
	var val_btn := Button.new()
	val_btn.text = "Validate Integrity"
	val_btn.pressed.connect(_run_validation)
	vv.add_child(val_btn)
	_val_output = RichTextLabel.new()
	_val_output.fit_content = true
	_val_output.custom_minimum_size.y = 84
	_val_output.bbcode_enabled = true
	vv.add_child(_val_output)

	var exp_card := PanelContainer.new()
	vbox.add_child(exp_card)
	var ev := VBoxContainer.new()
	ev.add_theme_constant_override("separation", 8)
	exp_card.add_child(ev)
	_add_section_head(ev, "EXPORT TO NAVIGATOR")
	_export_path_edit = _add_labeled_input(ev, "Save Path", USER_SAVE_PATH)
	_export_path_edit.text = USER_SAVE_PATH
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	ev.add_child(row)
	var save_user_btn := Button.new()
	save_user_btn.text = "Save JSON"
	save_user_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	save_user_btn.custom_minimum_size.y = 42
	MapperTheme.make_accent_button(save_user_btn, MapperTheme.GOOD)
	save_user_btn.pressed.connect(_on_export_json)
	row.add_child(save_user_btn)
	var copy_btn := Button.new()
	copy_btn.text = "Copy JSON"
	copy_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	copy_btn.custom_minimum_size.y = 42
	copy_btn.pressed.connect(func() -> void:
		DisplayServer.clipboard_set(graph.to_json_string())
		_toast("Copied campus_graph.json to clipboard!", MapperTheme.ACCENT)
	)
	row.add_child(copy_btn)

	var dl_row := HBoxContainer.new()
	dl_row.add_theme_constant_override("separation", 8)
	ev.add_child(dl_row)
	var dl_btn := Button.new()
	dl_btn.text = "Export to Downloads"
	dl_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dl_btn.custom_minimum_size.y = 42
	MapperTheme.make_accent_button(dl_btn, MapperTheme.ACCENT)
	dl_btn.pressed.connect(_on_export_downloads)
	dl_row.add_child(dl_btn)
	var share_btn := Button.new()
	share_btn.text = "Share JSON"
	share_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	share_btn.custom_minimum_size.y = 42
	share_btn.pressed.connect(_on_share_json)
	dl_row.add_child(share_btn)

	_shared_dir_edit = _add_labeled_input(ev, "Shared JSON (Desktop)", "/home/mbg/Projects/Godot/campus-shared/data/campus_graph.json")
	_shared_dir_edit.text = "/home/mbg/Projects/Godot/campus-shared/data/campus_graph.json"
	var write_shared_btn := Button.new()
	write_shared_btn.text = "Export to campus-shared (Desktop)"
	write_shared_btn.pressed.connect(_on_export_shared)
	ev.add_child(write_shared_btn)

	var wipe_btn := Button.new()
	wipe_btn.text = "Start Fresh (Clear All Data)"
	wipe_btn.pressed.connect(func() -> void:
		graph = GraphModel.new()
		if FileAccess.file_exists(USER_SAVE_PATH):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(USER_SAVE_PATH))
		_selected_node_id = ""
		_refresh_all()
		_toast("Cleared all buildings, points, and edges.", MapperTheme.WARN)
	)
	ev.add_child(wipe_btn)

	_json_preview = TextEdit.new()
	_json_preview.editable = false
	_json_preview.custom_minimum_size.y = 200
	vbox.add_child(_json_preview)
	return vbox.get_parent().get_parent() as Control


func _add_section_head(parent: Control, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 11)
	l.add_theme_color_override("font_color", MapperTheme.TEXT_DIM)
	parent.add_child(l)


func _add_labeled_input(parent: Control, label_text: String, placeholder: String, expand: bool = false) -> LineEdit:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	if expand:
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var l := Label.new()
	l.text = label_text
	l.add_theme_font_size_override("font_size", 11)
	l.add_theme_color_override("font_color", MapperTheme.TEXT_DIM)
	v.add_child(l)
	var le := LineEdit.new()
	le.placeholder_text = placeholder
	v.add_child(le)
	parent.add_child(v)
	return le


func _show_tab(idx: int) -> void:
	_active_tab = idx
	for i in _tab_pages.size():
		_tab_pages[i].visible = (i == idx)
	for i in _tab_buttons.size():
		var b := _tab_buttons[i]
		if i == idx:
			MapperTheme.make_accent_button(b, MapperTheme.ACCENT)
		else:
			b.remove_theme_stylebox_override("normal")
			b.remove_theme_stylebox_override("hover")
			b.remove_theme_stylebox_override("pressed")
			b.remove_theme_color_override("font_color")
			b.remove_theme_color_override("font_hover_color")
			b.remove_theme_color_override("font_pressed_color")
	if idx == 2:
		_map_canvas.queue_redraw()
	elif idx == 4:
		_json_preview.text = graph.to_json_string().left(6000)
		_run_validation()


func _refresh_all() -> void:
	var iso := graph.get_isolated_nodes().size()
	_stats_label.text = "%d bldgs • %d pts • %d edges • %d unlinked" % [
		graph.get_buildings().size(),
		graph.get_nodes().size(),
		graph.get_edges().size(),
		iso
	]
	_building_opt.clear()
	_building_opt.add_item("campus")
	_fl_bld_opt.clear()
	for b: Dictionary in graph.get_buildings():
		var bid := str(b["id"])
		_building_opt.add_item(bid)
		_fl_bld_opt.add_item(bid)

	_view_mode_opt.clear()
	_view_mode_opt.add_item("Outdoor Campus")
	_view_mode_opt.set_item_metadata(0, {"mode": "campus", "bid": "campus"})
	for b: Dictionary in graph.get_buildings():
		var idx := _view_mode_opt.item_count
		_view_mode_opt.add_item(str(b.get("name", b["id"])))
		_view_mode_opt.set_item_metadata(idx, {"mode": "building", "bid": str(b["id"])})

	_rebuild_buildings_list()
	_map_canvas.configure(graph)
	_on_map_view_changed(maxi(0, _view_mode_opt.selected))
	_rebuild_edge_dropdowns()
	_rebuild_isolated_list()
	_rebuild_edges_list()
	_rebuild_nodes_list()
	if _json_preview != null:
		_json_preview.text = graph.to_json_string().left(6000)


func _on_save_building() -> void:
	var bid := _bld_id_edit.text.strip_edges().to_lower().replace(" ", "_")
	var bname := _bld_name_edit.text.strip_edges()
	if bid.is_empty() or bname.is_empty():
		_toast("Building ID and Name required.", MapperTheme.DANGER)
		return
	var existing := graph.get_building(bid)
	var floors: Array = existing.get("floors", [{"floor": 0, "label": "G", "floorplan_file": null, "plan_width_m": 40.0, "plan_height_m": 30.0}])
	graph.add_or_update_building({
		"id": bid,
		"name": bname,
		"short_code": _bld_code_edit.text.strip_edges().to_upper() if not _bld_code_edit.text.strip_edges().is_empty() else bid.left(4).to_upper(),
		"category": _bld_cat_opt.get_item_text(_bld_cat_opt.selected),
		"center_lat": float(existing.get("center_lat", sampler.latest_fix.get("lat", 22.2895))),
		"center_lon": float(existing.get("center_lon", sampler.latest_fix.get("lon", 73.3635))),
		"floors": floors
	})
	graph.save_to_file(USER_SAVE_PATH)
	_refresh_all()
	_toast("Saved building '%s'" % bname, MapperTheme.GOOD)


func _on_add_floor() -> void:
	if _fl_bld_opt.item_count == 0:
		_toast("Add a building first.", MapperTheme.DANGER)
		return
	var bid := _fl_bld_opt.get_item_text(_fl_bld_opt.selected)
	var fl := int(_fl_num_spin.value)
	var lbl := _fl_label_edit.text.strip_edges()
	var plan := _fl_plan_edit.text.strip_edges()
	graph.add_floor_to_building(bid, fl, lbl, plan if not plan.is_empty() else null)
	graph.save_to_file(USER_SAVE_PATH)
	_refresh_all()
	_toast("Saved floor %s on %s" % [GeoMath.format_floor(fl), bid], MapperTheme.GOOD)


func _rebuild_buildings_list() -> void:
	for c in _buildings_list_box.get_children():
		c.queue_free()
	var blds := graph.get_buildings()
	if blds.is_empty():
		var empty := Label.new()
		empty.text = "No buildings yet. Add one above."
		empty.add_theme_color_override("font_color", MapperTheme.TEXT_DIM)
		_buildings_list_box.add_child(empty)
		return
	for b: Dictionary in blds:
		var bid := str(b["id"])
		var fl_names: Array[String] = []
		for f: Dictionary in b.get("floors", []):
			fl_names.append(str(f.get("label", GeoMath.format_floor(int(f.get("floor", 0))))))
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", MapperTheme.make_box(MapperTheme.BG_CARD, MapperTheme.BORDER, 8, 1, 8))
		var h := HBoxContainer.new()
		card.add_child(h)
		var lbl := Label.new()
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.text = "%s (%s) — Floors: %s" % [str(b.get("name", bid)), bid, ", ".join(fl_names)]
		lbl.add_theme_font_size_override("font_size", 13)
		h.add_child(lbl)
		var del := Button.new()
		del.text = "Del"
		del.pressed.connect(func() -> void:
			graph.remove_building(bid)
			graph.save_to_file(USER_SAVE_PATH)
			_refresh_all()
		)
		h.add_child(del)
		_buildings_list_box.add_child(card)


func _on_map_view_changed(idx: int) -> void:
	if idx < 0 or idx >= _view_mode_opt.item_count:
		return
	var meta: Dictionary = _view_mode_opt.get_item_metadata(idx)
	var m := str(meta["mode"])
	var bid := str(meta["bid"])
	_map_floor_opt.clear()
	if m == "campus":
		_map_floor_opt.add_item("G")
		_map_floor_opt.set_item_metadata(0, 0)
		_map_floor_opt.disabled = true
		_map_canvas.set_view("campus", "campus", 0)
	else:
		_map_floor_opt.disabled = false
		var b := graph.get_building(bid)
		for f: Dictionary in b.get("floors", []):
			var fi := _map_floor_opt.item_count
			_map_floor_opt.add_item(str(f.get("label", GeoMath.format_floor(int(f.get("floor", 0))))))
			_map_floor_opt.set_item_metadata(fi, int(f.get("floor", 0)))
		var first_fl := int(_map_floor_opt.get_item_metadata(0)) if _map_floor_opt.item_count > 0 else 0
		_map_canvas.set_view("building", bid, first_fl)


func _on_map_floor_changed(idx: int) -> void:
	if idx < 0 or _view_mode_opt.selected < 0:
		return
	var meta: Dictionary = _view_mode_opt.get_item_metadata(_view_mode_opt.selected)
	var fl := int(_map_floor_opt.get_item_metadata(idx))
	_map_canvas.set_view(str(meta["mode"]), str(meta["bid"]), fl)


func _update_live_gps_ui(fix: Dictionary) -> void:
	if sampler.is_recording and bool(sampler.last_average.get("valid", false)):
		var avg := sampler.last_average
		_live_pc_lbl.text = str(avg["plus_code"])
		_live_coord_lbl.text = "Avg Lat: %.6f  Lon: %.6f" % [float(avg["lat"]), float(avg["lon"])]
		var acc := float(avg["accuracy_m"])
		_acc_lbl.text = "Est Acc: ±%.1f m (%d/%d)" % [acc, int(avg["kept_count"]), int(avg["sample_count"])]
		_acc_lbl.add_theme_color_override("font_color", MapperTheme.GOOD if acc <= 4.0 else MapperTheme.WARN)
		_samples_lbl.text = "Spread: %.1f m" % float(avg["spread_m"])
	else:
		var src := str(fix.get("source", "GNSS"))
		if src == "WAIT_GPS":
			_live_pc_lbl.text = "Searching GNSS..."
			_live_coord_lbl.text = "Go outdoors / allow Fine Location"
			_acc_lbl.text = "Waiting for satellite fix..."
			_acc_lbl.add_theme_color_override("font_color", MapperTheme.WARN)
			_samples_lbl.text = "Samples: %d" % sampler.samples.size()
			return
		var lat := float(fix.get("lat", 0.0))
		var lon := float(fix.get("lon", 0.0))
		var acc := float(fix.get("accuracy_m", 99.0))
		_live_pc_lbl.text = PlusCode.encode(lat, lon, 11)
		_live_coord_lbl.text = "Lat: %.6f  Lon: %.6f (%s)" % [lat, lon, src]
		_acc_lbl.text = "Live Acc: ±%.1f m" % acc
		_acc_lbl.add_theme_color_override("font_color", MapperTheme.GOOD if acc <= 4.0 else MapperTheme.WARN)
		_samples_lbl.text = "Samples: %d" % sampler.samples.size()


func _on_toggle_record() -> void:
	if not sampler.is_recording:
		sampler.start_recording()
		_rec_btn.text = "Stop & Lock Avg"
		MapperTheme.make_accent_button(_rec_btn, MapperTheme.WARN)
	else:
		var avg := sampler.stop_recording()
		_rec_btn.text = "Start Averaging"
		MapperTheme.make_accent_button(_rec_btn, MapperTheme.ACCENT)
		if bool(avg.get("valid", false)):
			_lat_edit.text = "%.6f" % float(avg["lat"])
			_lon_edit.text = "%.6f" % float(avg["lon"])
			_toast("Locked %s (±%.1f m)" % [str(avg["plus_code"]), float(avg["accuracy_m"])], MapperTheme.GOOD)


func _on_lock_fix() -> void:
	var fix := sampler.latest_fix
	if fix.is_empty():
		return
	_lat_edit.text = "%.6f" % float(fix["lat"])
	_lon_edit.text = "%.6f" % float(fix["lon"])


func _on_save_node() -> void:
	var nid := _id_edit.text.strip_edges().to_lower().replace(" ", "_")
	var lbl := _label_edit.text.strip_edges()
	if nid.is_empty() or lbl.is_empty():
		_toast("Unique ID and Display Name required.", MapperTheme.DANGER)
		return
	if _lat_edit.text.is_empty() or _lon_edit.text.is_empty():
		_toast("Capture or enter Latitude and Longitude.", MapperTheme.DANGER)
		return
	var lat := float(_lat_edit.text)
	var lon := float(_lon_edit.text)
	var pc := PlusCode.encode(lat, lon, 11)
	var existing := graph.get_node(nid)
	var pano_txt := _pano_edit.text.strip_edges()
	var yaw_val := float(_heading_edit.text) if not _heading_edit.text.strip_edges().is_empty() else 0.0
	var node := {
		"id": nid,
		"label": lbl,
		"building_id": _building_opt.get_item_text(_building_opt.selected),
		"floor": int(_floor_spin.value),
		"node_type": _type_opt.get_item_text(_type_opt.selected),
		"lat": snappedf(lat, 0.000001),
		"lon": snappedf(lon, 0.000001),
		"plus_code": pc,
		"altitude_m": existing.get("altitude_m", null),
		"accuracy_m": snappedf(float(sampler.last_average.get("accuracy_m", sampler.latest_fix.get("accuracy_m", 0.0))), 0.1),
		"indoor_xy": _pending_indoor_xy if _pending_indoor_xy != null else existing.get("indoor_xy", null),
		"category": _cat_opt.get_item_text(_cat_opt.selected),
		"description": _desc_edit.text.strip_edges(),
		"is_destination": _dest_check.button_pressed,
		"is_indoor": _indoor_check.button_pressed,
		"verified": true,
		"pano_file": pano_txt if not pano_txt.is_empty() else null,
		"pano_yaw_offset": yaw_val
	}
	graph.add_or_update_node(node)
	graph.save_to_file(USER_SAVE_PATH)
	_selected_node_id = nid
	_pending_indoor_xy = null
	_refresh_all()
	_toast("Saved '%s' (%s • %s)" % [lbl, GeoMath.format_floor(int(node["floor"])), pc], MapperTheme.GOOD)


func _on_clear_form() -> void:
	for le: LineEdit in [_id_edit, _label_edit, _lat_edit, _lon_edit, _pano_edit, _desc_edit, _heading_edit]:
		le.text = ""
	_pending_indoor_xy = null


func _populate_form(nid: String) -> void:
	var n := graph.get_node(nid)
	if n.is_empty():
		return
	_id_edit.text = nid
	_label_edit.text = str(n.get("label", ""))
	_lat_edit.text = "%.6f" % float(n["lat"])
	_lon_edit.text = "%.6f" % float(n["lon"])
	_floor_spin.value = int(n.get("floor", 0))
	_dest_check.button_pressed = bool(n.get("is_destination", false))
	_indoor_check.button_pressed = bool(n.get("is_indoor", false))
	_heading_edit.text = str(n.get("pano_yaw_offset", 0.0))
	_pano_edit.text = "" if n.get("pano_file", null) == null else str(n["pano_file"])
	_desc_edit.text = str(n.get("description", ""))
	_pending_indoor_xy = n.get("indoor_xy", null)
	_select_option_text(_building_opt, str(n.get("building_id", "campus")))
	_select_option_text(_type_opt, str(n.get("node_type", "junction")))
	_select_option_text(_cat_opt, str(n.get("category", "Academic")))


func _select_option_text(opt: OptionButton, target: String) -> void:
	for i in opt.item_count:
		if opt.get_item_text(i) == target:
			opt.select(i)
			return


func _on_canvas_node_selected(nid: String) -> void:
	_selected_node_id = nid
	var n := graph.get_node(nid)
	if n.is_empty():
		return
	var link_cnt := graph.get_neighbors(nid).size()
	_map_sel_lbl.text = "%s (%s • %s • %d edges%s)" % [
		str(n.get("label", nid)), GeoMath.format_floor(int(n.get("floor", 0))),
		str(n.get("node_type", "")), link_cnt,
		" — UNLINKED!" if link_cnt == 0 else ""
	]


func _on_canvas_edge_link(from_id: String, to_id: String) -> void:
	var kind := _edge_kind_opt.get_item_text(_edge_kind_opt.selected)
	var acc := not (kind in ["stair", "stairs_up", "stairs_down"])
	graph.add_edge(from_id, to_id, kind, acc, true)
	graph.save_to_file(USER_SAVE_PATH)
	_selected_node_id = to_id
	_map_canvas.selected_id = to_id
	_refresh_all()
	_toast("Linked %s <-> %s (%s)" % [from_id, to_id, kind], MapperTheme.GOOD)


func _on_canvas_place_node(lat: float, lon: float, indoor_xy: Variant) -> void:
	_on_clear_form()
	_lat_edit.text = "%.6f" % lat
	_lon_edit.text = "%.6f" % lon
	_pending_indoor_xy = indoor_xy
	if _map_canvas.mode == "building":
		_select_option_text(_building_opt, _map_canvas.building_id)
		_floor_spin.value = _map_canvas.floor_num
		_indoor_check.button_pressed = true
	else:
		_select_option_text(_building_opt, "campus")
		_floor_spin.value = 0
		_indoor_check.button_pressed = false
	_place_btn.button_pressed = false
	_show_tab(1)
	_toast("Coordinates filled — choose type, enter ID/Name, and Save", MapperTheme.ACCENT)


func _rebuild_edge_dropdowns() -> void:
	_edge_from_opt.clear()
	_edge_to_opt.clear()
	for n: Dictionary in graph.get_nodes():
		var nid := str(n["id"])
		var label := "[%s] %s" % [GeoMath.format_floor(int(n.get("floor", 0))), str(n.get("label", nid)).left(18)]
		var idx := _edge_from_opt.item_count
		_edge_from_opt.add_item(label)
		_edge_from_opt.set_item_metadata(idx, nid)
		_edge_to_opt.add_item(label)
		_edge_to_opt.set_item_metadata(idx, nid)


func _rebuild_isolated_list() -> void:
	for c in _isolated_box.get_children():
		c.queue_free()
	var iso := graph.get_isolated_nodes()
	if iso.is_empty():
		var ok_l := Label.new()
		ok_l.text = "All points connected." if not graph.get_nodes().is_empty() else "No points captured yet."
		ok_l.add_theme_font_size_override("font_size", 12)
		ok_l.add_theme_color_override("font_color", MapperTheme.GOOD if not graph.get_nodes().is_empty() else MapperTheme.TEXT_DIM)
		_isolated_box.add_child(ok_l)
		return
	for n: Dictionary in iso:
		var nid := str(n["id"])
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", MapperTheme.make_box(Color(0.22, 0.08, 0.08), MapperTheme.DANGER, 8, 1, 6))
		var h := HBoxContainer.new()
		card.add_child(h)
		var l := Label.new()
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.text = "[%s] %s (%s)" % [GeoMath.format_floor(int(n.get("floor", 0))), str(n.get("label", nid)), str(n.get("node_type", ""))]
		l.add_theme_font_size_override("font_size", 12)
		h.add_child(l)
		var pick := Button.new()
		pick.text = "Set From"
		pick.pressed.connect(func() -> void:
			for i in _edge_from_opt.item_count:
				if str(_edge_from_opt.get_item_metadata(i)) == nid:
					_edge_from_opt.select(i)
					break
		)
		h.add_child(pick)
		_isolated_box.add_child(card)


func _rebuild_edges_list() -> void:
	for c in _edges_list_box.get_children():
		c.queue_free()
	var edges := graph.get_edges()
	_edges_summary_lbl.text = "CONNECTED EDGES (%d) — TAP DEL TO REMOVE FALSE LINK" % edges.size()
	if edges.is_empty():
		var none_l := Label.new()
		none_l.text = "No edges connected yet."
		none_l.add_theme_font_size_override("font_size", 12)
		none_l.add_theme_color_override("font_color", MapperTheme.TEXT_DIM)
		_edges_list_box.add_child(none_l)
		return
	for i in edges.size():
		var e: Dictionary = edges[i]
		var a := str(e.get("from", ""))
		var b := str(e.get("to", ""))
		var kind := str(e.get("kind", "walk"))
		var arrow := "↔" if bool(e.get("bidirectional", true)) else "→"
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", MapperTheme.make_box(MapperTheme.BG_CARD, MapperTheme.BORDER, 8, 1, 6))
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 6)
		card.add_child(h)
		var l := Label.new()
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.text = "%s %s %s\n%s • %.1f m" % [a, arrow, b, kind, float(e.get("weight_m", 0.0))]
		l.add_theme_font_size_override("font_size", 12)
		h.add_child(l)
		var del := Button.new()
		del.text = "Del"
		MapperTheme.make_accent_button(del, MapperTheme.DANGER)
		var del_idx := i
		del.pressed.connect(func() -> void:
			graph.remove_edge_at_index(del_idx)
			graph.save_to_file(USER_SAVE_PATH)
			_refresh_all()
			_toast("Deleted edge %s %s %s" % [a, arrow, b], MapperTheme.WARN)
		)
		h.add_child(del)
		_edges_list_box.add_child(card)


func _rebuild_nodes_list() -> void:
	for c in _nodes_list_box.get_children():
		c.queue_free()
	var q := _search_edit.text.strip_edges().to_lower()
	for n: Dictionary in graph.get_nodes():
		var nid := str(n["id"])
		var hay := "%s %s %s %s" % [nid, str(n.get("label", "")), str(n.get("node_type", "")), str(n.get("plus_code", ""))]
		if not q.is_empty() and not hay.to_lower().contains(q):
			continue
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", MapperTheme.make_box(MapperTheme.BG_CARD, MapperTheme.BORDER, 8, 1, 6))
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 6)
		card.add_child(h)
		var v := VBoxContainer.new()
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(v)
		var t := Label.new()
		t.text = "[%s] %s (%s)" % [GeoMath.format_floor(int(n.get("floor", 0))), str(n.get("label", nid)), str(n.get("node_type", ""))]
		t.add_theme_font_size_override("font_size", 13)
		v.add_child(t)
		var sub := Label.new()
		sub.text = "%s • %d edges" % [str(n.get("plus_code", "")), graph.get_neighbors(nid).size()]
		sub.add_theme_font_size_override("font_size", 11)
		sub.add_theme_color_override("font_color", MapperTheme.TEXT_DIM)
		v.add_child(sub)
		var eb := Button.new()
		eb.text = "Edit"
		eb.pressed.connect(func() -> void:
			_populate_form(nid)
			_show_tab(1)
		)
		h.add_child(eb)
		var db := Button.new()
		db.text = "Del"
		db.pressed.connect(func() -> void:
			graph.remove_node(nid)
			graph.save_to_file(USER_SAVE_PATH)
			_refresh_all()
			_toast("Deleted node %s" % nid, MapperTheme.WARN)
		)
		h.add_child(db)
		_nodes_list_box.add_child(card)


func _on_manual_connect_edge() -> void:
	if _edge_from_opt.item_count < 2:
		_toast("Capture at least 2 points first.", MapperTheme.DANGER)
		return
	var a := str(_edge_from_opt.get_item_metadata(_edge_from_opt.selected))
	var b := str(_edge_to_opt.get_item_metadata(_edge_to_opt.selected))
	if a == b:
		_toast("Pick two different points.", MapperTheme.DANGER)
		return
	var kind := _edge_add_kind_opt.get_item_text(_edge_add_kind_opt.selected)
	graph.add_edge(a, b, kind, _edge_acc_check.button_pressed, _edge_bi_check.button_pressed, -1.0, _edge_instr_edit.text.strip_edges())
	# Optionally attach yaw/targetYaw to the freshly added edge
	var edges_arr: Array = graph.data.get("edges", [])
	if not _edge_yaw_edit.text.strip_edges().is_empty() and not edges_arr.is_empty():
		var last_e: Dictionary = edges_arr[edges_arr.size() - 1]
		last_e["yaw_deg"] = float(_edge_yaw_edit.text)
		last_e["target_yaw_deg"] = float(_edge_tyaw_edit.text) if not _edge_tyaw_edit.text.strip_edges().is_empty() else float(_edge_yaw_edit.text)
		graph.data["edges"] = edges_arr
		graph.rebuild_index()
	graph.save_to_file(USER_SAVE_PATH)
	_refresh_all()
	_toast("Connected %s -> %s (%s)" % [a, b, kind], MapperTheme.GOOD)


func _run_validation() -> void:
	var res := GraphValidator.validate(graph, "res://assets")
	var lines: Array[String] = []
	if bool(res["ok"]):
		lines.append("[color=#22c55e]PASS[/color] — %d buildings, %d points, %d edges" % [int(res["building_count"]), int(res["node_count"]), int(res["edge_count"])])
	else:
		lines.append("[color=#ef4444]FAILED[/color] — %d error(s)" % (res["errors"] as Array).size())
	for e in res["errors"]:
		lines.append("[color=#ef4444]• ERROR:[/color] %s" % str(e))
	for w in res["warnings"]:
		lines.append("[color=#f59e0b]• WARN:[/color] %s" % str(w))
	_val_output.text = "\n".join(lines)


func _on_export_json() -> void:
	var target := _export_path_edit.text.strip_edges()
	if target.is_empty():
		target = USER_SAVE_PATH
	var err := graph.save_to_file(target)
	_toast("Exported to %s" % target if err == OK else "Export failed (%d)" % err, MapperTheme.GOOD if err == OK else MapperTheme.DANGER)


func _on_export_downloads() -> void:
	var res := sampler.save_to_downloads("campus_graph.json", graph.to_json_string())
	if res.begins_with("OK:"):
		_toast("Saved to %s" % res.substr(3), MapperTheme.GOOD)
	else:
		_toast("Downloads save: %s (use Save JSON on desktop)" % res, MapperTheme.WARN)


func _on_share_json() -> void:
	if sampler.share_json("campus_graph.json", graph.to_json_string(), "Share Campus Map JSON"):
		_toast("Opening Share sheet...", MapperTheme.ACCENT)
	else:
		DisplayServer.clipboard_set(graph.to_json_string())
		_toast("Copied JSON to clipboard (Share is Android-only)", MapperTheme.ACCENT)


func _on_export_shared() -> void:
	if OS.get_name() == "Android":
		_toast("Use Save JSON or Copy JSON on Android.", MapperTheme.WARN)
		return
	var target := _shared_dir_edit.text.strip_edges()
	var err := graph.save_to_file(target)
	_toast("Saved to campus-shared!" if err == OK else "Save failed (%d)" % err, MapperTheme.GOOD if err == OK else MapperTheme.DANGER)


func _toast(msg: String, color: Color = MapperTheme.GOOD) -> void:
	_toast_label.text = msg
	_toast_label.add_theme_color_override("font_color", color)
