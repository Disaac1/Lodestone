class_name SaveLifecycleManager
extends RefCounted

## Manages per-room run metadata, stale-patch detection, finished-run archiving,
## selective cache cleanup, and leftover temp-file sweeping.

const DEFAULT_SAVES_DIR: String = "user://saves"
const DEFAULT_TOOLS_DIR: String = "user://tools"
const ARCHIVE_SUBDIR: String = "_archive"
const META_FILENAME: String = "run_meta.json"

static func get_room_dir(room_code: String, saves_dir: String = DEFAULT_SAVES_DIR) -> String:
	return saves_dir.path_join(room_code.strip_edges().to_upper())

static func get_meta_path(room_code: String, saves_dir: String = DEFAULT_SAVES_DIR) -> String:
	return get_room_dir(room_code, saves_dir).path_join(META_FILENAME)

static func load_run_meta(room_code: String, saves_dir: String = DEFAULT_SAVES_DIR) -> Dictionary:
	var meta_path: String = get_meta_path(room_code, saves_dir)
	if not FileAccess.file_exists(meta_path):
		return {}
	var file: FileAccess = FileAccess.open(meta_path, FileAccess.READ)
	if not file:
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	return parsed if parsed is Dictionary else {}

static func save_run_meta(room_code: String, meta: Dictionary, saves_dir: String = DEFAULT_SAVES_DIR) -> bool:
	var room_dir: String = get_room_dir(room_code, saves_dir)
	DirAccess.make_dir_recursive_absolute(room_dir)
	var meta_path: String = room_dir.path_join(META_FILENAME)
	var temp_path: String = meta_path + ".tmp"
	var file: FileAccess = FileAccess.open(temp_path, FileAccess.WRITE)
	if not file:
		return false
	file.store_string(JSON.stringify(meta, "  "))
	file.close()
	if FileAccess.file_exists(meta_path):
		DirAccess.remove_absolute(meta_path)
	var err: Error = DirAccess.rename_absolute(temp_path, meta_path)
	if err != OK:
		if FileAccess.file_exists(temp_path):
			DirAccess.remove_absolute(temp_path)
		return false
	return true

static func update_run_meta(room_code: String, updates: Dictionary, saves_dir: String = DEFAULT_SAVES_DIR) -> Dictionary:
	var meta: Dictionary = load_run_meta(room_code, saves_dir)
	if meta.is_empty():
		meta = {
			"room_code": room_code.strip_edges().to_upper(),
			"status": "active",
			"seed_zip_name": "",
			"games": [],
			"created_at": Time.get_datetime_string_from_system(true)
		}
	for k in updates.keys():
		meta[k] = updates[k]
	meta["last_played_at"] = Time.get_datetime_string_from_system(true)
	save_run_meta(room_code, meta, saves_dir)
	return meta

static func is_seed_cache_current(room_code: String, expected_seed_zip: String, saves_dir: String = DEFAULT_SAVES_DIR) -> bool:
	if expected_seed_zip == "":
		return true
	var meta: Dictionary = load_run_meta(room_code, saves_dir)
	if meta.is_empty():
		return false
	return str(meta.get("seed_zip_name", "")) == expected_seed_zip

static func record_seed_downloaded(room_code: String, seed_zip_name: String, game_name: String = "", saves_dir: String = DEFAULT_SAVES_DIR) -> void:
	var meta: Dictionary = load_run_meta(room_code, saves_dir)
	var games: Array = meta.get("games", []) if meta.get("games") is Array else []
	if game_name != "" and not games.has(game_name):
		games.append(game_name)
	update_run_meta(room_code, {
		"seed_zip_name": seed_zip_name,
		"games": games,
		"status": str(meta.get("status", "active"))
	}, saves_dir)

static func mark_run_finished(room_code: String, saves_dir: String = DEFAULT_SAVES_DIR) -> Dictionary:
	return update_run_meta(room_code, {
		"status": "finished",
		"finished_at": Time.get_datetime_string_from_system(true)
	}, saves_dir)

static func clear_stale_patches(room_code: String, saves_dir: String = DEFAULT_SAVES_DIR) -> int:
	var room_dir: String = get_room_dir(room_code, saves_dir)
	var dir: DirAccess = DirAccess.open(room_dir)
	if not dir:
		return 0
	var removed: int = 0
	dir.list_dir_begin()
	var item: String = dir.get_next()
	while item != "":
		if not dir.current_is_dir():
			var lower: String = item.to_lower()
			if lower.ends_with(".apsave") or lower == META_FILENAME:
				pass
			elif lower.contains(".ap") or lower.ends_with(".zip") or lower.ends_with(".tmp"):
				if DirAccess.remove_absolute(room_dir.path_join(item)) == OK:
					removed += 1
		item = dir.get_next()
	dir.list_dir_end()
	return removed

static func delete_run_cache(room_code: String, keep_saves: bool = false, saves_dir: String = DEFAULT_SAVES_DIR) -> Dictionary:
	var room_dir: String = get_room_dir(room_code, saves_dir)
	if not DirAccess.dir_exists_absolute(room_dir):
		return {"success": true, "removed_files": 0, "error": ""}

	if not keep_saves:
		var ok: bool = ToolManager.remove_dir_recursive(room_dir)
		return {"success": ok, "removed_files": -1, "error": "" if ok else "Failed to remove room directory."}

	var removed: int = clear_stale_patches(room_code, saves_dir)
	return {"success": true, "removed_files": removed, "error": ""}

