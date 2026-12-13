extends Node
## A mod with no loader: an autoload that override.cfg (next to the game's executable) adds to an exported game.
## It doubles the car's engine power. It never touches the game's files: when the game creates its car, the mod
## swaps the car node's script for a subclass of the game's own script (car_turbo.gd) before the car is ready.

const TURBO := preload("car_turbo.gd")


func _enter_tree() -> void:
	print("[tinymod] loaded from ", get_script().resource_path)
	get_tree().node_added.connect(_on_node_added)


func _on_node_added(node: Node) -> void:
	var s: Script = node.get_script()
	if s and s.resource_path == "res://scripts/car.gd" and s != TURBO:
		node.set_script(TURBO)
		print("[tinymod] the car now has ", node.get_script().resource_path)
