extends Node
## RevaMP's bug report bundle (milestone L5): one key, one local zip a developer or an agent can read.
##
## Ctrl+Insert opens a note box (Enter saves, Escape cancels); mods and tests call `loader.bug_report(note)`.
## Everything here uses only the engine, so it works for any Godot game:
##   - the log and the errors, caught from the start through Godot's Logger API (OS.add_logger), with the
##     player's paths and user name taken out;
##   - a recorder of the game's input actions (every action in the InputMap, polled each physics frame, so it
##     also sees actions a script presses) and of the camera's position once a second;
##   - the physics bodies near the camera, as the physics engine has them: the Godot form of RevaMP's car.json;
##   - the multiplayer session and RevaMP's shared objects; the mods and what the loader rebuilt.
## Mods add their own files with `loader.add_report_part(name, callable)`: the callable returns a String,
## PackedByteArray or Dictionary (written as JSON), or null for nothing.
##
## The bundle goes to `bugs/` next to the loader, never to other players: it is the player's to hand over.

const MAX_LINES := 400        # log lines kept (the newest)
const MAX_ERRORS := 200
const MAX_ROWS := 20000       # recorder rows kept (the newest); about 10 minutes of busy play
const NEAR_METRES := 15.0
const MAX_BODIES := 60
const NOTE_CHARS := 500

var loader: Node
var parts := {}               # file name -> Callable, from mods
var last_path := ""           # the newest bundle
var _log: BugLogger
var _rows: Array = []         # [physics frame, msec, what, value...]
var _pressed := {}            # action -> last recorded strength
var _frame := 0
var _box: PanelContainer
var _note: LineEdit
var _banner: Label


## Catches the log and the errors. Godot calls it from any thread, so it holds a lock.
class BugLogger extends Logger:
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


## Started from the loader's _init, so the log is caught before the game's own scripts run.
func start_logging() -> void:
	_log = BugLogger.new()
	OS.add_logger(_log)


func _exit_tree() -> void:
	if _log:
		OS.remove_logger(_log)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var layer := CanvasLayer.new()
	layer.layer = 120
	add_child(layer)
	_banner = Label.new()
	_banner.position = Vector2(16, 8)
	_banner.add_theme_color_override("font_outline_color", Color.BLACK)
	_banner.add_theme_constant_override("outline_size", 6)
	layer.add_child(_banner)
	_box = PanelContainer.new()
	_box.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_box.position.y = 80
	_box.custom_minimum_size = Vector2(560, 0)
	var column := VBoxContainer.new()
	var title := Label.new()
	title.text = "Bug report: what went wrong? (optional)  Enter saves, Escape cancels"
	column.add_child(title)
	_note = LineEdit.new()
	_note.max_length = NOTE_CHARS
	_note.text_submitted.connect(func(text: String) -> void:
		_close_box()
		bug_report(text))
	column.add_child(_note)
	_box.add_child(column)
	_box.hide()
	layer.add_child(_box)


func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	if key.keycode == KEY_INSERT and key.ctrl_pressed and not _box.visible:
		_box.show()
		_note.text = ""
		_note.grab_focus()
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		get_viewport().set_input_as_handled()
	elif key.keycode == KEY_ESCAPE and _box.visible:
		_close_box()
		get_viewport().set_input_as_handled()


func note_box_open() -> bool:
	return _box.visible


## For tests: what a player typing a note and pressing Enter does.
func submit_note(text: String) -> void:
	_note.text = text
	_note.text_submitted.emit(text)


func _close_box() -> void:
	_box.hide()
	_note.release_focus()


# --- the recorder ------------------------------------------------------------------------------------------------------

func _physics_process(_delta: float) -> void:
	_frame += 1
	var now := Time.get_ticks_msec()
	for action in InputMap.get_actions():
		if String(action).begins_with("ui_"):
			continue
		var strength := Input.get_action_strength(action)
		if not is_equal_approx(strength, _pressed.get(action, 0.0)):
			_pressed[action] = strength
			_add_row([_frame, now, String(action), snappedf(strength, 0.01)])
	if _frame % Engine.physics_ticks_per_second == 0:
		var camera := get_viewport().get_camera_3d()
		if camera:
			var p := camera.global_position
			_add_row([_frame, now, "@camera", snappedf(p.x, 0.01), snappedf(p.y, 0.01), snappedf(p.z, 0.01)])


func _add_row(row: Array) -> void:
	_rows.append(row)
	if _rows.size() > MAX_ROWS + 1000:
		_rows = _rows.slice(_rows.size() - MAX_ROWS)


# --- taking a report ---------------------------------------------------------------------------------------------------

