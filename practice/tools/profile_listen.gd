extends SceneTree
## The editor's side of Godot's remote debugger, headless, for profiling: a game started with
## `--remote-debug tcp://127.0.0.1:PORT` connects here, and this turns on Godot's own profiler in it (the one the
## editor's Debugger > Profiler shows) and writes what it sends to a JSON file when the game ends.
##
##     godot --headless --script tools/profile_listen.gd -- --port=PORT --out=FILE [--max-functions=N] [--native]
##                                                          [--visual]
##
## Only a debug build sends anything: the editor binary running a project, or a game exported with a debug
## template. A release build has no debugger and refuses `--remote-debug`.
##
## The protocol (Godot 4.8, core/debugger/remote_debugger*.cpp, servers/debugger/servers_debugger.cpp): every message
## is a 32-bit length and a Variant (what var_to_bytes makes), an array [message, thread id, data] both ways. Messages
## to the game must carry the id of the thread that is to handle them (its main thread: the id its own messages
## come with), or the game drops them. "profiler:servers" [true, [max functions per frame, native calls]] turns on the profiler;
## then each frame comes as "servers:profile_frame" (frame, frame/process/physics times, the servers' times, and
## the script functions most expensive in that frame), each function's name once as "servers:function_signature",
## and the Performance monitors once a second as "performance:profile_frame". With --visual also "profiler:visual":
## the renderer's CPU and GPU time per stage of each drawn frame ("visual:profile_frame"; needs a real display).
##
## Phases: the game prints `@@phase NAME FRAME` (and `@@phase end FRAME`); frames from FRAME on count to that phase.

var server := TCPServer.new()
var peer: StreamPeerTCP
var buf := PackedByteArray()
var port := 6007
var out_path := ""
var max_functions := 1000
var native := false
var visual := false
var wait_s := 60.0
var started := 0

var sigs := {}             # id -> function name
var marks: Array = []      # [frame, phase name], in order
var phases := {}           # name -> {"frames": [[frame, frame_s, process_s, physics_s, script_s]], "funcs": {},
                           #          "servers": {}, "visual": {area: [cpu_ms, gpu_ms, frames]}}
var monitors: Array = []   # [process frame at arrival, values]
var monitor_names: Array = []
var errors: Array = []
var output: Array = []
var last_frame := 0
var main_thread := 1       # the game's main thread: 1 in Godot 4 (core/os/thread.cpp), checked against its messages
var enabled := false
var warnings: Array = []


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		var val: String = kv[1] if kv.size() > 1 else ""
		match kv[0]:
			"port": port = val.to_int()
			"out": out_path = val
			"max-functions": max_functions = val.to_int()
			"native": native = true
			"visual": visual = true
			"wait": wait_s = val.to_float()
	for c in ClassDB.class_get_enum_constants("Performance", "Monitor"):
		if c != "MONITOR_MAX":
			monitor_names.append(c)
	if server.listen(port, "127.0.0.1") != OK:
		printerr("profile_listen: can't listen on ", port)
		quit(2)
		return
	print("profile_listen: listening on %d" % port)
	started = Time.get_ticks_msec()


func _process(_delta: float) -> bool:
	if peer == null:
		if server.is_connection_available():
			peer = server.take_connection()
			print("profile_listen: game connected")
			_enable()
		elif Time.get_ticks_msec() - started > wait_s * 1000.0:
			printerr("profile_listen: no game connected in %.0f s" % wait_s)
			_write()
			quit(3)
		return false
	peer.poll()
	if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		_drain()
		print("profile_listen: game gone, writing ", out_path)
		_write()
		quit(0)
		return true
	_drain()
	return false


func _drain() -> void:
	var n := peer.get_available_bytes()
	if n > 0:
		var got := peer.get_data(n)
		if got[0] == OK:
			buf.append_array(got[1])
	while buf.size() >= 4:
		var size := buf.decode_u32(0)
		if buf.size() < 4 + size:
			break
		var msg: Variant = bytes_to_var(buf.slice(4, 4 + size))
		buf = buf.slice(4 + size)
		if msg is Array and msg.size() == 3:
			if str(msg[0]).begins_with("performance:") and int(msg[1]) != main_thread:   # sent from the main loop
				main_thread = int(msg[1])
				_enable()
			_handle(str(msg[0]), msg[2])


func _enable() -> void:
	_send("set_skip_breakpoints", [true])
	_send("set_ignore_error_breaks", [true])
	_send("profiler:servers", [true, [max_functions, native]])
	if visual:
		_send("profiler:visual", [true])
	print("profile_listen: profiler on (main thread %d)" % main_thread)


