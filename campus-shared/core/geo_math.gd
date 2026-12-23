class_name GeoMath
extends RefCounted

## Pure GDScript geographic & navigation math helpers.
## Works on every platform with zero external APIs.

const EARTH_RADIUS_M := 6371000.0
const WALKING_SPEED_MPS := 1.35 # ~4.86 km/h comfortable campus walk


static func haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
	var rlat1 := deg_to_rad(lat1)
	var rlat2 := deg_to_rad(lat2)
	var dlat := deg_to_rad(lat2 - lat1)
	var dlon := deg_to_rad(lon2 - lon1)
	var sin_dlat := sin(dlat * 0.5)
	var sin_dlon := sin(dlon * 0.5)
	var a := sin_dlat * sin_dlat + cos(rlat1) * cos(rlat2) * sin_dlon * sin_dlon
	a = clampf(a, 0.0, 1.0)
	return EARTH_RADIUS_M * 2.0 * atan2(sqrt(a), sqrt(1.0 - a))


static func bearing_deg(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
	var rlat1 := deg_to_rad(lat1)
	var rlat2 := deg_to_rad(lat2)
	var dlon := deg_to_rad(lon2 - lon1)
	var y := sin(dlon) * cos(rlat2)
	var x := cos(rlat1) * sin(rlat2) - sin(rlat1) * cos(rlat2) * cos(dlon)
	return wrap_deg_360(rad_to_deg(atan2(y, x)))


## Converts lat/lon offset relative to origin into local East(+X), North(+Y) metres.
static func latlon_to_en_m(lat: float, lon: float, origin_lat: float, origin_lon: float) -> Vector2:
	var north := deg_to_rad(lat - origin_lat) * EARTH_RADIUS_M
	var east := deg_to_rad(lon - origin_lon) * EARTH_RADIUS_M * cos(deg_to_rad(origin_lat))
	return Vector2(east, north)


static func en_m_to_latlon(east_m: float, north_m: float, origin_lat: float, origin_lon: float) -> Vector2:
	var dlat := rad_to_deg(north_m / EARTH_RADIUS_M)
	var cos_lat := maxf(0.0001, cos(deg_to_rad(origin_lat)))
	var dlon := rad_to_deg(east_m / (EARTH_RADIUS_M * cos_lat))
	return Vector2(origin_lat + dlat, origin_lon + dlon)


## Compass bearing (0=N, 90=E, CW) from a 2D East-North vector (indoor_xy or EN metres).
static func en_bearing_deg(from_xy: Vector2, to_xy: Vector2) -> float:
	var d := to_xy - from_xy
	if d.length_squared() < 1e-6:
		return 0.0
	return wrap_deg_360(rad_to_deg(atan2(d.x, d.y)))


static func wrap_deg_360(deg: float) -> float:
	var v := fmod(deg, 360.0)
	if v < 0.0:
		v += 360.0
	return v


static func angle_diff_deg(target_deg: float, current_deg: float) -> float:
	var diff := fmod(target_deg - current_deg + 540.0, 360.0) - 180.0
	return diff


static func smooth_angle_deg(current_deg: float, target_deg: float, alpha: float) -> float:
	return wrap_deg_360(current_deg + angle_diff_deg(target_deg, current_deg) * clampf(alpha, 0.0, 1.0))


static func cardinal_label(deg: float) -> String:
	var dirs := ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
	var idx := int(round(wrap_deg_360(deg) / 45.0)) % 8
	return dirs[idx]


static func format_distance(meters: float) -> String:
	if meters < 1000.0:
		return "%d m" % int(round(meters))
	return "%.2f km" % (meters / 1000.0)


static func format_eta_min(meters: float) -> String:
	var mins := maxf(1.0, ceil(meters / (WALKING_SPEED_MPS * 60.0)))
	return "%d min" % int(mins)


static func format_floor(floor_num: int) -> String:
	if floor_num == 0:
		return "G"
	if floor_num < 0:
		return "B%d" % absi(floor_num)
	return "%dF" % floor_num


## Weighted stationary GPS average (weight = 1 / max(accuracy, 0.5)^2) with 2-sigma outlier rejection.
## Each sample: {"lat": float, "lon": float, "accuracy_m": float, "alt_m": float (optional)}
static func weighted_gnss_average(samples: Array) -> Dictionary:
	if samples.is_empty():
		return {"valid": false, "sample_count": 0}

	var w_sum := 0.0
	var lat_sum := 0.0
	var lon_sum := 0.0
	var alt_sum := 0.0
	var alt_w := 0.0
	for s: Dictionary in samples:
		var acc := maxf(float(s.get("accuracy_m", 10.0)), 0.5)
		var w := 1.0 / (acc * acc)
		lat_sum += float(s["lat"]) * w
		lon_sum += float(s["lon"]) * w
		w_sum += w
		if s.has("alt_m") and s["alt_m"] != null:
			alt_sum += float(s["alt_m"]) * w
			alt_w += w

	var rough_lat := lat_sum / w_sum
	var rough_lon := lon_sum / w_sum

	# Robust outlier rejection via median + MAD (resists single huge multipath spike masking!)
	var kept: Array = []
	if samples.size() >= 4:
		var dists: Array[float] = []
		for s: Dictionary in samples:
			dists.append(haversine_m(rough_lat, rough_lon, float(s["lat"]), float(s["lon"])))
		var sorted_d := dists.duplicate()
		sorted_d.sort()
		var med_d := _median(sorted_d)
		var abs_devs: Array[float] = []
		for d in dists:
			abs_devs.append(absf(d - med_d))
		abs_devs.sort()
		var mad := _median(abs_devs)
		var threshold := maxf(med_d + 3.0 * 1.4826 * mad, 3.0)
		for idx in samples.size():
			if dists[idx] <= threshold:
				kept.append(samples[idx])
		if kept.is_empty():
			kept = samples
	else:
		kept = samples

	w_sum = 0.0
	lat_sum = 0.0
	lon_sum = 0.0
	alt_sum = 0.0
	alt_w = 0.0
	var best_acc := 999.0
	for s: Dictionary in kept:
		var acc := maxf(float(s.get("accuracy_m", 10.0)), 0.5)
		best_acc = minf(best_acc, acc)
		var w := 1.0 / (acc * acc)
		lat_sum += float(s["lat"]) * w
		lon_sum += float(s["lon"]) * w
		w_sum += w
		if s.has("alt_m") and s["alt_m"] != null:
			alt_sum += float(s["alt_m"]) * w
			alt_w += w

	var final_lat := lat_sum / w_sum
	var final_lon := lon_sum / w_sum
	# Combined standard error decreases with sqrt(n)
	var est_acc := 1.0 / sqrt(w_sum)
	var spread_max := 0.0
	for s: Dictionary in kept:
		spread_max = maxf(spread_max, haversine_m(final_lat, final_lon, float(s["lat"]), float(s["lon"])))

	return {
		"valid": true,
		"lat": final_lat,
		"lon": final_lon,
		"alt_m": (alt_sum / alt_w) if alt_w > 0.0 else null,
		"accuracy_m": maxf(est_acc, minf(best_acc * 0.65, 1.5)),
		"spread_m": spread_max,
		"sample_count": samples.size(),
		"kept_count": kept.size(),
		"rejected_count": samples.size() - kept.size(),
		"plus_code": PlusCode.encode(final_lat, final_lon, 11)
	}


static func _median(sorted_vals: Array[float]) -> float:
	var n := sorted_vals.size()
	if n == 0:
		return 0.0
	if (n % 2) == 1:
		return sorted_vals[int(n / 2)]
	return (sorted_vals[int(n / 2) - 1] + sorted_vals[int(n / 2)]) * 0.5


## Projects point P onto segment AB in 2D local space and returns closest point & distance.
static func closest_point_on_segment(p: Vector2, a: Vector2, b: Vector2) -> Dictionary:
	var ab := b - a
	var len_sq := ab.length_squared()
	var t := 0.0
	if len_sq > 1e-6:
		t = clampf((p - a).dot(ab) / len_sq, 0.0, 1.0)
	var proj := a + ab * t
	return {"point": proj, "t": t, "dist": p.distance_to(proj)}
