class_name Car
extends VehicleBody3D
## A small car: four wheels, rear-wheel drive, front at +Z. Whoever drives it simulates it and sends its position;
## every other machine shows a frozen copy. Nobody driving: the host simulates it, parked.

const ENGINE_FORCE := 4000.0   # newtons at full throttle
const BRAKE_FORCE := 40.0
const MAX_STEER := 0.5         # radians
const DRAG := 3.5              # air drag: force = DRAG * speed^2
## Which wheels: "vehicle" = Godot's VehicleWheel3D; "own" = the game's own Wheel (scripts/wheel.gd), in the style of
## Unity's WheelCollider. Project setting practice/car/wheels, so a check can build the game either way.
const WHEEL_SETTING := "practice/car/wheels"
const BRAKE_TORQUE := 20.0     # own wheels: N m of brake torque per unit of `brake`, on every wheel
## With the drivetrain (scripts/drivetrain.gd) the car has the air drag and rolling resistance of a small real car, so
## its top speed comes from its engine and gears: F = AERO_DRAG * speed^2 + ROLLING * weight.
const AERO_DRAG := 0.42
const ROLLING := 0.015
## Parked further than this from this machine's origin (metres; project setting practice/world/park_far, 0 = never),
## the car is frozen where it is in the world (kept in 64-bit) and stops keeping the ground around it: nobody is near
## to see it, a car with the own wheels never sleeps, and simulated far out its positions are coarse.
var park_far: float = float(ProjectSettings.get_setting("practice/world/park_far", 4096.0))

var holder := 0                # peer id of the driver; 0 = nobody (the host simulates it)
var throttle := 0.0            # -1..1, used when use_test_input is on
var steer_input := 0.0         # -1..1, positive = left
var braking := false
var use_test_input := false
var main: Main
var _place_at := Transform3D()
var _place_frame := -1         # the physics frame place() was called on; -1 = nothing to place
var own_wheels: Array[Wheel] = []
var driven: Array[Wheel] = []  # own wheels the engine drives (the rear ones)
var drivetrain: Drivetrain     # null unless practice/car/drivetrain = "engine" with own wheels
var _drive_brake := false      # the automatic asked to brake (going the other way while still moving)
var _anchor := PackedFloat64Array()   # where it is parked in the world (64-bit), while parked far; see PARK_FAR

## Where it is in the world (64-bit), for its synchronizer instead of `position`: machines whose origins differ
## (see Main.shift) still agree on where it is.
var net_at: PackedFloat64Array:
	get:
		var m := _main()
		return m.world_of(position) if m else PackedFloat64Array([position.x, position.y, position.z])
	set(value):
		var m := _main()
		if m and value.size() == 3:
			position = m.local_of(value[0], value[1], value[2])


## With smoothing on (NetSmooth, practice/net/smoothing), the synchronizer sends this instead of net_at and rotation:
## the owner's clock, world position and rotation in one, so the copies can show where it was a moment ago, smoothly.
var net_state: PackedFloat64Array:
	get:
		return NetSmooth.state_of(_main(), self)
	set(value):
		if _smooth:
			_smooth.push(value)
var _smooth: NetSmooth = NetSmooth.new() if NetSmooth.enabled() else null

# A spawned copy's synchronizer can set net_at before _ready has found Main.
func _main() -> Main:
	if main == null and is_inside_tree():
		main = get_node_or_null("/root/Main") as Main
	return main


