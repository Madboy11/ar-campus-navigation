class_name PlusCode
extends RefCounted

## Open Location Code (Google Plus Code) encoder & decoder.
## Pure GDScript, zero external API calls.
## 10 digits = ~13.9m x 13.9m, 11 digits = ~2.8m x 3.5m (matches 3-4m target), 12 digits = ~0.6m x 0.9m.

const ALPHABET := "23456789CFGHJMPQRVWX"
const ENCODING_BASE := 20
const SEPARATOR := "+"
const SEPARATOR_POS := 8
const PADDING_CHAR := "0"
const PAIR_CODE_LENGTH := 10
const MAX_DIGIT_COUNT := 15
const GRID_ROWS := 5
const GRID_COLS := 4
const GRID_CODE_LENGTH := 5 # positions 10..14
const LAT_MAX := 90.0
const LON_MAX := 180.0
const PAIR_RESOLUTIONS := [20.0, 1.0, 0.05, 0.0025, 0.000125]


static func encode(lat: float, lon: float, code_length: int = 11) -> String:
	var length := clampi(code_length, 2, MAX_DIGIT_COUNT)
	if length < PAIR_CODE_LENGTH and (length % 2) == 1:
		length += 1

	var c_lat := clampf(lat, -LAT_MAX, LAT_MAX)
	if c_lat == LAT_MAX:
		c_lat -= _compute_lat_precision(length)
	var c_lon := _normalize_lon(lon)

	# Shift to positive ranges
	var adj_lat := c_lat + LAT_MAX
	var adj_lon := c_lon + LON_MAX

	# Avoid floating-point edge truncation on exact cell boundaries
	var extra_eps := 1e-12
	var pair_digits := mini(length, PAIR_CODE_LENGTH)
	var chars := PackedStringArray()
	var i := 0
	while i < pair_digits:
		var place := float(PAIR_RESOLUTIONS[int(i / 2)])
		var lat_idx := clampi(int(floor((adj_lat + extra_eps) / place)), 0, ENCODING_BASE - 1)
		adj_lat -= float(lat_idx) * place
		var lon_idx := clampi(int(floor((adj_lon + extra_eps) / place)), 0, ENCODING_BASE - 1)
		adj_lon -= float(lon_idx) * place
		chars.append(ALPHABET[lat_idx])
		chars.append(ALPHABET[lon_idx])
		i += 2

	# Grid refinement for digits 11..15 (4 cols x 5 rows per digit)
	if length > PAIR_CODE_LENGTH:
		var lat_step := float(PAIR_RESOLUTIONS[4])
		var lon_step := float(PAIR_RESOLUTIONS[4])
		for _g in range(length - PAIR_CODE_LENGTH):
			lat_step /= float(GRID_ROWS)
			lon_step /= float(GRID_COLS)
			var row := clampi(int(floor((adj_lat + extra_eps) / lat_step)), 0, GRID_ROWS - 1)
			var col := clampi(int(floor((adj_lon + extra_eps) / lon_step)), 0, GRID_COLS - 1)
			adj_lat -= float(row) * lat_step
			adj_lon -= float(col) * lon_step
			var idx := row * GRID_COLS + col
			chars.append(ALPHABET[idx])

	var raw := "".join(chars)
	if raw.length() < SEPARATOR_POS:
		raw += PADDING_CHAR.repeat(SEPARATOR_POS - raw.length())
	if raw.length() == SEPARATOR_POS:
		return raw + SEPARATOR
	return raw.substr(0, SEPARATOR_POS) + SEPARATOR + raw.substr(SEPARATOR_POS)


static func is_valid_full(code: String) -> bool:
	var upper := code.strip_edges().to_upper()
	var sep_idx := upper.find(SEPARATOR)
	if sep_idx != SEPARATOR_POS:
		return false
	if upper.count(SEPARATOR) != 1:
		return false
	var stripped := upper.replace(SEPARATOR, "").replace(PADDING_CHAR, "")
	if stripped.length() < 2:
		return false
	# Ensure no non-alphabet characters after padding removal
	var compact := upper.replace(SEPARATOR, "")
	var seen_pad := false
	for idx in compact.length():
		var ch := compact[idx]
		if ch == PADDING_CHAR:
			seen_pad = true
			if idx >= SEPARATOR_POS or (idx % 2) == 1:
				pass
		else:
			if seen_pad:
				return false
			if ALPHABET.find(ch) == -1:
				return false
	# First two chars must stay within valid lat/lon bounds
	var first_lat := ALPHABET.find(compact[0])
	var first_lon := ALPHABET.find(compact[1])
	if first_lat < 0 or first_lat * 20 >= 180:
		return false
	if first_lon < 0 or first_lon * 20 >= 360:
		return false
	return true


static func decode(code: String) -> Dictionary:
	var upper := code.strip_edges().to_upper()
	if not is_valid_full(upper):
		return {"valid": false}

	var compact := upper.replace(SEPARATOR, "").replace(PADDING_CHAR, "")
	var lat_lo := 0.0
	var lon_lo := 0.0
	var lat_res := 20.0
	var lon_res := 20.0

	var pair_digits := mini(compact.length(), PAIR_CODE_LENGTH)
	var i := 0
	while i < pair_digits:
		var place := float(PAIR_RESOLUTIONS[int(i / 2)])
		lat_res = place
		lon_res = place
		lat_lo += float(ALPHABET.find(compact[i])) * place
		lon_lo += float(ALPHABET.find(compact[i + 1])) * place
		i += 2

	if compact.length() > PAIR_CODE_LENGTH:
		for g in range(PAIR_CODE_LENGTH, mini(compact.length(), MAX_DIGIT_COUNT)):
			var idx := ALPHABET.find(compact[g])
			var row := int(idx / GRID_COLS)
			var col := idx % GRID_COLS
			lat_res /= float(GRID_ROWS)
			lon_res /= float(GRID_COLS)
			lat_lo += float(row) * lat_res
			lon_lo += float(col) * lon_res

	var s := lat_lo - LAT_MAX
	var w := lon_lo - LON_MAX
	var n := s + lat_res
	var e := w + lon_res
	var lat_m := lat_res * 111320.0
	var center_lat := (s + n) * 0.5
	var lon_m := lon_res * 111320.0 * cos(deg_to_rad(center_lat))

	return {
		"valid": true,
		"code": upper,
		"lat": center_lat,
		"lon": (w + e) * 0.5,
		"south": s,
		"west": w,
		"north": n,
		"east": e,
		"cell_height_m": lat_m,
		"cell_width_m": lon_m,
		"code_length": compact.length()
	}


static func _normalize_lon(lon: float) -> float:
	var res := fmod(lon + 180.0, 360.0)
	if res < 0.0:
		res += 360.0
	return res - 180.0


static func _compute_lat_precision(length: int) -> float:
	if length <= PAIR_CODE_LENGTH:
		var idx := clampi(int(length / 2) - 1, 0, PAIR_RESOLUTIONS.size() - 1)
		return float(PAIR_RESOLUTIONS[idx])
	return float(PAIR_RESOLUTIONS[4]) / pow(float(GRID_ROWS), float(length - PAIR_CODE_LENGTH))
