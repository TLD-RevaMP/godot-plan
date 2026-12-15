class_name Player
extends CharacterBody3D
## A player on foot: walks, looks around, picks up and carries items, gets in and out of the car. Each machine
## moves its own player and sends its position; the node's name is its peer id.

const SPEED := 5.0
const JUMP_SPEED := 4.5
const GRAVITY := 9.8
const REACH := 3.0
const CAR_REACH := 4.0

var head: Node3D
var camera: Camera3D
var shape: CollisionShape3D
var held: Item = null          # what this player carries (set on its own machine once the host agrees)
var driving: Car = null
var asked_for: Node = null     # the item or car we asked the host for, waiting for the answer
var asked_at := 0
var test_move := Vector2.ZERO  # used when use_test_input is on: x = right, y = forward
var use_test_input := false
var main: Main
var in_car := false            # sent to the other machines
var _teleports := 0


func _init() -> void:
	# The synchronizer exists before the node enters the tree, so that _enter_tree gives it the player's authority
	# (Godot refuses a synchronizer whose authority changes in _ready: it has no network id for the spawn yet). The
	# head it syncs must exist by then too.
	head = Node3D.new()
	head.name = "Head"
	head.position.y = 1.6
	add_child(head)
	camera = Camera3D.new()
	camera.far = 2000.0
	head.add_child(camera)
	var sync := MultiplayerSynchronizer.new()
	sync.name = "Sync"
	var cfg := SceneReplicationConfig.new()
	var props := [".:net_state", "Head:rotation", ".:in_car"] if _smooth else [".:net_at", ".:rotation", "Head:rotation", ".:in_car"]
	for prop in props:
		cfg.add_property(prop)
		cfg.property_set_replication_mode(prop, SceneReplicationConfig.REPLICATION_MODE_ALWAYS)
	sync.replication_config = cfg
	sync.replication_interval = NetSmooth.send_interval()
	add_child(sync)


func _enter_tree() -> void:
	set_multiplayer_authority(name.to_int())   # recursive: the synchronizer too


func _ready() -> void:
	main = get_node("/root/Main") as Main
	add_to_group("terrain_centre")
	add_to_group("shifts")
	shape = CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = 1.8
	shape.shape = cap
	shape.position.y = 0.9
	add_child(shape)
	var body := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = 0.35
	cm.height = 1.8
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color.from_hsv(fmod(name.to_int() * 0.618, 1.0), 0.6, 0.9)
	cm.material = mat
	body.mesh = cm
	body.position.y = 0.9
	add_child(body)


	if not is_multiplayer_authority():
		# Another machine's player: drawn here, but its own machine does its collisions. A copy moved by the network
		# would otherwise hit this machine's objects with the speed of every jump (see teleport()).
		collision_layer = 2
		collision_mask = 0
	else:
		camera.current = true
		body.visible = false
		position = main.spawn_point(name.to_int())
		main.terrain.ensure_around(position)


func _unhandled_input(event: InputEvent) -> void:
	if not is_multiplayer_authority():
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var m := event as InputEventMouseMotion
		rotate_y(-m.relative.x * 0.003)
		head.rotation.x = clampf(head.rotation.x - m.relative.y * 0.003, -1.5, 1.5)
	elif event.is_action_pressed("use"):
		use()
	elif event.is_action_pressed("grab"):
		grab_or_drop()


func _physics_process(delta: float) -> void:
	if not is_multiplayer_authority():
		return
	var me := multiplayer.get_unique_id()
	_check_answer(me)
	# The host may take things back (another player's load, a refused grab): follow what it says.
	if driving and driving.holder != me:
		_leave_car()
	if held and held.holder != me:
		remove_collision_exception_with(held)
		held = null

	if driving:
		global_transform = driving.seat_transform()
		velocity = Vector3.ZERO
		return

	var move := test_move if use_test_input else Input.get_vector("left", "right", "back", "forward")
	var dir := (transform.basis * Vector3(move.x, 0, -move.y)).normalized()
	velocity.x = dir.x * SPEED
	velocity.z = dir.z * SPEED
	if is_on_floor():
		if not use_test_input and Input.is_action_just_pressed("jump"):
			velocity.y = JUMP_SPEED
	else:
		velocity.y -= GRAVITY * delta
	if main.terrain.has_ground(global_position):
		move_and_slide()
	var ground := main.terrain.height_at(global_position.x, global_position.z)
	if global_position.y < ground - 3.0:
		global_position.y = ground + 0.5   # fell through: put back on the ground
	if held:
		held.carry_to(head.global_transform.translated_local(Vector3(0, -0.3, -1.4)))


