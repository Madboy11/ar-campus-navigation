class_name ArArrowView
extends Control

## Outdoor AR Camera + Original Navigation Arrow.fbx view.
## - Proper Android CameraFeed YCbCr (FEED_Y_IMAGE + FEED_CBCR_IMAGE) -> RGB shader (NO magenta!).
## - Waits for Android CAMERA runtime permission before binding the back camera (FEED_BACK).
## - Loads the user's original assets/models/navigation_arrow.fbx with its Vibrant Blue materials.

const ARROW_FBX_PATH := "res://assets/models/navigation_arrow.fbx"

const YCBCR_SHADER_CODE := """
shader_type canvas_item;
uniform sampler2D y_tex : filter_linear, repeat_disable;
uniform sampler2D uv_tex : filter_linear, repeat_disable;
uniform bool is_ycbcr = true;
uniform bool swap_uv = false;
uniform int rot_steps = 1; // 1 = 90° CW for portrait back camera on Android
uniform float feed_aspect = 1.3333;
uniform float view_aspect = 0.5625;

vec2 apply_cover_uv(vec2 uv) {
	// First rotate sensor landscape UVs into portrait orientation
	vec2 r = uv;
	if (rot_steps == 1) {
		r = vec2(uv.y, 1.0 - uv.x);
	} else if (rot_steps == 2) {
		r = vec2(1.0 - uv.x, 1.0 - uv.y);
	} else if (rot_steps == 3) {
		r = vec2(1.0 - uv.y, uv.x);
	}
	// Cover crop so camera fills portrait screen without stretching
	float eff_aspect = (rot_steps == 1 || rot_steps == 3) ? (1.0 / max(feed_aspect, 0.01)) : feed_aspect;
	vec2 c = r - vec2(0.5);
	if (view_aspect < eff_aspect) {
		c.x *= view_aspect / eff_aspect;
	} else {
		c.y *= eff_aspect / view_aspect;
	}
	return clamp(c + vec2(0.5), vec2(0.0), vec2(1.0));
}

void fragment() {
	vec2 uv = apply_cover_uv(UV);
	if (!is_ycbcr) {
		COLOR = vec4(texture(y_tex, uv).rgb, 1.0);
	} else {
		float y_raw = texture(y_tex, uv).r;
		vec2 c = texture(uv_tex, uv).rg;
		float u = (swap_uv ? c.g : c.r) - 0.5;
		float v = (swap_uv ? c.r : c.g) - 0.5;
		float y = max(y_raw - 0.062745, 0.0) * 1.16438;
		float r = y + 1.59603 * v;
		float g = y - 0.39176 * u - 0.81297 * v;
		float b = y + 2.01723 * u;
		COLOR = vec4(clamp(vec3(r, g, b), 0.0, 1.0), 1.0);
	}
}
"""

var target_bearing_deg: float = 0.0
var user_heading_deg: float = 0.0
var distance_m: float = 0.0
var target_label: String = ""
var is_navigating: bool = false
var camera_status: String = "Waiting"

var _cam_rect: ColorRect
var _cam_shader_mat: ShaderMaterial
var _cam_feed: CameraFeed = null
var _cam_poll_t: float = 0.0
var _cam_started: bool = false
var _cam_y_tex: CameraTexture
var _cam_uv_tex: CameraTexture
var _cam_rot_steps: int = 1
var _cam_swap_uv: bool = false

var _vp_container: SubViewportContainer
var _vp: SubViewport
var _arrow_root: Node3D
var _smooth_rel_deg: float = 0.0
var _pulse_t: float = 0.0
var _compass_bar: Control
var _turn_hint_lbl: Label
var _font: Font


func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font = ThemeDB.fallback_font
	_build_view()
	_try_init_android_camera()


