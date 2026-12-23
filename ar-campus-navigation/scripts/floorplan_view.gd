class_name FloorplanView
extends Control

## Interactive 2D campus map & building floor-plan viewer.
## Shows active route polyline, vertical stair/lift jump markers, user dot, and floor filter pills.

signal node_tapped(node_id: String)

var graph: GraphModel
var mode: String = "campus" # "campus" or "building"
var building_id: String = "cvr"
var floor_num: int = 0
var route_path: Array = []
var active_node_id: String = ""
var user_lat: float = 22.287688
var user_lon: float = 73.364648
var user_heading_deg: float = 0.0
var is_off_route: bool = false

var _origin_lat: float = 22.289500
var _origin_lon: float = 73.363500
var _pan: Vector2 = Vector2.ZERO
var _zoom: float = 1.0
var _dragging: bool = false
var _drag_moved: bool = false
var _last_pos: Vector2 = Vector2.ZERO
var _floor_tex: Texture2D = null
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
	_refresh_tex()
	queue_redraw()


func set_view(p_mode: String, p_bid: String, p_floor: int) -> void:
	mode = p_mode
	building_id = p_bid
	floor_num = p_floor
	_pan = Vector2.ZERO
	_zoom = 1.0
	_refresh_tex()
	queue_redraw()


func _refresh_tex() -> void:
	_floor_tex = null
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
		return
	var abs_path := ProjectSettings.globalize_path(res_path)
	if FileAccess.file_exists(abs_path):
		var img := Image.load_from_file(abs_path)
		if img != null and not img.is_empty():
			_floor_tex = ImageTexture.create_from_image(img)


func _world_bounds() -> Rect2:
	var mn := Vector2(INF, INF)
	var mx := Vector2(-INF, -INF)
	for n: Dictionary in graph.get_nodes():
		if bool(n.get("is_indoor", false)):
			continue
		var en := GeoMath.latlon_to_en_m(float(n["lat"]), float(n["lon"]), _origin_lat, _origin_lon)
		mn.x = minf(mn.x, en.x)
		mn.y = minf(mn.y, en.y)
		mx.x = maxf(mx.x, en.x)
		mx.y = maxf(mx.y, en.y)
	if mn.x == INF:
		return Rect2(-100, -100, 200, 200)
	return Rect2(mn - Vector2(45, 45), (mx - mn) + Vector2(90, 90))


func _world_to_screen(p: Vector2) -> Vector2:
	var c := size * 0.5 + _pan
	if mode == "building":
		var sc := minf((size.x - 24.0) / _plan_w_m, (size.y - 120.0) / _plan_h_m) * _zoom
		return c + Vector2(p.x - _plan_w_m * 0.5, p.y - _plan_h_m * 0.5) * sc
	var b := _world_bounds()
	var bc := b.get_center()
	var sc2 := minf((size.x - 32.0) / maxf(b.size.x, 1.0), (size.y - 140.0) / maxf(b.size.y, 1.0)) * _zoom
	return c + Vector2(p.x - bc.x, -(p.y - bc.y)) * sc2


func _visible_nodes() -> Array:
	var out: Array = []
	for n: Dictionary in graph.get_nodes():
		if mode == "building":
			if str(n.get("building_id", "")) == building_id and int(n.get("floor", 0)) == floor_num:
				out.append(n)
		elif not bool(n.get("is_indoor", false)):
			out.append(n)
	return out


