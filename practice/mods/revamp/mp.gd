extends Node
## RevaMP's multiplayer layer for mods (milestone L4), on top of the game's own multiplayer: Godot's SceneMultiplayer,
## which the game uses with its own ENet connection. Nothing in the game's code is hooked for this.
##
## Mods must match. Godot lets a joiner be checked before the game hears about it (`auth_callback`): the joiner
## sends its identity (RevaMP's version, every mod's name, version and file hash), the host compares it with its
## own, and either lets the joiner in or tells it why not and disconnects it. The game's own `peer_connected` only
## fires for joiners that were let in.
##
## Shared objects. A mod registers a type (loader.register_type), then calls `share(type, position, state)`. The
## host creates the object through a MultiplayerSpawner, so every machine gets it, late joiners included. The
## player who shared it owns it: their machine sends its position and state (a MultiplayerSynchronizer). Anyone may
## change it with `edit(object, changes)`; for another player's object that is a request the owner carries out.
## Limits: only registered types; at most MAX_PER_PLAYER objects per player.

const SharedObject := preload("shared_object.gd")
const MAX_PER_PLAYER := 100

var loader: Node
var shared: Node                   # the shared objects, at the same path on every machine
var spawner: MultiplayerSpawner
var refused := ""                  # on a joiner: why the host refused it
var refusals: PackedStringArray = []   # on a host: the joiners it refused, and why
var _next_id := 1


func _ready() -> void:
	shared = Node.new()
	shared.name = "Shared"
	add_child(shared)
	spawner = MultiplayerSpawner.new()
	spawner.name = "Spawner"
	add_child(spawner)
	spawner.spawn_path = spawner.get_path_to(shared)
	spawner.spawn_function = _spawn
	var smp := multiplayer as SceneMultiplayer
	smp.auth_callback = _on_auth
	smp.auth_timeout = 10.0
	smp.peer_authenticating.connect(_on_authenticating)


# --- mods must match -------------------------------------------------------------------------------------------------

func _on_authenticating(id: int) -> void:
	if not multiplayer.is_server() and id == 1:
		(multiplayer as SceneMultiplayer).send_auth(1, JSON.stringify(loader.identity()).to_utf8_buffer())


func _on_auth(id: int, data: PackedByteArray) -> void:
	var smp := multiplayer as SceneMultiplayer
	var msg = JSON.parse_string(data.get_string_from_utf8())
	if multiplayer.is_server():
		var reason: String = loader.compare(msg)
		if reason == "":
			smp.send_auth(id, JSON.stringify({"ok": true}).to_utf8_buffer())
			smp.complete_auth(id)
			return
		refusals.append(reason)
		print("[revamp] refused a joiner: ", reason)
		smp.send_auth(id, JSON.stringify({"refused": reason}).to_utf8_buffer())
		# Give the reason time to arrive before the connection closes.
		get_tree().create_timer(1.0).timeout.connect(func() -> void:
			if smp.multiplayer_peer and id in smp.get_authenticating_peers():
				smp.disconnect_peer(id))
	elif typeof(msg) == TYPE_DICTIONARY and msg.has("refused"):
		refused = str(msg["refused"])
		print("[revamp] the host refused us: ", refused)
	else:
		smp.complete_auth(id)


# --- shared objects ----------------------------------------------------------------------------------------------------

## Shares a new object of a registered type, owned by this player. It appears on every machine (here too) once the
## host has created it.
func share(type_name: String, position: Vector3, state: Dictionary) -> void:
	var at: PackedFloat64Array = loader.world_of(position)   # machines with different origins: world coordinates
	if multiplayer.is_server():
		_create(type_name, at, state, multiplayer.get_unique_id())
	else:
		_ask_to_share.rpc_id(1, type_name, at, state)


## Changes a shared object's state. On the owner's machine it changes at once; anywhere else it asks the owner.
func edit(object: Node, changes: Dictionary) -> void:
	if object.is_multiplayer_authority():
		_apply_edit(object, changes)
	else:
		_ask_to_edit.rpc_id(object.get("owner_id"), String(object.name), changes)


## The game's origin moved: the shared objects move with the world.
func shift_by(delta: Vector3) -> void:
	for o in shared.get_children():
		(o as Node3D).position -= delta


## The shared objects of a type (all of them with "").
func objects(type_name: String = "") -> Array:
	return shared.get_children().filter(func(o: Node) -> bool: return type_name == "" or o.get("type_name") == type_name)


@rpc("any_peer", "call_remote", "reliable")
func _ask_to_share(type_name: String, at: PackedFloat64Array, state: Dictionary) -> void:
	if multiplayer.is_server():
		_create(type_name, at, state, multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "reliable")
func _ask_to_edit(object_name: String, changes: Dictionary) -> void:
	var object := shared.get_node_or_null(object_name)
	if object and object.is_multiplayer_authority():
		_apply_edit(object, changes)


func _create(type_name: String, at: PackedFloat64Array, state: Dictionary, owner_id: int) -> void:
	if not loader.types.has(type_name) or at.size() != 3 or not Vector3(at[0], at[1], at[2]).is_finite():
		return
	if objects().filter(func(o: Node) -> bool: return o.get("owner_id") == owner_id).size() >= MAX_PER_PLAYER:
		return
	var object_name := "%s_%d_%d" % [type_name, owner_id, _next_id]
	_next_id += 1
	spawner.spawn({"type": type_name, "name": object_name, "owner": owner_id, "at": at, "state": state})


# Runs on every machine for every shared object, including on late joiners.
func _spawn(data: Variant) -> Node:
	var object := SharedObject.new()
	object.name = data["name"]
	object.type_name = data["type"]
	object.owner_id = data["owner"]
	object.loader = loader
	object.position = loader.local_of(data["at"])
	object.apply = loader.types[data["type"]]["apply"]
	object.add_child(loader.types[data["type"]]["create"].call(data["state"]))
	object.set_multiplayer_authority(data["owner"])   # with its synchronizer
	object.state = data["state"]
	return object


func _apply_edit(object: Node, changes: Dictionary) -> void:
	var state: Dictionary = object.get("state").duplicate()
	state.merge(changes, true)
	object.set("state", state)