func _ready() -> void:
	main = get_node("/root/Main") as Main
	add_to_group("terrain_centre")
	add_to_group("shared")
	mass = 1000.0
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0, 0.2, 0)
	# A frozen copy is static, not kinematic: moved by the network, a kinematic body would hit this machine's objects
	# with the speed of each jump.
	freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	continuous_cd = true

	var paint := StandardMaterial3D.new()
	paint.albedo_color = Color(0.15, 0.35, 0.6)
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.1, 0.12, 0.15)
	_box("Body", Vector3(1.8, 0.6, 4.0), Vector3(0, 0.6, 0), paint, true)
	_box("Cabin", Vector3(1.6, 0.6, 2.0), Vector3(0, 1.2, -0.3), glass, true)

	var tyre := StandardMaterial3D.new()
	tyre.albedo_color = Color(0.05, 0.05, 0.05)
	var specs := [[0.85, 1.3, true], [-0.85, 1.3, true], [0.85, -1.3, false], [-0.85, -1.3, false]]
	if str(ProjectSettings.get_setting(WHEEL_SETTING, "vehicle")) == "own":
		for spec: Array in specs:
			var ow := Wheel.new()
			ow.name = ("Front" if spec[2] else "Rear") + ("Left" if spec[0] > 0 else "Right")
			ow.position = Vector3(spec[0], 0.3, spec[1])
			ow.set_meta("steers", spec[2])
			own_wheels.append(ow)
			if not spec[2]:
				driven.append(ow)
			add_child(ow)
		if str(ProjectSettings.get_setting(Drivetrain.SETTING, "direct")) == "engine":
			drivetrain = Drivetrain.new()
			# Godot damps every rigid body's speed by default (physics/3d/default_linear_damp = 0.1 per second): for a
			# 1000 kg car at 75 km/h that is a hidden 2 kN of drag, more than the air's. This car has its own drag.
			linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
			linear_damp = 0.0
		specs = []
		# The wheels run in _integrate_forces, which a sleeping body doesn't get: pressing the throttle wouldn't wake it.
		can_sleep = false
	for spec: Array in specs:
		var w := VehicleWheel3D.new()
		w.position = Vector3(spec[0], 0.3, spec[1])
		w.use_as_steering = spec[2]
		w.use_as_traction = not spec[2]
		w.wheel_radius = 0.35
		w.wheel_rest_length = 0.3
		w.suspension_travel = 0.25
		w.suspension_stiffness = 40.0
		w.wheel_friction_slip = 2.5
		w.wheel_roll_influence = 0.2
		var mi := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.35
		cyl.bottom_radius = 0.35
		cyl.height = 0.25
		cyl.material = tyre
		mi.mesh = cyl
		mi.rotation = Vector3(0, 0, PI / 2)
		w.add_child(mi)
		add_child(w)

	var sync := MultiplayerSynchronizer.new()
	sync.name = "Sync"
	var cfg := SceneReplicationConfig.new()
	var props := [".:net_state", ".:steering"] if _smooth else [".:net_at", ".:rotation", ".:steering"]
	if drivetrain:
		props += [".:net_engine"]
	for prop in props:
		cfg.add_property(prop)
		cfg.property_set_replication_mode(prop, SceneReplicationConfig.REPLICATION_MODE_ALWAYS)
	sync.replication_config = cfg
	sync.replication_interval = NetSmooth.send_interval()
	add_child(sync)


func _box(box_name: String, size: Vector3, pos: Vector3, mat: Material, collide: bool) -> void:
	var mi := MeshInstance3D.new()
	mi.name = box_name
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = mat
	mi.mesh = bm
	mi.position = pos
	add_child(mi)
	if collide:
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = size
		cs.shape = bs
		cs.position = pos
		add_child(cs)


## The engine's speed and gear for the other machines (their engine sound, a mod's gauge): [rpm, gear].
var net_engine: PackedFloat32Array:
	get:
		return PackedFloat32Array([drivetrain.rpm, drivetrain.gear]) if drivetrain else PackedFloat32Array()
	set(value):
		if drivetrain and value.size() == 2 and not is_multiplayer_authority():
			drivetrain.rpm = value[0]
			drivetrain.gear = int(value[1])


func _process(_delta: float) -> void:
	# Another machine's car, smoothed: put where it was a moment ago (it is frozen here, so nothing else moves it).
	if _smooth and _smooth.has_state() and main and main.online() and not is_multiplayer_authority():
		var s := _smooth.sample()
		var w: PackedFloat64Array = s[0]
		global_transform = Transform3D(Basis(s[1] as Quaternion), main.local_of(w[0], w[1], w[2]))


## Who simulates it changed (Main.set_holder): the states kept came from the old owner's clock.
func net_reset() -> void:
	if _smooth:
		_smooth = NetSmooth.new()


