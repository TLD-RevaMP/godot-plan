extends Node
## Installing mods from a catalog (milestone L5): the Godot form of RevaMP's mod browser.
##
## The catalog is the same format as RevaMP's Unity catalog (packaging/mods.json, format 1) with the "which game"
## field from the plan's decision 4: `"game"` on each mod, and a mod without one is for the Unity beta. This loader
## only offers mods for GAME.
##
## Trust works as in the Unity browser: the catalog only says what exists. What may be installed is approved.txt,
## shipped next to this file with RevaMP: one line per approved download, "<sha256> <id> <version>". A download is
## installed only if its size and SHA-256 match the catalog, the hash is approved for that id and version, and every
## file in it is a safe path inside the mod's own folder with an allowed extension. The mod lands in mods/<id>/ next
## to the loader, through a hidden folder first so a failed install leaves the old version whole. It loads at the
## next start (the loader rebuilds hooked scripts at start).
##
## F8 opens a small browser. Downloads may only come from GitHub release assets; a test passes
## `--revamp-catalog=URL` and `--revamp-catalog-test=http://127.0.0.1:PORT/` to also allow its own local server.

const GAME := "practice"        # the real game's loader says "godot"
const DEFAULT_URL := ""         # the real one: the catalog's stable address (05-phases.md, step 4)
const MAX_CATALOG := 1 << 20
const MAX_MOD := 8 << 20        # per download, and for everything unpacked from it
const EXTENSIONS := ["gd", "json", "txt", "md", "cfg", "png", "ogg", "wav"]

var loader: Node
var url := DEFAULT_URL
var test_prefix := ""
var approved := {}              # sha256 -> "id version"
var mods: Array = []            # this game's entries, after fetch()
var other_games := 0            # entries for other games, left out
var _panel: PanelContainer
var _rows: VBoxContainer
var _status: Label


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--revamp-catalog="):
			url = arg.get_slice("=", 1)
		elif arg.begins_with("--revamp-catalog-test="):
			test_prefix = arg.get_slice("=", 1)
	var list: String = loader.get_script().resource_path.get_base_dir().path_join("approved.txt")
	for line in FileAccess.get_file_as_string(list).split("\n"):
		var parts := line.strip_edges().split(" ", false)
		if parts.size() == 3 and not line.begins_with("#"):
			approved[parts[0].to_lower()] = parts[1] + " " + parts[2]
	_make_browser()


# --- the catalog -------------------------------------------------------------------------------------------------------

## Downloads and reads the catalog. Returns "" or why it failed.
func fetch() -> String:
	if url == "":
		return "No catalog address."
	var got: Array = await download(url, MAX_CATALOG)
	if got[0] != "":
		return got[0]
	return parse(got[1])


## Reads a catalog: keeps this game's mods with at least one allowed download. Returns "" or why it can't.
func parse(bytes: PackedByteArray) -> String:
	mods = []
	other_games = 0
	if bytes.is_empty() or bytes.size() > MAX_CATALOG:
		return "Catalog size limit exceeded or empty catalog."
	var data = JSON.parse_string(bytes.get_string_from_utf8())
	if typeof(data) != TYPE_DICTIONARY or int(data.get("format", 0)) != 1 or typeof(data.get("mods")) != TYPE_ARRAY:
		return "Unsupported mod catalog format (expected 1)."
	var ids := {}
	for m in data["mods"]:
		if typeof(m) != TYPE_DICTIONARY or typeof(m.get("versions")) != TYPE_ARRAY:
			continue
		if str(m.get("game", "unity-beta")) != GAME:
			other_games += 1
			continue
		if not valid_id(str(m.get("id", ""))) or ids.has(m["id"]):
			continue
		ids[m["id"]] = true
		m["versions"] = m["versions"].filter(func(v: Variant) -> bool:
			return typeof(v) == TYPE_DICTIONARY and allowed_url(str(v.get("url", ""))))
		if not m["versions"].is_empty():
			mods.append(m)
	return ""


