extends Node
## RevaMP's test bridge (milestone L6): our test scripts drive the game and read its state, as with the Unity dev
## bridge. Off unless the game is started with `-- --revamp-bridge=PORT` (0: any free port). With
## `--revamp-bridge-file=PATH` it writes the port it got into that file.
##
## A line-based TCP server on 127.0.0.1 only: each line is one command, each reply one JSON line, in order. There
## are no threads: the server is polled every frame, and each command runs on the main thread as a coroutine, so a
## command can wait for frames before it answers. One connection's commands run one after another; several
## connections may be open at once.
##
## It is a test tool: anything that can reach the port can call any method in the game. That is why it only listens
## on the loopback address and only when asked to on the command line.
##
## Values are written in Godot's own text format (`Vector3(1, 2, 3)`, `[1, "a"]`, `true`); replies give a value as
## JSON ("value") and in Godot's format ("text"). Mods add commands with `loader.add_bridge_command(name, callable)`:
## callable(args: String) -> Variant, which may await.

const MAX_LINE := 65536

var loader: Node
var port := -1
var _server := TCPServer.new()
var _clients: Array = []          # {"peer": StreamPeerTCP, "buffer": PackedByteArray, "queue": Array, "busy": bool}
var _commands := {}               # name -> [Callable, help]


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var wanted := -1
	var port_file := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--revamp-bridge="):
			wanted = arg.get_slice("=", 1).to_int()
		elif arg.begins_with("--revamp-bridge-file="):
			port_file = arg.get_slice("=", 1)
	if wanted < 0:
		set_process(false)
		return
	if _server.listen(wanted, "127.0.0.1") != OK:
		push_error("[revamp] the bridge can't listen on port %d" % wanted)
		set_process(false)
		return
	port = _server.get_local_port()
	_add_builtins()
	print("[revamp] bridge on 127.0.0.1:%d" % port)
	if port_file != "":
		var f := FileAccess.open(port_file, FileAccess.WRITE)
		if f:
			f.store_string(str(port))
			f.close()


func _exit_tree() -> void:
	_server.stop()


func add_command(name: String, run: Callable, help: String = "") -> void:
	_commands[name] = [run, help]


# --- the connections ---------------------------------------------------------------------------------------------------

func _process(_delta: float) -> void:
	while _server.is_connection_available():
		var peer := _server.take_connection()
		peer.set_no_delay(true)
		_clients.append({"peer": peer, "buffer": PackedByteArray(), "queue": [], "busy": false})
	for c: Dictionary in _clients.duplicate():
		var peer: StreamPeerTCP = c["peer"]
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			_clients.erase(c)
			continue
		var buffer: PackedByteArray = c["buffer"]
		var n := peer.get_available_bytes()
		if n > 0:
			var got := peer.get_partial_data(n)
			if got[0] == OK:
				buffer.append_array(got[1])
		var at := buffer.find(10)
		while at >= 0:
			var line := buffer.slice(0, at).get_string_from_utf8().strip_edges()
			buffer = buffer.slice(at + 1)
			if line != "":
				c["queue"].append(line)
			at = buffer.find(10)
		if buffer.size() > MAX_LINE:
			buffer = PackedByteArray()
			_reply(c, {"ok": false, "error": "line too long"})
		c["buffer"] = buffer
		if not c["busy"] and not c["queue"].is_empty():
			_serve(c)


## Runs the connection's next command; the reply goes out when the command is done, however many frames that takes.
func _serve(c: Dictionary) -> void:
	c["busy"] = true
	var line: String = c["queue"].pop_front()
	var reply: Dictionary = await _run(line)
	_reply(c, reply)
	c["busy"] = false


func _reply(c: Dictionary, reply: Dictionary) -> void:
	var peer: StreamPeerTCP = c["peer"]
	if peer.get_status() == StreamPeerTCP.STATUS_CONNECTED:
		peer.put_data((JSON.stringify(reply, "", true, true) + "\n").to_utf8_buffer())   # full precision: 64-bit world coordinates decode exactly


func _run(line: String) -> Dictionary:
	var name := line.get_slice(" ", 0)
	var args := line.substr(name.length()).strip_edges()
	if not _commands.has(name):
		if loader.bridge_commands.has(name):
			var value: Variant = await loader.bridge_commands[name].call(args)
			return _value(value)
		return {"ok": false, "error": "unknown command %s (try help)" % name}
	return await _commands[name][0].call(args)


# --- the commands ------------------------------------------------------------------------------------------------------

