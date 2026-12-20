extends Node
## RevaMP's own loader for a GDScript game, a prototype on the practice game (milestone L2b).
##
## override.cfg (next to the game's executable) makes this the first autoload, by a path relative to the game's
## folder (the same on Windows, under Proton and on Linux; an absolute Linux path doesn't work under Proton):
##     [autoload_prepend]
##     RevaMPLoader="*revamp/loader.gd"
## Its _init runs before any other autoload is loaded and before the main scene. [autoload_prepend] came in Godot 4.6;
## older engines ignore it without a word. There `[autoload]` with `RevaMPLoader="*res://revamp/loader.gd"` works
## (checked on 4.2), but the loader then starts after the game's own autoloads: hooks on their scripts don't run, and
## the loader says so. The core (detok, hooker, mp, catalog, bridge) parses on Godot 4.2; the log in bug reports
## needs Logger (4.5). It:
##   1. loads each mod in mods/<name>/mod.gd (next to this file) and asks it for its hooks (`register(loader)`);
##   2. for every game script with a hook, reads the game's own token file from its pack, turns it back into text
##      (detok.gd), adds the hooks (hooker.gd), and writes the result into a zip in user://;
##   3. mounts that zip over the game's files, so the game loads the hooked scripts instead of its own.
## The rebuilt scripts are made on the player's machine, from the player's copy of the game. A mod ships only its
## own code and the names of the methods it hooks.
##
## A hook is one of:
##   before:  func(obj, args: Array) -> void          may change args in place
##   instead: func(obj, args: Array, next: Callable)  next.call(args) runs the game's method (or the next hook)
##   after:   func(obj, args: Array, result) -> Variant returns the result the caller gets
## obj is the object the method runs on (null for a static method).
##
## `-- --revamp-rebuild-all` rebuilds every game script without hooks: a check of the rebuilding itself.
##
## Multiplayer (mp.gd, milestone L4): mods must match when a player joins (Godot's join authentication), and mods
## can share their own objects over the game's own multiplayer session (`register_type`, then `mp.share`).
## A mod may also have `func ready(loader)`, called once the game is running.
##
## Bug reports and the catalog (milestone L5): Ctrl+Insert writes a bug report bundle (bugreport.gd; mods add files
## with `add_report_part`), and catalog.gd installs mods from a catalog, checked against approved.txt.
## The test bridge (bridge.gd, milestone L6) lets test scripts drive the game: `-- --revamp-bridge=PORT`.

const Detok := preload("detok.gd")
const Hooker := preload("hooker.gd")
const Mp := preload("mp.gd")
const BugReport := preload("bugreport.gd")
const Catalog := preload("catalog.gd")
const Bridge := preload("bridge.gd")
const Perf := preload("perf.gd")
const ZIP_DIR := "user://revamp"
const VERSION := "0.1.0"

var hooks := {}        # "res://path.gd::method" -> {"before": [], "instead": [], "after": []}
var mods: Array = []   # the mods' objects, kept alive for their hooks
var report := {"mods": [], "rebuilt": [], "errors": []}
var mod_info: Array = []  # {"name", "version", "hash"} per mod, what must match between players
var types := {}           # shared object types: name -> {"create": Callable, "apply": Callable}
var mp: Node              # the multiplayer layer (mp.gd), from _ready on
var bugs: Node            # the bug report bundle (bugreport.gd)
var catalog: Node         # installing mods from the catalog (catalog.gd)
var bridge: Node          # the test bridge (bridge.gd), listening only with --revamp-bridge=PORT
var bridge_commands := {} # mods' own bridge commands: name -> Callable(args: String) -> Variant
var game_main: Node       # the game's world node with its floating origin, if it has one (see _find_origin)
var perf: Node            # frame times and timed methods (perf.gd), from _init on
var timed := {}           # "res://path.gd::method" -> true: game methods to time (time_method, --revamp-time=)
var _time_all := false
var zip_path := ""        # the rebuilt scripts, mounted over the game's; removed when the game ends