## E: get into the car when close to it, out of it when driving.
func use() -> void:
	if driving:
		var car := driving
		main.request_release.rpc_id(1, car.get_path(), main.world_xf(car.global_transform), car.linear_velocity, car.angular_velocity)
		_leave_car()
		return
	var car := main.car
	if car.holder == 0 and global_position.distance_to(car.global_position) < CAR_REACH and held == null:
		_ask(car)


## F: drop what we carry, or pick up the item we look at.
func grab_or_drop() -> void:
	if driving:
		return
	if held:
		drop()
		return
	var item := looked_at_item()
	if item:
		grab(item)


func grab(item: Item) -> void:
	if item.holder == 0 and held == null and driving == null:
		_ask(item)


func drop() -> void:
	if held == null:
		return
	var item := held
	held = null
	remove_collision_exception_with(item)
	main.request_release.rpc_id(1, item.get_path(), main.world_xf(item.global_transform), velocity, Vector3.ZERO)


func looked_at_item() -> Item:
	var from := camera.global_position
	var to := from - camera.global_basis.z * REACH
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.exclude = [get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if hit and hit.collider is Item:
		return hit.collider as Item
	return null


## Turns the body and the head to look at a point (used by the tests).
func aim_at(p: Vector3) -> void:
	var d := p - head.global_position
	rotation.y = atan2(-d.x, -d.z)
	head.rotation.x = atan2(d.y, Vector2(d.x, d.z).length())


func _ask(thing: Node) -> void:
	asked_for = thing
	asked_at = Engine.get_physics_frames()
	main.request_take.rpc_id(1, thing.get_path())


func _check_answer(me: int) -> void:
	if asked_for == null:
		return
	var h: int = asked_for.get("holder")
	if h == me:
		if asked_for is Car:
			driving = asked_for as Car
			in_car = true
			shape.disabled = true   # before the first move into the seat
		else:
			held = asked_for as Item
			add_collision_exception_with(held)
		asked_for = null
	elif h != 0 or Engine.get_physics_frames() - asked_at > 120:
		asked_for = null   # someone else has it, or no answer in two seconds


func _leave_car() -> void:
	if driving == null:
		return
	var car := driving
	driving = null
	in_car = false
	teleport(car.exit_point(), car.global_rotation.y + PI)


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


func _process(_delta: float) -> void:
	if _smooth and _smooth.has_state() and not is_multiplayer_authority() and _main():
		var s := _smooth.sample()
		var w: PackedFloat64Array = s[0]
		global_transform = Transform3D(Basis(s[1] as Quaternion), main.local_of(w[0], w[1], w[2]))


# A spawned copy's synchronizer can set net_at before _ready has found Main.
func _main() -> Main:
	if main == null and is_inside_tree():
		main = get_node_or_null("/root/Main") as Main
	return main


## The origin moved (Main.shift). This machine's own player jumps like a teleport (its capsule off for two frames, or
## the jump would hit whatever it touches), but keeps its speed; another player's copy only moves.
func shift_by(delta: Vector3) -> void:
	if not is_multiplayer_authority():
		position -= delta
		return
	shape.disabled = true
	global_position -= delta
	force_update_transform()
	_teleports += 1
	var mine := _teleports
	await get_tree().physics_frame
	await get_tree().physics_frame
	if mine == _teleports and driving == null:   # also ends a teleport this one cut short
		shape.disabled = false


## Moves the player without walking there (getting out of the car, loading, tests).
## A CharacterBody3D is a kinematic body: moved by setting its position, the physics server gives it the speed of that
## jump for one step and hits whatever it touches with it. Seen: a car thrown at 12,700 m/s by a 215 m teleport. So the
## capsule is off for the jump, and on again two physics frames later, when the server has the new position.
## (The origin moving does the same, through shift_by, but keeps how the player moves.)
func teleport(p: Vector3, yaw: float = NAN) -> void:
	shape.disabled = true
	global_position = p
	if not is_nan(yaw):
		rotation.y = yaw
	velocity = Vector3.ZERO
	force_update_transform()
	_teleports += 1
	var mine := _teleports
	await get_tree().physics_frame
	await get_tree().physics_frame
	if mine == _teleports and driving == null:
		shape.disabled = false
