extends Node
## RevaMP's profiling for a release build, where Godot's own profiler doesn't exist (no debugger in release
## templates). Two parts:
##   - frame times: the wall time of every frame, the last FRAMES of them, kept from the start; once a second some
##     of Godot's Performance monitors. In bug reports (perf.json) and on the bridge (`perf`).
##   - method timing: game methods named at start (`-- --revamp-time=res://scripts/item.gd::_physics_process,...`,
##     or a mod's `loader.time_method(path, method)`) get a wrapper from the loader that times each call
##     (hooker.gd); `perf` lists calls and time per method. Only top-level methods without await.
##     `--revamp-time=all` times every such method of every game script: a flat profile, at a cost (each call
##     gets two clock reads and a call more).
## `-- --revamp-perf-out=FILE` writes the summary to FILE when the game ends (tests).
## Godot's Performance.TIME_PROCESS and TIME_PHYSICS_PROCESS are the longest of the last second, not the last frame
## (main/main.cpp): hence the frame times of our own.

const FRAMES := 3600         # a minute at 60 frames a second
const MONITORS := ["TIME_FPS", "TIME_PROCESS", "TIME_PHYSICS_PROCESS", "OBJECT_COUNT", "OBJECT_NODE_COUNT",
	"PHYSICS_3D_ACTIVE_OBJECTS", "PHYSICS_3D_COLLISION_PAIRS", "RENDER_TOTAL_DRAW_CALLS_IN_FRAME",
	"RENDER_TOTAL_OBJECTS_IN_FRAME", "MEMORY_STATIC"]

var loader: Node
var keys: PackedStringArray = []     # timed methods, "res://path.gd::method", by id
var calls := PackedInt64Array()
var usec := PackedInt64Array()
var _ring := PackedInt32Array()      # usec per frame
var _count := 0                      # frames recorded since the start (or the last reset)
var _last := 0
var _monitors: Array = []            # [seconds since start, {name: value}], the last 60
var _next_sample := 0
var _lock := Mutex.new()


func _init() -> void:
	_ring.resize(FRAMES)
	process_priority = 1 << 30       # after every other node: a frame's end
	process_mode = Node.PROCESS_MODE_ALWAYS


## Called by the loader for each timed method, before the scripts are rebuilt. Returns the id the wrapper uses.
func add_key(key: String) -> int:
	var i := keys.find(key)
	if i >= 0:
		return i
	keys.append(key)
	calls.append(0)
	usec.append(0)
	return keys.size() - 1


## Called by the wrappers (hooker.gd) after each call of a timed method, on whatever thread called it (the game's
## worker threads too), hence the lock.
func timed(id: int, t: int) -> void:
	_lock.lock()
	calls[id] += 1
	usec[id] += t
	_lock.unlock()


func _ready() -> void:
	loader.add_report_part("perf.json", func() -> Dictionary: return summary(600))
	loader.add_bridge_command("perf", _bridge)


func _exit_tree() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--revamp-perf-out="):
			var f := FileAccess.open(arg.trim_prefix("--revamp-perf-out="), FileAccess.WRITE)
			if f:
				f.store_string(JSON.stringify(summary(), " "))
				f.close()


func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	if _last > 0:
		_ring[_count % FRAMES] = mini(now - _last, 0x7fffffff)
		_count += 1
	_last = now
	if now >= _next_sample:
		_next_sample = now + 1000000
		var m := {}
		for name: String in MONITORS:
			m[name] = Performance.get_monitor(ClassDB.class_get_integer_constant("Performance", name))
		_monitors.append([snappedf(now / 1000000.0, 0.01), m])
		if _monitors.size() > 60:
			_monitors.pop_front()


func reset() -> void:
	_count = 0
	_last = 0
	_lock.lock()
	calls.fill(0)
	usec.fill(0)
	_lock.unlock()


## The last `frames` frames (at most FRAMES) and the timed methods since the start or the last reset.
func summary(frames: int = FRAMES) -> Dictionary:
	var n := mini(mini(frames, FRAMES), _count)
	var f: Array[int] = []
	for i in n:
		f.append(_ring[(_count - n + i) % FRAMES])
	var sorted_f := f.duplicate()
	sorted_f.sort()
	var d := {"frames": n, "frames_total": _count}
	if n > 0:
		var sum := 0
		for x in f:
			sum += x
		d["frame_mean_ms"] = snappedf(sum / 1000.0 / n, 0.001)
		d["frame_p50_ms"] = snappedf(sorted_f[n / 2] / 1000.0, 0.001)
		d["frame_p95_ms"] = snappedf(sorted_f[int(n * 0.95)] / 1000.0, 0.001)
		d["frame_p99_ms"] = snappedf(sorted_f[int(n * 0.99)] / 1000.0, 0.001)
		d["frame_max_ms"] = snappedf(sorted_f[-1] / 1000.0, 0.001)
		# The slowest frames, and how long before the end they were: what a bug report about a hitch wants.
		var worst := []
		for i in n:
			if f[i] >= sorted_f[maxi(0, n - 5)]:
				worst.append({"ms": snappedf(f[i] / 1000.0, 0.01), "frames_before_end": n - 1 - i})
		d["worst"] = worst
	var methods := []
	_lock.lock()
	var calls_now := calls.duplicate()
	var usec_now := usec.duplicate()
	_lock.unlock()
	for i in keys.size():
		methods.append({"method": keys[i], "calls": calls_now[i], "ms": snappedf(usec_now[i] / 1000.0, 0.001),
			"ms_per_frame": snappedf(usec_now[i] / 1000.0 / maxi(_count, 1), 0.0001),
			"us_per_call": snappedf(float(usec_now[i]) / maxi(calls_now[i], 1), 0.01)})
	methods.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["ms"] > b["ms"])
	d["methods"] = methods
	d["monitors"] = _monitors.slice(-10)
	return d


func _bridge(args: String) -> Variant:
	var a := args.strip_edges().split(" ", false)
	if a.size() > 0 and a[0] == "reset":
		reset()
		return "reset"
	return summary(a[0].to_int() if a.size() > 0 and a[0].is_valid_int() else FRAMES)
