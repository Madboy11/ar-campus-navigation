extends Control

## Campus Mapper — Zero-cost field capture, 11-digit Plus Code logger,
## building floor-plan editor, 360° panorama path linker, and JSON exporter.

const GRAPH_RES_PATH := "res://data/campus_graph.json"
const USER_SAVE_PATH := "user://campus_graph.json"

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

# Tab 0: Capture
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
var _pano_edit: LineEdit
var _desc_edit: LineEdit
var _lat_edit: LineEdit
var _lon_edit: LineEdit

# Tab 1: Map / Floorplan
var _map_canvas: MapCanvas
var _view_mode_opt: OptionButton
var _map_floor_opt: OptionButton
var _place_btn: Button
var _link_btn: Button
var _edge_kind_opt: OptionButton
var _map_sel_lbl: Label

# Tab 2: Nodes & Edges
var _nodes_list_box: VBoxContainer
var _search_edit: LineEdit
var _edges_info_lbl: Label
var _edge_from_opt: OptionButton
var _edge_to_opt: OptionButton
var _edge_add_kind_opt: OptionButton
var _edge_acc_check: CheckButton

# Tab 3: Export & Validate
var _val_output: RichTextLabel
var _export_path_edit: LineEdit
var _json_preview: TextEdit
var _shared_dir_edit: LineEdit


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = MapperTheme.build_theme()
	_load_initial_graph()
	_build_ui()
	_refresh_all()
	_show_tab(0)


func _load_initial_graph() -> void:
	if FileAccess.file_exists(USER_SAVE_PATH):
		graph = GraphModel.load_from_file(USER_SAVE_PATH)
	if graph == null and FileAccess.file_exists(GRAPH_RES_PATH):
		graph = GraphModel.load_from_file(GRAPH_RES_PATH)
	if graph == null:
		graph = GraphModel.new()


func _process(delta: float) -> void:
	_poll_timer += delta
	if _poll_timer >= 0.5:
		_poll_timer = 0.0
		var fix := sampler.poll_fix()
		_update_live_gps_ui(fix)


func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = MapperTheme.BG_DARK
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var root_vbox := VBoxContainer.new()
	root_vbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root_vbox.add_theme_constant_override("separation", 0)
	add_child(root_vbox)

	# Top Header
	var header_panel := PanelContainer.new()
	header_panel.add_theme_stylebox_override("panel", MapperTheme.make_box(Color(0.07, 0.10, 0.15), MapperTheme.BORDER, 0, 1, 12))
	root_vbox.add_child(header_panel)
	var header_h := HBoxContainer.new()
	header_panel.add_child(header_h)
	var title_v := VBoxContainer.new()
	title_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_h.add_child(title_v)
	var title := Label.new()
	title.text = "Campus Mapper"
	title.add_theme_font_size_override("font_size", 19)
	title.add_theme_color_override("font_color", MapperTheme.ACCENT)
	title_v.add_child(title)
	_stats_label = Label.new()
	_stats_label.text = "Loading..."
	_stats_label.add_theme_font_size_override("font_size", 12)
	_stats_label.add_theme_color_override("font_color", MapperTheme.TEXT_DIM)
	title_v.add_child(_stats_label)

	var badge := Label.new()
	badge.text = "SIM" if sampler.use_simulator else "GNSS"
	badge.add_theme_font_size_override("font_size", 12)
	badge.add_theme_color_override("font_color", MapperTheme.WARN if sampler.use_simulator else MapperTheme.GOOD)
	header_h.add_child(badge)

	# Content stack
	var body := Control.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_vbox.add_child(body)

	_tab_pages.append(_build_capture_tab(body))
	_tab_pages.append(_build_map_tab(body))
	_tab_pages.append(_build_nodes_tab(body))
	_tab_pages.append(_build_export_tab(body))

	# Toast bar
	_toast_label = Label.new()
	_toast_label.text = "Ready — zero-cost offline campus mapper (11-digit Plus Code)"
	_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast_label.add_theme_font_size_override("font_size", 12)
	_toast_label.add_theme_color_override("font_color", MapperTheme.GOOD)
	_toast_label.custom_minimum_size.y = 24
	root_vbox.add_child(_toast_label)

	# Bottom Tab Bar
	var nav_panel := PanelContainer.new()
	nav_panel.add_theme_stylebox_override("panel", MapperTheme.make_box(Color(0.07, 0.10, 0.15), MapperTheme.BORDER, 0, 1, 8))
	root_vbox.add_child(nav_panel)
	var nav_h := HBoxContainer.new()
	nav_h.add_theme_constant_override("separation", 6)
	nav_panel.add_child(nav_h)

	var names := ["Capture", "Map / Plan", "Nodes", "Export"]
	for i in names.size():
		var b := Button.new()
		b.text = names[i]
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size.y = 44
		b.pressed.connect(_show_tab.bind(i))
		nav_h.add_child(b)
		_tab_buttons.append(b)