## The game's origin moved: everything this machine shows moved by -delta. The loader moves shared objects itself;
## a mod with objects of its own in the world moves them here.
signal origin_shifted(delta: Vector3)


func _init() -> void:
	var t0 := Time.get_ticks_usec()
	# First, so the bug report has the log from the start.
	bugs = BugReport.new()
	bugs.name = "BugReport"
	bugs.loader = self
	bugs.start_logging()
	perf = Perf.new()
	perf.name = "Perf"
	perf.loader = self
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--revamp-time="):
			for key in arg.trim_prefix("--revamp-time=").split(",", false):
				if key == "all":
					_time_all = true
				elif "::" in key:
					timed[key] = true
	_load_mods(mods_dir())

	var targets := {}   # script path -> methods to hook or time
	for key: String in hooks.keys() + timed.keys():
		var path := key.get_slice("::", 0)
		if not targets.has(path):
			targets[path] = []
		if key.get_slice("::", 1) not in targets[path]:
			targets[path].append(key.get_slice("::", 1))
	if "--revamp-rebuild-all" in OS.get_cmdline_user_args() or _time_all:
		for path in _game_scripts("res://"):
			if not targets.has(path):
				targets[path] = []
	if targets.is_empty():
		_say("no hooks, nothing rebuilt")
		return

	# One pack per running game (two copies of the game may start at once), old ones cleared.
	DirAccess.make_dir_recursive_absolute(ZIP_DIR)
	for old in DirAccess.get_files_at(ZIP_DIR):
		var old_path := ZIP_DIR.path_join(old)
		if old.begins_with("rebuilt-") and Time.get_unix_time_from_system() - FileAccess.get_modified_time(old_path) > 600:
			DirAccess.remove_absolute(old_path)
	zip_path = ZIP_DIR.path_join("rebuilt-%d.zip" % OS.get_process_id())
	var sources := {}   # script path -> its rebuilt text
	var zip := ZIPPacker.new()
	if zip.open(zip_path) != OK:
		_fail("can't write %s" % zip_path)
		return
	for path: String in targets:
		var source := _game_source(path)
		if source == "":
			continue
		var methods: Array = targets[path]
		if _time_all:
			for m in Hooker.top_level_methods(source):
				if m not in methods:
					methods.append(m)
		if not methods.is_empty():
			var hooker := Hooker.new()
			var ids := {}
			var hooked := {}
			for m: String in methods:
				var key := "%s::%s" % [path, m]
				hooked[m] = hooks.has(key)
				if _time_all or timed.has(key):
					ids[m] = perf.add_key(key)
			source = hooker.add_hooks(source, path, methods, ids, hooked)
			if source == "":
				_fail(hooker.error)
				continue
			if not hooker.skipped.is_empty():
				_say("not timed in %s (await or an annotation): %s" % [path, ", ".join(hooker.skipped)])
		# The text goes at the script's own path (a class_name script compiled at another path "hides a global
		# script class"), and the game's remap to its token file is replaced by one pointing at that text.
		sources[path] = source
		zip.start_file(path.trim_prefix("res://"))
		zip.write_file(source.to_utf8_buffer())
		zip.close_file()
		zip.start_file(path.trim_prefix("res://") + ".remap")
		zip.write_file(("[remap]\n\npath=\"%s\"\n" % path).to_utf8_buffer())
		zip.close_file()
		report["rebuilt"].append(path)
	zip.close()
	if not ProjectSettings.load_resource_pack(ProjectSettings.globalize_path(zip_path), true):
		_fail("can't mount %s" % zip_path)
		return
	# A script the engine already has (an autoload that started before the loader, on Godot before 4.6, or a script
	# one of them preloaded) keeps its old code: the mounted pack only changes what later loads read. Reload it in
	# place from the rebuilt text, keeping its instances' state.
	for path: String in sources:
		if not ResourceLoader.has_cached(path):
			continue
		var s := load(path) as GDScript
		if s == null or s.source_code == sources[path]:
			continue
		s.source_code = sources[path]
		var err := s.reload(true)
		_say("%s was already loaded: reloaded in place (%s)" % [path, error_string(err)])
	_say("rebuilt %d scripts in %.1f ms: %s" % [report["rebuilt"].size(), (Time.get_ticks_usec() - t0) / 1000.0,
		", ".join(report["rebuilt"])])


