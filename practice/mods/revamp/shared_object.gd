extends Node3D
## One object a mod shares between players (see mp.gd). Its owner's machine sends its position (in world
## coordinates) and its state;
## every machine shows a new state through the mod's apply(object, state).

var type_name := ""
var owner_id := 0
var loader: Node
## Where it is in the world (64-bit), what its synchronizer sends: machines whose origins differ agree on it.
var net_at: PackedFloat64Array:
	get:
		return loader.world_of(position) if loader else PackedFloat64Array([position.x, position.y, position.z])
	set(value):
		if loader and value.size() == 3:
			position = loader.local_of(value)
var apply: Callable
var state: Dictionary = {}:
	set(value):
		state = value
		if apply.is_valid():
			apply.call(self, value)


func _init() -> void:
	# The synchronizer exists before the object enters the tree, so the spawner's authority reaches it.
	var sync := MultiplayerSynchronizer.new()
	sync.name = "Sync"
	var cfg := SceneReplicationConfig.new()
	cfg.add_property(".:net_at")
	cfg.property_set_replication_mode(".:net_at", SceneReplicationConfig.REPLICATION_MODE_ALWAYS)
	cfg.add_property(".:state")
	cfg.property_set_replication_mode(".:state", SceneReplicationConfig.REPLICATION_MODE_ON_CHANGE)
	sync.replication_config = cfg
	add_child(sync)
