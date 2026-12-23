class_name PanoViewer3D
extends Control

## Arrow-free, motion-driven 360° indoor Street-View engine.
## - Zero floating arrows inside the panorama photo.
## - Physical Gyroscope rotates the camera around you (touch drag + A/D keys fallback).
## - Accelerometer StepDetector (or optional Tilt-to-Walk / W / Up-Arrow / Step button)
##   advances smoothly into whichever connected scene matches your facing yaw (exact config.json yaw & targetYaw!).
## - Dual-layer sphere crossfade gives zero-jank instant transitions from Ring-1 warm RAM cache.

signal neighbor_step_requested(neighbor_id: String, target_yaw_deg: float, is_on_route: bool)
signal look_yaw_changed(scene_yaw_deg: float, map_heading_deg: float)
signal reroute_requested()
signal exit_requested()

const MATCH_CONE_DEG := 65.0 # Facing within ±65° of an edge yaw locks onto that doorway/corridor
const TILT_MOVE_RATE := 0.85 # Full stride bar in ~1.2s of forward tilt
const KEY_TURN_DPS := 95.0

var tilt_walk_enabled: bool = false
var gyro_look_enabled: bool = true
var steps_per_transition: int = 1 # 1 step = brisk instant feel; bump to 2-3 if walking fast

var _vp_container: SubViewportContainer
var _vp: SubViewport
var _cam: Camera3D
var _sphere_a: MeshInstance3D
var _sphere_b: MeshInstance3D
var _mat_a: StandardMaterial3D
var _mat_b: StandardMaterial3D
var _fade_alpha: float = 0.0
var _fading: bool = false

var _yaw_deg: float = 0.0 # Scene-local yaw matching website config.json (0 = photo center, +90 = right)
var _pitch_deg: float = 0.0
var _dragging: bool = false
var _last_drag: Vector2 = Vector2.ZERO
var _stride_progress: float = 0.0 # 0..1 toward matched neighbor
var _matched_edge: Dictionary = {}
var _step_cooldown_t: float = 0.0
var _accum_steps: int = 0

var _graph: GraphModel
var _current_node: Dictionary = {}
var _next_route_id: String = ""
var _prev_route_id: String = ""
var _off_route: bool = false

# Minimal non-arrow HUD elements
var _compass_strip: Control
var _info_btn: Button
var _info_sheet: PanelContainer
var _info_text: RichTextLabel
var _off_route_banner: PanelContainer
var _off_route_lbl: Label
var _no_pano_lbl: Label
var _font: Font


func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_font = ThemeDB.fallback_font
	_build_3d_stage()
	_build_minimal_hud()


func _build_3d_stage() -> void:
	_vp_container = SubViewportContainer.new()
	_vp_container.stretch = true
	_vp_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vp_container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_vp_container)

	_vp = SubViewport.new()
	_vp.own_world_3d = true
	_vp.handle_input_locally = false
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.size = Vector2i(540, 760)
	_vp_container.add_child(_vp)

	var world_root := Node3D.new()
	_vp.add_child(world_root)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.04, 0.06, 0.09)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = 1.0
	var we := WorldEnvironment.new()
	we.environment = env
	world_root.add_child(we)

	var sm := SphereMesh.new()
	sm.radius = 12.0
	sm.height = 24.0
	sm.radial_segments = 64
	sm.rings = 32

	# Outer sphere (current scene)
	_sphere_a = MeshInstance3D.new()
	_sphere_a.mesh = sm
	_mat_a = StandardMaterial3D.new()
	_mat_a.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat_a.cull_mode = BaseMaterial3D.CULL_FRONT
	# Inside-out SphereMesh flips U horizontally — un-mirror cleanly so text reads left-to-right!
	_mat_a.uv1_scale = Vector3(-1.0, 1.0, 1.0)
	_mat_a.uv1_offset = Vector3(1.0, 0.0, 0.0)
	_mat_a.albedo_color = Color.WHITE
	_sphere_a.material_override = _mat_a
	world_root.add_child(_sphere_a)

	# Inner cross-fade sphere (holds previous frame briefly during 0.25s smooth dissolve)
	var sm_b := SphereMesh.new()
	sm_b.radius = 11.4
	sm_b.height = 22.8
	sm_b.radial_segments = 48
	sm_b.rings = 24
	_sphere_b = MeshInstance3D.new()
	_sphere_b.mesh = sm_b
	_sphere_b.visible = false
	_mat_b = StandardMaterial3D.new()
	_mat_b.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat_b.cull_mode = BaseMaterial3D.CULL_FRONT
	_mat_b.uv1_scale = Vector3(-1.0, 1.0, 1.0)
	_mat_b.uv1_offset = Vector3(1.0, 0.0, 0.0)
	_mat_b.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_b.albedo_color = Color(1, 1, 1, 0)
	_sphere_b.material_override = _mat_b
	world_root.add_child(_sphere_b)

	_cam = Camera3D.new()
	# Portrait phones need KEEP_WIDTH so 360° photos aren't zoomed in 3x!
	_cam.keep_aspect = Camera3D.KEEP_WIDTH
	_cam.fov = 85.0
	_cam.current = true
	world_root.add_child(_cam)