func _ready() -> void:
	mp = Mp.new()
	mp.name = "Mp"
	mp.loader = self
	add_child(mp)
	add_child(bugs)
	catalog = Catalog.new()
	catalog.name = "Catalog"
	catalog.loader = self
	add_child(catalog)
	bridge = Bridge.new()
	bridge.name = "Bridge"
	bridge.loader = self
	add_child(bridge)
	add_child(perf)
	get_tree().process_frame.connect(_verify, CONNECT_ONE_SHOT)
	get_tree().process_frame.connect(_mods_ready, CONNECT_ONE_SHOT)


## The rebuilt scripts are the game's own code as text (even from an encrypted pack: the loader reads through the
## engine): they don't outlive the game. A crash leaves the zip; the next start removes zips older than 10 minutes.
func _exit_tree() -> void:
	if zip_path != "" and "--revamp-keep-rebuilt" not in OS.get_cmdline_user_args():   # tests compare them
		DirAccess.remove_absolute(zip_path)


func _mods_ready() -> void:
	_find_origin()
	for mod in mods:
		if mod.has_method("ready"):
			mod.ready(self)


## For mods: a type of object to share between players. create(state) -> Node3D makes what it looks like (on every
## machine); apply(object, state) shows a new state (on every machine, whenever it changes).
func register_type(type_name: String, create: Callable, apply: Callable) -> void:
	types[type_name] = {"create": create, "apply": apply}


## For mods: time a game method (top-level, without await) from the start; `perf` on the bridge and perf.json in
## bug reports list it. Only in `register`: the scripts are rebuilt once, before the game starts.
func time_method(script_path: String, method: String) -> void:
	timed["%s::%s" % [script_path, method]] = true


## For mods: a file of their own in bug reports. make() returns a String, PackedByteArray, Dictionary or null.
## The name is lower case, like "beacon.json" or "world/now.json".
func add_report_part(file_name: String, make: Callable) -> void:
	bugs.parts[file_name] = make


## For mods: a command of their own on the test bridge. run(args: String) -> Variant may await.
func add_bridge_command(command: String, run: Callable) -> void:
	bridge_commands[command] = run


## For mods: the world's coordinates (64-bit) of a point on this machine. Send these to other machines, never
## local positions: with a floating origin, each machine's local positions differ.
func world_of(p: Vector3) -> PackedFloat64Array:
	if game_main:
		return game_main.call("world_of", p)
	return PackedFloat64Array([p.x, p.y, p.z])


## For mods: where a point of the world is on this machine.
func local_of(w: PackedFloat64Array) -> Vector3:
	if game_main:
		return game_main.call("local_of", w[0], w[1], w[2])
	return Vector3(w[0], w[1], w[2])


## The one place that knows how this game keeps its origin. The practice game's /root/Main has world_of, local_of
## and an origin_shifted signal; for another game this is what changes (its origin variable, the method that moves
## the world).
func _find_origin() -> void:
	var m := get_node_or_null("/root/Main")
	if m and m.has_method("world_of") and m.has_method("local_of") and m.has_signal("origin_shifted"):
		game_main = m
		m.connect("origin_shifted", func(delta: Vector3) -> void:
			mp.shift_by(delta)
			origin_shifted.emit(delta))


## Writes a bug report bundle now and returns its path.
func bug_report(note: String = "") -> String:
	return bugs.bug_report(note)


