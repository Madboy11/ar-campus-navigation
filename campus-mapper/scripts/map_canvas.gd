class_name MapCanvas
extends Control

## Interactive 2D Campus Map & Building Floor-Plan editor canvas.
## Supports pan/zoom, viewing outdoor lat/lon graph OR indoor building floor plans,
## tapping nodes to select/link edges, and tapping empty space to place new nodes.

signal node_selected(node_id: String)
signal edge_link_requested(from_id: String, to_id: String)
signal place_node_requested(lat: float, lon: float, indoor_xy: Variant)

var graph: GraphModel
var mode: String = "campus" # "campus" or "building"
var building_id: String = "cvr"
var floor_num: int = 0
var selected_id: String = ""
var link_mode: bool = false
var place_mode: bool = false

var _origin_lat: float = 22.289500
var _origin_lon: float = 73.363500
var _pan_offset: Vector2 = Vector2.ZERO
var _zoom: float = 1.0
var _dragging: bool = false
var _drag_moved: bool = false
var _last_pos: Vector2 = Vector2.ZERO
var _floor_tex: Texture2D = null
var _floor_tex_path: String = ""
var _plan_w_m: float = 40.0
var _plan_h_m: float = 30.0
var _font: Font


func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_font = ThemeDB.fallback_font


func configure(p_graph: GraphModel) -> void:
	graph = p_graph
	_origin_lat = float(graph.data.get("origin_lat", 22.289500))
	_origin_lon = float(graph.data.get("origin_lon", 73.363500))
	_refresh_floorplan_texture()
	fit_view()


func set_view(p_mode: String, p_building_id: String, p_floor: int) -> void:
	mode = p_mode
	building_id = p_building_id
	floor_num = p_floor
	_refresh_floorplan_texture()
	fit_view()


func fit_view() -> void:
	_pan_offset = Vector2.ZERO
	_zoom = 1.0
	queue_redraw()


func _refresh_floorplan_texture() -> void:
	_floor_tex = null
	_floor_tex_path = ""
	if graph == null or mode != "building":
		return
	var finfo := graph.get_floor_info(building_id, floor_num)
	_plan_w_m = maxf(10.0, float(finfo.get("plan_width_m", 40.0)))
	_plan_h_m = maxf(10.0, float(finfo.get("plan_height_m", 30.0)))
	var rel: Variant = finfo.get("floorplan_file", null)
	if rel == null or str(rel).is_empty():
		return
	var res_path := "res://assets/floorplans/" + str(rel)
	if ResourceLoader.exists(res_path):
		_floor_tex = load(res_path) as Texture2D
		_floor_tex_path = res_path
		return
	var abs_path := ProjectSettings.globalize_path(res_path)
	if FileAccess.file_exists(abs_path):
		var img := Image.load_from_file(abs_path)
		if img != null and not img.is_empty():
			_floor_tex = ImageTexture.create_from_image(img)
			_floor_tex_path = res_path


func _get_world_bounds_campus() -> Rect2:
	var min_p := Vector2(INF, INF)
	var max_p := Vector2(-INF, -INF)
	for n: Dictionary in graph.get_nodes():
		if bool(n.get("is_indoor", false)):
			continue
		var en := GeoMath.latlon_to_en_m(float(n["lat"]), float(n["lon"]), _origin_lat, _origin_lon)
		min_p.x = minf(min_p.x, en.x)
		min_p.y = minf(min_p.y, en.y)
		max_p.x = maxf(max_p.x, en.x)
		max_p.y = maxf(max_p.y, en.y)
	if min_p.x == INF:
		return Rect2(-100, -100, 200, 200)
	var pad := Vector2(45.0, 45.0)
	return Rect2(min_p - pad, (max_p - min_p) + pad * 2.0)


func _world_to_screen(p: Vector2) -> Vector2:
	var center := size * 0.5 + _pan_offset
	if mode == "building":
		var base_scale := minf((size.x - 24.0) / _plan_w_m, (size.y - 24.0) / _plan_h_m) * _zoom
		return center + Vector2(p.x - _plan_w_m * 0.5, p.y - _plan_h_m * 0.5) * base_scale
	var bounds := _get_world_bounds_campus()
	var c := bounds.get_center()
	var base_scale := minf((size.x - 32.0) / maxf(bounds.size.x, 1.0), (size.y - 32.0) / maxf(bounds.size.y, 1.0)) * _zoom
	return center + Vector2(p.x - c.x, -(p.y - c.y)) * base_scale