## Writes a bundle and returns its path ("" if it failed). Shows "saved" or "failed" for twelve seconds.
func bug_report(note: String = "") -> String:
	var t0 := Time.get_ticks_usec()
	var dir: String = loader.get_script().resource_path.get_base_dir().path_join("bugs")
	DirAccess.make_dir_recursive_absolute(dir)
	var stamp := Time.get_datetime_string_from_system(false, true).replace(":", "").replace(" ", "-").replace("-", "")
	var path := dir.path_join("RevaMP-bug-%s-%03d.zip" % [stamp, Time.get_ticks_msec() % 1000])
	var copied := _log.copy() if _log else [[], []]
	var files := {
		"REPORT.md": _report_md(note.left(NOTE_CHARS)),
		"mods.json": {"revamp": loader.VERSION, "mods": loader.mod_info, "rebuilt": loader.report["rebuilt"],
			"loader_errors": loader.report["errors"]},
		"log.txt": "\n".join(copied[0]) + "\n",
		"errors.json": {"errors": copied[1]},
		"inputs.json": {"format": 1, "physics_fps": Engine.physics_ticks_per_second, "frame_now": _frame,
			"columns": ["frame", "msec", "action or @camera", "strength or x", "y", "z"], "rows": _rows},
		"bodies.json": _bodies(),
		"mp.json": _mp(),
	}
	for part_name: String in parts:
		var made: Variant = null
		if _safe_part_name(part_name):
			made = parts[part_name].call()
		if made != null:
			files[part_name] = made
	var shot := _screenshot()
	var zip := ZIPPacker.new()
	if zip.open(path) != OK:
		_show("Bug report failed: can't write the file")
		return ""
	for file_name: String in files:
		var data: Variant = files[file_name]
		var bytes: PackedByteArray
		if data is PackedByteArray:
			bytes = data
		elif data is Dictionary or data is Array:
			bytes = scrub(JSON.stringify(data, "\t")).to_utf8_buffer()
		else:
			bytes = scrub(str(data)).to_utf8_buffer()
		zip.start_file(file_name)
		zip.write_file(bytes)
		zip.close_file()
	if not shot.is_empty():
		zip.start_file("screenshot.png")
		zip.write_file(shot)
		zip.close_file()
	zip.close()
	last_path = path
	_show("Bug report saved: %s" % path.get_file())
	print("[revamp] bug report saved in %.1f ms: %s" % [(Time.get_ticks_usec() - t0) / 1000.0, path.get_file()])
	return path


func _report_md(note: String) -> String:
	var info := Engine.get_version_info()
	var role := "solo"
	if multiplayer.has_multiplayer_peer() and not multiplayer.multiplayer_peer is OfflineMultiplayerPeer:
		role = "host" if multiplayer.is_server() else "joiner"
	var camera := get_viewport().get_camera_3d()
	var lines := [
		"# Bug report",
		"",
		"Note: " + (note if note != "" else "(none)"),
		"",
		"| | |",
		"| --- | --- |",
		"| Game | %s %s |" % [ProjectSettings.get_setting("application/config/name"), ProjectSettings.get_setting("application/config/version")],
		"| Godot | %s |" % info["string"],
		"| Physics | %s |" % ProjectSettings.get_setting("physics/3d/physics_engine"),
		"| Precision | %s |" % ("double" if OS.has_feature("double") else "single"),
		"| RevaMP | %s |" % loader.VERSION,
		"| System | %s |" % OS.get_name(),
		"| Role | %s |" % role,
		"| Scene | %s |" % (get_tree().current_scene.scene_file_path if get_tree().current_scene else "none"),
		"| Camera | %s |" % (str(camera.global_position.snappedf(0.01)) if camera else "none"),
		"| Running for | %d s |" % (Time.get_ticks_msec() / 1000),
		"| Mods | %s |" % ", ".join(loader.mod_info.map(func(m: Dictionary) -> String: return "%s %s" % [m["name"], m["version"]])),
		"| Recorded | %d input rows over the last %d physics frames |" % [_rows.size(), _frame - (_rows[0][0] if not _rows.is_empty() else _frame)],
		"",
		"Files: REPORT.md, mods.json, log.txt, errors.json, inputs.json, bodies.json, mp.json, screenshot.png (when the",
		"game draws), and mods' own files. Paths and the user name are replaced by <game>, <user-data>, <home>, <user>.",
	]
	return "\n".join(lines) + "\n"


## The physics bodies nearest the camera (or the first ones, with no camera), with what the physics engine says.
func _bodies() -> Dictionary:
	var camera := get_viewport().get_camera_3d()
	var centre := camera.global_position if camera else Vector3.ZERO
	var found: Array = []
	_collect_bodies(get_tree().root, centre, camera != null, found)
	found.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var out: Array = []
	for pair in found.slice(0, MAX_BODIES):
		out.append(_body(pair[1], pair[0]))
	return {"centre": _vec(centre), "near_metres": NEAR_METRES if camera else -1.0, "bodies": out}


func _collect_bodies(node: Node, centre: Vector3, near_only: bool, found: Array) -> void:
	if node is PhysicsBody3D:
		var d := (node as Node3D).global_position.distance_to(centre)
		if not near_only or d <= NEAR_METRES:
			found.append([d, node])
	for child in node.get_children():
		_collect_bodies(child, centre, near_only, found)


