class_name SafeArchiveUtils
extends RefCounted

## Shared safety and execution utilities for archive extraction, HTTP redirects,
## and non-blocking external command execution.

static func is_safe_archive_path(entry_path: String) -> bool:
	var normalized: String = entry_path.replace("\\", "/").strip_edges()
	if normalized == "":
		return false
	# Reject leading slash (Unix absolute or root-relative Windows)
	if normalized.begins_with("/"):
		return false
	# Reject Windows drive letters like "C:/..." or "C:foo"
	if normalized.length() >= 2 and normalized[1] == ":":
		return false
	# Reject path traversal segments
	for segment in normalized.split("/"):
		if segment == "..":
			return false
	return true

static func resolve_redirect_url(base_url: String, headers: PackedStringArray) -> String:
	var location: String = ""
	for header in headers:
		if header.to_lower().begins_with("location:"):
			location = header.substr(9).strip_edges()
			break
	if location == "":
		return ""
	if location.begins_with("http://") or location.begins_with("https://"):
		return location
	# Resolve relative redirect against base URL origin
	var scheme_end: int = base_url.find("://")
	if scheme_end == -1:
		return location
	var path_start: int = base_url.find("/", scheme_end + 3)
	var origin: String = base_url if path_start == -1 else base_url.substr(0, path_start)
	if location.begins_with("/"):
		return origin + location
	var last_slash: int = base_url.rfind("/")
	var base_dir: String = origin + "/" if last_slash <= scheme_end + 2 else base_url.substr(0, last_slash + 1)
	return base_dir + location

static func run_command_async(node: Node, executable: String, args: Array) -> Dictionary:
	var result_box: Array = [{"done": false, "exit_code": -1, "output": ""}]
	WorkerThreadPool.add_task(func():
		var output: Array = []
		var exit_code: int = OS.execute(executable, args, output, true)
		result_box[0] = {
			"done": true,
			"exit_code": exit_code,
			"output": "\n".join(output)
		}
	)
	while not result_box[0].get("done", false):
		if is_instance_valid(node) and node.get_tree():
			await node.get_tree().create_timer(0.05).timeout
		else:
			OS.delay_msec(50)
	return result_box[0]

static func cleanup_file(path: String) -> void:
	if path != "" and FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)

static func calculate_sha256(file_path: String) -> String:
	if not FileAccess.file_exists(file_path):
		return ""
	return FileAccess.get_sha256(file_path).to_lower()
