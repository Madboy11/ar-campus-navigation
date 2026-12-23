class_name PanoCacheManager
extends RefCounted

## Game-style Ring 0 / 1 / 2 / 3 streaming manager for 360° building panoramas.
## - Ring 0 (Hot): currently rendered node texture
## - Ring 1 (Warm): next lookahead nodes on route + ALL 1-hop neighbor branches (zero load screen on wrong turns!)
## - Ring 2 (Disk LRU): user://pano_cache/ capped to max_disk_bytes (50 MB default)
## - Ring 3 (Unloaded): everything else stays out of RAM completely.

signal pano_ready(node_id: String, texture: Texture2D)

const CACHE_DIR := "user://pano_cache/"
const INDEX_PATH := "user://pano_cache/lru_index.json"
const DEFAULT_MAX_DISK_BYTES := 50 * 1024 * 1024 # 50 MB LRU budget for budget phones

var max_disk_bytes: int = DEFAULT_MAX_DISK_BYTES
var max_ram_textures: int = 8

var hot_node_id: String = ""
var warm_textures: Dictionary = {} # node_id -> Texture2D (Ring 0 + Ring 1)
var _ram_order: Array[String] = [] # oldest first
var _lru_disk: Dictionary = {} # rel_path -> {"bytes": int, "last_used": int}

# Telemetry
var cache_hits: int = 0
var cache_misses: int = 0
var evictions_ram: int = 0
var evictions_disk: int = 0
var _tick: int = 0


func _init(p_max_disk_bytes: int = DEFAULT_MAX_DISK_BYTES) -> void:
	max_disk_bytes = p_max_disk_bytes
	_ensure_cache_dir()
	_load_lru_index()


func update_ring(graph: GraphModel, route_path: Array, current_idx: int, lookahead: int = 2) -> Dictionary:
	var ring := GraphRouter.compute_preload_ring(graph, route_path, current_idx, lookahead)
	hot_node_id = str(ring.get("hot", ""))
	var desired: Array[String] = []
	if not hot_node_id.is_empty():
		desired.append(hot_node_id)
	for wid in ring.get("warm", []):
		desired.append(str(wid))

	# Evict RAM entries no longer inside Ring 0 + Ring 1 (keeps memory lean on ₹10k phones!)
	var desired_set := {}
	for nid in desired:
		desired_set[nid] = true

	var keys_copy := warm_textures.keys()
	for existing_id in keys_copy:
		if not desired_set.has(existing_id):
			warm_textures.erase(existing_id)
			_ram_order.erase(str(existing_id))
			evictions_ram += 1

	# Load hot immediately, then warm neighbors
	var loaded_now: Array[String] = []
	for nid in desired:
		var tex := _ensure_loaded(graph, nid)
		if tex != null:
			loaded_now.append(nid)
			if nid == hot_node_id:
				pano_ready.emit(nid, tex)

	return {"hot": hot_node_id, "warm_ids": desired, "loaded_count": loaded_now.size()}


func get_texture(graph: GraphModel, node_id: String) -> Texture2D:
	if node_id.is_empty():
		return null
	if warm_textures.has(node_id):
		cache_hits += 1
		_touch_ram(node_id)
		return warm_textures[node_id] as Texture2D
	cache_misses += 1
	return _ensure_loaded(graph, node_id)


func clear_all() -> void:
	warm_textures.clear()
	_ram_order.clear()
	hot_node_id = ""
	for rel in _lru_disk.keys():
		var full := CACHE_DIR.path_join(str(rel))
		if FileAccess.file_exists(full):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(full))
	_lru_disk.clear()
	_save_lru_index()


func get_disk_usage_bytes() -> int:
	var total := 0
	for rel in _lru_disk.keys():
		total += int(_lru_disk[rel].get("bytes", 0))
	return total


func get_stats() -> Dictionary:
	return {
		"hot_id": hot_node_id,
		"ram_count": warm_textures.size(),
		"ram_ids": warm_textures.keys(),
		"disk_files": _lru_disk.size(),
		"disk_kb": int(get_disk_usage_bytes() / 1024),
		"max_disk_mb": int(max_disk_bytes / (1024 * 1024)),
		"hits": cache_hits,
		"misses": cache_misses,
		"evictions_ram": evictions_ram,
		"evictions_disk": evictions_disk
	}