## The folder the mods live in.
func mods_dir() -> String:
	var base: String = get_script().resource_path.get_base_dir()
	# override.cfg may name the loader by a path relative to the game's folder ("revamp/loader.gd"): the same text
	# on every machine, Windows and Proton included. Godot makes that res://revamp/loader.gd and finds the file in
	# the game's folder, but a res:// folder that isn't in the game's pack can't be listed: use its real path.
	if base.begins_with("res://") and not DirAccess.dir_exists_absolute(base.path_join("mods")):
		base = ProjectSettings.globalize_path(base)
	elif not base.is_absolute_path():
		base = OS.get_executable_path().get_base_dir().path_join(base)
	return base.path_join("mods")


## What has to match between two players: RevaMP's version and every mod's name, version and file hash.
func identity() -> Dictionary:
	return {"revamp": VERSION, "mods": mod_info}


## Why a joiner with `other` (its identity()) can't play with this host; "" if it can.
func compare(other: Variant) -> String:
	if typeof(other) != TYPE_DICTIONARY or not other.has("mods"):
		return "the joiner has no RevaMP"
	if str(other.get("revamp", "")) != VERSION:
		return "RevaMP %s here, %s on the joiner" % [VERSION, other.get("revamp", "?")]
	var mine := {}
	for m in mod_info:
		mine[m["name"]] = m
	var theirs := {}
	for m in other["mods"]:
		theirs[str(m.get("name", ""))] = m
	var problems := PackedStringArray()
	for name: String in mine:
		if not theirs.has(name):
			problems.append("the joiner lacks %s %s" % [name, mine[name]["version"]])
		elif str(theirs[name].get("version", "")) != mine[name]["version"]:
			problems.append("%s is %s here, %s on the joiner" % [name, mine[name]["version"], theirs[name].get("version", "?")])
		elif str(theirs[name].get("hash", "")) != mine[name]["hash"]:
			problems.append("%s %s differs between the two (not the same files)" % [name, mine[name]["version"]])
	for name: String in theirs:
		if not mine.has(name):
			problems.append("the joiner has %s %s, the host doesn't" % [name, theirs[name].get("version", "?")])
	return "; ".join(problems)


## Once the game runs: is each rebuilt script the one the game loaded? A script compiled from text keeps its
## source_code; the game's own token file has none.
func _verify() -> void:
	if report["rebuilt"].is_empty():
		return
	var active := 0
	for path: String in report["rebuilt"]:
		var s := load(path) as GDScript
		# A script with hooks must have them in the copy the game uses. One the engine had loaded before the loader
		# mounted its rebuilt scripts stays the game's own: an autoload that starts first (override.cfg [autoload]
		# instead of [autoload_prepend], which came in Godot 4.6), or a script another autoload had preloaded.
		var hooked := hooks.keys().any(func(k: String) -> bool: return k.begins_with(path + "::")) or \
			timed.keys().any(func(k: String) -> bool: return k.begins_with(path + "::"))
		if s and s.source_code != "" and (not hooked or "RevaMPLoader." in s.source_code):
			active += 1
		elif s and hooked:
			_fail("%s: loaded before RevaMP's loader started, the game uses its own copy and these hooks never run%s" %
				[path, _autoload_note(path)])
		else:
			_fail("%s: the game still uses its own copy" % path)
	_say("active: %d of %d rebuilt scripts" % [active, report["rebuilt"].size()])


func _autoload_note(path: String) -> String:
	for p: Dictionary in ProjectSettings.get_property_list():
		var n: String = p["name"]
		if n.begins_with("autoload/") and str(ProjectSettings.get_setting(n)).trim_prefix("*") == path:
			return " (it is the autoload %s, which starts before the loader unless override.cfg puts the loader in " \
				% n.trim_prefix("autoload/") + "[autoload_prepend], Godot 4.6 and later)"
	return ""


