extends Node
## Milestone L5's test phases (see tools/l5check.py, which checks the results and the files):
##   bug:      plays a little (walks, an error, a path in the log), stands by the car, then takes a bug report the
##             way a player does (Ctrl+Insert, a note, Enter), and checks that Escape closes the note box.
##   catalog1: opens the mod browser (F8), installs beacon with its button, then tries every other catalog entry.
##   catalog2: beacon 0.1.0 is loaded; the browser offers an update that is refused, then installs 0.2.0 directly.
##   catalog3: beacon 0.2.0 is loaded.
##   online:   reads RevaMP's real catalog on GitHub and downloads one real release asset over HTTPS.

const REAL_CATALOG := "https://raw.githubusercontent.com/TLD-RevaMP/TLD-RevaMP/refs/heads/dev/packaging/mods.json"

var loader: Node
var phase := ""
var results := {}
var _done := false


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var limit := get_tree().create_timer(120.0, true, false, true)
	limit.timeout.connect(func() -> void:
		results["timeout"] = true
		_finish())
	results["phase"] = phase
	results["loaded"] = loader.mod_info.map(func(m: Dictionary) -> String: return "%s %s" % [m["name"], m["version"]])
	match phase:
		"bug":
			await _bug()
		"catalog1":
			await _catalog1()
		"catalog2":
			await _catalog2()
		"catalog3":
			pass
		"online":
			await _online()
	_finish()


func _bug() -> void:
	var main := get_tree().current_scene
	if not await _until(func() -> bool: return main.local_player() != null, 20.0):
		results["error"] = "no player"
		return
	var me: Node3D = main.local_player()
	Input.action_press("forward")
	await get_tree().create_timer(1.0).timeout
	Input.action_release("forward")
	await _frames(5)
	push_error("l5 probe: a test error")
	print("l5 probe: user data in ", OS.get_user_data_dir(), ", home ", OS.get_environment("HOME"))
	me.teleport(main.car.global_position + Vector3(3, 0.5, 0), 0.0)
	await get_tree().create_timer(1.5).timeout   # a camera sample or two by the car
	results["car_path"] = str(main.car.get_path())
	results["player_path"] = str(me.get_path())

	# What a player does: Ctrl+Insert, type, Enter.
	_key(KEY_INSERT, true)
	await _frames(3)
	results["box_opened"] = loader.bugs.note_box_open()
	loader.bugs.submit_note("the car drove into the sky")
	results["box_closed"] = not loader.bugs.note_box_open()
	results["bundle"] = loader.bugs.last_path
	# Escape closes the box without a report.
	_key(KEY_INSERT, true)
	await _frames(3)
	var opened_again: bool = loader.bugs.note_box_open()
	_key(KEY_ESCAPE, false)
	await _frames(3)
	results["escape_closes"] = opened_again and not loader.bugs.note_box_open()
	results["bundle_after_escape"] = loader.bugs.last_path


func _catalog1() -> void:
	var cat: Node = loader.catalog
	_key(KEY_F8, false)
	await _until(func() -> bool: return cat.browser_open() and not cat.browser_rows().is_empty(), 20.0)
	results["listed"] = cat.mods.map(func(m: Dictionary) -> String: return m["id"])
	results["other_games"] = cat.other_games
	results["rows_before"] = cat.browser_rows()
	# Click beacon's Install button.
	var button := _button("beacon")
	if button:
		button.pressed.emit()
		await _until(func() -> bool: return cat.browser_rows().get("beacon", [""])[0] == "Installed", 20.0)
	results["rows_after"] = cat.browser_rows()
	results["status"] = cat._status.text
	# Everything else, straight through the installer.
	var reasons := {}
	for m: Dictionary in cat.mods:
		if m["id"] != "beacon":
			reasons[m["id"]] = await cat.install(m, cat.offered(m))
	results["reasons"] = reasons
	results["installed"] = cat.installed()


func _catalog2() -> void:
	var cat: Node = loader.catalog
	cat.toggle_browser()
	await _until(func() -> bool: return not cat.browser_rows().is_empty(), 20.0)
	results["rows_before"] = cat.browser_rows()
	var button := _button("beacon")
	if button:
		button.pressed.emit()
		await _until(func() -> bool: return not _button("beacon").disabled, 20.0)
	results["status"] = cat._status.text
	results["installed_after_refusal"] = cat.installed()
	var beacon: Dictionary = cat.mods.filter(func(m: Dictionary) -> bool: return m["id"] == "beacon")[0]
	results["direct"] = await cat.install(beacon, beacon["versions"][1])
	results["installed"] = cat.installed()
	results["leftovers"] = Array(DirAccess.get_directories_at(loader.mods_dir())).filter(
		func(d: String) -> bool: return d.begins_with("."))


func _online() -> void:
	var cat: Node = loader.catalog
	cat.url = REAL_CATALOG
	results["fetch"] = await cat.fetch()
	results["for_this_game"] = cat.mods.size()
	results["other_games"] = cat.other_games
	# One real release asset: the download is the catalog's size, and the DLL in it has the catalog's hash.
	var got: Array = await cat.download(REAL_CATALOG, cat.MAX_CATALOG)
	var data = JSON.parse_string(got[1].get_string_from_utf8()) if got[0] == "" else null
	if data == null:
		results["error"] = "catalog unreadable: %s" % got[0]
		return
	var m: Dictionary = data["mods"][0]
	var v: Dictionary = m["versions"][0]
	results["asset"] = "%s %s" % [m["id"], v["version"]]
	results["url_allowed"] = cat.allowed_url(v["url"])
	results["refusal"] = cat.refusal(m, v)
	var t0 := Time.get_ticks_msec()
	got = await cat.download(v["url"], int(v["size"]))
	results["download_ms"] = Time.get_ticks_msec() - t0
	results["download"] = got[0]
	if got[0] != "":
		return
	results["size_matches"] = got[1].size() == int(v["size"])
	var tmp := "user://revamp/online-%d.zip" % OS.get_process_id()
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	f.store_buffer(got[1])
	f.close()
	var zip := ZIPReader.new()
	zip.open(tmp)
	var dll := zip.read_file(v["file"])
	zip.close()
	DirAccess.remove_absolute(tmp)
	results["dll_hash_matches"] = cat.sha256(dll) == str(v["sha256"]).to_lower()


func _button(id: String) -> Button:
	var row: Node = loader.catalog._rows.get_node_or_null(id)
	return row.get_node("Install") as Button if row else null


func _key(code: Key, ctrl: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.ctrl_pressed = ctrl
	ev.pressed = true
	Input.parse_input_event(ev)
	var up := ev.duplicate() as InputEventKey
	up.pressed = false
	Input.parse_input_event(up)


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame


func _until(cond: Callable, timeout: float) -> bool:
	var end := Time.get_ticks_msec() + int(timeout * 1000)
	while Time.get_ticks_msec() < end:
		if cond.call():
			return true
		await get_tree().process_frame
	return cond.call()


func _finish() -> void:
	if _done:
		return
	_done = true
	var path := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--revamp-results="):
			path = arg.trim_prefix("--revamp-results=")
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(results, "\t"))
		f.close()
	get_tree().quit(0)