func _screen_to_world(sp: Vector2) -> Vector2:
	var center := size * 0.5 + _pan_offset
	if mode == "building":
		var base_scale := maxf(0.001, minf((size.x - 24.0) / _plan_w_m, (size.y - 24.0) / _plan_h_m) * _zoom)
		var local := (sp - center) / base_scale
		return Vector2(local.x + _plan_w_m * 0.5, local.y + _plan_h_m * 0.5)
	var bounds := _get_world_bounds_campus()
	var c := bounds.get_center()
	var base_scale := maxf(0.001, minf((size.x - 32.0) / maxf(bounds.size.x, 1.0), (size.y - 32.0) / maxf(bounds.size.y, 1.0)) * _zoom)
	var local := (sp - center) / base_scale
	return Vector2(local.x + c.x, -local.y + c.y)


func _visible_nodes() -> Array:
	var out: Array = []
	if graph == null:
		return out
	for n: Dictionary in graph.get_nodes():
		if mode == "building":
			if str(n.get("building_id", "")) == building_id and int(n.get("floor", 0)) == floor_num:
				out.append(n)
		else:
			if not bool(n.get("is_indoor", false)):
				out.append(n)
	return out


func _node_screen_pos(n: Dictionary) -> Vector2:
	if mode == "building" and n.get("indoor_xy") is Array:
		var xy: Array = n["indoor_xy"]
		return _world_to_screen(Vector2(float(xy[0]), float(xy[1])))
	var en := GeoMath.latlon_to_en_m(float(n["lat"]), float(n["lon"]), _origin_lat, _origin_lon)
	return _world_to_screen(en)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.055, 0.08, 0.12))
	if graph == null:
		return

	if mode == "building":
		var tl := _world_to_screen(Vector2.ZERO)
		var br := _world_to_screen(Vector2(_plan_w_m, _plan_h_m))
		var rect := Rect2(tl, br - tl)
		if _floor_tex != null:
			draw_texture_rect(_floor_tex, rect, false)
		else:
			draw_rect(rect, Color(0.10, 0.14, 0.20), true)
			draw_rect(rect, MapperTheme.BORDER, false, 2.0)
			draw_string(_font, rect.position + Vector2(16, 30), "No floorplan image yet (%s %s)" % [building_id, GeoMath.format_floor(floor_num)], HORIZONTAL_ALIGNMENT_LEFT, -1, 14, MapperTheme.TEXT_DIM)
		for lbl_item in graph.get_floor_labels(building_id, floor_num):
			if lbl_item is Dictionary:
				var lp := _world_to_screen(Vector2(float(lbl_item["x"]), float(lbl_item["y"])))
				var ltxt := str(lbl_item.get("text", ""))
				draw_string(_font, lp + Vector2(1, 1), ltxt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0, 0, 0, 0.9))
				draw_string(_font, lp, ltxt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1.0, 0.92, 0.45))
	else:
		# Subtle background grid
		for x in range(0, int(size.x), 48):
			draw_line(Vector2(x, 0), Vector2(x, size.y), Color(0.10, 0.14, 0.20), 1.0)
		for y in range(0, int(size.y), 48):
			draw_line(Vector2(0, y), Vector2(size.x, y), Color(0.10, 0.14, 0.20), 1.0)

	var vis := _visible_nodes()
	var vis_map := {}
	for n: Dictionary in vis:
		vis_map[str(n["id"])] = n

	# Draw edges
	for e: Dictionary in graph.get_edges():
		var a := str(e["from"])
		var b := str(e["to"])
		if not vis_map.has(a) or not vis_map.has(b):
			continue
		var pa := _node_screen_pos(vis_map[a])
		var pb := _node_screen_pos(vis_map[b])
		var col := Color(0.32, 0.56, 0.78, 0.85)
		match str(e.get("kind", "walk")):
			"indoor_walk": col = Color(0.22, 0.74, 0.97, 0.9)
			"turn": col = Color(0.98, 0.55, 0.40)
			"stairs_up", "stairs_down", "stair": col = MapperTheme.GOOD
			"lift", "elevator": col = Color(0.66, 0.55, 0.98)
			"ramp", "bridge": col = MapperTheme.WARN
		draw_line(pa, pb, col, 3.0, true)

	# Draw nodes (highlight unconnected / isolated nodes with a red warning ring!)
	for n: Dictionary in vis:
		var nid := str(n["id"])
		var p := _node_screen_pos(n)
		var is_sel := nid == selected_id
		var is_isolated := graph.get_neighbors(nid).is_empty()
		var col := MapperTheme.ACCENT
		match str(n.get("node_type", "")):
			"gate": col = MapperTheme.GOOD
			"building_entrance", "door": col = MapperTheme.ACCENT
			"room", "classroom", "office", "lab": col = MapperTheme.WARN
			"stairs_up", "stairs_down", "stair", "stair_landing": col = MapperTheme.GOOD
			"lift", "elevator": col = Color(0.66, 0.55, 0.98)
			"turn_left", "turn_right", "u_turn": col = Color(0.98, 0.45, 0.45)
			"washroom", "water_cooler", "help_desk", "parking", "canteen": col = Color(0.96, 0.45, 0.71)
			"junction", "corridor": col = Color(0.58, 0.68, 0.80)
		if is_isolated:
			draw_arc(p, 13.0, 0.0, TAU, 20, MapperTheme.DANGER, 2.0, true)
		if is_sel:
			draw_circle(p, 15.0, Color(1, 1, 1, 0.24))
			draw_arc(p, 15.0, 0.0, TAU, 24, Color.WHITE, 2.5, true)
		var r := 8.5 if bool(n.get("is_destination", false)) else 5.5
		draw_circle(p, r, col)
		draw_circle(p, r, Color(0.04, 0.06, 0.09), false, 1.5, true)

		var verified_mark := "" if bool(n.get("verified", false)) else "*"
		var lbl := "%s%s" % [str(n.get("label", nid)).left(16), verified_mark]
		var txt_pos := p + Vector2(10, 4)
		draw_string(_font, txt_pos + Vector2(1, 1), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0, 0, 0, 0.85))
		draw_string(_font, txt_pos, lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color.WHITE if is_sel else Color(0.88, 0.93, 0.98))

	if mode != "building" and vis.is_empty():
		draw_string(_font, Vector2(20, size.y * 0.5), "No outdoor points yet.", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, MapperTheme.TEXT_DIM)
		draw_string(_font, Vector2(20, size.y * 0.5 + 22), "Use Capture tab or enable Place Mode to tap and add points.", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, MapperTheme.TEXT_DIM)

	# Mode chip
	var hint := "Tap empty space to PLACE" if place_mode else ("Tap 2nd node to LINK" if link_mode else "Red ring = unconnected • Drag pan • Wheel zoom")
	draw_rect(Rect2(8, 8, size.x - 16, 26), Color(0.05, 0.07, 0.11, 0.82), true)
	draw_string(_font, Vector2(16, 26), hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, MapperTheme.WARN if (place_mode or link_mode) else MapperTheme.TEXT_DIM)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom = clampf(_zoom * 1.15, 0.4, 5.0)
			queue_redraw()
			return
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom = clampf(_zoom / 1.15, 0.4, 5.0)
			queue_redraw()
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_dragging = true
				_drag_moved = false
				_last_pos = mb.position
			else:
				_dragging = false
				if not _drag_moved:
					_handle_tap(mb.position)
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		if mm.position.distance_to(_last_pos) > 3.0:
			_drag_moved = true
		_pan_offset += mm.position - _last_pos
		_last_pos = mm.position
		queue_redraw()