func _build_view() -> void:
	# Clean dark atmospheric backdrop (visible on desktop or before Android camera starts)
	var sky := ColorRect.new()
	sky.color = Color(0.055, 0.090, 0.145)
	sky.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	sky.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(sky)

	var ground := ColorRect.new()
	ground.color = Color(0.035, 0.055, 0.090)
	ground.anchor_top = 0.56
	ground.anchor_right = 1.0
	ground.anchor_bottom = 1.0
	ground.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(ground)

	# Full-screen Android camera shader surface (handles YCbCr & RGB cleanly!)
	_cam_rect = ColorRect.new()
	_cam_rect.visible = false
	_cam_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_cam_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = YCBCR_SHADER_CODE
	_cam_shader_mat = ShaderMaterial.new()
	_cam_shader_mat.shader = sh
	_cam_rect.material = _cam_shader_mat
	add_child(_cam_rect)

	# Transparent 3D overlay SubViewport for the original Navigation Arrow.fbx
	_vp_container = SubViewportContainer.new()
	_vp_container.stretch = true
	_vp_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vp_container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_vp_container)

	_vp = SubViewport.new()
	_vp.own_world_3d = true
	_vp.transparent_bg = true
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.size = Vector2i(540, 960)
	_vp_container.add_child(_vp)

	var root3d := Node3D.new()
	_vp.add_child(root3d)

	var key_light := DirectionalLight3D.new()
	key_light.rotation_degrees = Vector3(-45.0, 28.0, 0.0)
	key_light.light_energy = 1.6
	root3d.add_child(key_light)

	var fill_light := DirectionalLight3D.new()
	fill_light.rotation_degrees = Vector3(20.0, -145.0, 0.0)
	fill_light.light_energy = 0.65
	root3d.add_child(fill_light)

	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.86, 1.0)
	env.ambient_light_energy = 0.9
	var we := WorldEnvironment.new()
	we.environment = env
	root3d.add_child(we)

	var cam := Camera3D.new()
	cam.look_at_from_position(Vector3(0.0, 1.35, 3.8), Vector3(0.0, 0.20, 0.0), Vector3.UP)
	cam.fov = 54.0
	cam.current = true
	root3d.add_child(cam)

	_arrow_root = _load_original_arrow()
	_arrow_root.position = Vector3(0.0, 0.20, 0.0)
	root3d.add_child(_arrow_root)

	# Compass tape overlay
	_compass_bar = Control.new()
	_compass_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_compass_bar.anchor_left = 0.06
	_compass_bar.anchor_right = 0.94
	_compass_bar.offset_top = 80
	_compass_bar.offset_bottom = 112
	_compass_bar.draw.connect(_draw_compass)
	add_child(_compass_bar)

	# Clean bottom turn hint (above bottom card)
	_turn_hint_lbl = Label.new()
	_turn_hint_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_turn_hint_lbl.anchor_left = 0.06
	_turn_hint_lbl.anchor_right = 0.94
	_turn_hint_lbl.anchor_top = 1.0
	_turn_hint_lbl.anchor_bottom = 1.0
	_turn_hint_lbl.offset_top = -218
	_turn_hint_lbl.offset_bottom = -184
	_turn_hint_lbl.add_theme_font_size_override("font_size", 16)
	_turn_hint_lbl.add_theme_color_override("font_color", Color.WHITE)
	_turn_hint_lbl.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
	_turn_hint_lbl.add_theme_constant_override("shadow_offset_y", 1)
	_turn_hint_lbl.text = ""
	add_child(_turn_hint_lbl)


func _load_original_arrow() -> Node3D:
	var holder := Node3D.new()
	if ResourceLoader.exists(ARROW_FBX_PATH):
		var ps := load(ARROW_FBX_PATH) as PackedScene
		if ps != null:
			var inst := ps.instantiate() as Node3D
			if inst != null:
				# Original FBX tip points along local +Y -> Godot import (-90,0,0) lays it flat pointing -Z (away from camera)!
				inst.position = Vector3(0.0, -0.35, 0.0)
				inst.scale = Vector3.ONE * 1.15
				holder.add_child(inst)
				return holder
	# Safety fallback only if FBX were ever removed
	var mi := MeshInstance3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 0.35
	cone.height = 1.1
	mi.mesh = cone
	mi.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	holder.add_child(mi)
	return holder