func _pos_of(n: Dictionary) -> Vector2:
	if mode == "building" and n.get("indoor_xy") is Array:
		var xy: Array = n["indoor_xy"]
		return _world_to_screen(Vector2(float(xy[0]), float(xy[1])))
	return _world_to_screen(GeoMath.latlon_to_en_m(float(n["lat"]), float(n["lon"]), _origin_lat, _origin_lon))


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), NavTheme.BG_DARK)
	if graph == null:
		return
	if graph.get_nodes().is_empty():
		draw_string(_font, Vector2(24, size.y * 0.5), "No campus map loaded yet.", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, NavTheme.TEXT_DIM)
		draw_string(_font, Vector2(24, size.y * 0.5 + 24), "Import campus_graph.json from Campus Mapper in Settings.", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, NavTheme.TEXT_DIM)
		return

	if mode == "building":
		var tl := _world_to_screen(Vector2.ZERO)
		var br := _world_to_screen(Vector2(_plan_w_m, _plan_h_m))
		var r := Rect2(tl, br - tl)
		if _floor_tex != null:
			draw_texture_rect(_floor_tex, r, false)
		else:
			draw_rect(r, Color(0.09, 0.13, 0.19), true)
			draw_rect(r, NavTheme.BORDER, false, 2.0)
	else:
		for x in range(0, int(size.x), 48):
			draw_line(Vector2(x, 0), Vector2(x, size.y), Color(0.09, 0.13, 0.19), 1.0)
		for y in range(0, int(size.y), 48):
			draw_line(Vector2(0, y), Vector2(size.x, y), Color(0.09, 0.13, 0.19), 1.0)

	var vis := _visible_nodes()
	var vis_map := {}
	for n: Dictionary in vis:
		vis_map[str(n["id"])] = n

	# Base graph edges
	for e: Dictionary in graph.get_edges():
		var a := str(e["from"])
		var b := str(e["to"])
		if vis_map.has(a) and vis_map.has(b):
			draw_line(_pos_of(vis_map[a]), _pos_of(vis_map[b]), Color(0.24, 0.34, 0.48, 0.55), 2.5, true)

	# Highlighted route polyline
	if route_path.size() >= 2:
		for i in range(route_path.size() - 1):
			var a := str(route_path[i])
			var b := str(route_path[i + 1])
			if vis_map.has(a) and vis_map.has(b):
				draw_line(_pos_of(vis_map[a]), _pos_of(vis_map[b]), NavTheme.GOOD, 5.5, true)

	# Draw map labels from website scenes.json (AI/ML Lab, Apple Lab, Data Centre, etc.)
	if mode == "building":
		for lbl_item in graph.get_floor_labels(building_id, floor_num):
			if lbl_item is Dictionary:
				var lp := _world_to_screen(Vector2(float(lbl_item["x"]), float(lbl_item["y"])))
				var ltxt := str(lbl_item.get("text", ""))
				draw_string(_font, lp + Vector2(1, 1), ltxt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0, 0, 0, 0.92))
				draw_string(_font, lp, ltxt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1.0, 0.92, 0.45))

	# Nodes
	var goal_id := str(route_path[route_path.size() - 1]) if not route_path.is_empty() else ""
	for n: Dictionary in vis:
		var nid := str(n["id"])
		var p := _pos_of(n)
		var col := NavTheme.category_color(str(n.get("category", "")))
		var r_px := 7.0 if bool(n.get("is_destination", false)) else 4.0
		if nid == goal_id:
			col = NavTheme.GOOD
			r_px = 10.0
			draw_circle(p, 15.0, Color(0.13, 0.80, 0.47, 0.25))
		elif nid == active_node_id:
			col = NavTheme.WARN if is_off_route else NavTheme.ACCENT
			r_px = 10.0
		draw_circle(p, r_px, col)
		draw_circle(p, r_px, NavTheme.BG_DARK, false, 1.5, true)
		var txt := str(n.get("label", nid)).left(15)
		draw_string(_font, p + Vector2(10, 4) + Vector2(1, 1), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0, 0, 0, 0.85))
		draw_string(_font, p + Vector2(10, 4), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color.WHITE if (nid == goal_id or nid == active_node_id) else Color(0.84, 0.90, 0.97))

	# Live user dot + heading cone
	var user_p := Vector2.ZERO
	var draw_user := false
	if mode == "campus":
		user_p = _world_to_screen(GeoMath.latlon_to_en_m(user_lat, user_lon, _origin_lat, _origin_lon))
		draw_user = true
	elif vis_map.has(active_node_id):
		user_p = _pos_of(vis_map[active_node_id])
		draw_user = true

	if draw_user:
		var rad := deg_to_rad(user_heading_deg)
		var dir := Vector2(sin(rad), -cos(rad))
		var side := Vector2(-dir.y, dir.x)
		var cone := PackedVector2Array([user_p, user_p + dir * 24.0 + side * 11.0, user_p + dir * 24.0 - side * 11.0])
		draw_colored_polygon(cone, Color(0.22, 0.74, 0.97, 0.35))
		draw_circle(user_p, 7.5, Color.WHITE)
		draw_circle(user_p, 5.0, NavTheme.WARN if is_off_route else NavTheme.ACCENT)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom = clampf(_zoom * 1.15, 0.5, 4.5)
			queue_redraw()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom = clampf(_zoom / 1.15, 0.5, 4.5)
			queue_redraw()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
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
		_pan += mm.position - _last_pos
		_last_pos = mm.position
		queue_redraw()


func _handle_tap(pos: Vector2) -> void:
	if graph == null:
		return
	var best_id := ""
	var best_d := 24.0
	for n: Dictionary in _visible_nodes():
		var d := _pos_of(n).distance_to(pos)
		if d < best_d:
			best_d = d
			best_id = str(n["id"])
	if not best_id.is_empty():
		node_tapped.emit(best_id)