func _physics_process(delta: float) -> void:
	var mine := main.online() and is_multiplayer_authority()
	# A copy of another machine's car doesn't simulate; nor does the car over ground not built yet.
	var far := mine and holder == 0 and park_far > 0.0 and Vector2(position.x, position.z).length() > park_far
	if far and _anchor.is_empty():
		_anchor = main.world_of(position)
	elif not far:
		_anchor = PackedFloat64Array()
	if far == is_in_group("terrain_centre"):
		if far:
			remove_from_group("terrain_centre")
		else:
			add_to_group("terrain_centre")
	var want_freeze := not mine or far or not main.terrain.has_ground(global_position)
	if freeze != want_freeze:
		freeze = want_freeze
	if not mine:
		return
	var t := throttle
	var s := steer_input
	var b := braking
	if not use_test_input:
		if holder != 0 and holder == multiplayer.get_unique_id():
			t = Input.get_axis("back", "forward")
			s = Input.get_axis("right", "left")
			b = Input.is_action_pressed("jump")
			if drivetrain and Input.is_action_just_pressed("gear_up"):
				drivetrain.automatic = false
				drivetrain.shift_up()
			if drivetrain and Input.is_action_just_pressed("gear_down"):
				drivetrain.automatic = false
				drivetrain.shift_down()
		else:
			t = 0.0
			s = 0.0
			b = true
	engine_force = t * ENGINE_FORCE
	brake = BRAKE_FORCE if b else 0.0
	steering = move_toward(steering, s * MAX_STEER, delta * 2.0)
	for w in own_wheels:
		var steers: bool = w.get_meta("steers")
		# VehicleBody3D gives each traction wheel the whole engine force; the same here, as torque. With the drivetrain,
		# the engine force is only the throttle (engine_force / ENGINE_FORCE): the drivetrain sets the torque each step.
		if drivetrain == null:
			w.motor_torque = 0.0 if steers else engine_force * w.radius
		w.brake_torque = brake * BRAKE_TORQUE
		w.steer_angle = steering if steers else 0.0
	var v := linear_velocity
	if drivetrain == null:
		apply_central_force(-v * v.length() * DRAG)
	else:
		var rolling := ROLLING * mass * 9.8 * clampf(v.length() / 0.5, 0.0, 1.0)
		apply_central_force(-v * v.length() * AERO_DRAG - v.normalized() * rolling)


## The engine's push at the wheels, in newtons: VehicleBody3D gives each traction wheel the whole engine force; own
## wheels push with their motor torque over their radius. For tests and mods that tune the engine.
func drive_force() -> float:
	if drivetrain:
		return drivetrain.drive_force(own_wheels[0].radius)
	if own_wheels.is_empty():
		return engine_force * get_children().filter(func(w: Node) -> bool: return w is VehicleWheel3D and w.use_as_traction).size()
	var f := 0.0
	for w in own_wheels:
		f += w.motor_torque / w.radius
	return f


## For the bug report (its bodies part asks any body that has this method).
func drivetrain_info() -> Dictionary:
	return drivetrain.info() if drivetrain else {}


## Where the driver sits: facing the car's front (+Z), so the player's -Z (its forward) turns to the car's +Z.
func seat_transform() -> Transform3D:
	return global_transform * Transform3D(Basis(Vector3.UP, PI), Vector3(0.45, -0.4, 0.1))


## Where the driver stands after getting out.
func exit_point() -> Vector3:
	var p := global_transform * Vector3(2.3, 0, 0)
	p.y = main.terrain.height_at(p.x, p.z) + 0.1
	return p


## Puts the car somewhere, at rest (loading a save).
func place(xf: Transform3D) -> void:
	global_transform = xf
	_anchor = PackedFloat64Array()
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	steering = 0.0
	# A moving body's next physics step can overwrite a transform set from outside it (found through the L6 bridge:
	# loading with the key while the car rolled left it where it was). Set it again inside the step, once.
	_place_at = xf
	_place_frame = Engine.get_physics_frames()


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if _place_frame >= 0 and Engine.get_physics_frames() - _place_frame <= 2:
		state.transform = _place_at
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		for w in own_wheels:
			w.spin = 0.0
			w._last_step = -10
		if drivetrain:
			drivetrain.locked = false
	_place_frame = -1
	if not freeze and not own_wheels.is_empty():
		var share := mass / own_wheels.size()
		var pushes: Array = []
		if drivetrain:
			# engine_force carries the throttle (a mod that doubles it doubles the engine's torque).
			var brake_now := drivetrain.select(engine_force / ENGINE_FORCE, state.linear_velocity.dot(state.transform.basis.z))
			if brake_now:
				for w in own_wheels:
					w.brake_torque = maxf(w.brake_torque, BRAKE_FORCE * BRAKE_TORQUE)
			drivetrain.before_wheels(state.step, driven)
		for w in own_wheels:
			pushes.append_array(w.simulate(state, self, share))
		if drivetrain:
			drivetrain.after_wheels(driven)
		for push: Array in pushes:
			state.apply_impulse(push[0], push[1])


## The origin moved (Main.shift): move with the world, keeping how it moves.
func shift_by(delta: Vector3) -> void:
	if _anchor.size() == 3:
		global_position = main.local_of(_anchor[0], _anchor[1], _anchor[2])
	else:
		global_position -= delta
	force_update_transform()
	_place_at.origin -= delta


## Called on every machine when the host changes who drives (see Main.set_holder).
func released(xf: Transform3D, lin: Vector3, ang: Vector3) -> void:
	global_transform = xf
	if is_multiplayer_authority():
		freeze = false
		linear_velocity = lin
		angular_velocity = ang
