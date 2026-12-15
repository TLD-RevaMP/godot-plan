class_name Drivetrain
extends RefCounted
## An engine, a clutch, a gearbox and an open differential for the game's own wheels (scripts/wheel.gd): the parts a
## driving game's car has between the throttle and the tyres, so the car has an engine speed, gears to change and
## engine braking. Project setting practice/car/drivetrain = "engine" (only with practice/car/wheels = "own"); without
## it the own wheels get the engine force straight as torque, as before.
##
## Every number here is ours (a small 1000 kg car with about 75 kW), not The Long Drive's. Nothing here comes from it.
##
## Each physics step the car calls before_wheels() (the engine's torque, the clutch, which torque goes to the driven
## wheels), then lets the wheels simulate, then after_wheels() (the engine's speed). With the clutch closed and not
## slipping ("locked"), the engine turns with the wheels: its inertia is handed to the driven wheels, so the wheels'
## own implicit spin solver keeps the whole drivetrain stable at 60 steps a second. While the clutch slips (pulling
## away, a gear change, more torque than it holds) it passes its friction torque and the engine runs on its own.

const SETTING := "practice/car/drivetrain"

## Torque at full throttle, N m, by engine speed, rpm.
var torque_curve := PackedVector2Array([Vector2(0, 60), Vector2(800, 92), Vector2(1500, 112), Vector2(2500, 128),
	Vector2(3800, 138), Vector2(5000, 132), Vector2(6000, 116), Vector2(7000, 90)])
var idle_rpm := 850.0
var limiter_rpm := 6300.0          # no fuel above this
var inertia := 0.18                # kg m^2, crankshaft and flywheel
var friction := Vector2(10.0, 0.005)   # engine braking at closed throttle: N m at 0 rpm, plus N m per rpm
## Gear ratios: index 0 is reverse, 1 neutral, 2 first, ... (a ratio is engine turns per gearbox output turn).
var ratios := PackedFloat32Array([-3.2, 0.0, 3.3, 2.0, 1.36, 1.0, 0.82])
var final_drive := 3.9
var clutch_capacity := 300.0       # N m the closed clutch holds
## Automatic clutch: open below the first engine speed, closed above the second (like a centrifugal clutch), so the car
## pulls away and stops in gear without stalling.
var clutch_engage := Vector2(1100.0, 2400.0)
var shift_time := 0.3              # s with the clutch open for a gear change
var automatic := true              # the car changes gear itself; false: only shift_up()/shift_down()
var upshift_rpm := 5700.0
var downshift_rpm := 2100.0
var min_time_in_gear := 0.8        # s, so the automatic doesn't hunt between gears

# Input, set by the car each step: 0..1 (a mod may push it past 1: more torque).
var throttle := 0.0

# State, readable by anyone (bug report, sound, a mod).
var gear := 2
var rpm := 850.0
var locked := false
var engine_torque := 0.0           # N m the engine made in the last step (negative: engine braking)
var clutch_torque := 0.0           # N m the clutch passed to the gearbox in the last step
var shifts := 0                    # gear changes so far

var _target := 2
var _shifting := 0.0
var _in_gear := 0.0
var _ratio := 0.0                  # the total ratio used in the last step (0 = nothing connected)


func gear_name() -> String:
	return "R" if gear == 0 else ("N" if gear == 1 else str(gear - 1))


func top_gear() -> int:
	return ratios.size() - 1


## Engine speed to gearbox output: gear times final drive; 0 in neutral or during a change.
func total_ratio() -> float:
	return 0.0 if _shifting > 0.0 else ratios[gear] * final_drive


func full_torque(at_rpm: float) -> float:
	var c := torque_curve
	if at_rpm <= c[0].x:
		return c[0].y
	for i in range(1, c.size()):
		if at_rpm <= c[i].x:
			return lerpf(c[i - 1].y, c[i].y, (at_rpm - c[i - 1].x) / (c[i].x - c[i - 1].x))
	return c[c.size() - 1].y


func shift_to(g: int) -> void:
	g = clampi(g, 0, top_gear())
	# Asked again for the change already under way (the automatic asks every step): let it finish.
	if (g == gear and _shifting <= 0.0) or (g == _target and _shifting > 0.0):
		return
	_target = g
	_shifting = shift_time
	shifts += 1


func shift_up() -> void:
	shift_to((_target if _shifting > 0.0 else gear) + 1)


func shift_down() -> void:
	shift_to((_target if _shifting > 0.0 else gear) - 1)