func _build_capture_tab(parent: Control) -> Control:
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	parent.add_child(scroll)

	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 12)
	scroll.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	margin.add_child(vbox)

	# Live GNSS Card
	var gps_card := PanelContainer.new()
	vbox.add_child(gps_card)
	var gv := VBoxContainer.new()
	gv.add_theme_constant_override("separation", 6)
	gps_card.add_child(gv)

	var gh := Label.new()
	gh.text = "LIVE GNSS & 11-DIGIT PLUS CODE (~2.8 × 3.5 m)"
	gh.add_theme_font_size_override("font_size", 11)
	gh.add_theme_color_override("font_color", MapperTheme.TEXT_DIM)
	gv.add_child(gh)

	_live_pc_lbl = Label.new()
	_live_pc_lbl.text = "-------- + ---"
	_live_pc_lbl.add_theme_font_size_override("font_size", 24)
	_live_pc_lbl.add_theme_color_override("font_color", MapperTheme.ACCENT)
	gv.add_child(_live_pc_lbl)

	_live_coord_lbl = Label.new()
	_live_coord_lbl.text = "Lat: —  Lon: —"
	_live_coord_lbl.add_theme_font_size_override("font_size", 13)
	gv.add_child(_live_coord_lbl)

	var stat_h := HBoxContainer.new()
	gv.add_child(stat_h)
	_acc_lbl = Label.new()
	_acc_lbl.text = "Acc: —"
	_acc_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stat_h.add_child(_acc_lbl)
	_samples_lbl = Label.new()
	_samples_lbl.text = "Samples: 0"
	stat_h.add_child(_samples_lbl)

	var rec_row := HBoxContainer.new()
	rec_row.add_theme_constant_override("separation", 8)
	gv.add_child(rec_row)
	_rec_btn = Button.new()
	_rec_btn.text = "Start Averaging"
	_rec_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rec_btn.custom_minimum_size.y = 42
	MapperTheme.make_accent_button(_rec_btn, MapperTheme.ACCENT)
	_rec_btn.pressed.connect(_on_toggle_record)
	rec_row.add_child(_rec_btn)

	_lock_btn = Button.new()
	_lock_btn.text = "Use Live Fix"
	_lock_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lock_btn.custom_minimum_size.y = 42
	_lock_btn.pressed.connect(_on_lock_fix)
	rec_row.add_child(_lock_btn)

	# Node Form Card
	var form_card := PanelContainer.new()
	vbox.add_child(form_card)
	var fv := VBoxContainer.new()
	fv.add_theme_constant_override("separation", 8)
	form_card.add_child(fv)

	var fh := Label.new()
	fh.text = "NODE DETAILS (UNIQUE ID + FLOOR SOLVES STACKED ROOMS)"
	fh.add_theme_font_size_override("font_size", 11)
	fh.add_theme_color_override("font_color", MapperTheme.TEXT_DIM)
	fv.add_child(fh)

	_id_edit = _add_labeled_input(fv, "Unique ID", "e.g. cvr_f2_204")
	_label_edit = _add_labeled_input(fv, "Name", "e.g. Room 204 - AI Lab")

	var row_bf := HBoxContainer.new()
	row_bf.add_theme_constant_override("separation", 8)
	fv.add_child(row_bf)
	var bv := VBoxContainer.new()
	bv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row_bf.add_child(bv)
	var bl := Label.new()
	bl.text = "Building"
	bl.add_theme_font_size_override("font_size", 12)
	bv.add_child(bl)
	_building_opt = OptionButton.new()
	bv.add_child(_building_opt)

	var flv := VBoxContainer.new()
	flv.custom_minimum_size.x = 110
	row_bf.add_child(flv)
	var fll := Label.new()
	fll.text = "Floor (0=G)"
	fll.add_theme_font_size_override("font_size", 12)
	flv.add_child(fll)
	_floor_spin = SpinBox.new()
	_floor_spin.min_value = -3
	_floor_spin.max_value = 20
	_floor_spin.value = 0
	flv.add_child(_floor_spin)

	var row_tc := HBoxContainer.new()
	row_tc.add_theme_constant_override("separation", 8)
	fv.add_child(row_tc)
	var tv := VBoxContainer.new()
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row_tc.add_child(tv)
	var tl := Label.new()
	tl.text = "Node Type"
	tl.add_theme_font_size_override("font_size", 12)
	tv.add_child(tl)
	_type_opt = OptionButton.new()
	for t in GraphValidator.VALID_TYPES:
		_type_opt.add_item(t)
	tv.add_child(_type_opt)

	var cv := VBoxContainer.new()
	cv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row_tc.add_child(cv)
	var cl := Label.new()
	cl.text = "Category"
	cl.add_theme_font_size_override("font_size", 12)
	cv.add_child(cl)
	_cat_opt = OptionButton.new()
	for c in ["Academic", "Admin", "Food", "Hostel", "Entrance", "Landmark", "Medical"]:
		_cat_opt.add_item(c)
	cv.add_child(_cat_opt)

	var row_ll := HBoxContainer.new()
	row_ll.add_theme_constant_override("separation", 8)
	fv.add_child(row_ll)
	_lat_edit = _add_labeled_input(row_ll, "Latitude", "22.292246", true)
	_lon_edit = _add_labeled_input(row_ll, "Longitude", "73.363148", true)

	var flags_h := HBoxContainer.new()
	fv.add_child(flags_h)
	_dest_check = CheckButton.new()
	_dest_check.text = "Searchable Dest"
	_dest_check.button_pressed = true
	_dest_check.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flags_h.add_child(_dest_check)
	_indoor_check = CheckButton.new()
	_indoor_check.text = "Indoor"
	flags_h.add_child(_indoor_check)

	_pano_edit = _add_labeled_input(fv, "360° Pano (opt)", "cvr/f2_204.webp")
	_desc_edit = _add_labeled_input(fv, "Description", "Short landmark note")

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 8)
	fv.add_child(btn_row)
	var save_btn := Button.new()
	save_btn.text = "Save Node"
	save_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	save_btn.custom_minimum_size.y = 44
	MapperTheme.make_accent_button(save_btn, MapperTheme.GOOD)
	save_btn.pressed.connect(_on_save_node)
	btn_row.add_child(save_btn)

	var clear_btn := Button.new()
	clear_btn.text = "Clear"
	clear_btn.custom_minimum_size = Vector2(96, 44)
	clear_btn.pressed.connect(_on_clear_form)
	btn_row.add_child(clear_btn)

	return scroll