## Why this version of this mod can't be installed; "" if it can.
func refusal(m: Dictionary, v: Dictionary) -> String:
	if not valid_id(str(m.get("id", ""))):
		return "Invalid mod id."
	if str(m.get("game", "unity-beta")) != GAME:
		return "For %s, not this game." % m.get("game", "unity-beta")
	if not RegEx.create_from_string("^[0-9]{1,4}(\\.[0-9]{1,4}){1,3}$").search(str(v.get("version", ""))):
		return "Invalid mod version."
	if not allowed_url(str(v.get("url", ""))):
		return "Only GitHub release assets are allowed."
	var size := int(v.get("size", 0))
	if size <= 0 or size > MAX_MOD:
		return "Download exceeds the size limit."
	var hash := str(v.get("sha256", "")).to_lower()
	if not RegEx.create_from_string("^[0-9a-f]{64}$").search(hash) or not approved.has(hash):
		var needs := str(v.get("revamp", ""))
		return "Not approved in this RevaMP version." + (" Needs RevaMP %s." % needs if needs != "" else "")
	if approved[hash] != "%s %s" % [m["id"], v["version"]]:
		return "Approved id/version does not match the catalog."
	return ""


## The version to offer: the first one that can be installed, else the first.
func offered(m: Dictionary) -> Dictionary:
	for v: Dictionary in m["versions"]:
		if refusal(m, v) == "":
			return v
	return m["versions"][0]


## Installed mods: folder -> version (from the mod's `const VERSION`).
func installed() -> Dictionary:
	var out := {}
	for name in DirAccess.get_directories_at(loader.mods_dir()):
		var source := FileAccess.get_file_as_string(loader.mods_dir().path_join(name).path_join("mod.gd"))
		if not name.begins_with(".") and source != "":
			out[name] = _version_in(source)
	return out


# --- installing --------------------------------------------------------------------------------------------------------

## Downloads, checks and installs a version of a mod. Returns "" or why not. Takes effect at the next start.
func install(m: Dictionary, v: Dictionary) -> String:
	var reason := refusal(m, v)
	if reason != "":
		return reason
	var got: Array = await download(str(v["url"]), int(v["size"]))
	if got[0] != "":
		return got[0]
	var bytes: PackedByteArray = got[1]
	if bytes.size() != int(v["size"]):
		return "Download size differs from the catalog."
	if sha256(bytes) != str(v["sha256"]).to_lower():
		return "The download's hash differs from the approved catalog file; refused."
	reason = unpack(str(m["id"]), str(v["version"]), bytes)
	if reason == "":
		print("[revamp] installed %s %s; it loads at the next start" % [m["id"], v["version"]])
	return reason


