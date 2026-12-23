class_name PatchManager
extends RefCounted

const SafeArchiveUtils = preload("res://scripts/core/safe_archive_utils.gd")
const SaveLifecycleManager = preload("res://scripts/core/save_lifecycle_manager.gd")

var presets: Dictionary
var get_preset_callback: Callable
var saves_dir: String

func _init(p_presets: Dictionary, p_get_preset_callback: Callable, p_saves_dir: String) -> void:
	presets = p_presets
	get_preset_callback = p_get_preset_callback
	saves_dir = p_saves_dir

func is_matching_file(filename: String, patch_extension: String, game_name: String = "") -> bool:
	var filename_lower: String = filename.to_lower()
	var extension_lower: String = patch_extension.to_lower()
	if extension_lower != "" and filename_lower.ends_with(extension_lower):
		return true
	if game_name != "":
		var preset: Dictionary = get_preset_callback.call(game_name)
		var main_extension: String = str(preset.get("patch_extension", "")).to_lower()
		if main_extension != "" and filename_lower.ends_with(main_extension):
			return true
		for alias in preset.get("patch_extension_aliases", []):
			var alias_extension: String = str(alias).to_lower()
			if alias_extension != "" and filename_lower.ends_with(alias_extension):
				return true
		return false
	for preset_value in presets.values():
		var preset: Dictionary = preset_value
		var extensions: Array[String] = []
		var main_extension: String = str(preset.get("patch_extension", "")).to_lower()
		if main_extension != "":
			extensions.append(main_extension)
		for alias in preset.get("patch_extension_aliases", []):
			var alias_extension: String = str(alias).to_lower()
			if not extensions.has(alias_extension):
				extensions.append(alias_extension)
		for candidate in extensions:
			if extension_lower == candidate and filename_lower.ends_with(candidate):
				return true
	return false

func ensure(node: Node, active_game: String, patch_extension: String, callback: Callable) -> void:
	var room_code: String = NetworkManager.room_code
	var download_dir: String = saves_dir.path_join(room_code)
	DirAccess.make_dir_recursive_absolute(download_dir)
	var player_name: String = ""
	for player_info in NetworkManager.players:
		if player_info.get("userId") == NetworkManager.user_id:
			player_name = player_info.get("name", "")
			break

	var expected_seed: String = str(NetworkManager.seed_zip_name)
	if expected_seed != "" and not SaveLifecycleManager.is_seed_cache_current(room_code, expected_seed, saves_dir):
		var cleared: int = SaveLifecycleManager.clear_stale_patches(room_code, saves_dir)
		if cleared > 0:
			print("[PatchManager] Cleared ", cleared, " stale patch file(s) after seed change in room ", room_code)

	var directory: DirAccess = DirAccess.open(download_dir)
	if directory:
		directory.list_dir_begin()
		var file_name: String = directory.get_next()
		while file_name != "":
			if not directory.current_is_dir() and is_matching_file(file_name, patch_extension, active_game) and (player_name == "" or file_name.to_lower().contains(player_name.to_lower())):
				SaveLifecycleManager.record_seed_downloaded(room_code, expected_seed, active_game, saves_dir)
				callback.call(true, download_dir.path_join(file_name))
				return
			file_name = directory.get_next()
		directory.list_dir_end()

	var request: HTTPRequest = HTTPRequest.new()
	request.timeout = 30.0
	node.add_child(request)
	var request_url: String = NetworkManager.get_http_url() + "/api/seeds/" + room_code.uri_encode() + "/player-patch?playerName=" + player_name.uri_encode() + "&gameName=" + active_game.uri_encode() + "&patchExtension=" + patch_extension.uri_encode() + "&userId=" + NetworkManager.user_id.uri_encode()
	request.request_completed.connect(func(result: int, response_code: int, headers: PackedStringArray, body: PackedByteArray):
		request.queue_free()
		if result == HTTPRequest.RESULT_SUCCESS and (response_code == 200 or response_code == 0):
			var filename: String = _filename_from_headers(headers, patch_extension, player_name).get_file()
			var output_path: String = download_dir.path_join(filename)
			var output: FileAccess = FileAccess.open(output_path, FileAccess.WRITE)
			if output:
				output.store_buffer(body)
				output.close()
				SaveLifecycleManager.record_seed_downloaded(room_code, expected_seed, active_game, saves_dir)
				callback.call(true, output_path)
				return
		fallback(node, active_game, patch_extension, callback)
	)
	var request_error: Error = request.request(request_url)
	if request_error != OK:
		request.queue_free()
		fallback(node, active_game, patch_extension, callback)