func _build_map_tab(parent: Control) -> Control:
	var vbox := VBoxContainer.new()
	vbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vbox.add_theme_constant_override("separation", 6)
	parent.add_child(vbox)

	var top_bar := PanelContainer.new()
	top_bar.add_theme_stylebox_override("panel", MapperTheme.make_box(MapperTheme.BG_PANEL, MapperTheme.BORDER, 0, 1, 8))
	vbox.add_child(top_bar)
	var th := HBoxContainer.new()
	th.add_theme_constant_override("separation", 6)
	top_bar.add_child(th)

	_view_mode_opt = OptionButton.new()
	_view_mode_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_view_mode_opt.item_selected.connect(_on_map_view_changed)
	th.add_child(_view_mode_opt)

	_map_floor_opt = OptionButton.new()
	_map_floor_opt.custom_minimum_size.x = 80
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
	bottom_bar.add_theme_stylebox_override("panel", MapperTheme.make_box(MapperTheme.BG_PANEL, MapperTheme.BORDER, 0, 1, 8))
	vbox.add_child(bottom_bar)
	var bv := VBoxContainer.new()
	bv.add_theme_constant_override("separation", 6)
	bottom_bar.add_child(bv)

	_map_sel_lbl = Label.new()
	_map_sel_lbl.text = "Selected: none"
	_map_sel_lbl.add_theme_font_size_override("font_size", 12)
	_map_sel_lbl.add_theme_color_override("font_color", MapperTheme.TEXT_DIM)
	bv.add_child(_map_sel_lbl)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 6)
	bv.add_child(actions)

	_place_btn = Button.new()
	_place_btn.text = "Place Mode"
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
	_link_btn.text = "Link Edge"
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
			_show_tab(0)
	)
	actions.add_child(edit_btn)

	return vbox


