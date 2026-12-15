class_name Item
extends RigidBody3D
## Something to pick up and carry: a crate, a canister or a tyre. Whoever holds it moves it and sends its
## position; when nobody holds it, the host simulates it.

enum Kind { CRATE, CANISTER, TYRE }

var kind: int = Kind.CRATE
var holder := 0                # peer id of whoever carries it; 0 = nobody (the host simulates it)
var main: Main
var _place_at := Transform3D()
var _place_frame := -1         # the physics frame place() was called on; -1 = nothing to place
var _chunk := Vector2i.ZERO    # the terrain chunk Main files it under (see _track_chunk)
var _in_chunk := false
var _anchor := PackedFloat64Array()   # where it rests in the world (64-bit), while it rests; see refresh, shift_by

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


static var _looks := {}   # kind -> [Mesh, Shape3D]


static func _look(k: int) -> Array:
	if _looks.has(k):
		return _looks[k]
	var mat := StandardMaterial3D.new()
	var mesh: PrimitiveMesh
	var shape: Shape3D
	match k:
		Kind.CRATE:
			mat.albedo_color = Color(0.55, 0.4, 0.22)
			var bm := BoxMesh.new()
			bm.size = Vector3(0.6, 0.6, 0.6)
			mesh = bm
			var bs := BoxShape3D.new()
			bs.size = bm.size
			shape = bs
		Kind.CANISTER:
			mat.albedo_color = Color(0.75, 0.1, 0.08)
			var bm := BoxMesh.new()
			bm.size = Vector3(0.2, 0.5, 0.35)
			mesh = bm
			var bs := BoxShape3D.new()
			bs.size = bm.size
			shape = bs
		_:
			mat.albedo_color = Color(0.06, 0.06, 0.06)
			var cm := CylinderMesh.new()
			cm.top_radius = 0.35
			cm.bottom_radius = 0.35
			cm.height = 0.22
			mesh = cm
			var cs := CylinderShape3D.new()
			cs.radius = 0.35
			cs.height = 0.22
			shape = cs
	mesh.material = mat
	_looks[k] = [mesh, shape]
	return _looks[k]


func _ready() -> void:
	main = get_node("/root/Main") as Main
	add_to_group("shared")
	freeze_mode = RigidBody3D.FREEZE_MODE_STATIC   # see Car: a moved kinematic body hits things
	continuous_cd = true
	mass = [10.0, 20.0, 15.0][kind]
	# One mesh (with its material) and one shape per kind, shared by every item of that kind: made once, not per
	# item (see notes/profiling-godot.md).
	var look: Array = _look(kind)
	var mesh: Mesh = look[0]
	var shape: Shape3D = look[1]
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	add_child(mi)
	var col := CollisionShape3D.new()
	col.shape = shape
	add_child(col)

	var sync := MultiplayerSynchronizer.new()
	sync.name = "Sync"
	var cfg := SceneReplicationConfig.new()
	for prop in [".:net_at", ".:rotation"]:
		cfg.add_property(prop)
		cfg.property_set_replication_mode(prop, SceneReplicationConfig.REPLICATION_MODE_ALWAYS)
	sync.replication_config = cfg
	sync.replication_interval = NetSmooth.send_interval()
	add_child(sync)
	sleeping_state_changed.connect(refresh)
	refresh()


## Whether it simulates here and what it touches. Runs when something that decides it changes (the host's word on
## who holds it, this machine going online, the ground under it built or dropped, waking up or falling asleep), not
## every physics frame: a world full of items at rest costs nothing a frame (see notes/profiling-godot.md).
func refresh() -> void:
	if not is_inside_tree():
		return
	_track_chunk()
	var mine := main.online() and is_multiplayer_authority()
	# Copies don't simulate, a carried item follows the hand, and nothing falls where the ground isn't built yet.
	var want_freeze := not mine or holder != 0 or not main.terrain.has_ground(global_position)
	if freeze != want_freeze:
		freeze = want_freeze
	# A carried item touches nothing: it jumps to the hand when picked up, and passes through the world in it.
	var layer := 0 if holder != 0 else 1
	if collision_layer != layer:
		collision_layer = layer
		collision_mask = layer
	# Only a moving item it simulates needs watching: it may roll onto ground that isn't built.
	set_physics_process(not freeze and not sleeping)
	# At rest here (asleep, or frozen with no ground under it): keep where it is in the world in 64-bit. Its 32-bit
	# position gets coarse once the origin has moved far from it (8 mm steps 100 km out), and it would come back with
	# that error (the journey test: up to 6 cm); shift_by puts it back from this instead.
	if mine and holder == 0 and (sleeping or freeze):
		if _anchor.is_empty():
			_anchor = main.world_of(global_position)
	else:
		_anchor = PackedFloat64Array()


func _physics_process(_delta: float) -> void:
	if not _in_chunk or main.terrain.chunk_of(global_position) != _chunk:
		refresh()


## Main keeps the items by chunk, to tell them when the ground there changes.
func _track_chunk() -> void:
	var k := main.terrain.chunk_of(global_position)
	if _in_chunk and k == _chunk:
		return
	main.item_moved(self, _chunk, _in_chunk, k)
	_chunk = k
	_in_chunk = true


func _exit_tree() -> void:
	if _in_chunk and main:
		main.item_moved(self, _chunk, true, Vector2i.ZERO, false)
		_in_chunk = false


## The carrier moves it to its hand every physics frame.
func carry_to(xf: Transform3D) -> void:
	if is_multiplayer_authority():
		global_transform = xf


## Puts the item somewhere, at rest (loading a save).
func place(xf: Transform3D) -> void:
	global_transform = xf
	_anchor = PackedFloat64Array()
	# Put somewhere new, it must work out again whether it simulates (frozen for lack of ground where it was, it
	# would hang in the air where it is put: found by the journey test), and wake up so it falls if it should.
	sleeping = false
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	# A moving body's next physics step can overwrite a transform set from outside it (found through the L6 bridge:
	# loading with the key while the car rolled left it where it was). Set it again inside the step, once.
	_place_at = xf
	_place_frame = Engine.get_physics_frames()
	refresh()


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if _place_frame >= 0 and Engine.get_physics_frames() - _place_frame <= 2:
		state.transform = _place_at
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
	_place_frame = -1


## The origin moved (Main.shift): move with the world, keeping how it moves; at rest, from where it is in the world.
func shift_by(delta: Vector3) -> void:
	if _anchor.size() == 3:
		global_position = main.local_of(_anchor[0], _anchor[1], _anchor[2])
	else:
		global_position -= delta
	force_update_transform()
	_place_at.origin -= delta


## Called on every machine when the host changes who holds it (see Main.set_holder).
func released(xf: Transform3D, lin: Vector3, ang: Vector3) -> void:
	global_transform = xf
	if is_multiplayer_authority():
		freeze = false
		linear_velocity = lin
		angular_velocity = ang
	refresh()
