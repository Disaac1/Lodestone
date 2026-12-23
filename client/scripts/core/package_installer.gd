class_name PackageInstaller
extends RefCounted

const SafeArchiveUtils = preload("res://scripts/core/safe_archive_utils.gd")

var track_progress_callback: Callable
var progress_bar_callback: Callable

func _init(p_track_progress_callback: Callable, p_progress_bar_callback: Callable) -> void:
	track_progress_callback = p_track_progress_callback
	progress_bar_callback = p_progress_bar_callback

func _progress_bar(value: int) -> String:
	return str(progress_bar_callback.call(value))

func _set_progress(node: Node, text: String) -> void:
	if is_instance_valid(node) and "launch_instructions" in node and is_instance_valid(node.launch_instructions):
		node.launch_instructions.text = text

func _cleanup(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)

func install(
	node: Node,
	download_url: String,
	target_dir: String,
	display_name: String,
	callback: Callable,
	backup_files: Array = [],
	redirect_depth: int = 0
) -> void:
	if redirect_depth > 5:
		callback.call(false, "Exceeded maximum HTTP redirect depth (5) for " + display_name)
		return
	DirAccess.make_dir_recursive_absolute(target_dir)

	var temp_filename: String = "user://temp_" + display_name.validate_filename() + "_" + str(Time.get_ticks_usec()) + ".zip"
	_cleanup(temp_filename)

	var http: HTTPRequest = HTTPRequest.new()
	http.use_threads = true
	http.download_chunk_size = 1048576
	http.timeout = 180.0
	http.download_file = temp_filename
	node.add_child(http)

	var is_downloading: Array = [true]
	http.request_completed.connect(func(result: int, response_code: int, headers: PackedStringArray, _body: PackedByteArray):
		is_downloading[0] = false
		http.queue_free()

		if response_code in [301, 302, 303, 307, 308]:
			var redirect_location: String = SafeArchiveUtils.resolve_redirect_url(download_url, headers)
			if redirect_location != "":
				_cleanup(temp_filename)
				install(node, redirect_location, target_dir, display_name, callback, backup_files, redirect_depth + 1)
				return

		if result != HTTPRequest.RESULT_SUCCESS or (response_code != 200 and response_code != 0):
			_cleanup(temp_filename)
			callback.call(false, "Failed to download " + display_name + " (Result: " + str(result) + ", HTTP " + str(response_code) + ")")
			return

		_set_progress(node, "Installing " + display_name + "...\n\nExtracting files into game folder...\n" + _progress_bar(95))
		if is_instance_valid(node) and node.get_tree():
			await node.get_tree().process_frame

		var zip_reader: ZIPReader = ZIPReader.new()
		var open_error: Error = zip_reader.open(temp_filename)
		if open_error != OK:
			_cleanup(temp_filename)
			callback.call(false, "Failed to open ZIP archive for " + display_name + " (Error: " + str(open_error) + ")")
			return

		var archive_files: PackedStringArray = zip_reader.get_files()
		# Pre-validate archive paths before touching live game files
		for entry in archive_files:
			if not SafeArchiveUtils.is_safe_archive_path(entry):
				zip_reader.close()
				_cleanup(temp_filename)
				callback.call(false, "Rejected unsafe path in " + display_name + " archive: " + entry)
				return

		_backup_files(target_dir, backup_files)
		var total_files: int = archive_files.size()
		var processed_files: int = 0
		var extract_error: String = ""
		for file_path_entry in archive_files:
			processed_files += 1
			var output_path: String = target_dir.path_join(file_path_entry)
			if file_path_entry.ends_with("/"):
				DirAccess.make_dir_recursive_absolute(output_path)
			else:
				DirAccess.make_dir_recursive_absolute(output_path.get_base_dir())
				var output_file: FileAccess = FileAccess.open(output_path, FileAccess.WRITE)
				if not output_file:
					extract_error = "Failed to write file while installing " + display_name + ": " + output_path
					break
				output_file.store_buffer(zip_reader.read_file(file_path_entry))
				output_file.close()

			if processed_files % 10 == 0 or processed_files == total_files:
				var extraction_pct: int = int((float(processed_files) / float(max(total_files, 1))) * 100.0)
				_set_progress(node, "Installing " + display_name + "...\n\nExtracting (" + str(processed_files) + " / " + str(total_files) + ")...\n" + _progress_bar(extraction_pct))
				if is_instance_valid(node) and node.get_tree():
					await node.get_tree().process_frame

		zip_reader.close()
		_cleanup(temp_filename)
		if extract_error != "":
			_restore_backups(target_dir, backup_files)
			callback.call(false, extract_error)
			return
		callback.call(true, target_dir)
	)

	track_progress_callback.call(node, http, display_name, is_downloading)
	var request_error: Error = http.request(download_url)
	if request_error != OK:
		is_downloading[0] = false
		http.queue_free()
		_cleanup(temp_filename)
		callback.call(false, "Failed to start HTTP request for " + display_name + " (Error: " + str(request_error) + ")")

func _backup_files(target_dir: String, backup_files: Array) -> void:
	for backup_item in backup_files:
		var item_path: String = str(backup_item).strip_edges()
		if item_path == "":
			continue
		var original_path: String = target_dir.path_join(item_path)
		var backup_path: String = target_dir.path_join(item_path + ".vanilla.bak")
		if FileAccess.file_exists(original_path) and not FileAccess.file_exists(backup_path):
			DirAccess.copy_absolute(original_path, backup_path)
			print("[Launcher] Backed up vanilla ", item_path, " to: ", backup_path)

func _restore_backups(target_dir: String, backup_files: Array) -> void:
	for backup_item in backup_files:
		var item_path: String = str(backup_item).strip_edges()
		if item_path == "":
			continue
		var original_path: String = target_dir.path_join(item_path)
		var backup_path: String = target_dir.path_join(item_path + ".vanilla.bak")
		if FileAccess.file_exists(backup_path):
			DirAccess.copy_absolute(backup_path, original_path)
			print("[Launcher] Restored vanilla backup for ", item_path, " after failed install.")
