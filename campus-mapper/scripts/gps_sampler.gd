class_name GpsSampler
extends RefCounted

## Stationary GNSS multi-sample recorder for 3-4m Plus Code capture (11 digits).
## Hooks into optional free native Android plugin `CampusAndroidSensors` when present;
## falls back cleanly to a deterministic desktop/campus simulator for testing.

const ANDROID_SINGLETON := "CampusAndroidSensors"

var use_simulator: bool = true
var sim_base_lat: float = 22.292246
var sim_base_lon: float = 73.363148
var sim_noise_m: float = 3.2
var target_accuracy_m: float = 4.0
var min_samples: int = 8

var samples: Array = []
var latest_fix: Dictionary = {}
var last_average: Dictionary = {}
var is_recording: bool = false
var _rng := RandomNumberGenerator.new()
var _native_singleton: Object = null
var _native_started: bool = false


func _init() -> void:
	_rng.randomize()
	if OS.get_name() == "Android" and Engine.has_singleton(ANDROID_SINGLETON):
		_native_singleton = Engine.get_singleton(ANDROID_SINGLETON)
		use_simulator = false
		_try_start_native()


func _try_start_native() -> void:
	if _native_singleton == null or _native_started:
		return
	var perms := OS.get_granted_permissions()
	if perms.has("android.permission.ACCESS_FINE_LOCATION") or perms.has("android.permission.ACCESS_COARSE_LOCATION"):
		if _native_singleton.has_method("startLocationUpdates"):
			_native_started = bool(_native_singleton.call("startLocationUpdates", 500))


func has_native_gps() -> bool:
	return _native_singleton != null


func save_to_downloads(filename: String, content: String) -> String:
	if _native_singleton != null and _native_singleton.has_method("saveToDownloads"):
		return str(_native_singleton.call("saveToDownloads", filename, content))
	return "ERR:desktop_use_save_json"


func share_json(filename: String, content: String, title: String) -> bool:
	if _native_singleton != null and _native_singleton.has_method("shareGraphJson"):
		return bool(_native_singleton.call("shareGraphJson", filename, content, title))
	return false


func start_recording() -> void:
	samples.clear()
	last_average = {}
	is_recording = true


func stop_recording() -> Dictionary:
	is_recording = false
	last_average = GeoMath.weighted_gnss_average(samples)
	return last_average


func clear() -> void:
	samples.clear()
	last_average = {}
	is_recording = false


func set_sim_location(lat: float, lon: float) -> void:
	sim_base_lat = lat
	sim_base_lon = lon


func poll_fix() -> Dictionary:
	if _native_singleton != null and not use_simulator:
		_try_start_native()
		if _native_singleton.has_method("getLastLocation"):
			var raw: Variant = _native_singleton.call("getLastLocation")
			if raw is Dictionary and bool((raw as Dictionary).get("ok", false)):
				var d := raw as Dictionary
				latest_fix = {
					"lat": float(d["lat"]),
					"lon": float(d["lon"]),
					"alt_m": d.get("alt", null),
					"accuracy_m": float(d.get("accuracy", 20.0)),
					"source": str(d.get("provider", "GNSS"))
				}
				_record_if_active(latest_fix)
				return latest_fix
		# Still waiting for first satellite fix on Android — do NOT mix fake SIM coords into real mapping!
		return {
			"lat": 0.0,
			"lon": 0.0,
			"alt_m": null,
			"accuracy_m": 999.0,
			"source": "WAIT_GPS"
		}

	# Simulated realistic GNSS jitter around base coordinate (Gaussian-like spread)
	var east := (_rng.randf_range(-1.0, 1.0) + _rng.randf_range(-1.0, 1.0)) * 0.5 * sim_noise_m
	var north := (_rng.randf_range(-1.0, 1.0) + _rng.randf_range(-1.0, 1.0)) * 0.5 * sim_noise_m
	var ll := GeoMath.en_m_to_latlon(east, north, sim_base_lat, sim_base_lon)
	var acc := clampf(sim_noise_m * _rng.randf_range(0.7, 1.45), 1.8, 12.0)
	latest_fix = {
		"lat": ll.x,
		"lon": ll.y,
		"alt_m": 42.0 + _rng.randf_range(-2.5, 2.5),
		"accuracy_m": acc,
		"source": "SIM"
	}
	_record_if_active(latest_fix)
	return latest_fix


func _record_if_active(fix: Dictionary) -> void:
	if not is_recording:
		return
	samples.append(fix.duplicate(true))
	last_average = GeoMath.weighted_gnss_average(samples)


func is_ready_to_lock() -> bool:
	if not bool(last_average.get("valid", false)):
		return false
	return int(last_average.get("kept_count", 0)) >= min_samples and float(last_average.get("accuracy_m", 99.0)) <= target_accuracy_m
