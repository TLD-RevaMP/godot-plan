class_name Main
extends Node3D
## The world: sky and light, terrain and road, the car, the items, the players; starting a game alone, hosting or
## joining; the host's say over who drives the car and who carries which item; saving and loading.
##
## Multiplayer in short: the host runs the world. Each player moves their own body. Whoever drives the car or carries
## an item simulates it and sends its position (Godot's MultiplayerSynchronizer); the host decides who that is.
##
## A floating origin. Vector3 holds 32-bit floats, which 5000 km down the road only step by half a metre. So each
## machine keeps its world near its own origin: when its player is SHIFT_CHUNKS chunks out, everything moves back by
## whole chunks, and `origin` (in chunks) says where this machine's origin lies in the world. World coordinates are
## 64-bit floats (GDScript's float): local + origin * CHUNK. Every position that leaves this machine (synchronizers,
## RPCs, saves) goes in world coordinates, so machines with different origins agree.

const PlayerScene := preload("res://scenes/player.tscn")
const ITEM_COUNT := 6
const SAVE_VERSION := 1
const SHIFT_CHUNKS := 32      # the player this many chunks (2048 m) from the origin: shift

signal origin_shifted(delta: Vector3)   # everything moved by -delta (local metres)

var origin := Vector2i.ZERO   # this machine's origin in the world, in chunks (x, z)
## Project setting practice/world/floating_origin (default on): off, the origin never moves (to measure a game
## without it, or a double-precision build on its own).
var floating_origin: bool = ProjectSettings.get_setting("practice/world/floating_origin", true)

var terrain: Terrain
var car: Car
var players: Node3D
var items: Node3D
var hud: Label
var menu: Control
var _item_chunks := {}   # terrain chunk -> {Item: true}: which items to tell when the ground there changes


func _ready() -> void:
	_make_environment()
	terrain = Terrain.new()
	terrain.name = "Terrain"
	terrain.setup(Game.world_seed)
	add_child(terrain)
	terrain.ground_changed.connect(_on_ground_changed)

	var car_pos := Vector3(2.0, terrain.road_height(20.0) + 1.0, 20.0)
	terrain.ensure_around(car_pos)
	car = Car.new()
	car.name = "Car"
	car.position = car_pos
	car.add_to_group("shifts")
	add_child(car)

	items = Node3D.new()
	items.name = "Items"
	add_child(items)
	for i in ITEM_COUNT:
		var it := Item.new()
		it.name = "Item%d" % i
		it.kind = i % 3
		var x := -7.0 - (i % 2) * 1.5
		var z := 8.0 + i * 2.0
		it.position = Vector3(x, terrain.height_at(x, z) + 0.6, z)
		it.add_to_group("shifts")
		items.add_child(it)

	players = Node3D.new()
	players.name = "Players"
	add_child(players)
	var spawner := MultiplayerSpawner.new()
	spawner.name = "PlayerSpawner"
	add_child(spawner)
	spawner.spawn_path = spawner.get_path_to(players)
	spawner.add_spawnable_scene(PlayerScene.resource_path)

	if not Game.headless:
		_make_hud()
	match Game.mode:
		"single":
			start_single()
		"host":
			start_host()
		"join":
			start_join(Game.join_address)
		_:
			if Game.headless:
				start_single()
			else:
				menu.visible = true
	if Game.test != "":
		var script := load("res://scripts/test_runner.gd") as GDScript
		if script == null or not script.can_instantiate():
			push_error("The test script doesn't load")
			get_tree().quit(2)
			return
		var runner: Node = script.new()
		runner.name = "TestRunner"
		add_child(runner)


# --- starting -----------------------------------------------------------------------------------------------------

func start_single() -> void:
	_started("Playing alone")
	_spawn_player(1)


func start_host() -> void:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(Game.port, 8)
	if err != OK:
		say("Could not host on port %d: %s" % [Game.port, error_string(err)])
		return
	multiplayer.multiplayer_peer = peer
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	_refresh_items()
	_started("Hosting on port %d" % Game.port)
	_spawn_player(1)