func _try_init_android_camera() -> void:
	if OS.get_name() != "Android":
		camera_status = "Desktop (No Camera)"
		return
	var perms := OS.get_granted_permissions()
	if not perms.has("android.permission.CAMERA"):
		camera_status = "Waiting for CAMERA permission"
		return
	if not _cam_started:
		_cam_started = true
		if not CameraServer.camera_feeds_updated.is_connected(_bind_back_camera_feed):
			CameraServer.camera_feeds_updated.connect(_bind_back_camera_feed)
		CameraServer.set_monitoring_feeds(true)
	_bind_back_camera_feed()


func _bind_back_camera_feed() -> void:
	if _cam_feed != null:
		return
	var feeds := CameraServer.feeds()
	if feeds.is_empty():
		camera_status = "Searching camera feed..."
		return

	# Prefer rear/back camera explicitly
	var chosen: CameraFeed = null
	for f in feeds:
		if f.get_position() == CameraFeed.FEED_BACK:
			chosen = f
			break
	if chosen == null:
		chosen = feeds[0]

	_cam_feed = chosen
	var fmts := _cam_feed.get_formats()
	var fmt_idx := _pick_best_format_index(fmts)
	var fmt_ok := true
	if fmt_idx >= 0:
		fmt_ok = _cam_feed.set_format(fmt_idx, {})
	if not _cam_feed.format_changed.is_connected(_refresh_camera_textures):
		_cam_feed.format_changed.connect(_refresh_camera_textures)
	if not _cam_feed.frame_changed.is_connected(_on_first_camera_frame):
		_cam_feed.frame_changed.connect(_on_first_camera_frame)
	_cam_feed.feed_is_active = true
	_refresh_camera_textures()
	if not fmt_ok:
		camera_status += " (fmt_err)"


func _pick_best_format_index(fmts: Array) -> int:
	if fmts.is_empty():
		return -1
	var best_idx := 0
	var best_score := 999999.0
	for i in fmts.size():
		if not (fmts[i] is Dictionary):
			continue
		var d: Dictionary = fmts[i]
		var w := float(d.get("width", 0))
		var h := float(d.get("height", 0))
		if w <= 0.0 or h <= 0.0:
			continue
		# Target crisp 1280x720 / 1920x1080 preview without overloading budget GPUs
		var score := absf(w - 1280.0) + absf(h - 720.0)
		if score < best_score:
			best_score = score
			best_idx = i
	return best_idx


func _on_first_camera_frame() -> void:
	if _cam_feed != null and _cam_feed.frame_changed.is_connected(_on_first_camera_frame):
		_cam_feed.frame_changed.disconnect(_on_first_camera_frame)
	_refresh_camera_textures()


func _refresh_camera_textures() -> void:
	if _cam_feed == null:
		return
	var dtype := _cam_feed.get_datatype()
	var is_ycbcr := (dtype == CameraFeed.FEED_YCBCR or dtype == CameraFeed.FEED_YCBCR_SEP)
	_cam_y_tex = CameraTexture.new()
	_cam_y_tex.camera_feed_id = _cam_feed.get_id()
	_cam_y_tex.camera_is_active = true
	if is_ycbcr:
		_cam_y_tex.which_feed = CameraServer.FEED_Y_IMAGE
		_cam_uv_tex = CameraTexture.new()
		_cam_uv_tex.camera_feed_id = _cam_feed.get_id()
		_cam_uv_tex.camera_is_active = true
		_cam_uv_tex.which_feed = CameraServer.FEED_CBCR_IMAGE
		_cam_shader_mat.set_shader_parameter("is_ycbcr", true)
		_cam_shader_mat.set_shader_parameter("y_tex", _cam_y_tex)
		_cam_shader_mat.set_shader_parameter("uv_tex", _cam_uv_tex)
	else:
		_cam_y_tex.which_feed = CameraServer.FEED_RGBA_IMAGE
		_cam_shader_mat.set_shader_parameter("is_ycbcr", false)
		_cam_shader_mat.set_shader_parameter("y_tex", _cam_y_tex)

	_cam_shader_mat.set_shader_parameter("rot_steps", _cam_rot_steps)
	_cam_shader_mat.set_shader_parameter("swap_uv", _cam_swap_uv)
	_cam_rect.visible = true
	camera_status = "OK (%s | dt=%d | fmts=%d)" % [_cam_feed.get_name(), dtype, _cam_feed.get_formats().size()]


