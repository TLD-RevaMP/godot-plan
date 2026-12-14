extends RefCounted
## A demo mod for RevaMP's own loader: one hook of each kind on the practice game, plus a static method.
##   before:  Main.say           puts "[hooked] " in front of every message
##   instead: Main.spawn_point   players start a metre further along the road
##   after:   Main._xf_to_array  (static) counts how often the game saves a transform
##   after:   Car._physics_process  twice the engine force
##   after:   Main.save_game     writes what the hooks saw next to the save (<save>.hooks.json)

var counts := {"say": 0, "spawn_point": 0, "xf_to_array": 0, "turbo_frames": 0}


func register(loader: Node) -> void:
	loader.add_hook("res://scripts/main.gd", "say", "before", _say)
	loader.add_hook("res://scripts/main.gd", "spawn_point", "instead", _spawn_point)
	loader.add_hook("res://scripts/main.gd", "_xf_to_array", "after", _xf_to_array)
	loader.add_hook("res://scripts/main.gd", "save_game", "after", _save_game)
	loader.add_hook("res://scripts/car.gd", "_physics_process", "after", _car_physics)


func _say(_main: Object, args: Array) -> void:
	counts["say"] += 1
	args[0] = "[hooked] " + str(args[0])


func _spawn_point(_main: Object, args: Array, next: Callable) -> Vector3:
	counts["spawn_point"] += 1
	return next.call(args) + Vector3(0, 0, 1)


func _xf_to_array(_none: Object, _args: Array, result: Variant) -> Variant:
	counts["xf_to_array"] += 1
	return result


func _car_physics(car: Object, _args: Array, _result: Variant) -> void:
	counts["turbo_frames"] += 1
	car.set("engine_force", float(car.get("engine_force")) * 2.0)
	# With the game's own wheels, _physics_process has already handed the engine force to them as torque, so doubling
	# engine_force after it changes nothing: double the wheels' torque too.
	for w: Object in car.get("own_wheels"):
		w.set("motor_torque", float(w.get("motor_torque")) * 2.0)


func _save_game(_main: Object, args: Array, ok: Variant) -> Variant:
	if ok:
		var f := FileAccess.open(str(args[0]) + ".hooks.json", FileAccess.WRITE)
		if f:
			f.store_string(JSON.stringify(counts))
	return ok