func _add_builtins() -> void:
	add_command("help", _help, "this list")
	add_command("ping", _ping, "game, Godot, RevaMP, frame, fps")
	add_command("tree", _tree, "tree [path] [depth]: node names and classes")
	add_command("get", _get_cmd, "get <node path> <property>: a property (also sub-properties, like position:x)")
	add_command("set", _set_cmd, "set <node path> <property> <value>")
	add_command("call", _call_cmd, "call <node path> <method> [[args]]: calls a method, waits for it if it awaits")
	add_command("press", func(a: String) -> Dictionary: return _action(a, true), "press <action>: holds an input action")
	add_command("release", func(a: String) -> Dictionary: return _action(a, false), "release <action>")
	add_command("tap", _tap, "tap <action>: presses and releases on the next frame")
	add_command("hold", _hold, "hold <action> <seconds>: answers when released")
	add_command("key", _key, "key <key name> [ctrl] [shift] [alt]: presses and releases a key")
	add_command("frames", _frames, "frames <n>: answers after n physics frames")
	add_command("wait", _wait, "wait <seconds>: answers after that long, in game time")
	add_command("bodies", func(_a: String) -> Dictionary: return {"ok": true, "value": loader.bugs._bodies()},
		"physics bodies near the camera (as in the bug report)")
	add_command("mp", func(_a: String) -> Dictionary: return {"ok": true, "value": loader.bugs._mp()},
		"the session and the shared objects")
	add_command("mods", func(_a: String) -> Dictionary: return {"ok": true, "value": loader.identity()}, "RevaMP and mods")
	add_command("log", _log_cmd, "log [n]: the newest log lines")
	add_command("errors", _errors_cmd, "errors [n]: the newest errors")
	add_command("bug", _bug, "bug [note]: takes a bug report, answers its path")
	add_command("quit", _quit, "quit [code]")


func _help(_a: String) -> Dictionary:
	var lines := {}
	for n: String in _commands:
		lines[n] = _commands[n][1]
	for n: String in loader.bridge_commands:
		lines[n] = "(a mod's command)"
	return {"ok": true, "value": lines}


func _bug(a: String) -> Dictionary:
	var path: String = loader.bug_report(a)
	return {"ok": path != "", "value": path}


func _quit(a: String) -> Dictionary:
	get_tree().quit.call_deferred(a.to_int())
	return {"ok": true}


func _ping(_a: String) -> Dictionary:
	return {"ok": true, "value": {
		"game": ProjectSettings.get_setting("application/config/name"),
		"version": ProjectSettings.get_setting("application/config/version"),
		"godot": Engine.get_version_info()["string"], "revamp": loader.VERSION,
		"physics": str(ProjectSettings.get_setting("physics/3d/physics_engine")),
		"precision": "double" if OS.has_feature("double") else "single",
		"frame": Engine.get_physics_frames(), "fps": Engine.get_frames_per_second(),
		"scene": get_tree().current_scene.scene_file_path if get_tree().current_scene else ""}}


func _tree(a: String) -> Dictionary:
	var parts := a.split(" ", false)
	var root := get_node_or_null(parts[0] if parts.size() > 0 else "/root")
	if root == null:
		return {"ok": false, "error": "no node %s" % a}
	var depth := parts[1].to_int() if parts.size() > 1 else 2
	return {"ok": true, "value": _branch(root, depth)}


func _branch(node: Node, depth: int) -> Dictionary:
	var d := {"name": String(node.name), "class": node.get_class()}
	if depth > 0 and node.get_child_count() > 0:
		d["children"] = node.get_children().slice(0, 100).map(func(c: Node) -> Dictionary: return _branch(c, depth - 1))
	return d


func _get_cmd(a: String) -> Dictionary:
	var parts := a.split(" ", false, 1)
	var node := get_node_or_null(parts[0]) if parts.size() == 2 else null
	if node == null:
		return {"ok": false, "error": "usage: get <node path> <property>; no node %s" % (parts[0] if parts.size() > 0 else "")}
	return _value(node.get_indexed(NodePath(parts[1])))


func _set_cmd(a: String) -> Dictionary:
	var parts := a.split(" ", false, 2)
	var node := get_node_or_null(parts[0]) if parts.size() == 3 else null
	if node == null:
		return {"ok": false, "error": "usage: set <node path> <property> <value>"}
	var value: Variant = _parse(parts[2])
	if value is Dictionary and value.has("__error"):
		return {"ok": false, "error": value["__error"]}
	node.set_indexed(NodePath(parts[1]), value)
	return _value(node.get_indexed(NodePath(parts[1])))


func _call_cmd(a: String) -> Dictionary:
	var parts := a.split(" ", false, 2)
	var node := get_node_or_null(parts[0]) if parts.size() >= 2 else null
	if node == null:
		return {"ok": false, "error": "usage: call <node path> <method> [[args]]; no node"}
	if not node.has_method(parts[1]):
		return {"ok": false, "error": "%s has no method %s" % [parts[0], parts[1]]}
	var call_args: Variant = _parse(parts[2]) if parts.size() == 3 else []
	if not call_args is Array:
		return {"ok": false, "error": "the arguments must be an array, like [Vector3(0, 1, 2), 3]"}
	var result: Variant = await node.callv(parts[1], call_args)
	return _value(result)


