class_name SensorBridge
extends RefCounted

## Tiered zero-cost sensor bridge built for ₹10k-₹20k budget Android phones.
## Tier 0 (100% of phones): Camera + GPS/Sim + Accelerometer Software StepDetector.
## Tier 1 (~85-95%): Adds Magnetometer compass + Gyroscope smooth heading.
## Tier 2 (Optional bonus): Native CampusAndroidSensors plugin (LocationManager / NavIC L5 / Barometer).

const ANDROID_SINGLETON := "CampusAndroidSensors"

var tier: int = 0
var tier_label: String = "Tier 0 (Sim)"
var has_compass: bool = false
var has_gyro: bool = false
var has_barometer: bool = false
var has_native_gps: bool = false

var sim_mode: bool = true
var lat: float = 22.287688
var lon: float = 73.364648
var floor_num: int = 0
var accuracy_m: float = 3.5
var heading_deg: float = 0.0 # 0=N, 90=E, CW
var raw_compass_deg: float = 0.0
var is_indoor: bool = false
var gyro_delta_yaw_deg: float = 0.0
var gyro_delta_pitch_deg: float = 0.0
var tilt_forward_strength: float = 0.0 # 0..1 when user leans/tilts phone forward in Tilt-Walk mode

var step_detector := StepDetector.new()
var _native_singleton: Object = null
var _native_loc_started: bool = false
var _prev_lat: float = 22.287688
var _prev_lon: float = 73.364648


func _init() -> void:
	detect_capabilities()


func detect_capabilities() -> void:
	if OS.get_name() == "Android":
		has_compass = Input.get_magnetometer().length_squared() > 0.001
		has_gyro = Input.get_gyroscope().length_squared() > 0.0001
		if Engine.has_singleton(ANDROID_SINGLETON):
			_native_singleton = Engine.get_singleton(ANDROID_SINGLETON)
			has_native_gps = _native_singleton.has_method("getLastLocation")
			if _native_singleton.has_method("hasBarometer"):
				has_barometer = bool(_native_singleton.call("hasBarometer"))
			sim_mode = not has_native_gps
		else:
			sim_mode = true # Safe fallback until optional Kotlin plugin is bundled
	else:
		sim_mode = true
		has_compass = false
		has_gyro = false
		has_barometer = false

	if has_native_gps and has_barometer:
		tier = 2
		tier_label = "Tier 2 (Full GNSS + Barometer)"
	elif has_compass and has_gyro:
		tier = 1
		tier_label = "Tier 1 (GPS + Compass + Gyro)"
	else:
		tier = 0
		tier_label = "Tier 0 (GPS + Accel%s)" % [" • Sim" if sim_mode else ""]


func set_position_latlon(new_lat: float, new_lon: float, new_floor: int = 0, indoor: bool = false) -> void:
	if GeoMath.haversine_m(_prev_lat, _prev_lon, new_lat, new_lon) > 0.5:
		if not has_compass:
			# Fallback heading from movement course when magnetometer is absent!
			var course := GeoMath.bearing_deg(_prev_lat, _prev_lon, new_lat, new_lon)
			heading_deg = GeoMath.smooth_angle_deg(heading_deg, course, 0.35)
		_prev_lat = new_lat
		_prev_lon = new_lon
	lat = new_lat
	lon = new_lon
	floor_num = new_floor
	is_indoor = indoor


func set_heading_manual(deg: float) -> void:
	heading_deg = GeoMath.wrap_deg_360(deg)


func _try_start_native_location() -> void:
	if _native_singleton == null or _native_loc_started:
		return
	var perms := OS.get_granted_permissions()
	if perms.has("android.permission.ACCESS_FINE_LOCATION") or perms.has("android.permission.ACCESS_COARSE_LOCATION"):
		if _native_singleton.has_method("startLocationUpdates"):
			_native_loc_started = bool(_native_singleton.call("startLocationUpdates", 500))


func read_from_downloads(filename: String) -> String:
	if _native_singleton != null and _native_singleton.has_method("readFromDownloads"):
		return str(_native_singleton.call("readFromDownloads", filename))
	return ""


func update(delta: float) -> bool:
	gyro_delta_yaw_deg = 0.0
	gyro_delta_pitch_deg = 0.0
	tilt_forward_strength = 0.0

	# Always feed accelerometer into software StepDetector (works on 100% of phones!)
	var accel := Input.get_accelerometer()
	var stepped := false
	if accel.length_squared() > 0.01:
		stepped = step_detector.feed_accelerometer(accel, delta)

	if OS.get_name() == "Android":
		var grav := Input.get_gravity()
		if grav.length_squared() < 0.1:
			grav = accel if accel.length_squared() > 0.1 else Vector3(0.0, -9.81, 0.0)
		var gnorm := grav.normalized()
		# Forward tilt detection (phone leaned slightly forward/flat relative to upright eye-level hold)
		# Upright portrait: grav ≈ (0, -9.8, 0). Leaning forward ~22-45° pushes grav.z negative.
		tilt_forward_strength = clampf((-gnorm.z - 0.35) / 0.45, 0.0, 1.0)

		var mag := Input.get_magnetometer()
		if mag.length_squared() > 0.01:
			has_compass = true
			var north_vec := mag - gnorm * mag.dot(gnorm)
			if north_vec.length_squared() > 0.001:
				raw_compass_deg = GeoMath.wrap_deg_360(rad_to_deg(atan2(north_vec.x, north_vec.z)))
				heading_deg = GeoMath.smooth_angle_deg(heading_deg, raw_compass_deg, clampf(delta * 5.0, 0.05, 0.35))

		var gyro := Input.get_gyroscope()
		if gyro.length_squared() > 0.0004: # ~0.02 rad/s deadzone suppresses idle drift
			has_gyro = true
			# Portrait phone held upright facing user:
			# - Rotating phone left/right around vertical axis (+Y) turns yaw clockwise/CCW.
			# - Tilting phone up/down around horizontal axis (+X) adjusts pitch.
			# Sign verified so turning body right pans right inside the 360° panorama.
			gyro_delta_yaw_deg = -rad_to_deg(gyro.y) * delta
			gyro_delta_pitch_deg = rad_to_deg(gyro.x) * delta
			if not has_compass or is_indoor:
				heading_deg = GeoMath.wrap_deg_360(heading_deg + gyro_delta_yaw_deg)

	if _native_singleton != null and not sim_mode:
		_try_start_native_location()
		if _native_singleton.has_method("getLastLocation"):
			var raw: Variant = _native_singleton.call("getLastLocation")
			if raw is Dictionary and bool((raw as Dictionary).get("ok", false)):
				var d := raw as Dictionary
				accuracy_m = float(d.get("accuracy", 10.0))
				set_position_latlon(float(d["lat"]), float(d["lon"]), floor_num, is_indoor)

	return stepped