func _body(body: PhysicsBody3D, distance: float) -> Dictionary:
	var d := {
		"path": str(body.get_path()), "class": body.get_class(), "script": _script_name(body),
		"distance": snappedf(distance, 0.01), "position": _vec(body.global_position),
		"rotation_deg": _vec(body.global_rotation_degrees), "layer": body.collision_layer, "mask": body.collision_mask,
		"authority": body.get_multiplayer_authority(),
		"shapes": body.get_children().filter(func(c: Node) -> bool: return c is CollisionShape3D).map(
			func(c: CollisionShape3D) -> Dictionary: return {"shape": c.shape.get_class() if c.shape else "none", "disabled": c.disabled}),
	}
	if body is RigidBody3D:
		var r := body as RigidBody3D
		d.merge({"mass": r.mass, "velocity": _vec(r.linear_velocity), "spin": _vec(r.angular_velocity),
			"sleeping": r.sleeping, "freeze": r.freeze, "freeze_mode": ["static", "kinematic"][r.freeze_mode],
			"gravity_scale": r.gravity_scale, "contacts": r.get_contact_count()})
	if body is CharacterBody3D:
		var c := body as CharacterBody3D
		d.merge({"velocity": _vec(c.velocity), "on_floor": c.is_on_floor()})
	if body is VehicleBody3D:
		var v := body as VehicleBody3D
		d.merge({"engine_force": v.engine_force, "brake": v.brake, "steering": v.steering, "wheels": v.get_children().filter(
			func(w: Node) -> bool: return w is VehicleWheel3D).map(func(w: VehicleWheel3D) -> Dictionary: return {
				"name": String(w.name), "traction": w.use_as_traction, "steering": w.use_as_steering,
				"rpm": snappedf(w.get_rpm(), 0.1), "skid": snappedf(w.get_skidinfo(), 0.01), "contact": w.is_in_contact(),
				"engine_force": w.engine_force, "brake": w.brake})})
	# A game's own wheels (not VehicleWheel3D): any child that describes itself with wheel_info().
	var own: Array = body.get_children().filter(func(w: Node) -> bool: return w.has_method("wheel_info")).map(
		func(w: Node) -> Dictionary: return w.call("wheel_info"))
	if not own.is_empty():
		d["wheels"] = own
	if body.has_method("drivetrain_info"):
		var dt: Dictionary = body.call("drivetrain_info")
		if not dt.is_empty():
			d["drivetrain"] = dt
	return d


func _mp() -> Dictionary:
	var d := {"online": false}
	var peer := multiplayer.multiplayer_peer
	if peer and not peer is OfflineMultiplayerPeer:
		d = {"online": true, "peer_class": peer.get_class(), "status": peer.get_connection_status(),
			"id": multiplayer.get_unique_id() if peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED else 0,
			"host": multiplayer.is_server(), "peers": Array(multiplayer.get_peers())}
	d["refused"] = loader.mp.refused if loader.mp else ""
	d["refusals"] = Array(loader.mp.refusals) if loader.mp else []
	d["shared"] = []
	if loader.mp:
		for o: Node in loader.mp.objects():
			d["shared"].append({"name": String(o.name), "type": o.get("type_name"), "owner": o.get("owner_id"),
				"position": _vec((o as Node3D).global_position), "state": o.get("state")})
	return d


func _screenshot() -> PackedByteArray:
	if DisplayServer.get_name() == "headless":
		return PackedByteArray()
	var image := get_viewport().get_texture().get_image()
	return image.save_png_to_buffer() if image else PackedByteArray()


## Takes out what would name the player: their home folder, the game's and user-data folders, their user name.
static func scrub(text: String) -> String:
	var swaps := [
		[OS.get_executable_path().get_base_dir(), "<game>"],
		[OS.get_user_data_dir(), "<user-data>"],
		[OS.get_environment("HOME"), "<home>"],
		[OS.get_environment("USERPROFILE"), "<home>"],
	]
	for pair in swaps:
		if pair[0].length() > 3:
			text = text.replace(pair[0], pair[1])
	for user_name in [OS.get_environment("USER"), OS.get_environment("USERNAME")]:
		if user_name.length() > 2:
			var re := RegEx.create_from_string("(?<![A-Za-z0-9])" + _regex_escape(user_name) + "(?![A-Za-z0-9])")
			text = re.sub(text, "<user>", true)
	return text


static func _regex_escape(s: String) -> String:
	var out := ""
	for c in s:
		out += ("\\" + c) if "\\^$.|?*+()[]{}".contains(c) else c
	return out


static func _safe_part_name(part_name: String) -> bool:
	return RegEx.create_from_string("^[a-z0-9_-]+(/[a-z0-9_-]+)*\\.(json|txt|md|png)$").search(part_name) != null


static func _vec(v: Vector3) -> Array:
	return [snappedf(v.x, 0.01), snappedf(v.y, 0.01), snappedf(v.z, 0.01)]


static func _script_name(node: Node) -> String:
	var s := node.get_script() as Script
	return s.resource_path.get_file() if s else ""


func _show(text: String) -> void:
	_banner.text = text
	var shown := text
	get_tree().create_timer(12.0, true, false, true).timeout.connect(func() -> void:
		if _banner.text == shown:
			_banner.text = "")