func register_disk_entry(rel_path: String, bytes_count: int) -> void:
	_tick += 1
	_lru_disk[rel_path] = {"bytes": bytes_count, "last_used": _tick}
	_evict_disk_if_needed()
	_save_lru_index()


func _ensure_loaded(graph: GraphModel, node_id: String) -> Texture2D:
	if warm_textures.has(node_id):
		_touch_ram(node_id)
		return warm_textures[node_id] as Texture2D
	var n := graph.get_node(node_id)
	var pano_val: Variant = n.get("pano_file", null)
	if pano_val == null or str(pano_val).is_empty():
		return null
	var rel := str(pano_val)
	var tex := _load_pano_texture(rel)
	if tex == null:
		return null
	warm_textures[node_id] = tex
	_touch_ram(node_id)
	_evict_ram_if_needed()
	return tex


func _load_pano_texture(rel: String) -> Texture2D:
	# 1. Check disk LRU cache first (for dynamically downloaded/updated panos)
	var cached_path := CACHE_DIR.path_join(rel)
	if FileAccess.file_exists(cached_path):
		var img := Image.load_from_file(ProjectSettings.globalize_path(cached_path))
		if img != null and not img.is_empty():
			var sz := FileAccess.get_file_as_bytes(cached_path).size()
			register_disk_entry(rel, sz)
			return ImageTexture.create_from_image(img)

	# 2. Bundled offline asset (res://assets/panos/<rel>)
	var res_path := "res://assets/panos/" + rel
	if ResourceLoader.exists(res_path):
		var tex := load(res_path) as Texture2D
		if tex != null:
			_tick += 1
			var est_bytes := 120 * 1024
			if FileAccess.file_exists(res_path):
				est_bytes = FileAccess.get_file_as_bytes(res_path).size()
			_lru_disk[rel] = {"bytes": est_bytes, "last_used": _tick}
			return tex
	var abs_path := ProjectSettings.globalize_path(res_path)
	if FileAccess.file_exists(abs_path):
		var img2 := Image.load_from_file(abs_path)
		if img2 != null and not img2.is_empty():
			var sz2 := FileAccess.get_file_as_bytes(abs_path).size()
			_tick += 1
			_lru_disk[rel] = {"bytes": sz2, "last_used": _tick}
			return ImageTexture.create_from_image(img2)
	return null


func _touch_ram(node_id: String) -> void:
	_ram_order.erase(node_id)
	_ram_order.append(node_id)


func _evict_ram_if_needed() -> void:
	while _ram_order.size() > max_ram_textures:
		var candidate := _ram_order[0]
		if candidate == hot_node_id and _ram_order.size() > 1:
			candidate = _ram_order[1]
		_ram_order.erase(candidate)
		warm_textures.erase(candidate)
		evictions_ram += 1


func _evict_disk_if_needed() -> void:
	while get_disk_usage_bytes() > max_disk_bytes and not _lru_disk.is_empty():
		var oldest_key := ""
		var oldest_tick := 2147483647
		for rel in _lru_disk.keys():
			var t := int(_lru_disk[rel].get("last_used", 0))
			if t < oldest_tick:
				oldest_tick = t
				oldest_key = str(rel)
		if oldest_key.is_empty():
			break
		var full := CACHE_DIR.path_join(oldest_key)
		if FileAccess.file_exists(full):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(full))
		_lru_disk.erase(oldest_key)
		evictions_disk += 1


func _ensure_cache_dir() -> void:
	var abs_dir := ProjectSettings.globalize_path(CACHE_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)


func _load_lru_index() -> void:
	if not FileAccess.file_exists(INDEX_PATH):
		return
	var parser := JSON.new()
	if parser.parse(FileAccess.get_file_as_string(INDEX_PATH)) == OK and parser.data is Dictionary:
		_lru_disk = (parser.data as Dictionary).get("entries", {})
		_tick = int((parser.data as Dictionary).get("tick", 0))


func _save_lru_index() -> void:
	_ensure_cache_dir()
	var f := FileAccess.open(INDEX_PATH, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({"tick": _tick, "entries": _lru_disk}))
	f.close()
