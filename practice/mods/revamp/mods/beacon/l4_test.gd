extends Node
## Milestone L4's test, run by the beacon mod in a host and a joiner started with `-- --revamp-test=l4`
## (or `l4-mismatch`) and `--revamp-results=PATH`. Writes what it saw as JSON, then quits the game.
##   l4, joiner: shares a red beacon, makes it blue, waits for the host to make it green.
##   l4, host:   waits for the joiner's beacon, waits for it to turn blue, asks for green, waits to see it.
##   l4-mismatch, joiner: expects the host to refuse it and to say why.
##   l4-mismatch, host:   waits, then reports whom it refused and how many players it has.

const RED := "#ff3020"
const BLUE := "#2060ff"
const GREEN := "#20ff60"

var loader: Node
var mismatch := false
var results := {"steps": []}


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	# The game starts the session in its main scene, after the autoloads.
	await _until(func() -> bool: return multiplayer.multiplayer_peer is ENetMultiplayerPeer, 20.0)
	results["role"] = "host" if multiplayer.is_server() else "joiner"
	if mismatch and multiplayer.is_server():
		await _mismatch_host()
	elif mismatch:
		await _mismatch_joiner()
	elif multiplayer.is_server():
		await _host()
	else:
		await _joiner()
	_finish()


func _joiner() -> void:
	var me: Node3D = null
	var in_game := await _until(func() -> bool: return _local_player() != null or loader.mp.refused != "", 30.0)
	me = _local_player()
	_step("joined the host", in_game and me != null, loader.mp.refused)
	if me == null:
		return
	var spot := me.global_position + Vector3(0, 0, -3)
	loader.mp.share("beacon", spot, {"colour": RED})
	var b: Node3D = null
	var made := await _until(func() -> bool: return _mine() != null, 10.0)
	b = _mine()
	_step("our beacon appears", made)
	if b == null:
		return
	await _seconds(1.0)
	loader.mp.edit(b, {"colour": BLUE})
	_step("we make it blue", str(b.get("state").get("colour")) == BLUE)
	var green := await _until(func() -> bool: return str(b.get("state").get("colour")) == GREEN, 20.0)
	_step("the host's green arrives", green, str(b.get("state")))
	results["position"] = var_to_str(b.global_position)


func _host() -> void:
	var seen := await _until(func() -> bool: return not loader.mp.objects("beacon").is_empty(), 40.0)
	_step("the joiner's beacon appears here", seen)
	if not seen:
		return
	var b: Node3D = loader.mp.objects("beacon")[0]
	_step("it belongs to the joiner", int(b.get("owner_id")) != 1, str(b.get("owner_id")))
	var blue := await _until(func() -> bool: return str(b.get("state").get("colour")) == BLUE, 15.0)
	_step("the joiner's blue arrives", blue, str(b.get("state")))
	loader.mp.edit(b, {"colour": GREEN})   # not ours: a request to the owner
	var green := await _until(func() -> bool: return str(b.get("state").get("colour")) == GREEN, 15.0)
	_step("our request for green comes back from the owner", green, str(b.get("state")))
	results["position"] = var_to_str(b.global_position)
	await _seconds(3.0)   # let the joiner finish before the host leaves


func _mismatch_joiner() -> void:
	var told := await _until(func() -> bool: return loader.mp.refused != "", 30.0)
	_step("the host refuses us and says why", told, loader.mp.refused)
	_step("we never get into the game", _local_player() == null)
	results["refused"] = loader.mp.refused


func _mismatch_host() -> void:
	await _until(func() -> bool: return not loader.mp.refusals.is_empty(), 40.0)
	await _seconds(3.0)
	_step("we refuse the joiner", not loader.mp.refusals.is_empty(), "; ".join(loader.mp.refusals))
	var players := get_tree().root.get_node_or_null("Main/Players")
	_step("the joiner never gets a player here", players != null and players.get_child_count() == 1)


# --- helpers -------------------------------------------------------------------------------------------------------

func _mine() -> Node3D:
	for b in loader.mp.objects("beacon"):
		if b.is_multiplayer_authority():
			return b
	return null


func _local_player() -> Node3D:
	var peer := multiplayer.multiplayer_peer
	if peer == null or peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return null
	return get_tree().root.get_node_or_null("Main/Players/%d" % multiplayer.get_unique_id()) as Node3D


func _step(name: String, ok: bool, detail: String = "") -> void:
	results["steps"].append({"name": name, "ok": ok, "detail": detail})
	print("[beacon-test] %s  %s  %s" % ["PASS" if ok else "FAIL", name, detail])


func _until(cond: Callable, timeout: float) -> bool:
	var end := Time.get_ticks_msec() + int(timeout * 1000)
	while Time.get_ticks_msec() < end:
		if cond.call():
			return true
		await get_tree().process_frame
	return cond.call()


func _seconds(s: float) -> void:
	await get_tree().create_timer(s).timeout


func _finish() -> void:
	results["ok"] = results["steps"].all(func(s: Dictionary) -> bool: return s["ok"])
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--revamp-results="):
			var f := FileAccess.open(arg.trim_prefix("--revamp-results="), FileAccess.WRITE)
			if f:
				f.store_string(JSON.stringify(results, "\t"))
	get_tree().quit(0 if results["ok"] else 1)