func _send(message: String, data: Array) -> void:
	var body := var_to_bytes([message, main_thread, data])
	var head := PackedByteArray()
	head.resize(4)
	head.encode_u32(0, body.size())
	peer.put_data(head + body)


func _phase_of(frame: int) -> String:
	var name := "other"
	for m: Array in marks:
		if frame >= m[0]:
			name = m[1]
	return name


func _phase(name: String) -> Dictionary:
	if not phases.has(name):
		phases[name] = {"frames": [], "funcs": {}, "servers": {}, "visual": {}}
	return phases[name]


func _handle(message: String, data: Variant) -> void:
	match message:
		"servers:function_signature":
			sigs[int(data[1])] = str(data[0])
		"servers:profile_frame":
			_frame(data)
		"performance:profile_frame":
			monitors.append([last_frame, data])
		"visual:profile_frame":   # [render frame, 3 × areas, then per area: name, cpu ms, gpu ms]
			var vis: Dictionary = _phase(_phase_of(last_frame))["visual"]
			for j in int(data[1]) / 3:
				var area := str(data[2 + j * 3])
				var v: Array = vis.get(area, [0.0, 0.0, 0])
				v[0] += float(data[3 + j * 3])
				v[1] += float(data[4 + j * 3])
				v[2] += 1
				vis[area] = v
		"output":
			for s: String in data[0]:
				for line in s.split("\n"):
					if line.begins_with("@@phase "):
						var p := line.split(" ")
						marks.append([p[2].to_int(), "" if p[1] == "end" else p[1]])
					elif output.size() < 2000:
						output.append(line)
		"error":   # [h, m, s, ms, file, function, line, error, description, is a warning, call stack...]
			var into := warnings if data.size() > 9 and data[9] else errors
			if into.size() < 200:
				into.append("%s:%s %s %s" % [data[4], data[6], data[7], data[8]])
		"debug_enter":   # a break (should not happen with error breaks ignored): carry on
			_send("continue", [])


## One "servers:profile_frame" (ServersDebugger::ServersProfilerFrame::serialize).
func _frame(a: Array) -> void:
	var frame := int(a[0])
	last_frame = frame
	var ph := _phase(_phase_of(frame))
	ph["frames"].append([frame, a[1], a[2], a[3], a[5]])
	var i := 7
	for s in int(a[6]):
		var server_name := str(a[i])
		var size := int(a[i + 1])
		i += 2
		for j in size / 2:
			var key := "%s/%s" % [server_name, a[i]]
			ph["servers"][key] = ph["servers"].get(key, 0.0) + float(a[i + 1])
			i += 2
	var fsize := int(a[i])
	i += 1
	for j in fsize / 5:
		var name: String = sigs.get(int(a[i]), "?%d" % int(a[i]))
		var f: Array = ph["funcs"].get(name, [0, 0.0, 0.0, 0])
		f[0] += int(a[i + 1])        # calls
		f[1] += float(a[i + 2])      # self time, s
		f[2] += float(a[i + 3])      # total time, s
		f[3] += 1                    # frames it was in the top list
		ph["funcs"][name] = f
		i += 5


func _write() -> void:
	var out := {"phases": {}, "monitors": [], "monitor_names": monitor_names, "errors": errors, "warnings": warnings, "output": output,
		"max_functions": max_functions}
	for name: String in phases:
		var ph: Dictionary = phases[name]
		var funcs := []
		for fname: String in ph["funcs"]:
			var f: Array = ph["funcs"][fname]
			funcs.append({"name": fname, "calls": f[0], "self_s": f[1], "total_s": f[2], "frames": f[3]})
		funcs.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return x["self_s"] > y["self_s"])
		var vis := []
		for area: String in ph["visual"]:
			var v: Array = ph["visual"][area]
			vis.append({"area": area, "cpu_ms": v[0] / maxi(v[2], 1), "gpu_ms": v[1] / maxi(v[2], 1), "frames": v[2]})
		out["phases"][name] = {"frames": ph["frames"], "functions": funcs, "servers": ph["servers"], "visual": vis}
	for m: Array in monitors:
		out["monitors"].append({"frame": m[0], "phase": _phase_of(m[0]), "values": m[1]})
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	if f == null:
		printerr("profile_listen: can't write ", out_path)
		return
	f.store_string(JSON.stringify(out))
	f.close()