func _build_nodes_tab(parent: Control) -> Control:
	var vbox := VBoxContainer.new()
	vbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vbox.add_theme_constant_override("separation", 8)
	parent.add_child(vbox)

	var pad := MarginContainer.new()
	pad.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side in ["left", "right", "top", "bottom"]:
		pad.add_theme_constant_override("margin_" + side, 10)
	vbox.add_child(pad)

	var inner := VBoxContainer.new()
	inner.add_theme_constant_override("separation", 8)
	pad.add_child(inner)

	_search_edit = LineEdit.new()
	_search_edit.placeholder_text = "Filter nodes by name, id, floor, or Plus Code..."
	_search_edit.text_changed.connect(func(_t: String) -> void: _rebuild_nodes_list())
	inner.add_child(_search_edit)

	# Manual Edge Creator (works across floors too — stairs & elevators!)
	var edge_card := PanelContainer.new()
	inner.add_child(edge_card)
	var ev := VBoxContainer.new()
	ev.add_theme_constant_override("separation", 6)
	edge_card.add_child(ev)
	var eh := Label.new()
	eh.text = "CONNECT ANY TWO NODES (INCLUDING STAIRS / LIFTS ACROSS FLOORS)"
	eh.add_theme_font_size_override("font_size", 11)
	eh.add_theme_color_override("font_color", MapperTheme.TEXT_DIM)
	ev.add_child(eh)
	var er1 := HBoxContainer.new()
	er1.add_theme_constant_override("separation", 6)
	ev.add_child(er1)
	_edge_from_opt = OptionButton.new()
	_edge_from_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	er1.add_child(_edge_from_opt)
	_edge_to_opt = OptionButton.new()
	_edge_to_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	er1.add_child(_edge_to_opt)

	var er2 := HBoxContainer.new()
	er2.add_theme_constant_override("separation", 6)
	ev.add_child(er2)
	_edge_add_kind_opt = OptionButton.new()
	for k in GraphValidator.VALID_EDGE_KINDS:
		_edge_add_kind_opt.add_item(k)
	er2.add_child(_edge_add_kind_opt)
	_edge_acc_check = CheckButton.new()
	_edge_acc_check.text = "Accessible"
	_edge_acc_check.button_pressed = true
	er2.add_child(_edge_acc_check)
	var add_edge_btn := Button.new()
	add_edge_btn.text = "Connect"
	add_edge_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	MapperTheme.make_accent_button(add_edge_btn, MapperTheme.ACCENT)
	add_edge_btn.pressed.connect(_on_manual_connect_edge)
	er2.add_child(add_edge_btn)

	_edges_info_lbl = Label.new()
	_edges_info_lbl.text = ""
	_edges_info_lbl.add_theme_font_size_override("font_size", 12)
	_edges_info_lbl.add_theme_color_override("font_color", MapperTheme.TEXT_DIM)
	inner.add_child(_edges_info_lbl)

	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	inner.add_child(sc)
	_nodes_list_box = VBoxContainer.new()
	_nodes_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_nodes_list_box.add_theme_constant_override("separation", 6)
	sc.add_child(_nodes_list_box)

	return vbox


