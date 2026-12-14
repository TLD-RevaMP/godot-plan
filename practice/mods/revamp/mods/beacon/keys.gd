extends Node
## Beacon's keys: B puts a beacon down in front of you, N gives the nearest beacon the next colour.

var loader: Node
var mod: RefCounted


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	if event.physical_keycode == KEY_B:
		put_down()
	elif event.physical_keycode == KEY_N:
		recolour_nearest()


## Shares a beacon two metres in front of this player. False when not in a game.
func put_down(colour: String = "") -> bool:
	var me := _local_player()
	if me == null:
		return false
	var spot: Vector3 = me.global_position - me.global_basis.z * 2.0
	loader.mp.share("beacon", spot, {"colour": colour if colour != "" else mod.COLOURS[0]})
	return true


## Gives the nearest beacon the next colour (asking its owner if it isn't ours). False when there is none.
func recolour_nearest() -> bool:
	var me := _local_player()
	if me == null:
		return false
	var nearest: Node3D = null
	for b in loader.mp.objects("beacon"):
		if nearest == null or b.global_position.distance_to(me.global_position) < nearest.global_position.distance_to(me.global_position):
			nearest = b
	if nearest:
		loader.mp.edit(nearest, {"colour": mod.next_colour(str(nearest.get("state").get("colour", "")))})
	return nearest != null


func _local_player() -> Node3D:
	var peer := multiplayer.multiplayer_peer
	if peer == null or peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return null
	return get_tree().root.get_node_or_null("Main/Players/%d" % multiplayer.get_unique_id()) as Node3D
