extends RefCounted
## Adds hooks to a script's text (as detok.gd writes it: one space between tokens). For each hooked top-level
## method `m` it renames the game's method to `__rv_m` and adds a method called `m`, with the same parameters,
## that runs the hooks around the game's own one through the RevaMPLoader autoload. Works for static methods and
## for methods that use `await`. Not for methods of inner classes.

var error := ""


func add_hooks(source: String, script_path: String, methods: Array) -> String:
	var lines := source.split("\n")
	var extra := PackedStringArray()
	for m: String in methods:
		var start := -1
		var is_static := false
		for i in lines.size():
			if lines[i].begins_with("func %s (" % m) or lines[i].begins_with("static func %s (" % m):
				start = i
				is_static = lines[i].begins_with("static ")
				break
		if start < 0:
			error = "%s has no top-level method %s" % [script_path, m]
			return ""
		# The signature can run over several lines; join until its parentheses close.
		var sig := ""
		var i := start
		while i < lines.size():
			sig += lines[i].strip_edges() + " "
			if _closes(sig):
				break
			i += 1
		var open := sig.find("(")
		var close := _matching(sig, open)
		var params := sig.substr(open + 1, close - open - 1).strip_edges()
		var after := sig.substr(close + 1)
		var ret := ""
		var arrow := after.find("->")
		if arrow >= 0:
			ret = after.substr(arrow + 2, after.find(":", arrow) - arrow - 2).strip_edges()
		var names := PackedStringArray()
		for p in _split_top(params):
			var name := p.strip_edges().split(" ")[0]
			if name != "":
				names.append(name)
		# The body: the following lines indented under it.
		var body_end := i + 1
		while body_end < lines.size() and (lines[body_end].begins_with("\t") or lines[body_end] == ""):
			body_end += 1
		var is_async := false
		for k in range(start, body_end):
			if " await " in " " + lines[k] + " ":
				is_async = true
			# `super(...)` in the renamed method must still call the parent's `m`.
			lines[k] = lines[k].replace("super (", "super.%s (" % m)
		lines[start] = lines[start].replace("func %s (" % m, "func __rv_%s (" % m)

		var key := "%s::%s" % [script_path, m]
		var vanilla := "Callable(load(%s), \"__rv_%s\")" % [_q(script_path), m] if is_static else "__rv_%s" % m
		var call := "RevaMPLoader.%s(%s, %s, [%s], %s)" % ["run_async" if is_async else "run", _q(key),
			"null" if is_static else "self", ", ".join(names), vanilla]
		if is_async:
			call = "await " + call
		var head := "%sfunc %s(%s)%s:" % ["static " if is_static else "", m, params, (" -> " + ret) if ret != "" else ""]
		extra.append(head)
		extra.append("\t" + (call if ret == "void" else "return " + call))
		extra.append("")
	return "\n".join(lines) + "\n\n# --- hooks added by RevaMP's loader ---\n\n" + "\n".join(extra)


static func _q(s: String) -> String:
	return "\"" + s.c_escape() + "\""


## Whether the text has a "(" whose matching ")" is present.
static func _closes(s: String) -> bool:
	var open := s.find("(")
	return open >= 0 and _matching(s, open) >= 0


## The index of the ")" matching the "(" at `open`, skipping strings; -1 if it isn't there.
static func _matching(s: String, open: int) -> int:
	var depth := 0
	var quote := ""
	var i := open
	while i < s.length():
		var c := s[i]
		if quote != "":
			if c == "\\":
				i += 1
			elif c == quote:
				quote = ""
		elif c == "\"" or c == "'":
			quote = c
		elif c in "([{":
			depth += 1
		elif c in ")]}":
			depth -= 1
			if depth == 0:
				return i
		i += 1
	return -1


## Splits a parameter list at the commas that are not inside brackets or strings.
static func _split_top(s: String) -> PackedStringArray:
	var parts := PackedStringArray()
	var depth := 0
	var quote := ""
	var cur := ""
	var i := 0
	while i < s.length():
		var c := s[i]
		if quote != "":
			if c == "\\" and i + 1 < s.length():
				cur += c
				i += 1
				c = s[i]
			elif c == quote:
				quote = ""
		elif c == "\"" or c == "'":
			quote = c
		elif c in "([{":
			depth += 1
		elif c in ")]}":
			depth -= 1
		elif c == "," and depth == 0:
			parts.append(cur)
			cur = ""
			i += 1
			continue
		cur += c
		i += 1
	if cur.strip_edges() != "":
		parts.append(cur)
	return parts
