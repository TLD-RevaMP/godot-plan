extends RefCounted
## Beacon: a coloured light on a pole that every player sees (milestone L4's example of a shared mod object).
## B puts one down in front of you; N gives the nearest one the next colour (asking its owner if it isn't yours).
## On the test bridge: `beacon put [colour]`, `beacon next`, `beacon list`; `beacon pin` and `beacon pins`: a pin is
## an object of this mod's own, on this machine only (not shared), that it moves itself when the game's origin moves
## (loader.origin_shifted); `pins` gives their world positions.
## Started with `-- --revamp-test=l4` (or l4-mismatch) and `--revamp-results=PATH`, it runs the L4 test instead.

const VERSION := "0.1.0"
const COLOURS := ["#ff3020", "#2060ff", "#20ff60", "#ffd020"]

var keys: Node
var loader: Node
var pins: Array[Node3D] = []


func register(the_loader: Node) -> void:
	loader = the_loader
	loader.register_type("beacon", _create, _apply)
	loader.add_bridge_command("beacon", _bridge)


func ready(_loader: Node) -> void:
	loader.origin_shifted.connect(_on_origin_shifted)
	keys = preload("keys.gd").new()
	keys.loader = loader
	keys.mod = self
	loader.add_child(keys)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--revamp-test=l4"):
			var test: Node = preload("l4_test.gd").new()
			test.loader = loader
			test.mismatch = arg == "--revamp-test=l4-mismatch"
			loader.add_child(test)


func _bridge(args: String) -> Variant:
	var parts := args.split(" ", false)
	match parts[0] if parts.size() > 0 else "":
		"put":
			return keys.put_down(parts[1] if parts.size() > 1 else "")
		"next":
			return keys.recolour_nearest()
		"list":
			return loader.mp.objects("beacon").map(func(b: Node3D) -> Dictionary: return {
				"name": String(b.name), "owner": b.get("owner_id"), "colour": b.get("state").get("colour", ""),
				"position": [b.global_position.x, b.global_position.y, b.global_position.z]})
		"pin":
			var me: Node3D = keys._local_player()
			if me == null:
				return false
			var pin := Node3D.new()
			pin.name = "BeaconPin%d" % pins.size()
			loader.add_child(pin)
			pin.global_position = me.global_position
			pins.append(pin)
			return Array(loader.world_of(pin.global_position))
		"pins":
			return pins.map(func(p: Node3D) -> Array: return Array(loader.world_of(p.global_position)))
	return "usage: beacon put [colour] | next | list | pin | pins"


## The game moved everything this machine shows by -delta: the loader moves shared objects, a mod its own.
func _on_origin_shifted(delta: Vector3) -> void:
	for p in pins:
		if is_instance_valid(p):
			p.global_position -= delta


func _create(_state: Dictionary) -> Node3D:
	var root := Node3D.new()
	var pole := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.05
	mesh.bottom_radius = 0.05
	mesh.height = 2.0
	mesh.material = StandardMaterial3D.new()
	pole.mesh = mesh
	pole.position.y = 1.0
	pole.name = "Pole"
	root.add_child(pole)
	var light := OmniLight3D.new()
	light.name = "Light"
	light.position.y = 2.1
	light.omni_range = 12.0
	light.light_energy = 3.0
	root.add_child(light)
	return root


func _apply(object: Node3D, state: Dictionary) -> void:
	var colour := Color.html(str(state.get("colour", COLOURS[0])))
	var look: Node3D = object.get_child(object.get_child_count() - 1)
	(look.get_node("Light") as OmniLight3D).light_color = colour
	((look.get_node("Pole") as MeshInstance3D).mesh.material as StandardMaterial3D).albedo_color = colour


static func next_colour(colour: String) -> String:
	var i := COLOURS.find(colour)
	return COLOURS[(i + 1) % COLOURS.size()]
