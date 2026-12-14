extends "res://scripts/car.gd"
## The game's car with twice the engine force. Everything else is the game's own code.


func _physics_process(delta: float) -> void:
	super(delta)
	engine_force *= 2.0
	# With the game's own wheels, the car has already handed the engine force to them as torque: double it there too.
	for w in own_wheels:
		w.motor_torque *= 2.0