## Checks every file of a mod's zip, then puts it in mods/<id>/. Returns "" or why not.
func unpack(id: String, version: String, bytes: PackedByteArray) -> String:
	var entries := zip_entries(bytes)
	if entries.is_empty():
		return "Not a zip this loader reads."
	var total := 0
	for e: Dictionary in entries:
		var name: String = e["name"]
		if not safe_entry(name):
			return "Unsafe archive path."
		if not name.begins_with(id + "/"):
			return "A file outside the mod's folder: %s" % name
		if not name.ends_with("/") and not name.get_extension().to_lower() in EXTENSIONS:
			return "A file type mods may not have: %s" % name.get_file()
		total += int(e["size"])
		if total > MAX_MOD:
			return "Archive uncompressed size exceeds the limit."
	# ZIPReader reads files, not memory.
	var tmp := "user://revamp/download-%d.zip" % OS.get_process_id()
	DirAccess.make_dir_recursive_absolute("user://revamp")
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return "Can't write the download."
	f.store_buffer(bytes)
	f.close()
	var zip := ZIPReader.new()
	if zip.open(tmp) != OK:
		DirAccess.remove_absolute(tmp)
		return "Not a zip this loader reads."
	var files := {}
	for e: Dictionary in entries:
		if not str(e["name"]).ends_with("/"):
			var data := zip.read_file(e["name"])
			if data.size() != int(e["size"]):
				zip.close()
				DirAccess.remove_absolute(tmp)
				return "Truncated archive file: %s" % e["name"]
			files[str(e["name"]).trim_prefix(id + "/")] = data
	zip.close()
	DirAccess.remove_absolute(tmp)
	if not files.has("mod.gd"):
		return "The mod has no mod.gd."
	var said := _version_in(files["mod.gd"].get_string_from_utf8())
	if said != version:
		return "The mod says it is %s, the catalog says %s." % [said, version]

	var dir: String = loader.mods_dir()
	var fresh := dir.path_join("." + id + ".new")
	var old := dir.path_join("." + id + ".old")
	var target := dir.path_join(id)
	_remove_tree(fresh)
	_remove_tree(old)
	for rel: String in files:
		var path := fresh.path_join(rel)
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		var out := FileAccess.open(path, FileAccess.WRITE)
		if out == null:
			_remove_tree(fresh)
			return "Can't write %s." % rel
		out.store_buffer(files[rel])
		out.close()
	if DirAccess.dir_exists_absolute(target) and DirAccess.rename_absolute(target, old) != OK:
		_remove_tree(fresh)
		return "Can't move the old version aside."
	if DirAccess.rename_absolute(fresh, target) != OK:
		DirAccess.rename_absolute(old, target)
		_remove_tree(fresh)
		return "Can't put the new version in place."
	_remove_tree(old)
	return ""


## The zip's file list from its central directory, with uncompressed sizes, read before anything is unpacked.
## Empty for anything this doesn't understand (ZIP64, spanned archives, damaged files).
static func zip_entries(bytes: PackedByteArray) -> Array:
	var n := bytes.size()
	var eocd := -1
	for i in range(n - 22, maxi(-1, n - 22 - 65536), -1):
		if bytes.decode_u32(i) == 0x06054b50:
			eocd = i
			break
	if eocd < 0:
		return []
	var count := bytes.decode_u16(eocd + 10)
	var pos := bytes.decode_u32(eocd + 16)
	var out: Array = []
	for _i in count:
		if pos + 46 > n or bytes.decode_u32(pos) != 0x02014b50:
			return []
		var size := bytes.decode_u32(pos + 24)
		var name_len := bytes.decode_u16(pos + 28)
		var extra_len := bytes.decode_u16(pos + 30)
		var comment_len := bytes.decode_u16(pos + 32)
		if size == 0xffffffff or pos + 46 + name_len > n:
			return []
		out.append({"name": bytes.slice(pos + 46, pos + 46 + name_len).get_string_from_utf8(), "size": size})
		pos += 46 + name_len + extra_len + comment_len
	return out


# --- downloading -------------------------------------------------------------------------------------------------------

## Returns ["", body] or [why it failed, null]. Follows redirects (GitHub sends release assets from another host).
func download(address: String, limit: int) -> Array:
	var req := HTTPRequest.new()
	req.body_size_limit = limit
	req.timeout = 30.0
	add_child(req)
	if req.request(address) != OK:
		req.queue_free()
		return ["Can't start the download.", null]
	var res: Array = await req.request_completed
	req.queue_free()
	if res[0] == HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED:
		return ["Download exceeds the size limit.", null]
	if res[0] != HTTPRequest.RESULT_SUCCESS:
		return ["Download failed (result %d)." % res[0], null]
	if res[1] != 200:
		return ["Download failed: HTTP %d." % res[1], null]
	return ["", res[3]]


func allowed_url(address: String) -> bool:
	if test_prefix != "" and address.begins_with(test_prefix):
		var rest := address.trim_prefix(test_prefix)
		return RegEx.create_from_string("^[A-Za-z0-9_-][A-Za-z0-9_.-]*$").search(rest) != null and not rest.contains("..")
	var re := RegEx.create_from_string(
		"^https://github\\.com/[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+/releases/download/[^/\\s?#\\\\%:@]+/[^/\\s?#\\\\%:@]+$")
	return re.search(address) != null and safe_entry(address.trim_prefix("https://github.com/"))