func cycle_camera_rotation() -> void:
	_cam_rot_steps = (_cam_rot_steps + 1) % 4
	_cam_shader_mat.set_shader_parameter("rot_steps", _cam_rot_steps)


func toggle_camera_uv_swap() -> void:
	_cam_swap_uv = not _cam_swap_uv
	_cam_shader_mat.set_shader_parameter("swap_uv", _cam_swap_uv)


func update_guidance(nav_active: bool, bearing_deg: float, heading_deg: float, dist_m: float, label: String, idle_msg: String = "") -> void:
	is_navigating = nav_active
	target_bearing_deg = bearing_deg
	user_heading_deg = heading_deg
	distance_m = dist_m
	target_label = label
	if not nav_active:
		_turn_hint_lbl.text = idle_msg


func _process(delta: float) -> void:
	_pulse_t += delta
	if OS.get_name() == "Android" and _cam_feed == null:
		_cam_poll_t += delta
		if _cam_poll_t >= 0.7:
			_cam_poll_t = 0.0
			_try_init_android_camera()

	if _cam_rect.visible:
		var vw := maxf(size.x, 1.0)
		var vh := maxf(size.y, 1.0)
		_cam_shader_mat.set_shader_parameter("view_aspect", vw / vh)
		if _cam_feed != null:
			var fmts := _cam_feed.get_formats()
			if not fmts.is_empty():
				var f0: Dictionary = fmts[0]
				var fw := float(f0.get("width", 1280))
				var fh := float(f0.get("height", 720))
				if fh > 0.0:
					_cam_shader_mat.set_shader_parameter("feed_aspect", fw / fh)

	_arrow_root.visible = is_navigating
	if is_navigating:
		var rel := GeoMath.angle_diff_deg(target_bearing_deg, user_heading_deg)
		var diff := GeoMath.angle_diff_deg(rel, _smooth_rel_deg)
		_smooth_rel_deg += diff * clampf(delta * 8.0, 0.05, 0.5)
		_arrow_root.rotation_degrees = Vector3(0.0, -_smooth_rel_deg, 0.0)
		_arrow_root.position.y = 0.22 + sin(_pulse_t * 2.8) * 0.06

		var abs_rel := absf(rel)
		var turn := "Go straight"
		if abs_rel > 140.0:
			turn = "Turn around (%d°)" % int(abs_rel)
		elif abs_rel > 22.0:
			turn = "Turn %s (%d°)" % ["right" if rel > 0.0 else "left", int(abs_rel)]
		_turn_hint_lbl.text = "%s • %s to %s" % [turn, GeoMath.format_distance(distance_m), target_label.left(20)]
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
	_compass_bar.draw_line(Vector2(w * 0.5, 0), Vector2(w * 0.5, h), NavTheme.GOOD, 2.0)
	if is_navigating:
		var trel := clampf(GeoMath.angle_diff_deg(target_bearing_deg, user_heading_deg), -span * 0.5, span * 0.5)
		var tx := w * 0.5 + (trel / span) * w
		_compass_bar.draw_circle(Vector2(tx, h - 14), 5.0, NavTheme.GOOD)