func start_join(address: String) -> void:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, Game.port)
	if err != OK:
		say("Could not join %s: %s" % [address, error_string(err)])
		return
	multiplayer.multiplayer_peer = peer
	multiplayer.connected_to_server.connect(func() -> void:
		_refresh_items()
		say("Joined %s" % address))
	multiplayer.connection_failed.connect(func() -> void: say("Could not reach %s" % address))
	multiplayer.server_disconnected.connect(func() -> void:
		_refresh_items()
		say("The host left"))
	_refresh_items()   # not online until connected: nothing simulates here
	_started("Joining %s ..." % address)


func _started(text: String) -> void:
	say(text)
	if menu:
		menu.visible = false
	if not Game.headless and Game.test == "":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## Items decide whether they simulate when what decides it changes (Item.refresh); these are the changes Main sees.
func _refresh_items() -> void:
	for it in items.get_children():
		(it as Item).refresh()


func item_moved(it: Item, old: Vector2i, had_old: bool, k: Vector2i, has_new: bool = true) -> void:
	if had_old and _item_chunks.has(old):
		_item_chunks[old].erase(it)
		if _item_chunks[old].is_empty():
			_item_chunks.erase(old)
	if has_new:
		if not _item_chunks.has(k):
			_item_chunks[k] = {}
		_item_chunks[k][it] = true


func _on_ground_changed(k: Vector2i, _has: bool) -> void:
	for it: Item in _item_chunks.get(k, {}).keys():
		it.refresh()


func _spawn_player(id: int) -> void:
	var p: Player = PlayerScene.instantiate()
	p.name = str(id)
	players.add_child(p, true)


func spawn_point(id: int) -> Vector3:
	var x := -3.0 - float(id % 4)
	var z := 12.0 - float(id % 3) * 2.0
	return Vector3(x, terrain.height_at(x, z) + 0.2, z)


## Whether this machine is connected (always, alone). Before that, even is_multiplayer_authority() logs errors,
## because it asks for this machine's peer id.
func online() -> bool:
	var peer := multiplayer.multiplayer_peer
	return peer != null and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func local_player() -> Player:
	if not online():
		return null
	return players.get_node_or_null(str(multiplayer.get_unique_id())) as Player


func _on_peer_connected(id: int) -> void:
	_spawn_player(id)
	# Tell the newcomer who holds what; positions follow from the synchronizers.
	for obj in get_tree().get_nodes_in_group("shared"):
		var h: int = obj.get("holder")
		if h != 0:
			set_holder.rpc_id(id, obj.get_path(), h, world_xf(obj.global_transform), Vector3.ZERO, Vector3.ZERO)


func _on_peer_disconnected(id: int) -> void:
	for obj in get_tree().get_nodes_in_group("shared"):
		if obj.get("holder") == id:
			set_holder.rpc(obj.get_path(), 0, world_xf(obj.global_transform), Vector3.ZERO, Vector3.ZERO)
	var p := players.get_node_or_null(str(id))
	if p:
		p.queue_free()


# --- who drives the car, who carries which item -------------------------------------------------------------------

## A player asks the host for the car or an item. The host says yes if nobody else has it.
@rpc("any_peer", "call_local", "reliable")
func request_take(path: NodePath) -> void:
	if not multiplayer.is_server():
		return
	var who := multiplayer.get_remote_sender_id()
	if who == 0:
		who = 1
	var obj := get_node_or_null(path) as Node3D
	if obj == null or not obj.is_in_group("shared") or obj.get("holder") != 0:
		return
	set_holder.rpc(path, who, world_xf(obj.global_transform), Vector3.ZERO, Vector3.ZERO)


## The holder lets go, with where the thing is (world coordinates, see world_xf) and how it moves, so the host
## carries on from there.
@rpc("any_peer", "call_local", "reliable")
func request_release(path: NodePath, xf: Array, lin: Vector3, ang: Vector3) -> void:
	if not multiplayer.is_server():
		return
	var who := multiplayer.get_remote_sender_id()
	if who == 0:
		who = 1
	var obj := get_node_or_null(path)
	if obj == null or obj.get("holder") != who:
		return
	set_holder.rpc(path, 0, xf, lin, ang)


