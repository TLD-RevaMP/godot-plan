extends RefCounted
## Milestone L5's test driver, copied in as a mod by tools/l5check.py. Started with `-- --revamp-test=l5-<phase>`
## and `--revamp-results=PATH`, it runs that phase (l5_test.gd), writes what it saw as JSON, and quits the game.

const VERSION := "0.1.0"


func ready(loader: Node) -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--revamp-test=l5-"):
			var test: Node = preload("l5_test.gd").new()
			test.loader = loader
			test.phase = arg.trim_prefix("--revamp-test=l5-")
			loader.add_child(test)