func _build_export_tab(parent: Control) -> Control:
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	parent.add_child(scroll)

	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 12)
	scroll.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	margin.add_child(vbox)

	var val_card := PanelContainer.new()
	vbox.add_child(val_card)
	var vv := VBoxContainer.new()
	vv.add_theme_constant_override("separation", 6)
	val_card.add_child(vv)
	var vh := Label.new()
	vh.text = "GRAPH VALIDATION"
	vh.add_theme_font_size_override("font_size", 11)
	vh.add_theme_color_override("font_color", MapperTheme.TEXT_DIM)
	vv.add_child(vh)
	var val_btn := Button.new()
	val_btn.text = "Validate Graph Integrity"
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
	var eh := Label.new()
	eh.text = "EXPORT TO NAVIGATOR (ZERO-COST SYNC)"
	eh.add_theme_font_size_override("font_size", 11)
	eh.add_theme_color_override("font_color", MapperTheme.TEXT_DIM)
	ev.add_child(eh)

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

	_shared_dir_edit = _add_labeled_input(ev, "Shared JSON", "/home/mbg/Projects/Godot/campus-shared/data/campus_graph.json")
	_shared_dir_edit.text = "/home/mbg/Projects/Godot/campus-shared/data/campus_graph.json"
	var write_shared_btn := Button.new()
	write_shared_btn.text = "Export Directly to campus-shared (Desktop)"
	write_shared_btn.custom_minimum_size.y = 40
	write_shared_btn.pressed.connect(_on_export_shared)
	ev.add_child(write_shared_btn)

	var imp_btn := Button.new()
	imp_btn.text = "Reset from Bundled Sample JSON"
	imp_btn.pressed.connect(func() -> void:
		graph = GraphModel.load_from_file(GRAPH_RES_PATH)
		_refresh_all()
		_toast("Reloaded bundled sample graph", MapperTheme.WARN)
	)
	ev.add_child(imp_btn)

	var prev_lbl := Label.new()
	prev_lbl.text = "JSON Preview"
	prev_lbl.add_theme_font_size_override("font_size", 12)
	prev_lbl.add_theme_color_override("font_color", MapperTheme.TEXT_DIM)
	vbox.add_child(prev_lbl)
	_json_preview = TextEdit.new()
	_json_preview.editable = false
	_json_preview.custom_minimum_size.y = 220
	vbox.add_child(_json_preview)

	return scroll


func _add_labeled_input(parent: Control, label_text: String, placeholder: String, expand: bool = false) -> LineEdit:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	if expand:
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var l := Label.new()
	l.text = label_text
	l.add_theme_font_size_override("font_size", 12)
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
	if idx == 1:
		_map_canvas.queue_redraw()
	elif idx == 3:
		_json_preview.text = graph.to_json_string().left(6000)
		_run_validation()