func _action(a: String, down: bool) -> Dictionary:
	if not InputMap.has_action(a):
		return {"ok": false, "error": "no input action %s" % a}
	# An action event goes through the game's input handlers and sets Input's state, as a real key would.
	var ev := InputEventAction.new()
	ev.action = a
	ev.pressed = down
	ev.strength = 1.0 if down else 0.0
	Input.parse_input_event(ev)
	return {"ok": true}


func _tap(a: String) -> Dictionary:
	var r := _action(a, true)
	if r["ok"]:
		await get_tree().physics_frame
		await get_tree().physics_frame
		_action(a, false)
	return r


func _hold(a: String) -> Dictionary:
	var parts := a.split(" ", false)
	if parts.size() != 2:
		return {"ok": false, "error": "usage: hold <action> <seconds>"}
	var r := _action(parts[0], true)
	if r["ok"]:
		await get_tree().create_timer(parts[1].to_float(), true, true).timeout
		_action(parts[0], false)
	return r


func _key(a: String) -> Dictionary:
	var parts := a.split(" ", false)
	var code := OS.find_keycode_from_string(parts[0]) if parts.size() > 0 else KEY_NONE
	if code == KEY_NONE:
		return {"ok": false, "error": "no key %s" % a}
	for down in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = code
		ev.physical_keycode = code
		ev.ctrl_pressed = "ctrl" in parts
		ev.shift_pressed = "shift" in parts
		ev.alt_pressed = "alt" in parts
		ev.pressed = down
		Input.parse_input_event(ev)
		await get_tree().process_frame
	return {"ok": true}


func _frames(a: String) -> Dictionary:
	var start := Engine.get_physics_frames()
	for _i in clampi(a.to_int(), 0, 36000):
		await get_tree().physics_frame
	return {"ok": true, "value": Engine.get_physics_frames() - start}


func _wait(a: String) -> Dictionary:
	await get_tree().create_timer(clampf(a.to_float(), 0.0, 600.0), true, true).timeout
	return {"ok": true}


func _log_cmd(a: String) -> Dictionary:
	if loader.bugs._log == null:
		return {"ok": false, "error": "no log: this engine has no Logger API (Godot 4.5 and later)"}
	var lines: Array = loader.bugs._log.copy()[0]
	var n := a.to_int() if a != "" else 50
	return {"ok": true, "value": lines.slice(maxi(0, lines.size() - n))}


func _errors_cmd(a: String) -> Dictionary:
	if loader.bugs._log == null:
		return {"ok": false, "error": "no log: this engine has no Logger API (Godot 4.5 and later)"}
	var errors: Array = loader.bugs._log.copy()[1]
	var n := a.to_int() if a != "" else 20
	return {"ok": true, "value": errors.slice(maxi(0, errors.size() - n))}


# --- values ------------------------------------------------------------------------------------------------------------

## A value in Godot's text format, like `Vector3(1, 2, 3)` or `[1, "a"]`.
static func _parse(text: String) -> Variant:
	# An Expression with no base object and constant calls only: values and constructors, nothing that acts.
	var expr := Expression.new()
	if expr.parse(text) != OK:
		return {"__error": "can't read %s: %s" % [text, expr.get_error_text()]}
	var value: Variant = expr.execute([], null, false, true)
	if expr.has_execute_failed():
		return {"__error": "can't read %s" % text}
	return value


func _value(v: Variant) -> Dictionary:
	return {"ok": true, "value": _plain(v), "text": var_to_str(v) if not v is Object else _plain(v)}


## A Variant as plain JSON: vectors as arrays, a node as its path, other objects as their class.
static func _plain(v: Variant) -> Variant:
	match typeof(v):
		TYPE_VECTOR2, TYPE_VECTOR2I:
			return [v.x, v.y]
		TYPE_VECTOR3, TYPE_VECTOR3I:
			return [v.x, v.y, v.z]
		TYPE_VECTOR4, TYPE_QUATERNION:
			return [v.x, v.y, v.z, v.w]
		TYPE_COLOR:
			return [v.r, v.g, v.b, v.a]
		TYPE_BASIS:
			return [_plain(v.x), _plain(v.y), _plain(v.z)]
		TYPE_TRANSFORM3D:
			return {"origin": _plain(v.origin), "basis": _plain(v.basis)}
		TYPE_STRING_NAME, TYPE_NODE_PATH:
			return str(v)
		TYPE_OBJECT:
			if v == null:
				return null
			if v is Node and (v as Node).is_inside_tree():
				return str((v as Node).get_path())
			return "<%s>" % v.get_class()
		TYPE_ARRAY, TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_INT32_ARRAY, \
				TYPE_PACKED_INT64_ARRAY, TYPE_PACKED_STRING_ARRAY, TYPE_PACKED_VECTOR3_ARRAY:
			return Array(v).map(func(x: Variant) -> Variant: return _plain(x))
		TYPE_DICTIONARY:
			var d := {}
			for k in v:
				d[str(k)] = _plain(v[k])
			return d
	return v