## The host's word, on every machine: `who` holds it now (0 = nobody: the host simulates it). `xf` is in world
## coordinates (see world_xf).
@rpc("authority", "call_local", "reliable")
func set_holder(path: NodePath, who: int, xf: Array, lin: Vector3, ang: Vector3) -> void:
	var obj := get_node_or_null(path)
	if obj == null:
		return
	obj.set("holder", who)
	obj.set_multiplayer_authority(who if who != 0 else 1)
	if who == 0:
		obj.call("released", local_xf(xf), lin, ang)
	elif obj.has_method("refresh"):
		obj.call("refresh")


# --- saving and loading (the host's world) ------------------------------------------------------------------------

func save_game(path: String) -> bool:
	if not multiplayer.is_server():
		say("Only the host saves")
		return false
	var data := {
		"version": SAVE_VERSION,
		"seed": Game.world_seed,
		"car": world_xf(car.global_transform),
		"items": {},
	}
	for it in items.get_children():
		data["items"][it.name] = world_xf((it as Node3D).global_transform)
	var me := local_player()
	if me and me.driving == null:
		data["player"] = world_xf(me.global_transform)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		say("Could not save: %s" % error_string(FileAccess.get_open_error()))
		return false
	f.store_string(JSON.stringify(data, "\t"))
	say("Saved")
	return true


func load_game(path: String) -> bool:
	if not multiplayer.is_server():
		say("Only the host loads")
		return false
	var text := FileAccess.get_file_as_string(path)
	var data = JSON.parse_string(text)
	if typeof(data) != TYPE_DICTIONARY or int(data.get("version", 0)) != SAVE_VERSION:
		say("Not a save this game can read")
		return false
	if int(data["seed"]) != Game.world_seed:
		say("That save is for another world (seed %d)" % int(data["seed"]))
		return false
	# Take everything back first: whoever drives or carries lets go.
	for obj in get_tree().get_nodes_in_group("shared"):
		if obj.get("holder") != 0:
			set_holder.rpc(obj.get_path(), 0, world_xf(obj.global_transform), Vector3.ZERO, Vector3.ZERO)
	# Saves hold world coordinates: move this machine's origin to where the player (or the car) will be first.
	var focus: Array = data["player"] if data.has("player") else data["car"]
	recentre(float(focus[0]), float(focus[2]))
	var car_xf := local_xf(data["car"])
	terrain.ensure_around(car_xf.origin)
	car.place(car_xf)
	for item_name: String in data["items"]:
		var it := items.get_node_or_null(item_name) as Item
		if it:
			var xf := local_xf(data["items"][item_name])
			terrain.ensure_around(xf.origin)
			it.place(xf)
	var me := local_player()
	if me and data.has("player") and me.driving == null:
		var pxf := local_xf(data["player"])
		terrain.ensure_around(pxf.origin)
		me.teleport(pxf.origin, pxf.basis.get_euler().y)
	say("Loaded")
	return true


# --- the floating origin ---------------------------------------------------------------------------------------

## This machine's position for a point of the world (world coordinates in 64-bit floats; Vector3 has only 32).
func local_of(wx: float, wy: float, wz: float) -> Vector3:
	return Vector3(wx - origin.x * float(Terrain.CHUNK), wy, wz - origin.y * float(Terrain.CHUNK))


## The world's coordinates (64-bit) of a point on this machine.
func world_of(p: Vector3) -> PackedFloat64Array:
	return PackedFloat64Array([p.x + origin.x * float(Terrain.CHUNK), p.y, p.z + origin.y * float(Terrain.CHUNK)])


## A transform as [x, y, z, qx, qy, qz, qw], its position in world coordinates: for saves and the network.
func world_xf(xf: Transform3D) -> Array:
	var a := _xf_to_array(xf)
	a[0] = float(a[0]) + origin.x * float(Terrain.CHUNK)
	a[2] = float(a[2]) + origin.y * float(Terrain.CHUNK)
	return a


## The other way: a world transform array as a transform on this machine.
func local_xf(a: Array) -> Transform3D:
	var xf := _array_to_xf(a)
	xf.origin = local_of(float(a[0]), float(a[1]), float(a[2]))
	return xf