## Backslashes, rooted paths, drive letters and dot segments are refused, as in the Unity catalog.
static func safe_entry(path: String) -> bool:
	if path == "" or path.begins_with("/") or path.contains("\\") or path.contains(":"):
		return false
	for part in path.trim_suffix("/").split("/"):
		if part == "" or part.ends_with(".") or part.ends_with(" "):
			return false
		for c in part:
			if c.unicode_at(0) < 32:
				return false
	return true


static func valid_id(id: String) -> bool:
	return id.length() <= 64 and RegEx.create_from_string("^[a-z0-9_]+(\\.[a-z0-9_]+)*$").search(id) != null


static func sha256(bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	return ctx.finish().hex_encode()


static func _version_in(source: String) -> String:
	var m := RegEx.create_from_string("(?m)^const VERSION\\s*:?=\\s*\"([^\"]+)\"").search(source)
	return m.get_string(1) if m else ""


static func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for d in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(d))
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)


# --- the browser (F8) --------------------------------------------------------------------------------------------------

func _make_browser() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 110
	add_child(layer)
	_panel = PanelContainer.new()
	_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_panel.custom_minimum_size = Vector2(640, 360)
	var column := VBoxContainer.new()
	var title := Label.new()
	title.text = "Mods (F8 closes). Installed mods load at the next start."
	column.add_child(title)
	_rows = VBoxContainer.new()
	_rows.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_rows)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_status)
	_panel.add_child(column)
	_panel.hide()
	layer.add_child(_panel)


func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key and key.pressed and not key.echo and key.keycode == KEY_F8:
		toggle_browser()
		get_viewport().set_input_as_handled()


func toggle_browser() -> void:
	_panel.visible = not _panel.visible
	if _panel.visible:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		await refresh()


func browser_open() -> bool:
	return _panel.visible


## Fetches the catalog and redraws the list: one row per mod, with its button.
func refresh() -> void:
	_status.text = "Reading the catalog..."
	var reason: String = await fetch()
	for child in _rows.get_children():
		child.queue_free()
	if reason != "":
		_status.text = reason
		return
	var have := installed()
	for m: Dictionary in mods:
		var v := offered(m)
		var row := HBoxContainer.new()
		row.name = str(m["id"])
		var label := Label.new()
		label.text = "%s %s  %s" % [m.get("name", m["id"]), v["version"], m.get("description", "")]
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.clip_text = true
		row.add_child(label)
		var button := Button.new()
		button.name = "Install"
		var why := refusal(m, v)
		if have.get(m["id"], "") == str(v["version"]):
			button.text = "Installed"
			button.disabled = true
		else:
			button.text = "Update" if have.has(m["id"]) else "Install"
			button.disabled = why != ""
			button.tooltip_text = why
			button.pressed.connect(_on_install.bind(m, v, button))
		row.add_child(button)
		_rows.add_child(row)
	_status.text = "%d mods for this game%s." % [mods.size(),
		(", %d for other games not shown" % other_games) if other_games > 0 else ""]


func _on_install(m: Dictionary, v: Dictionary, button: Button) -> void:
	button.disabled = true
	_status.text = "Installing %s %s..." % [m["id"], v["version"]]
	var reason: String = await install(m, v)
	if reason == "":
		button.text = "Installed"
		_status.text = "%s %s installed. Restart the game to load it." % [m["id"], v["version"]]
	else:
		button.disabled = false
		_status.text = "%s: %s" % [m["id"], reason]


## The browser's rows, for tests: id -> [button text, disabled].
func browser_rows() -> Dictionary:
	var out := {}
	for row in _rows.get_children():
		if not row.is_queued_for_deletion():
			var b := row.get_node("Install") as Button
			out[String(row.name)] = [b.text, b.disabled]
	return out
