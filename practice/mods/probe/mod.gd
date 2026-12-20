extends RefCounted
## A mod for RevaMP's own loader, for a first test on a game we didn't build: it logs that it loaded, then puts an
## "after" hook on each method named on the command line, which logs the first three calls and every 1000th:
##     game -- --revamp-probe=res://path/script.gd::method[,res://other.gd::method]
## Install: copy this folder to <loader folder>/mods/probe/. Nothing of the game is in it.

var calls := {}


func register(loader: Node) -> void:
	print("[probe] loaded, Godot ", Engine.get_version_info().string)
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("--revamp-probe="):
			continue
		for spec in arg.trim_prefix("--revamp-probe=").split(",", false):
			var parts := spec.split("::")
			if parts.size() != 2:
				print("[probe] can't read ", spec)
				continue
			var key := spec
			loader.add_hook(parts[0], parts[1], "after",
				func(_obj: Object, _args: Array, result: Variant) -> Variant: return _called(key, result))
			print("[probe] hook on ", spec)


func _called(key: String, result: Variant) -> Variant:
	calls[key] = int(calls.get(key, 0)) + 1
	var n: int = calls[key]
	if n <= 3 or n % 1000 == 0:
		print("[probe] %s called (%d)" % [key, n])
	return result