static func archive_run(room_code: String, remove_source: bool = true, saves_dir: String = DEFAULT_SAVES_DIR) -> Dictionary:
	var clean_code: String = room_code.strip_edges().to_upper()
	var room_dir: String = get_room_dir(clean_code, saves_dir)
	if not DirAccess.dir_exists_absolute(room_dir):
		return {"success": false, "path": "", "error": "No local save directory found for room " + clean_code}

	var archive_dir: String = saves_dir.path_join(ARCHIVE_SUBDIR)
	DirAccess.make_dir_recursive_absolute(archive_dir)
	var stamp: String = Time.get_datetime_string_from_system(true).replace(":", "-").replace("T", "_")
	var archive_path: String = archive_dir.path_join(clean_code + "_" + stamp + ".zip")

	var packer: ZIPPacker = ZIPPacker.new()
	var open_err: Error = packer.open(archive_path, ZIPPacker.APPEND_CREATE)
	if open_err != OK:
		return {"success": false, "path": "", "error": "Failed to create archive (Error " + str(open_err) + ")"}

	var dir: DirAccess = DirAccess.open(room_dir)
	var archived_count: int = 0
	if dir:
		dir.list_dir_begin()
		var item: String = dir.get_next()
		while item != "":
			if not dir.current_is_dir():
				var lower: String = item.to_lower()
				if lower.ends_with(".apsave") or lower == META_FILENAME:
					var f: FileAccess = FileAccess.open(room_dir.path_join(item), FileAccess.READ)
					if f:
						packer.start_file(item)
						packer.write_file(f.get_buffer(f.get_length()))
						packer.close_file()
						f.close()
						archived_count += 1
			item = dir.get_next()
		dir.list_dir_end()
	packer.close()

	if archived_count == 0:
		DirAccess.remove_absolute(archive_path)
		return {"success": false, "path": "", "error": "No save or metadata files found to archive for " + clean_code}

	if remove_source:
		ToolManager.remove_dir_recursive(room_dir)
	return {"success": true, "path": archive_path, "archived_files": archived_count, "error": ""}

static func list_runs(saves_dir: String = DEFAULT_SAVES_DIR) -> Array[Dictionary]:
	var runs: Array[Dictionary] = []
	var dir: DirAccess = DirAccess.open(saves_dir)
	if not dir:
		return runs
	dir.list_dir_begin()
	var item: String = dir.get_next()
	while item != "":
		if dir.current_is_dir() and item != "." and item != ".." and item != ARCHIVE_SUBDIR:
			var full_path: String = saves_dir.path_join(item)
			var meta: Dictionary = load_run_meta(item, saves_dir)
			var size_bytes: int = ToolManager.get_dir_size_bytes(full_path, false)
			runs.append({
				"room_code": item,
				"path": full_path,
				"status": str(meta.get("status", "active")),
				"seed_zip_name": str(meta.get("seed_zip_name", "")),
				"games": meta.get("games", []),
				"last_played_at": str(meta.get("last_played_at", "")),
				"finished_at": str(meta.get("finished_at", "")),
				"size_bytes": size_bytes,
				"formatted_size": ToolManager.format_bytes(size_bytes)
			})
		item = dir.get_next()
	dir.list_dir_end()
	return runs

static func sweep_temp_files(saves_dir: String = DEFAULT_SAVES_DIR, tools_dir: String = DEFAULT_TOOLS_DIR) -> Dictionary:
	var removed: int = 0
	var scan_dirs: Array[String] = [saves_dir, tools_dir, "user://"]
	for d_path in scan_dirs:
		var dir: DirAccess = DirAccess.open(d_path)
		if not dir:
			continue
		dir.list_dir_begin()
		var item: String = dir.get_next()
		while item != "":
			if not dir.current_is_dir():
				var lower: String = item.to_lower()
				if lower.ends_with(".tmp") or lower.begins_with("temp_") or lower == "seed_temp.zip":
					if DirAccess.remove_absolute(d_path.path_join(item)) == OK:
						removed += 1
			elif d_path == saves_dir and item != "." and item != ".." and item != ARCHIVE_SUBDIR:
				var sub_dir_path: String = d_path.path_join(item)
				var sub: DirAccess = DirAccess.open(sub_dir_path)
				if sub:
					sub.list_dir_begin()
					var s_item: String = sub.get_next()
					while s_item != "":
						if not sub.current_is_dir():
							var s_lower: String = s_item.to_lower()
							if s_lower.ends_with(".tmp") or s_lower == "seed_temp.zip" or s_lower == "save_download.zip" or s_lower == "save_upload.zip":
								if DirAccess.remove_absolute(sub_dir_path.path_join(s_item)) == OK:
									removed += 1
						s_item = sub.get_next()
					sub.list_dir_end()
			item = dir.get_next()
		dir.list_dir_end()
	return {"removed_count": removed}
