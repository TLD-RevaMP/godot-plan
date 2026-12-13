extends Node
## A Godot Mod Loader mod for the practice game: a hook on Main.save_game. It lets the game save as usual, then
## writes a note file next to the save. Mod Loader builds the hooked copy of main.gd from its source text.


func _init() -> void:
	ModLoaderMod.add_hook(_save_game, "res://scripts/main.gd", "save_game")
	print("[savenote] hook added")


func _save_game(chain: ModLoaderHookChain, path: String) -> bool:
	var ok: bool = chain.execute_next([path])
	if ok:
		var f := FileAccess.open(path + ".note", FileAccess.WRITE)
		if f:
			f.store_string("Noted by the SaveNote mod.\n")
	print("[savenote] save_game ran through the hook, the game returned ", ok)
	return ok