func _build_minimal_hud() -> void:
	_no_pano_lbl = Label.new()
	_no_pano_lbl.visible = false
	_no_pano_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_no_pano_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_no_pano_lbl.text = "No 360° photo attached to this node yet."
	_no_pano_lbl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_no_pano_lbl.add_theme_color_override("font_color", NavTheme.TEXT_DIM)
	add_child(_no_pano_lbl)

	# Exit 360° pill (top left below top bar)
	var exit_btn := Button.new()
	exit_btn.text = "← Exit 360°"
	exit_btn.anchor_left = 0.0
	exit_btn.anchor_right = 0.0
	exit_btn.offset_left = 14
	exit_btn.offset_right = 122
	exit_btn.offset_top = 80
	exit_btn.offset_bottom = 114
	exit_btn.add_theme_stylebox_override("normal", NavTheme.make_box(NavTheme.GLASS_STRONG, NavTheme.BORDER, 14, 1, 8))
	exit_btn.pressed.connect(func() -> void: exit_requested.emit())
	add_child(exit_btn)

	# Minimal info icon (top right below top bar) — appears only for labs with equipment specs
	_info_btn = Button.new()
	_info_btn.visible = false
	_info_btn.text = "ⓘ Lab Specs"
	_info_btn.anchor_left = 1.0
	_info_btn.anchor_right = 1.0
	_info_btn.offset_left = -114
	_info_btn.offset_right = -14
	_info_btn.offset_top = 80
	_info_btn.offset_bottom = 114
	_info_btn.add_theme_stylebox_override("normal", NavTheme.make_box(NavTheme.GLASS_STRONG, NavTheme.ACCENT, 14, 1, 8))
	_info_btn.pressed.connect(func() -> void: _info_sheet.visible = not _info_sheet.visible)
	add_child(_info_btn)

	# Subtle off-route alert pill (NO arrows over photo!)
	_off_route_banner = PanelContainer.new()
	_off_route_banner.visible = false
	_off_route_banner.add_theme_stylebox_override("panel", NavTheme.make_box(Color(0.30, 0.14, 0.02, 0.92), NavTheme.WARN, 14, 2, 8))
	_off_route_banner.anchor_left = 0.04
	_off_route_banner.anchor_right = 0.96
	_off_route_banner.offset_top = 122
	_off_route_banner.offset_bottom = 166
	add_child(_off_route_banner)

	var oh := HBoxContainer.new()
	oh.add_theme_constant_override("separation", 8)
	_off_route_banner.add_child(oh)
	_off_route_lbl = Label.new()
	_off_route_lbl.text = "Off route — turn around & walk back"
	_off_route_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_off_route_lbl.add_theme_font_size_override("font_size", 12)
	_off_route_lbl.add_theme_color_override("font_color", NavTheme.WARN)
	oh.add_child(_off_route_lbl)
	var rr_btn := Button.new()
	rr_btn.text = "Reroute"
	NavTheme.style_pill_button(rr_btn, NavTheme.WARN, true)
	rr_btn.pressed.connect(func() -> void: reroute_requested.emit())
	oh.add_child(rr_btn)

	# Lab equipment info popup sheet
	_info_sheet = PanelContainer.new()
	_info_sheet.visible = false
	_info_sheet.add_theme_stylebox_override("panel", NavTheme.make_box(NavTheme.GLASS_STRONG, NavTheme.ACCENT, 16, 1, 14))
	_info_sheet.anchor_left = 0.05
	_info_sheet.anchor_right = 0.95
	_info_sheet.anchor_top = 0.18
	_info_sheet.anchor_bottom = 0.72
	add_child(_info_sheet)
	var iv := VBoxContainer.new()
	iv.add_theme_constant_override("separation", 8)
	_info_sheet.add_child(iv)
	var ih := HBoxContainer.new()
	iv.add_child(ih)
	var ititle := Label.new()
	ititle.text = "Lab / Room Info"
	ititle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ititle.add_theme_font_size_override("font_size", 16)
	ih.add_child(ititle)
	var iclose := Button.new()
	iclose.text = "Close"
	iclose.pressed.connect(func() -> void: _info_sheet.visible = false)
	ih.add_child(iclose)
	_info_text = RichTextLabel.new()
	_info_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_info_text.bbcode_enabled = true
	iv.add_child(_info_text)

	# Slim arrow-free compass & motion stride bar right above the bottom card
	_compass_strip = Control.new()
	_compass_strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_compass_strip.anchor_left = 0.06
	_compass_strip.anchor_right = 0.94
	_compass_strip.anchor_top = 1.0
	_compass_strip.anchor_bottom = 1.0
	_compass_strip.offset_top = -226
	_compass_strip.offset_bottom = -176
	_compass_strip.draw.connect(_draw_compass_strip)
	add_child(_compass_strip)