func _refresh_all() -> void:
	_stats_label.text = "%d buildings • %d nodes • %d edges" % [
		graph.get_buildings().size(),
		graph.get_nodes().size(),
		graph.get_edges().size()
	]
	_building_opt.clear()
	_building_opt.add_item("campus")
	for b: Dictionary in graph.get_buildings():
		_building_opt.add_item(str(b["id"]))

	_view_mode_opt.clear()
	_view_mode_opt.add_item("Outdoor Campus")
	_view_mode_opt.set_item_metadata(0, {"mode": "campus", "bid": "campus"})
	for b: Dictionary in graph.get_buildings():
		var idx := _view_mode_opt.item_count
		_view_mode_opt.add_item(str(b.get("name", b["id"])))
		_view_mode_opt.set_item_metadata(idx, {"mode": "building", "bid": str(b["id"])})

	_map_canvas.configure(graph)
	_on_map_view_changed(_view_mode_opt.selected)
	_rebuild_nodes_list()
	_rebuild_edge_dropdowns()
	if _json_preview != null:
		_json_preview.text = graph.to_json_string().left(6000)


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
		_acc_lbl.text = "Est Acc: ±%.1f m (kept %d/%d)" % [acc, int(avg["kept_count"]), int(avg["sample_count"])]
		_acc_lbl.add_theme_color_override("font_color", MapperTheme.GOOD if acc <= 4.0 else MapperTheme.WARN)
		_samples_lbl.text = "Spread: %.1f m" % float(avg["spread_m"])
		if sampler.is_ready_to_lock():
			_toast("Target accuracy <= 4m reached! Tap Stop & Lock.", MapperTheme.GOOD)
	else:
		var lat := float(fix.get("lat", 0.0))
		var lon := float(fix.get("lon", 0.0))
		var acc := float(fix.get("accuracy_m", 99.0))
		_live_pc_lbl.text = PlusCode.encode(lat, lon, 11)
		_live_coord_lbl.text = "Lat: %.6f  Lon: %.6f (%s)" % [lat, lon, str(fix.get("source", "GNSS"))]
		_acc_lbl.text = "Live Acc: ±%.1f m" % acc
		_acc_lbl.add_theme_color_override("font_color", MapperTheme.GOOD if acc <= 4.0 else MapperTheme.WARN)
		_samples_lbl.text = "Samples: %d" % sampler.samples.size()


func _on_toggle_record() -> void:
	if not sampler.is_recording:
		sampler.start_recording()
		_rec_btn.text = "Stop & Lock Avg"
		MapperTheme.make_accent_button(_rec_btn, MapperTheme.WARN)
		_toast("Averaging GNSS samples... stand still.", MapperTheme.ACCENT)
	else:
		var avg := sampler.stop_recording()
		_rec_btn.text = "Start Averaging"
		MapperTheme.make_accent_button(_rec_btn, MapperTheme.ACCENT)
		if bool(avg.get("valid", false)):
			_lat_edit.text = "%.6f" % float(avg["lat"])
			_lon_edit.text = "%.6f" % float(avg["lon"])
			_toast("Locked %s (±%.1f m from %d samples)" % [str(avg["plus_code"]), float(avg["accuracy_m"]), int(avg["kept_count"])], MapperTheme.GOOD)


func _on_lock_fix() -> void:
	var fix := sampler.latest_fix
	if fix.is_empty():
		return
	_lat_edit.text = "%.6f" % float(fix["lat"])
	_lon_edit.text = "%.6f" % float(fix["lon"])
	_toast("Filled live coordinates (%s)" % PlusCode.encode(float(fix["lat"]), float(fix["lon"]), 11), MapperTheme.ACCENT)


