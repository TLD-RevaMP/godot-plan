extends Node
## RevaMP's own loader for a GDScript game, a prototype on the practice game (milestone L2b).
##
## override.cfg (next to the game's executable) makes this the first autoload, by absolute path:
##     [autoload_prepend]
##     RevaMPLoader="*/path/to/revamp/loader.gd"
## Its _init runs before any other autoload is loaded and before the main scene. It:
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

const Detok := preload("detok.gd")
const Hooker := preload("hooker.gd")
const ZIP_DIR := "user://revamp"

var hooks := {}        # "res://path.gd::method" -> {"before": [], "instead": [], "after": []}
var mods: Array = []   # the mods' objects, kept alive for their hooks
var report := {"mods": [], "rebuilt": [], "errors": []}


func _init() -> void:
	var t0 := Time.get_ticks_usec()
	_load_mods(get_script().resource_path.get_base_dir().path_join("mods"))

	var targets := {}   # script path -> methods to hook
	for key: String in hooks:
		var path := key.get_slice("::", 0)
		if not targets.has(path):
			targets[path] = []
		targets[path].append(key.get_slice("::", 1))
	if "--revamp-rebuild-all" in OS.get_cmdline_user_args():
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
	var zip_path := ZIP_DIR.path_join("rebuilt-%d.zip" % OS.get_process_id())
	var zip := ZIPPacker.new()
	if zip.open(zip_path) != OK:
		_fail("can't write %s" % zip_path)
		return
	for path: String in targets:
		var source := _game_source(path)
		if source == "":
			continue
		if not targets[path].is_empty():
			var hooker := Hooker.new()
			source = hooker.add_hooks(source, path, targets[path])
			if source == "":
				_fail(hooker.error)
				continue
		# The text goes at the script's own path (a class_name script compiled at another path "hides a global
		# script class"), and the game's remap to its token file is replaced by one pointing at that text.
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
	_say("rebuilt %d scripts in %.1f ms: %s" % [report["rebuilt"].size(), (Time.get_ticks_usec() - t0) / 1000.0,
		", ".join(report["rebuilt"])])


func _ready() -> void:
	get_tree().process_frame.connect(_verify, CONNECT_ONE_SHOT)


## Once the game runs: is each rebuilt script the one the game loaded? A script compiled from text keeps its
## source_code; the game's own token file has none.
func _verify() -> void:
	var active := 0
	for path: String in report["rebuilt"]:
		var s := load(path) as GDScript
		if s and s.source_code != "":
			active += 1
		else:
			_fail("%s: the game still uses its own copy" % path)
	_say("active: %d of %d rebuilt scripts" % [active, report["rebuilt"].size()])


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
		_say("mods: none")
		return
	for name in DirAccess.get_directories_at(dir):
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
	_say("mods: %s" % (", ".join(report["mods"]) if not report["mods"].is_empty() else "none"))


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