func _handle_tap(pos: Vector2) -> void:
	if graph == null:
		return
	var best_id := ""
	var best_d := 22.0
	for n: Dictionary in _visible_nodes():
		var d := _node_screen_pos(n).distance_to(pos)
		if d < best_d:
			best_d = d
			best_id = str(n["id"])

	if not best_id.is_empty():
		if link_mode and not selected_id.is_empty() and selected_id != best_id:
			edge_link_requested.emit(selected_id, best_id)
		else:
			selected_id = best_id
			node_selected.emit(best_id)
		queue_redraw()
		return

	if place_mode:
		var w := _screen_to_world(pos)
		if mode == "building":
			var b := graph.get_building(building_id)
			var clat := float(b.get("center_lat", _origin_lat))
			var clon := float(b.get("center_lon", _origin_lon))
			# Approximate lat/lon from floorplan metres (exact indoor placement lives in indoor_xy)
			var ll := GeoMath.en_m_to_latlon(w.x - _plan_w_m * 0.5, -(w.y - _plan_h_m * 0.5), clat, clon)
			place_node_requested.emit(ll.x, ll.y, [snappedf(w.x, 0.1), snappedf(w.y, 0.1)])
		else:
			var ll := GeoMath.en_m_to_latlon(w.x, w.y, _origin_lat, _origin_lon)
			place_node_requested.emit(ll.x, ll.y, null)