func _on_save_node() -> void:
	var nid := _id_edit.text.strip_edges().to_lower().replace(" ", "_")
	var lbl := _label_edit.text.strip_edges()
	if nid.is_empty() or lbl.is_empty():
		_toast("Unique ID and Name are required.", MapperTheme.DANGER)
		return
	if _lat_edit.text.is_empty() or _lon_edit.text.is_empty():
		_toast("Capture or enter Latitude and Longitude.", MapperTheme.DANGER)
		return
	var lat := float(_lat_edit.text)
	var lon := float(_lon_edit.text)
	var pc := PlusCode.encode(lat, lon, 11)
	var acc: Variant = null
	if bool(sampler.last_average.get("valid", false)):
		acc = snappedf(float(sampler.last_average["accuracy_m"]), 0.1)
	elif not sampler.latest_fix.is_empty():
		acc = snappedf(float(sampler.latest_fix["accuracy_m"]), 0.1)

	var pano_txt := _pano_edit.text.strip_edges()
	var existing := graph.get_node(nid)
	var indoor_xy: Variant = _pending_indoor_xy if _pending_indoor_xy != null else existing.get("indoor_xy", null)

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
		"accuracy_m": acc,
		"indoor_xy": indoor_xy,
		"category": _cat_opt.get_item_text(_cat_opt.selected),
		"description": _desc_edit.text.strip_edges(),
		"is_destination": _dest_check.button_pressed,
		"is_indoor": _indoor_check.button_pressed,
		"verified": true,
		"pano_file": pano_txt if not pano_txt.is_empty() else null,
		"pano_yaw_offset": float(existing.get("pano_yaw_offset", 0.0))
	}
	graph.add_or_update_node(node)
	graph.save_to_file(USER_SAVE_PATH)
	_selected_node_id = nid
	_pending_indoor_xy = null
	_refresh_all()
	_toast("Saved '%s' (%s • %s)" % [lbl, GeoMath.format_floor(int(node["floor"])), pc], MapperTheme.GOOD)


func _on_clear_form() -> void:
	_id_edit.text = ""
	_label_edit.text = ""
	_lat_edit.text = ""
	_lon_edit.text = ""
	_pano_edit.text = ""
	_desc_edit.text = ""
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
	_map_sel_lbl.text = "Selected: %s (%s • %s • %d edges)" % [
		str(n.get("label", nid)),
		GeoMath.format_floor(int(n.get("floor", 0))),
		str(n.get("plus_code", "")),
		graph.get_neighbors(nid).size()
	]


func _on_canvas_edge_link(from_id: String, to_id: String) -> void:
	var kind := _edge_kind_opt.get_item_text(_edge_kind_opt.selected)
	graph.add_edge(from_id, to_id, kind, kind != "stair", true)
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
		_select_option_text(_type_opt, "room")
	else:
		_select_option_text(_building_opt, "campus")
		_floor_spin.value = 0
		_indoor_check.button_pressed = false
		_select_option_text(_type_opt, "junction")
	_place_btn.button_pressed = false
	_show_tab(0)
	_toast("Placed coordinates on map — fill ID & Name then Save", MapperTheme.ACCENT)


func _rebuild_nodes_list() -> void:
	for c in _nodes_list_box.get_children():
		c.queue_free()
	var q := _search_edit.text.strip_edges().to_lower()
	var shown := 0
	for n: Dictionary in graph.get_nodes():
		var nid := str(n["id"])
		var hay := "%s %s %s %s" % [nid, str(n.get("label", "")), str(n.get("plus_code", "")), GeoMath.format_floor(int(n.get("floor", 0)))]
		if not q.is_empty() and not hay.to_lower().contains(q):
			continue
		shown += 1
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", MapperTheme.make_box(MapperTheme.BG_CARD, MapperTheme.BORDER, 8, 1, 8))
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 6)
		card.add_child(h)

		var v := VBoxContainer.new()
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(v)
		var fl := GeoMath.format_floor(int(n.get("floor", 0)))
		var title := Label.new()
		title.text = "[%s] %s" % [fl, str(n.get("label", nid))]
		title.add_theme_font_size_override("font_size", 14)
		v.add_child(title)
		var sub := Label.new()
		var pano_tag := " • 360°" if n.get("pano_file", null) != null and not str(n["pano_file"]).is_empty() else ""
		sub.text = "%s • %s • %d links%s" % [str(n.get("plus_code", "")), str(n.get("node_type", "")), graph.get_neighbors(nid).size(), pano_tag]
		sub.add_theme_font_size_override("font_size", 11)
		sub.add_theme_color_override("font_color", MapperTheme.TEXT_DIM)
		v.add_child(sub)

		var edit_b := Button.new()
		edit_b.text = "Edit"
		edit_b.pressed.connect(func() -> void:
			_populate_form(nid)
			_show_tab(0)
		)
		h.add_child(edit_b)

		var del_b := Button.new()
		del_b.text = "Del"
		del_b.pressed.connect(func() -> void:
			graph.remove_node(nid)
			graph.save_to_file(USER_SAVE_PATH)
			_refresh_all()
			_toast("Deleted node %s" % nid, MapperTheme.WARN)
		)
		h.add_child(del_b)

		_nodes_list_box.add_child(card)
	_edges_info_lbl.text = "Showing %d nodes • %d total edges" % [shown, graph.get_edges().size()]