func show_node(graph: GraphModel, node: Dictionary, tex: Texture2D, next_route_id: String, prev_route_id: String, is_off_route: bool, entry_yaw_deg: Variant = null) -> void:
	var prev_tex := _mat_a.albedo_texture
	var switching := not _current_node.is_empty() and str(_current_node.get("id", "")) != str(node.get("id", ""))

	_graph = graph
	_current_node = node
	_next_route_id = next_route_id
	_prev_route_id = prev_route_id
	_off_route = is_off_route
	_stride_progress = 0.0
	_accum_steps = 0
	_step_cooldown_t = 0.35

	_off_route_banner.visible = is_off_route
	if is_off_route and not prev_route_id.is_empty():
		var pn := graph.get_node(prev_route_id)
		_off_route_lbl.text = "Wrong turn — face amber marker & walk back to %s" % str(pn.get("label", prev_route_id)).left(18)

	# Preserve lab equipment specs from website config.json behind optional ⓘ pill
	var notes: Variant = node.get("info_notes", [])
	if notes is Array and not (notes as Array).is_empty():
		_info_btn.visible = true
		var blocks: Array[String] = []
		for item in (notes as Array):
			if item is Dictionary:
				blocks.append("[b][color=#38bdf8]%s[/color][/b]\n%s" % [str(item.get("title", "")), str(item.get("description", ""))])
		_info_text.text = "\n\n".join(blocks)
	else:
		_info_btn.visible = false
		_info_sheet.visible = false

	# Cross-fade seamlessly when moving between Ring-1 preloaded panoramas
	if switching and prev_tex != null and tex != null:
		_mat_b.albedo_texture = prev_tex
		_mat_b.albedo_color = Color(1, 1, 1, 1.0)
		_sphere_b.visible = true
		_fade_alpha = 1.0
		_fading = true
	else:
		_sphere_b.visible = false
		_fading = false

	if tex != null:
		_mat_a.albedo_texture = tex
		_sphere_a.visible = true
		_no_pano_lbl.visible = false
	else:
		_sphere_a.visible = false
		_no_pano_lbl.visible = true

	# Keep sphere at exact Pannellum scene-local orientation (u=0.5 -> -Z -> yaw=0°)
	_sphere_a.rotation_degrees = Vector3.ZERO
	_sphere_b.rotation_degrees = Vector3.ZERO

	if entry_yaw_deg != null:
		_yaw_deg = GeoMath.wrap_deg_360(float(entry_yaw_deg))
	else:
		var focus_id := prev_route_id if is_off_route else next_route_id
		if not focus_id.is_empty() and graph.nodes_by_id.has(focus_id):
			_yaw_deg = GeoMath.wrap_deg_360(graph.edge_yaw_deg(str(node["id"]), focus_id))
		else:
			_yaw_deg = 0.0

	_update_matched_direction()
	_apply_camera()