## How far the automatic clutch is closed, 0..1, at this engine speed.
func clutch_closed() -> float:
	if _shifting > 0.0:
		return 0.0
	return smoothstep(clutch_engage.x, clutch_engage.y, rpm)


## `demand`: -1..1 from the car (negative: drive backwards); `speed`: the car's speed along its front, m/s. Returns
## whether the car should brake instead (an automatic asked to go the other way while still moving).
func select(demand: float, speed: float) -> bool:
	if not automatic:
		throttle = maxf(demand, 0.0)
		return false
	var backwards := demand < -0.01
	var forwards := demand > 0.01
	if (backwards and speed > 1.0) or (forwards and speed < -1.0):
		throttle = 0.0
		return true
	if backwards and gear != 0:
		shift_to(0)
	elif forwards and gear < 2:
		shift_to(2)
	throttle = absf(demand)
	return false


func before_wheels(dt: float, driven: Array) -> void:
	if _shifting > 0.0:
		_shifting -= dt
		if _shifting <= 0.0:
			gear = _target
			_in_gear = 0.0
			locked = false
	_in_gear += dt
	var n := driven.size()
	_ratio = total_ratio()
	var carrier := 0.0
	for w: Wheel in driven:
		carrier += w.spin / n
	var w_in := carrier * _ratio                        # gearbox input speed, rad/s
	var w_e := rpm * TAU / 60.0

	if automatic and _shifting <= 0.0 and gear >= 2 and _in_gear >= min_time_in_gear and locked:
		if rpm > upshift_rpm and gear < top_gear() and throttle > 0.05:
			shift_up()
			_ratio = 0.0
		elif rpm < downshift_rpm and gear > 2:
			shift_down()
			_ratio = 0.0

	# The engine: the throttle mixes full torque and engine braking; a simple governor holds idle; the limiter cuts it.
	var thr := throttle if _shifting <= 0.0 else 0.0
	if rpm < idle_rpm + 100.0:
		thr = maxf(thr, clampf((idle_rpm + 100.0 - rpm) / 400.0, 0.0, 0.4))
	if rpm >= limiter_rpm:
		thr = 0.0
	engine_torque = full_torque(rpm) * thr - (friction.x + friction.y * rpm) * maxf(0.0, 1.0 - thr)

	var cap := clutch_capacity * clutch_closed()
	clutch_torque = 0.0
	if _ratio == 0.0 or cap <= 0.0:
		locked = false
	else:
		# The torque that would keep the engine at the gearbox's speed this step (the car's side taken as rigid).
		var need := engine_torque - inertia * (w_in - w_e) / dt
		if locked and absf(engine_torque) > cap:
			locked = false
		elif not locked and absf(need) <= cap:
			var slip_torque := cap * signf(w_e - w_in)
			var after := w_e + (engine_torque - slip_torque) * dt / inertia
			if signf(after - w_in) != signf(w_e - w_in) or absf(w_e - w_in) < 2.0:
				locked = true
		if not locked:
			clutch_torque = cap * signf(w_e - w_in)

	for w: Wheel in driven:
		if locked:
			# The engine turns with the wheels: they carry its inertia and its torque, through the gears.
			w.drive_inertia = inertia * _ratio * _ratio / n
			w.motor_torque = engine_torque * _ratio / n
		else:
			w.drive_inertia = 0.0
			w.motor_torque = clutch_torque * _ratio / n
	if locked:
		clutch_torque = engine_torque
	else:
		w_e = maxf(0.0, w_e + (engine_torque - clutch_torque) * dt / inertia)
		rpm = w_e * 60.0 / TAU


func after_wheels(driven: Array) -> void:
	if not locked:
		return
	var carrier := 0.0
	for w: Wheel in driven:
		carrier += w.spin / driven.size()
	rpm = maxf(0.0, carrier * _ratio * 60.0 / TAU)


## The push the engine's torque makes at the tyres through the current gear, N (for tests and mods, see Car.drive_force).
func drive_force(radius: float) -> float:
	return maxf(0.0, engine_torque) * absf(_ratio) / radius


func info() -> Dictionary:
	return {"rpm": snappedf(rpm, 1.0), "gear": gear_name(), "locked": locked, "clutch_closed": snappedf(clutch_closed(), 0.01),
		"throttle": snappedf(throttle, 0.01), "engine_torque": snappedf(engine_torque, 0.1),
		"clutch_torque": snappedf(clutch_torque, 0.1), "automatic": automatic, "shifts": shifts}
