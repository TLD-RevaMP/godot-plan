extends "res://scripts/car.gd"
## The game's car with twice the engine force. Everything else is the game's own code.


func _physics_process(delta: float) -> void:
	super(delta)
	engine_force *= 2.0