func _physics_process(_delta: float) -> void:
	var me := local_player()
	if me == null or not floating_origin:
		return
	var c := Vector2i(floori(me.global_position.x / Terrain.CHUNK), floori(me.global_position.z / Terrain.CHUNK))
	if absi(c.x) >= SHIFT_CHUNKS or absi(c.y) >= SHIFT_CHUNKS:
		shift(c)


## Moves this machine's origin by whole chunks: everything in the world moves back by that much.
func shift(by: Vector2i) -> void:
	if by == Vector2i.ZERO:
		return
	origin += by
	var delta := Vector3(by.x * Terrain.CHUNK, 0, by.y * Terrain.CHUNK)
	for n in get_tree().get_nodes_in_group("shifts"):
		if n.has_method("shift_by"):
			n.call("shift_by", delta)
		else:
			(n as Node3D).global_position -= delta
	terrain.shift_by(delta)
	print("[practice] origin moved to chunk %s (%.0f, %.0f m)" % [origin, origin.x * float(Terrain.CHUNK), origin.y * float(Terrain.CHUNK)])
	origin_shifted.emit(delta)


## Before putting things at a world point (a teleport, a load): if it lies past the shift line from this machine's
## origin, the origin moves to its chunk first, so nothing is placed at a far, coarse position. A point closer than
## that changes nothing (moving the origin for it would move everything for no reason).
func recentre(wx: float, wz: float) -> void:
	if not floating_origin:
		return
	var c := Vector2i(floori(wx / Terrain.CHUNK), floori(wz / Terrain.CHUNK)) - origin
	if absi(c.x) >= SHIFT_CHUNKS or absi(c.y) >= SHIFT_CHUNKS:
		shift(c)


## Puts the local player on the ground at a point of the world (the bridge and tests use it).
func go_world(wx: float, wz: float) -> void:
	recentre(wx, wz)
	var p := local_of(wx, terrain.world_height(wx, wz) + 0.2, wz)
	terrain.ensure_around(p)
	var me := local_player()
	if me:
		me.teleport(p)


static func _xf_to_array(xf: Transform3D) -> Array:
	var q := xf.basis.get_rotation_quaternion()
	return [xf.origin.x, xf.origin.y, xf.origin.z, q.x, q.y, q.z, q.w]


static func _array_to_xf(a: Array) -> Transform3D:
	return Transform3D(Basis(Quaternion(a[3], a[4], a[5], a[6])), Vector3(a[0], a[1], a[2]))


# --- input, screen ------------------------------------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("save"):
		save_game(Game.save_path)
	elif event.is_action_pressed("load"):
		load_game(Game.save_path)
	elif event.is_action_pressed("menu") and not Game.headless:
		var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if captured else Input.MOUSE_MODE_CAPTURED


func say(text: String) -> void:
	print("[practice] ", text)
	if hud:
		hud.text = text + "\nWASD walk/drive, mouse look, E car, F pick up/drop, Space jump/brake, F5 save, F9 load, Esc mouse"


func _make_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.3, 0.5, 0.8)
	sky_mat.sky_horizon_color = Color(0.85, 0.8, 0.7)
	sky_mat.ground_horizon_color = Color(0.85, 0.8, 0.7)
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_density = 0.002
	env.fog_light_color = Color(0.85, 0.8, 0.7)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, -30, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 150.0
	add_child(sun)


func _make_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Label.new()
	hud.position = Vector2(12, 8)
	layer.add_child(hud)
	menu = VBoxContainer.new()
	menu.position = Vector2(40, 80)
	menu.visible = false
	layer.add_child(menu)
	var alone := Button.new()
	alone.text = "Play alone"
	alone.pressed.connect(start_single)
	menu.add_child(alone)
	var host := Button.new()
	host.text = "Host (port %d)" % Game.port
	host.pressed.connect(start_host)
	menu.add_child(host)
	var address := LineEdit.new()
	address.text = Game.join_address
	address.custom_minimum_size = Vector2(240, 0)
	menu.add_child(address)
	var join := Button.new()
	join.text = "Join"
	join.pressed.connect(func() -> void: start_join(address.text))
	menu.add_child(join)
	say("TLD Practice")