## For mods: hook `method` of the game script at `script_path`. kind: "before", "instead" or "after".
func add_hook(script_path: String, method: String, kind: String, hook: Callable) -> void:
	var key := "%s::%s" % [script_path, method]
	if not hooks.has(key):
		hooks[key] = {"before": [], "instead": [], "after": []}
	if not hooks[key].has(kind):
		_fail("unknown hook kind %s" % kind)
		return
	hooks[key][kind].append(hook)


## Called by the hooked scripts.
func run(key: String, obj: Object, args: Array, vanilla: Callable) -> Variant:
	var h: Dictionary = hooks.get(key, {})
	for f: Callable in h.get("before", []):
		f.call(obj, args)
	var next := func(a: Array) -> Variant: return vanilla.callv(a)
	for f: Callable in h.get("instead", []):
		var inner := next
		next = func(a: Array) -> Variant: return f.call(obj, a, inner)
	var result: Variant = next.call(args)
	for f: Callable in h.get("after", []):
		result = f.call(obj, args, result)
	return result


## The same for methods that use await ("instead" hooks are not supported there).
func run_async(key: String, obj: Object, args: Array, vanilla: Callable) -> Variant:
	var h: Dictionary = hooks.get(key, {})
	for f: Callable in h.get("before", []):
		f.call(obj, args)
	var result: Variant = await vanilla.callv(args)
	for f: Callable in h.get("after", []):
		result = f.call(obj, args, result)
	return result


func _load_mods(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		_say("mods: none (no folder %s)" % dir)
		return
	for name in DirAccess.get_directories_at(dir):
		if name.begins_with("."):   # the catalog's half-installed and replaced copies
			continue
		var path := dir.path_join(name).path_join("mod.gd")
		if not FileAccess.file_exists(path):
			continue
		var script := load(path) as GDScript
		if script == null:
			_fail("mod %s doesn't load" % name)
			continue
		var mod: Object = script.new()
		if mod.has_method("register"):
			mod.register(self)
		mods.append(mod)
		report["mods"].append(name)
		var version = mod.get("VERSION")
		mod_info.append({"name": name, "version": str(version) if version != null else "0",
			"hash": _hash_dir(dir.path_join(name))})
	_say("mods: %s" % (", ".join(report["mods"]) if not report["mods"].is_empty() else "none"))


## One hash over every file of a mod (names and contents), so two players' copies can be compared.
func _hash_dir(dir: String) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	var files := Array(DirAccess.get_files_at(dir))
	files.sort()
	for f: String in files:
		if f.ends_with(".uid"):
			continue
		ctx.update(f.to_utf8_buffer())
		ctx.update(FileAccess.get_file_as_bytes(dir.path_join(f)))
	return ctx.finish().hex_encode()


## The game's script as text: rebuilt from its token file, or read as is if the game ships text.
func _game_source(path: String) -> String:
	var file := path
	if FileAccess.file_exists(path + ".remap"):
		var cfg := ConfigFile.new()
		cfg.load(path + ".remap")
		file = str(cfg.get_value("remap", "path", ""))
	if not FileAccess.file_exists(file):
		_fail("%s: no file %s" % [path, file])
		return ""
	if file.ends_with(".gd"):
		return FileAccess.get_file_as_string(file)
	var detok := Detok.new()
	var source := detok.to_source(FileAccess.get_file_as_bytes(file))
	if source == "":
		_fail("%s: %s" % [path, detok.error])
	return source


## Every game script, by its original path.
func _game_scripts(dir: String) -> Array[String]:
	var out: Array[String] = []
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd.remap"):
			out.append(dir.path_join(f.trim_suffix(".remap")))
		elif f.ends_with(".gd"):
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		if not d.begins_with("."):
			out.append_array(_game_scripts(dir.path_join(d)))
	return out


func _say(text: String) -> void:
	print("[revamp] ", text)


func _fail(text: String) -> void:
	report["errors"].append(text)
	push_error("[revamp] " + text)
