extends RefCounted
## World now: a bug report gets the host's world as it is at report time (world/now.json), saved through the
## game's own save code. An example of a mod adding its own file to bug reports (`add_report_part`). For the real
## game this part would be built into RevaMP, next to the game's own save.

const VERSION := "0.1.0"


func register(loader: Node) -> void:
	loader.add_report_part("world/now.json", _world_now)


func _world_now() -> Variant:
	var main := (Engine.get_main_loop() as SceneTree).current_scene
	if main == null or not main.has_method("save_game") or not main.multiplayer.is_server():
		return null   # a joiner's report has no world: the host's has it
	var path := "user://revamp/world-now-%d.json" % OS.get_process_id()
	DirAccess.make_dir_recursive_absolute("user://revamp")
	if not main.save_game(path):
		return null
	var text := FileAccess.get_file_as_string(path)
	DirAccess.remove_absolute(path)
	return text
