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

var holder := 0                # peer id of the driver; 0 = nobody (the host simulates it)
var throttle := 0.0            # -1..1, used when use_test_input is on
var steer_input := 0.0         # -1..1, positive = left
var braking := false
var use_test_input := false
var main: Main
var _place_at := Transform3D()
var _place_frame := -1         # the physics frame place() was called on; -1 = nothing to place
var own_wheels: Array[Wheel] = []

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
			add_child(ow)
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
	for prop in [".:net_at", ".:rotation", ".:steering"]:
		cfg.add_property(prop)
		cfg.property_set_replication_mode(prop, SceneReplicationConfig.REPLICATION_MODE_ALWAYS)
	sync.replication_config = cfg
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


func _physics_process(delta: float) -> void:
	var mine := main.online() and is_multiplayer_authority()
	# A copy of another machine's car doesn't simulate; nor does the car over ground not built yet.
	var want_freeze := not mine or not main.terrain.has_ground(global_position)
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
		else:
			t = 0.0
			s = 0.0
			b = true
	engine_force = t * ENGINE_FORCE
	brake = BRAKE_FORCE if b else 0.0
	steering = move_toward(steering, s * MAX_STEER, delta * 2.0)
	for w in own_wheels:
		var steers: bool = w.get_meta("steers")
		# VehicleBody3D gives each traction wheel the whole engine force; the same here, as torque.
		w.motor_torque = 0.0 if steers else engine_force * w.radius
		w.brake_torque = brake * BRAKE_TORQUE
		w.steer_angle = steering if steers else 0.0
	var v := linear_velocity
	apply_central_force(-v * v.length() * DRAG)


## The engine's push at the wheels, in newtons: VehicleBody3D gives each traction wheel the whole engine force; own
## wheels push with their motor torque over their radius. For tests and mods that tune the engine.
func drive_force() -> float:
	if own_wheels.is_empty():
		return engine_force * get_children().filter(func(w: Node) -> bool: return w is VehicleWheel3D and w.use_as_traction).size()
	var f := 0.0
	for w in own_wheels:
		f += w.motor_torque / w.radius
	return f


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
	_place_frame = -1
	if not freeze and not own_wheels.is_empty():
		var share := mass / own_wheels.size()
		var pushes: Array = []
		for w in own_wheels:
			pushes.append_array(w.simulate(state, self, share))
		for push: Array in pushes:
			state.apply_impulse(push[0], push[1])


## The origin moved (Main.shift): move with the world, keeping how it moves.
func shift_by(delta: Vector3) -> void:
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