func apply_motion(gyro_dyaw: float, gyro_dpitch: float, stepped: bool, tilt_forward: float, delta: float) -> void:
	if not visible or _graph == null or _current_node.is_empty():
		return

	if gyro_look_enabled:
		if absf(gyro_dyaw) > 0.001 or absf(gyro_dpitch) > 0.001:
			_yaw_deg = GeoMath.wrap_deg_360(_yaw_deg + gyro_dyaw)
			_pitch_deg = clampf(_pitch_deg + gyro_dpitch, -55.0, 55.0)

	# Smooth keyboard simulation on desktop (A/D or Left/Right turn, W/Up step forward, S/Down step back)
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		_yaw_deg = GeoMath.wrap_deg_360(_yaw_deg - KEY_TURN_DPS * delta)
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		_yaw_deg = GeoMath.wrap_deg_360(_yaw_deg + KEY_TURN_DPS * delta)

	_step_cooldown_t = maxf(0.0, _step_cooldown_t - delta)
	_update_matched_direction()

	if stepped and _step_cooldown_t <= 0.0:
		trigger_forward_step()
	elif tilt_walk_enabled and tilt_forward > 0.08 and _step_cooldown_t <= 0.0 and not _matched_edge.is_empty():
		_stride_progress = minf(1.0, _stride_progress + tilt_forward * TILT_MOVE_RATE * delta)
		if _stride_progress >= 1.0:
			_commit_matched_transition()
	elif not Input.is_key_pressed(KEY_W) and not Input.is_key_pressed(KEY_UP):
		_stride_progress = maxf(0.0, _stride_progress - delta * 0.45)

	_apply_camera()


func trigger_forward_step() -> bool:
	if _graph == null or _current_node.is_empty() or _step_cooldown_t > 0.0:
		return false
	_update_matched_direction()
	if _matched_edge.is_empty():
		return false
	_accum_steps += 1
	_stride_progress = minf(1.0, float(_accum_steps) / float(maxi(1, steps_per_transition)))
	if _accum_steps >= maxi(1, steps_per_transition):
		_commit_matched_transition()
	return true


func get_matched_neighbor_label() -> String:
	if _matched_edge.is_empty() or _graph == null:
		return ""
	var nid := str(_matched_edge.get("to", ""))
	var n := _graph.get_node(nid)
	return str(n.get("label", nid))


func get_current_scene_yaw() -> float:
	return _yaw_deg


func _commit_matched_transition() -> void:
	if _matched_edge.is_empty():
		return
	var target_id := str(_matched_edge["to"])
	var tyaw := float(_matched_edge.get("target_yaw_deg", _yaw_deg)) if bool(_matched_edge.get("has_yaw", false)) else _yaw_deg
	var is_priority := (target_id == _next_route_id and not _off_route) or (target_id == _prev_route_id and _off_route)
	_stride_progress = 0.0
	_accum_steps = 0
	_step_cooldown_t = 0.45
	neighbor_step_requested.emit(target_id, tyaw, is_priority)


func _update_matched_direction() -> void:
	_matched_edge = {}
	if _graph == null or _current_node.is_empty():
		return
	var cur_id := str(_current_node["id"])
	var best_score := 999.0
	for e: Dictionary in _graph.get_neighbors(cur_id):
		var nid := str(e["to"])
		var eyaw := _graph.edge_yaw_deg(cur_id, nid)
		var diff := absf(GeoMath.angle_diff_deg(eyaw, _yaw_deg))
		if diff > MATCH_CONE_DEG:
			continue
		# Slight priority tie-breaker for planned route direction
		var is_prio := (nid == _next_route_id and not _off_route) or (nid == _prev_route_id and _off_route)
		var score := diff - (8.0 if is_prio else 0.0)
		if score < best_score:
			best_score = score
			_matched_edge = e


