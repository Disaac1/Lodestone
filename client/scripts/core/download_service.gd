class_name DownloadService
extends RefCounted

## Shared HTTP download helper with timeout, relative/absolute redirect handling,
## retry with backoff, progress polling, cancellation, optional HTML/size checks,
## and optional SHA-256 verification.

const SafeArchiveUtils = preload("res://scripts/core/safe_archive_utils.gd")
const DEFAULT_MAX_REDIRECTS: int = 5
const DEFAULT_MAX_RETRIES: int = 2
const DEFAULT_TIMEOUT_SEC: float = 120.0
const RETRYABLE_HTTP_CODES: Array[int] = [429, 502, 503, 504]

class DownloadHandle extends RefCounted:
	var cancelled: bool = false
	var _active_http: HTTPRequest = null
	var _temp_path: String = ""

	func cancel() -> void:
		if cancelled:
			return
		cancelled = true
		if is_instance_valid(_active_http):
			_active_http.cancel_request()
			_active_http.queue_free()
			_active_http = null
		SafeArchiveUtils.cleanup_file(_temp_path)

static func download_file(
	node: Node,
	url: String,
	temp_path: String,
	callback: Callable,
	options: Dictionary = {}
) -> DownloadHandle:
	var handle := DownloadHandle.new()
	handle._temp_path = temp_path
	if not is_instance_valid(node):
		if callback.is_valid():
			callback.call(false, "", "Invalid node context for download.")
		return handle
	_start_attempt(node, handle, url, temp_path, callback, options, 0, 0)
	return handle

static func _start_attempt(
	node: Node,
	handle: DownloadHandle,
	url: String,
	temp_path: String,
	callback: Callable,
	options: Dictionary,
	redirect_depth: int,
	retry_count: int
) -> void:
	if handle.cancelled:
		return
	var max_redirects: int = int(options.get("max_redirects", DEFAULT_MAX_REDIRECTS))
	var max_retries: int = int(options.get("max_retries", DEFAULT_MAX_RETRIES))
	var timeout_sec: float = float(options.get("timeout", DEFAULT_TIMEOUT_SEC))
	var min_bytes: int = int(options.get("min_bytes", 1))
	var reject_html: bool = bool(options.get("reject_html", true))
	var expected_sha256: String = str(options.get("expected_sha256", "")).strip_edges().to_lower()
	var progress_cb: Callable = options.get("progress_callback", Callable())

	if redirect_depth > max_redirects:
		SafeArchiveUtils.cleanup_file(temp_path)
		if callback.is_valid():
			callback.call(false, "", "Exceeded maximum HTTP redirect depth (" + str(max_redirects) + ").")
		return

	SafeArchiveUtils.cleanup_file(temp_path)
	DirAccess.make_dir_recursive_absolute(temp_path.get_base_dir())

	var http := HTTPRequest.new()
	http.use_threads = true
	http.download_chunk_size = 1048576
	http.timeout = timeout_sec
	http.download_file = temp_path
	handle._active_http = http
	node.add_child(http)

	var is_downloading: Array = [true]
	http.request_completed.connect(func(result: int, response_code: int, headers: PackedStringArray, _body: PackedByteArray):
		is_downloading[0] = false
		if handle._active_http == http:
			handle._active_http = null
		if is_instance_valid(http):
			http.queue_free()
		if handle.cancelled:
			SafeArchiveUtils.cleanup_file(temp_path)
			return

		if response_code in [301, 302, 303, 307, 308]:
			var next_url: String = SafeArchiveUtils.resolve_redirect_url(url, headers)
			if next_url != "":
				_start_attempt(node, handle, next_url, temp_path, callback, options, redirect_depth + 1, retry_count)
				return

		if result == HTTPRequest.RESULT_SUCCESS and (response_code == 200 or response_code == 0):
			var validation_err: String = _validate_file(temp_path, min_bytes, reject_html, expected_sha256)
			if validation_err != "":
				SafeArchiveUtils.cleanup_file(temp_path)
				if callback.is_valid():
					callback.call(false, "", validation_err)
				return
			if callback.is_valid():
				callback.call(true, temp_path, "")
			return

		SafeArchiveUtils.cleanup_file(temp_path)
		if retry_count < max_retries and (result != HTTPRequest.RESULT_SUCCESS or RETRYABLE_HTTP_CODES.has(response_code)):
			var next_retry: int = retry_count + 1
			var backoff: float = float(next_retry) * 1.5
			if is_instance_valid(node) and node.get_tree():
				await node.get_tree().create_timer(backoff).timeout
			if not handle.cancelled and is_instance_valid(node):
				_start_attempt(node, handle, url, temp_path, callback, options, redirect_depth, next_retry)
			return

		if callback.is_valid():
			callback.call(false, "", "Download failed (Result: " + str(result) + ", HTTP " + str(response_code) + ").")
	)

	var req_err: Error = http.request(url)
	if req_err != OK:
		is_downloading[0] = false
		handle._active_http = null
		http.queue_free()
		SafeArchiveUtils.cleanup_file(temp_path)
		if callback.is_valid():
			callback.call(false, "", "Failed to start HTTP request (Error: " + str(req_err) + ").")
		return

	if progress_cb.is_valid():
		_poll_progress(node, http, is_downloading, handle, progress_cb)

static func _poll_progress(node: Node, http: HTTPRequest, is_downloading: Array, handle: DownloadHandle, progress_cb: Callable) -> void:
	while is_downloading[0] and not handle.cancelled and is_instance_valid(http) and is_instance_valid(node) and node.get_tree():
		var downloaded: int = http.get_downloaded_bytes()
		var total: int = http.get_body_size()
		var pct: float = (float(downloaded) / float(total) * 100.0) if total > 0 else 0.0
		if progress_cb.is_valid():
			progress_cb.call(pct, downloaded, total)
		await node.get_tree().create_timer(0.1).timeout

static func _validate_file(path: String, min_bytes: int, reject_html: bool, expected_sha256: String) -> String:
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if not file:
		return "Downloaded file could not be opened for verification."
	var size: int = file.get_length()
	var head: PackedByteArray = file.get_buffer(min(size, 64))
	file.close()
	if size < min_bytes:
		return "Downloaded file is too small (" + str(size) + " bytes)."
	if reject_html and size > 0:
		var head_str: String = head.get_string_from_utf8().strip_edges().to_lower()
		if head_str.begins_with("<!doctype") or head_str.begins_with("<html"):
			return "Server returned an HTML error page instead of the requested file."
	if expected_sha256 != "":
		var actual: String = SafeArchiveUtils.calculate_sha256(path)
		if actual != expected_sha256:
			return "Checksum mismatch (expected " + expected_sha256.left(12) + "..., got " + actual.left(12) + "...)."
	return ""
