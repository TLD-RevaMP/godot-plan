extends Node
## Autoload "Game": the settings of this run, read from the command line, and the input actions.
##
## Command line (after `--`):
##   --single              play alone
##   --host[=port]         host a game
##   --join[=address]      join a game (default 127.0.0.1)
##   --port=N              network port (default 27150)
##   --seed=N              world seed (default 1017)
##   --test=single|mp      run the scripted L1 checks (see test_runner.gd); --test=handling: the car's numbers; --test=terrain: building the ground; --test=far: far from the origin
##   --results=PATH        where the checks write their JSON
##   --save=PATH           the save file (default user://save.json)
## Without any of these the game opens a small menu.

var world_seed: int = 1017
var mode: String = "menu"
var join_address: String = "127.0.0.1"
var port: int = 27150
var test: String = ""
var results_path: String = ""
var save_path: String = "user://save.json"
var headless: bool = false
var crowd: int = 0             # extra items scattered along the road (the crowd test)


func _init() -> void:
	headless = DisplayServer.get_name() == "headless"
	for arg in OS.get_cmdline_user_args():
		var kv: PackedStringArray = arg.trim_prefix("--").split("=", true, 1)
		var key: String = kv[0]
		var val: String = kv[1] if kv.size() > 1 else ""
		match key:
			"single":
				mode = "single"
			"host":
				mode = "host"
				if val != "":
					port = val.to_int()
			"join":
				mode = "join"
				if val != "":
					join_address = val
			"port":
				port = val.to_int()
			"seed":
				world_seed = val.to_int()
			"test":
				test = val
			"results":
				results_path = val
			"save":
				save_path = val
			"crowd":
				crowd = val.to_int()
	_add_actions()


func _add_actions() -> void:
	var keys := {
		"forward": KEY_W, "back": KEY_S, "left": KEY_A, "right": KEY_D,
		"jump": KEY_SPACE, "use": KEY_E, "grab": KEY_F, "gear_up": KEY_R, "gear_down": KEY_Q,
		"save": KEY_F5, "load": KEY_F9, "menu": KEY_ESCAPE,
	}
	for action: String in keys:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action)
		var ev := InputEventKey.new()
		ev.physical_keycode = keys[action]
		InputMap.action_add_event(action, ev)
