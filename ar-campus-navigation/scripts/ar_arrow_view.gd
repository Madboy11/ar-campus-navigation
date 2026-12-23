class_name ArArrowView
extends Control

## Outdoor AR directional view.
## Uses Godot 4.7 native CameraServer/CameraFeed on Android (₹0, works on non-ARCore ₹10k phones!)
## and a clean stylized sky/horizon backdrop on desktop/simulator.
## Renders a smooth 3D world-space chevron arrow aligned to (target_bearing - heading_deg).

var target_bearing_deg: float = 0.0
var user_heading_deg: float = 0.0
var distance_m: float = 0.0
var target_label: String = "Select a destination"
var is_navigating: bool = false

var _vp_container: SubViewportContainer
var _vp: SubViewport
var _arrow_root: Node3D
var _smooth_rel_deg: float = 0.0
var _pulse_t: float = 0.0
var _compass_bar: Control
var _turn_hint_lbl: Label
var _cam_feed: CameraFeed = null
var _cam_tex_rect: TextureRect
var _font: Font


func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font = ThemeDB.fallback_font
	_build_view()
	_try_init_android_camera()


func _build_view() -> void:
	# Stylized atmospheric backdrop (replaced by live CameraFeed on Android)
	var sky := ColorRect.new()
	sky.color = Color(0.06, 0.11, 0.18)
	sky.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	sky.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(sky)

	var ground := ColorRect.new()
	ground.color = Color(0.04, 0.065, 0.105)
	ground.anchor_top = 0.56
	ground.anchor_right = 1.0
	ground.anchor_bottom = 1.0
	ground.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(ground)

	var horizon := ColorRect.new()
	horizon.color = Color(0.22, 0.74, 0.97, 0.25)
	horizon.anchor_top = 0.558
	horizon.anchor_bottom = 0.562
	horizon.anchor_right = 1.0
	horizon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(horizon)

	_cam_tex_rect = TextureRect.new()
	_cam_tex_rect.visible = false
	_cam_tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_cam_tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_cam_tex_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_cam_tex_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_cam_tex_rect)

	# 3D Arrow SubViewport (transparent background so camera shows through!)
	_vp_container = SubViewportContainer.new()
	_vp_container.stretch = true
	_vp_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vp_container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_vp_container)

	_vp = SubViewport.new()
	_vp.own_world_3d = true
	_vp.transparent_bg = true
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.size = Vector2i(540, 720)
	_vp_container.add_child(_vp)

	var root3d := Node3D.new()
	_vp.add_child(root3d)

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-42.0, 28.0, 0.0)
	light.light_energy = 1.4
	root3d.add_child(light)

	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.65, 0.80, 1.0)
	env.ambient_light_energy = 0.8
	var we := WorldEnvironment.new()
	we.environment = env
	root3d.add_child(we)

	var cam := Camera3D.new()
	cam.look_at_from_position(Vector3(0.0, 1.25, 3.6), Vector3(0.0, 0.25, 0.0), Vector3.UP)
	cam.fov = 52.0
	cam.current = true
	root3d.add_child(cam)

	_arrow_root = _create_sleek_chevron()
	_arrow_root.position = Vector3(0.0, 0.25, 0.0)
	root3d.add_child(_arrow_root)

	# Compass tape overlay
	_compass_bar = Control.new()
	_compass_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_compass_bar.anchor_left = 0.08
	_compass_bar.anchor_right = 0.92
	_compass_bar.offset_top = 82
	_compass_bar.offset_bottom = 114
	_compass_bar.draw.connect(_draw_compass)
	add_child(_compass_bar)

	# Turn hint pill
	_turn_hint_lbl = Label.new()
	_turn_hint_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_turn_hint_lbl.anchor_left = 0.1
	_turn_hint_lbl.anchor_right = 0.9
	_turn_hint_lbl.anchor_top = 0.63
	_turn_hint_lbl.anchor_bottom = 0.69
	_turn_hint_lbl.add_theme_font_size_override("font_size", 18)
	_turn_hint_lbl.add_theme_color_override("font_color", Color.WHITE)
	_turn_hint_lbl.text = "Ready to navigate"
	add_child(_turn_hint_lbl)


