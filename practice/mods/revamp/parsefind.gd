extends SceneTree
## Which lines of RevaMP's loader does this engine refuse? A game's release build often says only "Parse error", with
## no line. Run it with the game's own executable (the same engine the loader will meet):
##     GAME --headless --script res://revamp/parsefind.gd [-- file.gd ...]
## (paths relative to the loader's folder; default: every .gd next to this file). For each file that doesn't compile,
## it stubs out one function at a time (body `pass`, no return type) and reports the functions whose stub makes the
## file compile, then the lines inside them that do the same. A line found this way is where the engine stops, which
## is usually an API it doesn't have.

var _dir := ""


func _initialize() -> void:
	_dir = get_script().resource_path.get_base_dir()
	print("[parsefind] Godot ", Engine.get_version_info().string)
	var files: Array = OS.get_cmdline_user_args()
	if files.is_empty():
		# A res:// folder that isn't in the game's pack can't be listed: list its real path.
		for f in DirAccess.get_files_at(ProjectSettings.globalize_path(_dir)):
			if f.ends_with(".gd") and f != "parsefind.gd" and not f.ends_with(".parsefind.gd"):
				files.append(f)
	for f in files:
		_check(f)
	quit()


var _path := ""


func _compiles(text: String) -> bool:
	var s := GDScript.new()
	s.source_code = text
	# Its own file's path, so relative preload()s resolve; a path of its own, so the real script stays cached.
	s.resource_path = _path
	return s.reload() == OK


func _check(file) -> void:
	var text := FileAccess.get_file_as_string(_dir.path_join(file))
	_path = _dir.path_join(file.get_basename() + ".parsefind.gd")
	if _compiles(text):
		print("[parsefind] %s: ok" % file)
		return
	var lines := text.split("\n")
	var funcs := []   # [first line, last line] of each top-level function
	for i in lines.size():
		if lines[i].begins_with("func ") or lines[i].begins_with("static func "):
			var j := i + 1
			while j < lines.size() and (lines[j] == "" or lines[j].begins_with("\t") or lines[j].begins_with(" ")):
				j += 1
			while j - 1 > i and lines[j - 1].strip_edges() == "":
				j -= 1
			funcs.append([i, j - 1])
	var culprits := []
	for f in funcs:
		if _compiles("\n".join(_stub(lines, f[0], f[1]))):
			culprits.append(f)
	if culprits.is_empty():
		var stubbed := lines
		for f in funcs:
			stubbed = _stub(stubbed, f[0], f[1])
		var where := "outside the functions (a constant, variable, class or signal)" if not _compiles("\n".join(stubbed)) \
			else "in more than one function at once"
		print("[parsefind] %s: FAILS, %s" % [file, where])
		return
	for f in culprits:
		var found := []
		for k in range(f[0] + 1, f[1] + 1):
			var line: String = lines[k]
			if line.strip_edges() == "" or line.strip_edges().begins_with("#"):
				continue
			var trial := lines.duplicate()
			var indent := line.substr(0, line.length() - line.strip_edges(true, false).length())
			trial[k] = indent + "pass"
			if _compiles("\n".join(trial)):
				found.append("%d: %s" % [k + 1, line.strip_edges().left(110)])
		print("[parsefind] %s: FAILS in %s, line %s" % [file, lines[f[0]].strip_edges().left(80),
			", ".join(found) if not found.is_empty() else "(no single line)"])


## The function from line a to b with its body `pass` and no return type.
func _stub(lines: PackedStringArray, a: int, b: int) -> PackedStringArray:
	var out := lines.duplicate()
	var head := lines[a]
	var r := RegEx.new()
	r.compile("\\)\\s*->\\s*[^:]+:\\s*$")
	head = r.sub(head, "):")
	out[a] = head
	for k in range(a + 1, b + 1):
		out[k] = ""
	if a + 1 <= b:
		out[a + 1] = "\tpass"
	else:
		out.insert(a + 1, "\tpass")
	return out