func _rebuild_edge_dropdowns() -> void:
	_edge_from_opt.clear()
	_edge_to_opt.clear()
	for n: Dictionary in graph.get_nodes():
		var nid := str(n["id"])
		var label := "%s (%s)" % [str(n.get("label", nid)).left(18), GeoMath.format_floor(int(n.get("floor", 0)))]
		var idx_a := _edge_from_opt.item_count
		_edge_from_opt.add_item(label)
		_edge_from_opt.set_item_metadata(idx_a, nid)
		_edge_to_opt.add_item(label)
		_edge_to_opt.set_item_metadata(idx_a, nid)


func _on_manual_connect_edge() -> void:
	if _edge_from_opt.item_count < 2:
		return
	var a := str(_edge_from_opt.get_item_metadata(_edge_from_opt.selected))
	var b := str(_edge_to_opt.get_item_metadata(_edge_to_opt.selected))
	if a == b:
		_toast("Pick two different nodes.", MapperTheme.DANGER)
		return
	var kind := _edge_add_kind_opt.get_item_text(_edge_add_kind_opt.selected)
	graph.add_edge(a, b, kind, _edge_acc_check.button_pressed, true)
	graph.save_to_file(USER_SAVE_PATH)
	_refresh_all()
	_toast("Connected %s <-> %s (%s)" % [a, b, kind], MapperTheme.GOOD)


func _run_validation() -> void:
	var res := GraphValidator.validate(graph, "res://assets")
	var lines: Array[String] = []
	if bool(res["ok"]):
		lines.append("[color=#22c55e]PASS[/color] — %d buildings, %d nodes, %d edges" % [int(res["building_count"]), int(res["node_count"]), int(res["edge_count"])])
	else:
		lines.append("[color=#ef4444]FAILED[/color] — %d error(s)" % (res["errors"] as Array).size())
	for e in res["errors"]:
		lines.append("[color=#ef4444]• ERROR:[/color] %s" % str(e))
	for w in res["warnings"]:
		lines.append("[color=#f59e0b]• WARN:[/color] %s" % str(w))
	if (res["errors"] as Array).is_empty() and (res["warnings"] as Array).is_empty():
		lines.append("[color=#38bdf8]No errors or warnings.[/color]")
	_val_output.text = "\n".join(lines)


func _on_export_json() -> void:
	var target := _export_path_edit.text.strip_edges()
	if target.is_empty():
		target = USER_SAVE_PATH
	var err := graph.save_to_file(target)
	if err == OK:
		_toast("Exported to %s" % target, MapperTheme.GOOD)
	else:
		_toast("Export failed (code %d)" % err, MapperTheme.DANGER)


func _on_export_shared() -> void:
	var target := _shared_dir_edit.text.strip_edges()
	if OS.get_name() == "Android":
		_toast("Direct folder export is desktop-only; use Save JSON / Copy JSON.", MapperTheme.WARN)
		return
	var err := graph.save_to_file(target)
	if err == OK:
		_toast("Saved to campus-shared! Run sync_to_projects.sh to update Navigator.", MapperTheme.GOOD)
	else:
		_toast("Could not save to %s (err %d)" % [target, err], MapperTheme.DANGER)


func _toast(msg: String, color: Color = MapperTheme.GOOD) -> void:
	_toast_label.text = msg
	_toast_label.add_theme_color_override("font_color", color)