func _process(delta: float) -> void:
	if _fading:
		_fade_alpha = maxf(0.0, _fade_alpha - delta * 4.2)
		_mat_b.albedo_color = Color(1, 1, 1, _fade_alpha)
		if _fade_alpha <= 0.01:
			_fading = false
			_sphere_b.visible = false
	if visible:
		_compass_strip.queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var kc := (event as InputEventKey).keycode
		if kc == KEY_W or kc == KEY_UP:
			trigger_forward_step()
		elif kc == KEY_S or kc == KEY_DOWN:
			# Turn 180° quickly (like glancing behind you)
			_yaw_deg = GeoMath.wrap_deg_360(_yaw_deg + 180.0)
			_update_matched_direction()
			_apply_camera()


func _apply_camera() -> void:
	_cam.rotation_degrees = Vector3(_pitch_deg, -_yaw_deg, 0.0)
	var offset := float(_current_node.get("pano_yaw_offset", 0.0))
	look_yaw_changed.emit(_yaw_deg, GeoMath.wrap_deg_360(_yaw_deg + offset))


func _draw_compass_strip() -> void:
	var w := _compass_strip.size.x
	var h := _compass_strip.size.y
	if _graph == null or _current_node.is_empty():
		return

	# Clean dark frosted pill bar (no arrows over the panorama photo!)
	_compass_strip.draw_rect(Rect2(0, 0, w, h), Color(0.04, 0.06, 0.10, 0.78), true)
	_compass_strip.draw_rect(Rect2(0, 0, w, h), NavTheme.WARN if _off_route else NavTheme.BORDER, false, 1.5)

	# Neighbor direction dots across ±90° horizon arc
	var cur_id := str(_current_node["id"])
	var span := 180.0
	for e: Dictionary in _graph.get_neighbors(cur_id):
		var nid := str(e["to"])
		var eyaw := _graph.edge_yaw_deg(cur_id, nid)
		var rel := GeoMath.angle_diff_deg(eyaw, _yaw_deg)
		var clamped := clampf(rel, -span * 0.5, span * 0.5)
		var x := w * 0.5 + (clamped / span) * (w - 28.0)
		var is_next := (nid == _next_route_id and not _off_route)
		var is_back := (nid == _prev_route_id and _off_route)
		var col := NavTheme.GOOD if is_next else (NavTheme.WARN if is_back else Color(0.76, 0.84, 0.94, 0.65))
		var r := 6.5 if (is_next or is_back) else 3.5
		_compass_strip.draw_circle(Vector2(x, 15), r, col)

	# Center facing tick
	_compass_strip.draw_line(Vector2(w * 0.5, 2), Vector2(w * 0.5, 25), Color.WHITE, 2.0)

	# Stride fill progress along bottom edge
	if _stride_progress > 0.01:
		_compass_strip.draw_rect(Rect2(2, h - 5, (w - 4) * _stride_progress, 4), NavTheme.GOOD, true)

	# Short text indicator of what lies straight ahead (no cluttering arrows on image)
	var ahead_lbl := get_matched_neighbor_label()
	var msg := "Ahead: %s (walk / W)" % ahead_lbl.left(24) if not ahead_lbl.is_empty() else "Turn phone to face a doorway / dot"
	var msg_col := NavTheme.GOOD if (not _matched_edge.is_empty() and str(_matched_edge["to"]) == _next_route_id and not _off_route) else (NavTheme.WARN if _off_route else NavTheme.TEXT_DIM)
	_compass_strip.draw_string(_font, Vector2(12, h - 11), msg, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, msg_col)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_dragging = mb.pressed
			_last_drag = mb.position
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		var d := mm.position - _last_drag
		_last_drag = mm.position
		_yaw_deg = GeoMath.wrap_deg_360(_yaw_deg - d.x * 0.28)
		_pitch_deg = clampf(_pitch_deg - d.y * 0.22, -55.0, 55.0)
		_update_matched_direction()
		_apply_camera()