func _create_sleek_chevron() -> Node3D:
	var root := Node3D.new()
	var mat_body := StandardMaterial3D.new()
	mat_body.albedo_color = Color(0.14, 0.72, 0.98)
	mat_body.emission_enabled = true
	mat_body.emission = Color(0.06, 0.44, 0.78)
	mat_body.emission_energy_multiplier = 0.9
	mat_body.roughness = 0.22
	mat_body.metallic = 0.35

	var mat_tip := StandardMaterial3D.new()
	mat_tip.albedo_color = Color(0.18, 0.95, 0.58)
	mat_tip.emission_enabled = true
	mat_tip.emission = Color(0.10, 0.85, 0.48)
	mat_tip.emission_energy_multiplier = 1.2

	# Built along -Z forward so yaw=0 points straight ahead away from camera!
	var wing_l := MeshInstance3D.new()
	var box_l := BoxMesh.new()
	box_l.size = Vector3(0.24, 0.16, 1.35)
	wing_l.mesh = box_l
	wing_l.material_override = mat_body
	wing_l.position = Vector3(-0.42, 0.0, 0.10)
	wing_l.rotation_degrees = Vector3(0.0, -34.0, 0.0)
	root.add_child(wing_l)

	var wing_r := MeshInstance3D.new()
	wing_r.mesh = box_l
	wing_r.material_override = mat_body
	wing_r.position = Vector3(0.42, 0.0, 0.10)
	wing_r.rotation_degrees = Vector3(0.0, 34.0, 0.0)
	root.add_child(wing_r)

	var stem := MeshInstance3D.new()
	var box_s := BoxMesh.new()
	box_s.size = Vector3(0.28, 0.12, 0.72)
	stem.mesh = box_s
	stem.material_override = mat_body
	stem.position = Vector3(0.0, -0.02, 0.55)
	root.add_child(stem)

	var nose := MeshInstance3D.new()
	var prism := CylinderMesh.new()
	prism.top_radius = 0.0
	prism.bottom_radius = 0.24
	prism.height = 0.46
	prism.radial_segments = 4
	nose.mesh = prism
	nose.material_override = mat_tip
	nose.position = Vector3(0.0, 0.0, -0.62)
	nose.rotation_degrees = Vector3(-90.0, 45.0, 0.0)
	root.add_child(nose)

	return root


func _try_init_android_camera() -> void:
	if OS.get_name() != "Android":
		return
	CameraServer.set_monitoring_feeds(true)
	if CameraServer.get_feed_count() > 0:
		_cam_feed = CameraServer.get_feed(0)
		if _cam_feed != null:
			_cam_feed.feed_is_active = true
			var ctex := CameraTexture.new()
			ctex.camera_feed_id = _cam_feed.get_id()
			_cam_tex_rect.texture = ctex
			_cam_tex_rect.visible = true


func update_guidance(nav_active: bool, bearing_deg: float, heading_deg: float, dist_m: float, label: String) -> void:
	is_navigating = nav_active
	target_bearing_deg = bearing_deg
	user_heading_deg = heading_deg
	distance_m = dist_m
	target_label = label


func _process(delta: float) -> void:
	_pulse_t += delta
	_arrow_root.visible = is_navigating
	if is_navigating:
		var rel := GeoMath.angle_diff_deg(target_bearing_deg, user_heading_deg)
		var diff := GeoMath.angle_diff_deg(rel, _smooth_rel_deg)
		_smooth_rel_deg += diff * clampf(delta * 8.0, 0.05, 0.5)
		_arrow_root.rotation_degrees = Vector3(0.0, -_smooth_rel_deg, 0.0)
		_arrow_root.position.y = 0.28 + sin(_pulse_t * 3.0) * 0.08

		var abs_rel := absf(rel)
		var turn := "Go straight"
		if abs_rel > 140.0:
			turn = "Turn around (%d°)" % int(abs_rel)
		elif abs_rel > 22.0:
			turn = "Turn %s (%d°)" % ["right" if rel > 0.0 else "left", int(abs_rel)]
		_turn_hint_lbl.text = "%s • %s to %s" % [turn, GeoMath.format_distance(distance_m), target_label.left(20)]
	else:
		_turn_hint_lbl.text = "Tap Search to pick a building or room"
	_compass_bar.queue_redraw()


func _draw_compass() -> void:
	var w := _compass_bar.size.x
	var h := _compass_bar.size.y
	_compass_bar.draw_rect(Rect2(0, 0, w, h), Color(0.04, 0.06, 0.10, 0.72), true)
	_compass_bar.draw_rect(Rect2(0, 0, w, h), NavTheme.BORDER, false, 1.0)
	var span := 120.0
	for deg in range(0, 360, 15):
		var rel := GeoMath.angle_diff_deg(float(deg), user_heading_deg)
		if absf(rel) > span * 0.5:
			continue
		var x := w * 0.5 + (rel / span) * w
		var major := (deg % 45 == 0)
		_compass_bar.draw_line(Vector2(x, h - (10 if major else 5)), Vector2(x, h), NavTheme.ACCENT if deg == 0 else NavTheme.TEXT_DIM, 2.0 if major else 1.0)
		if major:
			var card := GeoMath.cardinal_label(float(deg))
			_compass_bar.draw_string(_font, Vector2(x - 8, 17), card, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, NavTheme.WARN if deg == 0 else NavTheme.TEXT)
	# Center indicator
	_compass_bar.draw_line(Vector2(w * 0.5, 0), Vector2(w * 0.5, h), NavTheme.GOOD, 2.0)
	if is_navigating:
		var trel := clampf(GeoMath.angle_diff_deg(target_bearing_deg, user_heading_deg), -span * 0.5, span * 0.5)
		var tx := w * 0.5 + (trel / span) * w
		_compass_bar.draw_circle(Vector2(tx, h - 14), 5.0, NavTheme.GOOD)