func fallback(node: Node, active_game: String, patch_extension: String, callback: Callable) -> void:
	var room_code: String = NetworkManager.room_code
	var seed_zip_name: String = str(NetworkManager.seed_zip_name)
	if seed_zip_name == "":
		callback.call(false, "Cannot download seed archive: room has no seed zip name recorded.")
		return
	var download_dir: String = saves_dir.path_join(room_code)
	DirAccess.make_dir_recursive_absolute(download_dir)
	var request: HTTPRequest = HTTPRequest.new()
	request.timeout = 60.0
	node.add_child(request)
	var temp_zip: String = download_dir.path_join("seed_temp_" + str(Time.get_ticks_usec()) + ".zip")
	request.download_file = temp_zip
	request.request_completed.connect(func(result: int, response_code: int, _headers: PackedStringArray, _body: PackedByteArray):
		request.queue_free()
		if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
			if FileAccess.file_exists(temp_zip):
				DirAccess.remove_absolute(temp_zip)
			callback.call(false, "Failed to download seed ZIP from server (Result: " + str(result) + ", HTTP " + str(response_code) + ")")
			return
		var reader: ZIPReader = ZIPReader.new()
		if reader.open(temp_zip) != OK:
			DirAccess.remove_absolute(temp_zip)
			callback.call(false, "Failed to open downloaded seed ZIP.")
			return
		for entry in reader.get_files():
			if entry.ends_with("/") or not SafeArchiveUtils.is_safe_archive_path(entry):
				continue
			var safe_name: String = entry.get_file()
			if safe_name == "":
				continue
			var output: FileAccess = FileAccess.open(download_dir.path_join(safe_name), FileAccess.WRITE)
			if output:
				output.store_buffer(reader.read_file(entry))
				output.close()
		reader.close()
		DirAccess.remove_absolute(temp_zip)
		var directory: DirAccess = DirAccess.open(download_dir)
		if directory:
			directory.list_dir_begin()
			var file_name: String = directory.get_next()
			while file_name != "":
				if not directory.current_is_dir() and is_matching_file(file_name, patch_extension, active_game):
					SaveLifecycleManager.record_seed_downloaded(room_code, seed_zip_name, active_game, saves_dir)
					callback.call(true, download_dir.path_join(file_name))
					return
				file_name = directory.get_next()
			directory.list_dir_end()
		callback.call(false, "Downloaded ZIP successfully but could not find a patch file matching " + patch_extension)
	)
	var req_err: Error = request.request(NetworkManager.get_http_url() + "/api/seeds/" + room_code.uri_encode() + "/outputs/" + seed_zip_name.uri_encode())
	if req_err != OK:
		request.queue_free()
		callback.call(false, "Failed to start seed ZIP download request (Error: " + str(req_err) + ")")

func _filename_from_headers(headers: PackedStringArray, extension: String, player_name: String) -> String:
	for header in headers:
		if header.to_lower().begins_with("content-disposition:") and header.contains("filename="):
			var parts: PackedStringArray = header.split("filename=")
			if parts.size() > 1:
				return parts[1].replace("\"", "").replace("'", "").strip_edges()
	return "AP_" + NetworkManager.room_code + "_" + (player_name if player_name != "" else "Player") + extension
