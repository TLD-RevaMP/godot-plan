extends Node3D
## One object a mod shares between players (see mp.gd). Its owner's machine sends its position and its state;
## every machine shows a new state through the mod's apply(object, state).

var type_name := ""
var owner_id := 0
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
	cfg.add_property(".:position")
	cfg.property_set_replication_mode(".:position", SceneReplicationConfig.REPLICATION_MODE_ALWAYS)
	cfg.add_property(".:state")
	cfg.property_set_replication_mode(".:state", SceneReplicationConfig.REPLICATION_MODE_ON_CHANGE)
	sync.replication_config = cfg
	add_child(sync)
