extends Logger
## Catches the log and the errors for the bug report bundle (bugreport.gd). Godot calls it from any thread, so it
## holds a lock. Its own file because Logger came in Godot 4.5: on an older engine the bundle loads without it
## (a script that names Logger doesn't parse there, and would take the whole loader down with it).

const MAX_LINES := 400        # log lines kept (the newest)
const MAX_ERRORS := 200

var lines: Array[String] = []
var errors: Array[Dictionary] = []
var _lock := Mutex.new()

func _log_message(message: String, error: bool) -> void:
	_lock.lock()
	for line in message.trim_suffix("\n").split("\n"):
		lines.append(("E " if error else "  ") + line)
	if lines.size() > MAX_LINES:
		lines = lines.slice(lines.size() - MAX_LINES)
	_lock.unlock()

func _log_error(function: String, file: String, line: int, code: String, rationale: String,
		_editor_notify: bool, error_type: int, backtraces: Array[ScriptBacktrace]) -> void:
	# file/line are where the engine raised it (push_error's own C++ line, for a script's error). The script's
	# place is in the backtraces, which a release build only keeps with always_track_call_stacks on.
	var stack: Array = []
	for bt in backtraces:
		for i in mini(bt.get_frame_count(), 8):
			stack.append("%s:%d %s" % [bt.get_frame_file(i), bt.get_frame_line(i), bt.get_frame_function(i)])
	_lock.lock()
	errors.append({"time_ms": Time.get_ticks_msec(), "type": ["error", "warning", "script", "shader"][clampi(error_type, 0, 3)],
		"text": rationale if rationale != "" else code, "code": code, "function": function, "file": file, "line": line,
		"stack": stack})
	if errors.size() > MAX_ERRORS:
		errors.pop_front()
	_lock.unlock()

func copy() -> Array:
	_lock.lock()
	var out := [lines.duplicate(), errors.duplicate(true)]
	_lock.unlock()
	return out
