extends Node
## Scripted checks for milestone L1, run headless.
##   alone:     -- --single --test=single --results=r.json --save=s.json
##   together:  -- --host --test=mp --results=h.json   and   -- --join --test=mp --results=c.json
## In the two-player run the host leads: it asks the joiner (over RPC) to walk, drive and carry, then compares
## what both machines see. Results are JSON: {"test", "checks": [{"name", "ok", "detail"}], "info": {}}.

var main: Main
var results := {"test": "", "role": "", "checks": [], "info": {}}
var failed := false
var answers := {}              # host: action -> the joiner's answer
var quit_asked := false        # joiner: the host said we are done
var phase := "start"
var car_trace: Array[String] = []
var car_speed := 0.0            # m/s, measured from how far the car moved in the last physics frame
var drive_force_max := 0.0      # N, the most the engine pushed at the wheels while driving (see Car.drive_force)
var _car_last := Vector3.INF


func _ready() -> void:
	main = get_parent() as Main
	# The origin moving (Main.shift) moves the car too; measure its speed across that.
	main.origin_shifted.connect(func(delta: Vector3) -> void:
		if _car_last != Vector3.INF:
			_car_last -= delta)
	results["test"] = Game.test
	_run.call_deferred()


func _run() -> void:
	var limit := get_tree().create_timer(240.0, true, false, true)
	limit.timeout.connect(func() -> void:
		check("finished in time", false, "stopped after 240 s")
		_finish())
	results["info"]["godot"] = Engine.get_version_info()["string"]
	results["info"]["physics_engine"] = str(ProjectSettings.get_setting("physics/3d/physics_engine"))
	results["info"]["precision"] = "double" if OS.has_feature("double") else "single"
	results["info"]["floating_origin"] = main.floating_origin
	match Game.test:
		"single":
			results["role"] = "single"
			await _single()
		"shot":
			results["role"] = "shot"
			await _shot()
		"handling":
			results["role"] = "single"
			await _handling()
		"terrain":
			results["role"] = "single"
			await _terrain()
		"far":
			results["role"] = "single"
			await _far()
		"terrainshot":
			results["role"] = "shot"
			await _terrain_shot()
		"crowd":
			results["role"] = "single"
			await _crowd()
		"mp":
			if multiplayer.is_server():
				results["role"] = "host"
				await _mp_host()
			else:
				results["role"] = "joiner"
				await _mp_joiner()
		_:
			check("known test", false, Game.test)
	_finish()


# --- helpers ------------------------------------------------------------------------------------------------------

func check(check_name: String, ok: bool, detail: Variant = "") -> void:
	results["checks"].append({"name": check_name, "ok": ok, "detail": str(detail)})
	if not ok:
		failed = true
	print("[check] %s  %s  %s" % ["PASS" if ok else "FAIL", check_name, str(detail)])


func seconds(s: float) -> void:
	for i in int(s * Engine.physics_ticks_per_second):
		await get_tree().physics_frame


func wait_until(cond: Callable, timeout: float) -> bool:
	var frames := int(timeout * Engine.physics_ticks_per_second)
	for i in frames:
		if cond.call():
			return true
		await get_tree().physics_frame
	return cond.call()


func _finish() -> void:
	results["ok"] = not failed
	if failed:
		results["info"]["car_trace"] = car_trace
	if Game.results_path != "":
		var f := FileAccess.open(Game.results_path, FileAccess.WRITE)
		if f:
			f.store_string(JSON.stringify(results, "\t"))
			f.close()
	print("[check] DONE %s" % ("PASS" if not failed else "FAIL"))
	get_tree().quit(0 if not failed else 1)


func _local_player() -> Player:
	# A lambda captures local variables by value: assigning `me` inside it would change only its own copy.
	await wait_until(func() -> bool: return main.local_player() != null, 20.0)
	return main.local_player()


func _height_under(n: Node3D) -> float:
	return n.global_position.y - main.terrain.height_at(n.global_position.x, n.global_position.z)


func _v(v: Vector3) -> String:
	return "(%.2f, %.2f, %.2f)" % [v.x, v.y, v.z]


# --- the same steps in both runs ----------------------------------------------------------------------------------

## Gets in, drives forward, turns, stops, gets out. Returns how far the car went.
func drive(me: Player, secs: float, with_checks: bool) -> float:
	var car := main.car
	me.teleport(car.global_position + car.global_basis.x * 2.5)
	await seconds(0.1)
	me.use()
	var in_car := await wait_until(func() -> bool: return me.driving == car, 5.0)
	if with_checks:
		check("player gets into the car", in_car)
	if not in_car:
		return 0.0
	car.use_test_input = true
	car.braking = false
	car.throttle = 1.0
	car.steer_input = 0.0
	var start := car.global_position
	var fwd := car.global_basis.z
	await seconds(secs)
	var moved := car.global_position - start
	if with_checks:
		results["info"]["drive_metres"] = moved.length()
		results["info"]["drive_speed"] = car_speed
		results["info"]["drive_force_max"] = drive_force_max
		check("car drives forward", moved.length() > 30.0 and moved.normalized().dot(fwd) > 0.8,
			"%.1f m in %.0f s, along its front %.2f, speed %.1f m/s" % [moved.length(), secs, moved.normalized().dot(fwd), car_speed])
		check("car stays upright and on the road", car.global_basis.y.y > 0.9 and absf(car.global_position.x) < 6.0,
			"up %.2f, x %.2f" % [car.global_basis.y.y, car.global_position.x])
		# Slow down, then turn.
		car.throttle = 0.0
		car.braking = true
		await wait_until(func() -> bool: return car_speed < 8.0, 10.0)
		car.braking = false
		car.throttle = 0.4
		car.steer_input = 1.0
		var yaw0 := car.global_rotation.y
		await seconds(3.0)
		var turned := rad_to_deg(absf(angle_difference(yaw0, car.global_rotation.y)))
		check("car turns", turned > 25.0, "%.0f degrees in 3 s" % turned)
		car.steer_input = 0.0
	car.throttle = 0.0
	car.braking = true
	var stopped := await wait_until(func() -> bool: return car_speed < 0.2, 15.0)
	if with_checks:
		check("car brakes to a stop", stopped, "%.2f m/s" % car_speed)
	car.use_test_input = false
	car.braking = false
	phase = "exit"
	me.use()
	var out := await wait_until(func() -> bool: return me.driving == null and car.holder == 0, 5.0)
	if with_checks:
		check("player gets out", out)
	return moved.length()


## Walks to an item, picks it up by looking at it, carries it, drops it. Returns where it came to rest.
func carry(me: Player, item: Item, with_checks: bool) -> Vector3:
	var start := item.global_position
	var stand := item.global_position + Vector3(1.8, 0, 0)
	stand.y = main.terrain.height_at(stand.x, stand.z) + 0.1
	me.teleport(stand)
	await seconds(0.5)
	# Look at the item's top, not its centre: lying on the shoulder, its centre is barely above the slope between,
	# and the player's capsule rests on a slope at one of two heights 5 cm apart (on its side or not), which was
	# enough to put the ground in the way (found running the checks with the own wheels; the wheels had no part in it).
	me.aim_at(item.global_position + Vector3.UP * 0.12)
	var seen := me.looked_at_item() == item
	if with_checks:
		var cam := me.camera.global_position
		var q := PhysicsRayQueryParameters3D.create(cam, cam - me.camera.global_basis.z * 5.0)
		q.exclude = [me.get_rid()]
		var hit := main.get_world_3d().direct_space_state.intersect_ray(q)
		check("player sees the item it looks at", seen, "" if seen else "item at %s, player at %s (%.2f m above the terrain), the ray hits %s" % [
			_v(item.global_position), _v(me.global_position), _height_under(me),
			"nothing" if hit.is_empty() else "%s at %s" % [(hit["collider"] as Node).get_path(), _v(hit["position"])]])
	me.grab_or_drop()
	var holding := await wait_until(func() -> bool: return me.held == item, 5.0)
	if with_checks:
		check("player picks up the item", holding)
	if not holding:
		return item.global_position
	me.use_test_input = true
	me.test_move = Vector2(0, 1)
	await seconds(2.0)
	me.test_move = Vector2.ZERO
	me.use_test_input = false
	if with_checks:
		check("the item goes with the player", item.global_position.distance_to(me.global_position) < 3.0
			and item.global_position.distance_to(start) > 4.0, "moved %.1f m" % item.global_position.distance_to(start))
	me.grab_or_drop()
	await wait_until(func() -> bool: return item.holder == 0, 5.0)
	var t0 := Engine.get_physics_frames()
	await _wait_rest(item, 20.0)
	results["info"]["item_rest_seconds"] = (Engine.get_physics_frames() - t0) / float(Engine.physics_ticks_per_second)
	results["info"]["item_rest_where"] = "%s slope %.2f" % [_v(item.global_position), _slope(item.global_position)]
	await seconds(0.5)
	if with_checks:
		var above := _height_under(item)
		check("the dropped item lands on the ground", above > -0.1 and above < 0.8 and item.linear_velocity.length() < 0.2,
			"%.2f m above the ground, %.2f m/s" % [above, item.linear_velocity.length()])
	return item.global_position


# --- alone --------------------------------------------------------------------------------------------------------

func _single() -> void:
	var me := await _local_player()
	check("the player spawns", me != null)
	if me == null:
		return
	check("the player stands on the ground", await wait_until(func() -> bool: return me.is_on_floor(), 10.0),
		"%.2f m above it" % _height_under(me))
	var car := main.car
	await _wait_rest(car, 10.0)
	var above := _height_under(car)
	check("the car rests on the road", above > 0.0 and above < 1.2 and car.global_basis.y.y > 0.98,
		"origin %.2f m above the road, up %.3f" % [above, car.global_basis.y.y])

	phase = "drive"
	await drive(me, 8.0, true)
	phase = "carry"
	await carry(me, main.items.get_node("Item0") as Item, true)

	# Save, move things, load: everything is back.
	var path := Game.save_path
	phase = "save"
	check("save", main.save_game(path))
	var car_at := car.global_position
	var item := main.items.get_node("Item1") as Item
	var item_at := item.global_position
	var me_at := me.global_position
	car.place(Transform3D(car.global_basis, car_at + Vector3(0, 3, 60)))
	item.place(Transform3D(Basis(), item_at + Vector3(5, 2, 5)))
	me.teleport(me_at + Vector3(0, 0, 30))
	await seconds(1.0)
	check("load", main.load_game(path))
	await seconds(0.25)
	results["info"]["ground_probe_under_car"] = _probe(car_at)
	check("the car is back where it was saved", car.global_position.distance_to(car_at) < 0.3, _v(car.global_position - car_at))
	check("the item is back where it was saved", item.global_position.distance_to(item_at) < 0.3, _v(item.global_position - item_at))
	check("the player is back where it was saved", me.global_position.distance_to(me_at) < 0.3, _v(me.global_position - me_at))
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	check("the save holds all items", typeof(data) == TYPE_DICTIONARY and (data["items"] as Dictionary).size() == main.ITEM_COUNT)


# --- handling: the same numbers for any wheels and physics engine ----------------------------------------------

## Drives the car through fixed manoeuvres with test input and writes the numbers to info["handling"]. Not part of
## the L1 checks; tools/handling.py runs it for each kind of wheel and each physics engine.
func _handling() -> void:
	var car := main.car
	var h := {"wheels": str(ProjectSettings.get_setting(Car.WHEEL_SETTING, "vehicle"))}
	results["info"]["handling"] = h
	var t0 := Engine.get_physics_frames()
	await _wait_rest(car, 10.0)
	h["settle_s"] = snappedf((Engine.get_physics_frames() - t0) / 60.0, 0.01)
	h["ride_height"] = snappedf(_height_under(car), 0.001)
	# A car pushed by its wheels' impulses reads a velocity of about g/60 while standing still (the push against the
	# next step's gravity is already in it); its real speed is measured from how far it moves (car_speed).
	h["standing_velocity_reads"] = snappedf(car.linear_velocity.length(), 0.001)
	check("the car settles on the road", car.global_basis.y.y > 0.98 and h["ride_height"] > 0.0 and h["ride_height"] < 1.2,
		"%.2f s, origin %.3f m above the road" % [h["settle_s"], h["ride_height"]])
	car.use_test_input = true

	# Full throttle for 4 s from standing, then the brake.
	await _start_at(Vector3(2.0, 0.0, 20.0))
	var at := car.global_position
	var to20 := -1.0
	car.throttle = 1.0
	for i in 240:
		await get_tree().physics_frame
		if to20 < 0.0 and car_speed >= 20.0:
			to20 = (i + 1) / 60.0
	h["accel_4s_m"] = snappedf(car.global_position.distance_to(at), 0.1)
	h["accel_4s_speed"] = snappedf(car_speed, 0.01)
	h["to_20_ms_s"] = snappedf(to20, 0.01)
	check("full throttle 4 s", h["accel_4s_m"] > 20.0, "%.1f m, %.1f m/s" % [h["accel_4s_m"], h["accel_4s_speed"]])
	var v0 := car_speed
	at = car.global_position
	car.throttle = 0.0
	car.braking = true
	var t1 := Engine.get_physics_frames()
	var stopped := await wait_until(func() -> bool: return car_speed < 0.2, 20.0)
	h["brake_from"] = snappedf(v0, 0.01)
	h["brake_m"] = snappedf(car.global_position.distance_to(at), 0.1)
	h["brake_s"] = snappedf((Engine.get_physics_frames() - t1) / 60.0, 0.01)
	check("brakes to a stop", stopped, "from %.1f m/s in %.1f m, %.2f s" % [v0, h["brake_m"], h["brake_s"]])
	car.braking = false

	# A turn: up to 10 m/s, then full left lock at 0.4 throttle for 3 s.
	await _start_at(Vector3(2.0, 0.0, 20.0))
	car.throttle = 1.0
	await wait_until(func() -> bool: return car_speed >= 10.0, 10.0)
	car.throttle = 0.4
	car.steer_input = 1.0
	var yaw0 := car.global_rotation.y
	var turned := 0.0
	var last := yaw0
	var lean := 0.0
	for i in 180:
		await get_tree().physics_frame
		turned += angle_difference(last, car.global_rotation.y)
		last = car.global_rotation.y
		lean = maxf(lean, rad_to_deg(acos(clampf(car.global_basis.y.dot(Vector3.UP), -1.0, 1.0))))
	h["turn_3s_deg"] = snappedf(absf(rad_to_deg(turned)), 0.1)
	h["turn_end_speed"] = snappedf(car_speed, 0.01)
	h["turn_max_lean_deg"] = snappedf(lean, 0.1)
	check("turns left", rad_to_deg(turned) > 25.0, "%.0f degrees in 3 s, %.1f m/s at the end" % [h["turn_3s_deg"], h["turn_end_speed"]])
	car.steer_input = 0.0
	car.throttle = 0.0
	car.braking = true
	await wait_until(func() -> bool: return car_speed < 0.2, 15.0)

	# Parked on the steepest bit of road in the first 400 m, brake on: how far it creeps in 10 s.
	var best_z := 20.0
	var best := 0.0
	for z in range(20, 400):
		var grade := absf(main.terrain.road_height(z + 1.0) - main.terrain.road_height(z - 1.0)) / 2.0
		if grade > best:
			best = grade
			best_z = z
	await _start_at(Vector3(2.0, 0.0, best_z))
	car.braking = true
	await seconds(2.0)
	at = car.global_position
	await seconds(10.0)
	h["park_grade"] = snappedf(best, 0.001)
	h["park_creep_10s_m"] = snappedf(car.global_position.distance_to(at), 0.001)
	# A number, not a check: Godot's VehicleBody3D creeps here (its brake doesn't hold a car still), and that is
	# what we want to see, not a failure of the test.
	print("[handling] parked on a %.0f%% grade, brake on: %.3f m in 10 s" % [best * 100.0, h["park_creep_10s_m"]])
	car.use_test_input = false
	car.braking = false


# --- terrain: building the ground while something moves fast ------------------------------------------------------

var _probe_node: Node3D
var _frames: Array[int] = []        # main-loop frame times, usec
var _terrain_frames: Array[int] = []
var _last_frame_usec := 0


func _process(_delta: float) -> void:
	if _crowd_phase != "":
		var t := Time.get_ticks_usec()
		if _crowd_last > 0:
			_crowd_frames.append(t - _crowd_last)
		_crowd_last = t
	if _probe_node == null:
		return
	var now := Time.get_ticks_usec()
	if _last_frame_usec > 0:
		_frames.append(now - _last_frame_usec)
		_terrain_frames.append(main.terrain.frame_usec)
	_last_frame_usec = now


## A probe (a terrain centre, like a player) flies along the road at 50 m/s for 25 s, then jumps 5 km. At 60 frames a
## second (Engine.max_fps), like a game that draws at 60. Writes info["terrain"]; tools/terraincheck.py compares runs.
func _terrain() -> void:
	Engine.max_fps = 60
	var t := main.terrain
	var me := await _local_player()
	check("the player spawns", me != null)
	await seconds(2.0)
	var r := {"view_m": t.view_chunks() * Terrain.CHUNK + Terrain.CHUNK / 2}
	results["info"]["terrain"] = r
	_probe_node = Node3D.new()
	_probe_node.name = "TerrainProbe"
	_probe_node.position = Vector3(2.0, t.road_height(20.0) + 1.0, 20.0)
	_probe_node.add_to_group("terrain_centre")
	main.add_child(_probe_node)
	t.ensure_around(_probe_node.position)
	await seconds(1.0)
	_frames.clear()
	_terrain_frames.clear()
	var built0 := t.built
	var no_ground := 0
	var no_mesh := 0
	var speed := 50.0
	var steps := int(25.0 * Engine.physics_ticks_per_second)
	var t0 := Time.get_ticks_msec()
	for i in steps:
		await get_tree().physics_frame
		var z := _probe_node.position.z + speed / Engine.physics_ticks_per_second
		_probe_node.position = Vector3(2.0, t.road_height(z) + 1.0, z)
		# What a car there would need: ground under it, and the ground drawn ahead as far as the view reaches.
		if not t.has_ground(_probe_node.position):
			no_ground += 1
		if not t.has_mesh(_probe_node.position + Vector3(0, 0, (t.view_chunks() - 1) * Terrain.CHUNK)):
			no_mesh += 1
	r["fly_s"] = snappedf((Time.get_ticks_msec() - t0) / 1000.0, 0.01)
	r["fly_frames"] = _frames.size()
	r["fly_chunks_built"] = t.built - built0
	r["fly_no_ground_steps"] = no_ground
	r["fly_view_ahead_missing_steps"] = no_mesh
	r.merge(_frame_stats("fly", _frames, _terrain_frames))
	check("flying at 50 m/s, there is always ground under the probe", no_ground == 0, "%d of %d physics steps without" % [no_ground, steps])
	check("flying, the ground ahead is drawn as far as the view reaches", no_mesh == 0, "%d steps without" % no_mesh)
	check("flying, the terrain never takes more than 8 ms of a frame", r["fly_terrain_max_ms"] < 8.0,
		"%.2f ms at most, %.3f ms on average" % [r["fly_terrain_max_ms"], r["fly_terrain_mean_ms"]])
	check("flying, no frame takes over 25 ms", r["fly_frames_over_25ms"] == 0, "%d frames, the longest %.1f ms" % [
		r["fly_frames_over_25ms"], r["fly_frame_max_ms"]])

	# A jump of 5 km, as a teleport or a load does it (ensure_around builds the ground there at once).
	_frames.clear()
	_terrain_frames.clear()
	var far := Vector3(2.0, 0.0, _probe_node.position.z + 5000.0)
	far.y = t.road_height(far.z) + 1.0
	var j0 := Time.get_ticks_usec()
	_probe_node.position = far
	t.ensure_around(far)
	r["jump_ensure_ms"] = snappedf((Time.get_ticks_usec() - j0) / 1000.0, 0.01)
	var s0 := Time.get_ticks_msec()
	var full := await wait_until(func() -> bool: return _view_full(far), 20.0)
	r["jump_view_full_s"] = snappedf((Time.get_ticks_msec() - s0) / 1000.0, 0.01) if full else -1.0
	r.merge(_frame_stats("jump", _frames, _terrain_frames))
	check("after a 5 km jump, there is ground under the probe at once", t.has_ground(far))
	check("after a 5 km jump, the whole view is built within 5 s", full and r["jump_view_full_s"] < 5.0, "%.2f s" % r["jump_view_full_s"])
	check("a 5 km jump builds the ground under the probe in under 80 ms", r["jump_ensure_ms"] < 80.0, "%.1f ms" % r["jump_ensure_ms"])
	# The levels of detail never leave a point without a chunk, and the chunks next to the probe are the finest.
	var k := t.chunk_of(far)
	check("next to the probe the ground has collision and the finest mesh", t.chunks.has(k) and t.chunks[k]["level"] == 0
		and t.chunks[k]["collide"] and t.has_ground(far + Vector3(Terrain.CHUNK, 0, Terrain.CHUNK)))
	_probe_node.queue_free()
	_probe_node = null


func _view_full(p: Vector3) -> bool:
	var t := main.terrain
	var n := t.view_chunks()
	for dz in range(-n, n + 1):
		for dx in range(-n, n + 1):
			if not t.has_mesh(p + Vector3(dx, 0, dz) * Terrain.CHUNK):
				return false
	return true


func _frame_stats(prefix: String, frames: Array[int], terrain: Array[int]) -> Dictionary:
	var d := {}
	if frames.is_empty():
		return d
	var f := frames.duplicate()
	f.sort()
	var tt := terrain.duplicate()
	tt.sort()
	var sum := 0
	for x in terrain:
		sum += x
	var over := 0
	for x in frames:
		if x > 25000:
			over += 1
	d[prefix + "_frame_max_ms"] = snappedf(f[-1] / 1000.0, 0.01)
	d[prefix + "_frame_p99_ms"] = snappedf(f[int(f.size() * 0.99)] / 1000.0, 0.01)
	d[prefix + "_frames_over_25ms"] = over
	d[prefix + "_terrain_max_ms"] = snappedf(tt[-1] / 1000.0, 0.01)
	d[prefix + "_terrain_p99_ms"] = snappedf(tt[int(tt.size() * 0.99)] / 1000.0, 0.01)
	d[prefix + "_terrain_mean_ms"] = snappedf(sum / 1000.0 / terrain.size(), 0.001)
	return d


## Puts the car down at rest at x, z (on the road), facing +Z, brake on, and lets it settle.
func _start_at(p: Vector3) -> void:
	var car := main.car
	var where := Vector3(p.x, main.terrain.height_at(p.x, p.z) + 0.9, p.z)
	main.terrain.ensure_around(where)
	car.throttle = 0.0
	car.steer_input = 0.0
	car.braking = true
	car.place(Transform3D(Basis(), where))
	await seconds(1.5)
	await _wait_rest(car, 5.0)
	car.braking = false


# --- two players: the host leads ----------------------------------------------------------------------------------

func _mp_host() -> void:
	var me := await _local_player()
	var joined := await wait_until(func() -> bool: return main.players.get_child_count() == 2, 60.0)
	check("a second player joins", joined)
	if not joined:
		return
	var peer := 0
	for p in main.players.get_children():
		if p.name.to_int() != 1:
			peer = p.name.to_int()
	var remote := main.players.get_node(str(peer)) as Player
	await seconds(3.0)

	# 1. The joiner walks.
	var p0 := remote.global_position
	var a := await ask(peer, "walk", {})
	await seconds(0.5)
	var r := await ask(peer, "report", {})
	check("the host sees the joiner walk", remote.global_position.distance_to(p0) > 3.0, "%.1f m" % remote.global_position.distance_to(p0))
	if r.has("me"):
		check("both agree where the joiner is", remote.global_position.distance_to(r["me"]) < 0.3,
			"%.3f m apart" % remote.global_position.distance_to(r["me"]))

	# 2. The joiner drives the car; the host sees it move, and both agree where it stops.
	var car := main.car
	var c0 := car.global_position
	a = await ask(peer, "drive", {"seconds": 5.0})
	check("the joiner drove", float(a.get("metres", 0.0)) > 20.0, "%.1f m on the joiner's machine" % float(a.get("metres", 0.0)))
	await seconds(2.0)
	r = await ask(peer, "report", {})
	check("the host sees the car move", car.global_position.distance_to(c0) > 20.0, "%.1f m" % car.global_position.distance_to(c0))
	check("the car is back with the host", car.holder == 0 and car.is_multiplayer_authority())
	if r.has("car"):
		check("both agree where the car is", car.global_position.distance_to(r["car"]) < 0.5,
			"%.3f m apart" % car.global_position.distance_to(r["car"]))

	# 3. The joiner carries an item; the host sees where it lands.
	var it1 := main.items.get_node("Item1") as Item
	var i0 := it1.global_position
	a = await ask(peer, "carry", {"item": "Item1"})
	await seconds(2.0)
	r = await ask(peer, "report", {})
	check("the host sees the joiner carry an item", it1.global_position.distance_to(i0) > 3.0, "%.1f m" % it1.global_position.distance_to(i0))
	if r.has("items"):
		check("both agree where that item lies", it1.global_position.distance_to(r["items"]["Item1"]) < 0.3,
			"%.3f m apart" % it1.global_position.distance_to(r["items"]["Item1"]))

	# 4. The host carries an item; the joiner sees it.
	var it2 := main.items.get_node("Item2") as Item
	await carry(me, it2, false)
	await seconds(1.0)
	r = await ask(peer, "report", {})
	if r.has("items"):
		check("the joiner sees where the host's item lies", it2.global_position.distance_to(r["items"]["Item2"]) < 0.3,
			"%.3f m apart" % it2.global_position.distance_to(r["items"]["Item2"]))

	# 5. Nobody takes what another player holds.
	var it3 := main.items.get_node("Item3") as Item
	me.teleport(it3.global_position + Vector3(1.8, 0, 0))
	await seconds(0.1)
	me.grab(it3)
	var mine := await wait_until(func() -> bool: return me.held == it3, 5.0)
	a = await ask(peer, "grab", {"item": "Item3"})
	check("a held item can't be taken", mine and not bool(a.get("got", true)) and it3.holder == 1,
		"host holds it: %s, joiner got it: %s" % [mine, a.get("got", "?")])
	me.drop()
	await wait_until(func() -> bool: return it3.holder == 0, 5.0)

	# 6. Both machines build the same ground.
	r = await ask(peer, "report", {})
	var same := r.has("heights")
	if same:
		var mine_h := _heights()
		for i in mine_h.size():
			same = same and is_equal_approx(mine_h[i], float(r["heights"][i]))
	check("both machines build the same ground", same)

	results["info"]["joiner"] = peer
	await ask(peer, "quit", {})


func _heights() -> Array:
	var out := []
	for i in 12:
		out.append(main.terrain.height_at(i * 37.3 - 200.0, i * 91.7 - 500.0))
	return out


## Host: asks the joiner to do something and waits for its answer.
func ask(peer: int, action: String, args: Dictionary) -> Dictionary:
	answers.erase(action)
	do_action.rpc_id(peer, action, args)
	await wait_until(func() -> bool: return answers.has(action), 60.0)
	if not answers.has(action):
		check("the joiner answers '%s'" % action, false)
		return {}
	return answers[action]


@rpc("any_peer", "call_remote", "reliable")
func action_done(action: String, answer: Dictionary) -> void:
	answers[action] = answer


## Joiner: does what the host asks, then answers.
@rpc("authority", "call_remote", "reliable")
func do_action(action: String, args: Dictionary) -> void:
	var me := main.local_player()
	var answer := {}
	match action:
		"walk":
			me.use_test_input = true
			me.test_move = Vector2(0, 1)
			await seconds(1.5)
			me.test_move = Vector2.ZERO
			me.use_test_input = false
		"drive":
			answer["metres"] = await drive(me, float(args.get("seconds", 5.0)), false)
		"carry":
			await carry(me, main.items.get_node(String(args["item"])) as Item, false)
		"grab":
			var it := main.items.get_node(String(args["item"])) as Item
			me.teleport(it.global_position + Vector3(-1.8, 0, 0))
			await seconds(0.1)
			me.grab(it)
			await seconds(2.0)
			answer["got"] = me.held == it
		"report":
			answer["me"] = me.global_position
			answer["car"] = main.car.global_position
			var positions := {}
			for it in main.items.get_children():
				positions[it.name] = (it as Node3D).global_position
			answer["items"] = positions
			answer["heights"] = _heights()
		"quit":
			quit_asked = true
	action_done.rpc_id(1, action, answer)


func _mp_joiner() -> void:
	var me := await _local_player()
	check("this player appears on the joiner", me != null)
	check("the host's player appears on the joiner",
		await wait_until(func() -> bool: return main.players.get_node_or_null("1") != null, 20.0))
	await wait_until(_joiner_done, 200.0)
	check("the host finished the run", quit_asked)
	await seconds(0.5)


func _joiner_done() -> bool:
	if quit_asked:
		return true
	var peer := multiplayer.multiplayer_peer
	return peer == null or peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED


func _slope(p: Vector3) -> float:
	var t := main.terrain
	return Vector2(t.height_at(p.x + 1, p.z) - t.height_at(p.x - 1, p.z), t.height_at(p.x, p.z + 1) - t.height_at(p.x, p.z - 1)).length() / 2.0


## Casts down at a point: the ground's collision height minus the height the terrain says it has.
func _probe(p: Vector3) -> String:
	var h := main.terrain.height_at(p.x, p.z)
	var q := PhysicsRayQueryParameters3D.create(Vector3(p.x, h + 50, p.z), Vector3(p.x, h - 50, p.z))
	q.exclude = [main.car.get_rid()]
	var hit := main.get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return "%s:none" % _v(p)
	return "%s:%+.2f(%s)" % [_v(p), (hit["position"] as Vector3).y - h, (hit["collider"] as Node).get_parent().name]


func _physics_process(_delta: float) -> void:
	if main and main.car:
		var at := main.car.global_position
		car_speed = 0.0 if _car_last == Vector3.INF else at.distance_to(_car_last) * Engine.physics_ticks_per_second
		_car_last = at
		if phase == "drive":
			drive_force_max = maxf(drive_force_max, main.car.drive_force())
	if Engine.get_physics_frames() % 15 == 0 and main and main.car:
		var c := main.car
		var line := "%s %s v%.1f h%.1f fr%s hold%d" % [phase, _v(c.global_position), c.linear_velocity.length(),
			_height_under(c), c.freeze, c.holder]
		if car_trace.is_empty() or car_trace[-1] != line:
			car_trace.append(line)


## Waits until a body has been still (under 5 cm/s, measured from how far it moves) for a whole second, or the time
## runs out.
func _wait_rest(body: RigidBody3D, timeout: float) -> void:
	var still := 0
	var last := body.global_position
	for i in int(timeout * Engine.physics_ticks_per_second):
		await get_tree().physics_frame
		var speed := body.global_position.distance_to(last) * Engine.physics_ticks_per_second
		last = body.global_position
		still = still + 1 if speed < 0.05 else 0
		if still >= Engine.physics_ticks_per_second:
			return


# --- far from the origin: the same things at growing distances down the road -----------------------------------

const FAR_DISTANCES := [20.0, 1000.0, 10000.0, 100000.0, 1000000.0, 5000000.0]


## At each distance down the road (world coordinates): how finely a position can change there, the parked car's
## jitter, a 3 s drive (how smooth its speed is), braking, the player standing still, an item dropped, and looking
## at it. Writes info["far"]; tools/farcheck.py compares runs.
func _far() -> void:
	var me := await _local_player()
	check("the player spawns", me != null)
	if me == null:
		return
	var out := {}
	results["info"]["far"] = out
	for d: float in FAR_DISTANCES:
		var r := await _far_at(me, d)
		out["%d" % int(d)] = r
		print("[far] %d m: %s" % [int(d), JSON.stringify(r)])
	var near: Dictionary = out["20"]
	var farthest: Dictionary = out["%d" % int(FAR_DISTANCES[-1])]
	check("5000 km out, the parked car is as still as near the origin", farthest["park_jitter_m"] <= maxf(0.002, near["park_jitter_m"] * 2.0),
		"%.4f m against %.4f m" % [farthest["park_jitter_m"], near["park_jitter_m"]])
	check("5000 km out, the car's speed is as smooth as near the origin", farthest["drive_speed_jitter"] <= near["drive_speed_jitter"] * 2.0 + 0.05,
		"%.3f against %.3f m/s between frames" % [farthest["drive_speed_jitter"], near["drive_speed_jitter"]])
	# Not the distance driven: the road climbs differently at each place. Compare a place with itself instead, before
	# and after a change (tools/farcheck.py, two runs).
	check("5000 km out, the player stands still", farthest["stand_jitter_m"] <= maxf(0.002, near["stand_jitter_m"] * 2.0),
		"%.4f m against %.4f m" % [farthest["stand_jitter_m"], near["stand_jitter_m"]])
	check("5000 km out, the player looks at the item and sees it", farthest["sees_item"])
	await _far_cross(me)


## Driving across the line where the origin moves (SHIFT_CHUNKS chunks out): the car's speed in the world must not
## jump, and the driver stays in.
func _far_cross(me: Player) -> void:
	var r := {}
	results["info"]["far_cross"] = r
	var car := main.car
	var t := main.terrain
	var line := Main.SHIFT_CHUNKS * Terrain.CHUNK
	var at := Vector3(2.0, t.road_height(line - 40.0) + 0.9, line - 40.0)
	t.ensure_around(at)
	car.use_test_input = true
	car.braking = true
	car.place(Transform3D(Basis(), at))
	await seconds(1.5)
	me.teleport(car.global_position + car.global_basis.x * 2.5)
	await seconds(0.2)
	me.use()
	var in_car := await wait_until(func() -> bool: return me.driving == car, 5.0)
	check("crossing: the player gets into the car", in_car)
	var origin0 := main.origin
	car.braking = false
	car.throttle = 1.0
	var last := main.world_of(car.global_position)
	var speeds: Array[float] = []
	for i in 300:
		await get_tree().physics_frame
		var w := main.world_of(car.global_position)
		speeds.append(Vector3(w[0] - last[0], w[1] - last[1], w[2] - last[2]).length() * 60.0)
		last = w
	var jump := 0.0
	for i in range(1, speeds.size()):
		jump = maxf(jump, absf(speeds[i] - speeds[i - 1]))
	r["origin_moves"] = (main.origin - origin0).length()
	r["world_speed_jump"] = snappedf(jump, 0.001)
	r["end_speed"] = snappedf(speeds[-1], 0.01)
	r["still_driving"] = me.driving == car
	r["upright"] = snappedf(car.global_basis.y.y, 0.001)
	if main.floating_origin:
		check("crossing: the origin moved while driving", main.origin != origin0, str(main.origin - origin0))
	check("crossing: the car's speed in the world doesn't jump", jump < 1.0, "%.3f m/s between frames at most" % jump)
	check("crossing: the driver is still in, the car upright", me.driving == car and car.global_basis.y.y > 0.95)
	car.throttle = 0.0
	car.braking = true
	await wait_until(func() -> bool: return car_speed < 0.2, 15.0)
	car.use_test_input = false


func _far_at(me: Player, d: float) -> Dictionary:
	var r := {}
	var car := main.car
	var t := main.terrain
	var wy := t.world_road_height(d) + 0.9
	main.recentre(2.0, d)   # does nothing in a game without a floating origin
	var at := main.local_of(2.0, wy, d)
	r["local_z"] = at.z
	# The finest step a position can take here: a centimetre added, and what comes back.
	r["position_step_m"] = snappedf((at + Vector3(0, 0, 0.01)).z - at.z, 0.0001)
	t.ensure_around(at)
	car.use_test_input = true
	car.throttle = 0.0
	car.steer_input = 0.0
	car.braking = true
	car.place(Transform3D(Basis(), at))
	me.teleport(at + Vector3(-3.0, 0.0, 0.0) + Vector3(0, -0.8, 0))
	await seconds(2.0)
	await _wait_rest(car, 5.0)
	var w := main.world_of(car.global_position)
	r["car_world_z"] = snappedf(w[2], 0.001)

	# Parked, brake on, 2 s: the largest step between two frames, and the drift.
	var p0 := car.global_position
	var last := p0
	var jitter := 0.0
	for i in 120:
		await get_tree().physics_frame
		jitter = maxf(jitter, car.global_position.distance_to(last))
		last = car.global_position
	r["park_jitter_m"] = snappedf(jitter, 0.0001)
	r["park_drift_m"] = snappedf(car.global_position.distance_to(p0), 0.0001)

	# The player beside it, 1 s: the largest step, and whether it stays on the floor.
	var s0 := me.global_position
	last = s0
	jitter = 0.0
	var off_floor := 0
	for i in 60:
		await get_tree().physics_frame
		jitter = maxf(jitter, me.global_position.distance_to(last))
		last = me.global_position
		if not me.is_on_floor():
			off_floor += 1
	r["stand_jitter_m"] = snappedf(jitter, 0.0001)
	r["stand_off_floor_frames"] = off_floor

	# An item dropped from 1 m beside the car, and the player looking at it.
	var item := main.items.get_node("Item0") as Item
	var drop := at + Vector3(-3.0, 0.0, 3.0)
	drop.y = t.height_at(drop.x, drop.z) + 1.0
	item.place(Transform3D(Basis(), drop))
	var i0 := Engine.get_physics_frames()
	await _wait_rest(item, 10.0)
	r["item_rest_s"] = snappedf((Engine.get_physics_frames() - i0) / 60.0, 0.01)
	r["item_above_ground_m"] = snappedf(_height_under(item), 0.01)
	me.aim_at(item.global_position + Vector3.UP * 0.12)
	await seconds(0.1)
	r["sees_item"] = me.looked_at_item() == item

	# Full throttle for 3 s: how far, and how much the speed (measured from movement) jumps between frames.
	car.braking = false
	car.throttle = 1.0
	var c0 := car.global_position
	last = c0
	var speeds: Array[float] = []
	for i in 180:
		await get_tree().physics_frame
		speeds.append(car.global_position.distance_to(last) * 60.0)
		last = car.global_position
	var sj := 0.0
	for i in range(1, speeds.size()):
		sj = maxf(sj, absf(speeds[i] - speeds[i - 1]))
	r["drive_m"] = snappedf(car.global_position.distance_to(c0), 0.01)
	r["drive_speed_jitter"] = snappedf(sj, 0.001)
	car.throttle = 0.0
	car.braking = true
	var stopped := await wait_until(func() -> bool: return car_speed < 0.2, 15.0)
	r["brakes_to_stop"] = stopped
	car.use_test_input = false
	return r


## Pictures of the ground for people to look at (needs a real display): 3 km down the road, once the whole view is
## built, at eye level along the road, from 120 m up, and the same from up in wireframe (the levels of detail show).
func _terrain_shot() -> void:
	RenderingServer.set_debug_generate_wireframes(true)   # only meshes made after this get wireframes
	var me := await _local_player()
	check("the player spawns", me != null)
	if me == null:
		return
	var t := main.terrain
	main.recentre(2.0, 3000.0)
	var at := main.local_of(2.0, t.world_road_height(3000.0) + 0.1, 3000.0)
	t.ensure_around(at)
	me.teleport(at)
	var full := await wait_until(func() -> bool: return _view_full(me.global_position), 30.0)
	check("the whole view is built", full)
	await seconds(1.0)
	var base := Game.results_path.get_basename()
	me.aim_at(Vector3(2.0, t.road_height(at.z + 300.0) + 1.0, at.z + 300.0))
	await seconds(0.5)
	check("eye-level picture", get_viewport().get_texture().get_image().save_png(base + "-eye.png") == OK)
	var cam := Camera3D.new()
	cam.far = 3000.0
	main.add_child(cam)
	cam.global_position = at + Vector3(80.0, 120.0, -80.0)
	cam.look_at(at + Vector3(0, 0, 220.0))
	cam.make_current()
	await seconds(0.5)
	check("picture from above", get_viewport().get_texture().get_image().save_png(base + "-high.png") == OK)
	get_viewport().debug_draw = Viewport.DEBUG_DRAW_WIREFRAME
	await seconds(0.5)
	check("wireframe from above", get_viewport().get_texture().get_image().save_png(base + "-wire.png") == OK)
	get_viewport().debug_draw = Viewport.DEBUG_DRAW_DISABLED


## A picture for people to look at: the player beside the car on the road, the items behind. Needs a real display.
func _shot() -> void:
	var me := await _local_player()
	if me == null:
		check("the player spawns", false)
		return
	await seconds(2.0)
	var car := main.car
	me.teleport(car.global_position + Vector3(-5.5, 0, -7.0))
	await seconds(0.5)
	me.aim_at(car.global_position + Vector3(-1.0, 0.3, 0))
	await seconds(1.0)
	var path := Game.results_path.get_basename() + ".png"
	var err := get_viewport().get_texture().get_image().save_png(path)
	check("screenshot saved", err == OK, path)


# --- the crowd test: frame costs with many items in the world (profiling) ------------------------------------------
var _crowd_phase := ""
var _crowd_frames: Array[int] = []   # usec per frame in the current phase
var _crowd_last := 0


## `-- --single --test=crowd --crowd=N`, run with `--fixed-fps 60`: every frame then advances the game by one
## physics step and runs as fast as it can, so a frame's wall time is what it costs, the same in a debug and a
## release build. N items are scattered along the road (as The Long Drive's world is full of loose things); the
## player stands for 5 s, then drives for 20 s through them. Writes info["crowd"]; the profiler (tools/profile.py)
## sees the phases through the `@@phase` lines.
func _crowd() -> void:
	Engine.max_fps = 0
	var r := {"items": Game.crowd}
	results["info"]["crowd"] = r
	var me := await _local_player()
	check("the player spawns", me != null)
	if me == null:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var t0 := Time.get_ticks_usec()
	for i in Game.crowd:
		var it := Item.new()
		it.name = "Crowd%d" % i
		it.kind = i % 3
		var side := 1.0 if i % 2 == 0 else -1.0
		var x := side * rng.randf_range(5.0, 60.0)
		var z := rng.randf_range(30.0, 1530.0)
		it.position = Vector3(x, main.terrain.height_at(x, z) + 0.6, z)
		it.rotation.y = rng.randf_range(0.0, TAU)
		it.add_to_group("shifts")
		main.items.add_child(it)
	r["spawn_ms"] = snappedf((Time.get_ticks_usec() - t0) / 1000.0, 0.1)
	await seconds(4.0)   # the near ones fall onto the ground and settle
	await _real_wait(2.0)   # a profiler attached (tools/profile.py) is on by now

	await _crowd_measure("stand", 5.0, r)
	r["stand_active_bodies"] = Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS)
	r["stand_draw_calls"] = Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	r["stand_objects_drawn"] = Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)

	var car := main.car
	me.teleport(car.global_position + car.global_basis.x * 2.5)
	await seconds(0.1)
	me.use()
	var in_car := await wait_until(func() -> bool: return me.driving == car, 5.0)
	check("player gets into the car", in_car)
	if not in_car:
		return
	car.use_test_input = true
	car.braking = false
	car.throttle = 1.0
	var start := car.global_position
	var active_max := 0
	var frames0 := Engine.get_process_frames() - Engine.get_physics_frames()
	_crowd_begin("drive")
	for i in 20 * Engine.physics_ticks_per_second:
		await get_tree().physics_frame
		active_max = maxi(active_max, int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS)))
	_crowd_end("drive", r)
	check("one physics step a frame (run with --fixed-fps 60)", Engine.get_process_frames() - Engine.get_physics_frames() == frames0,
		"%d more frames than physics steps" % (Engine.get_process_frames() - Engine.get_physics_frames() - frames0))
	r["drive_m"] = snappedf(start.distance_to(car.global_position), 0.1)
	r["drive_active_bodies_max"] = active_max
	r["drive_draw_calls_end"] = Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	check("the car drives through the crowd", r["drive_m"] > 100.0, "%.0f m in 20 s" % r["drive_m"])
	car.throttle = 0.0
	car.braking = true
	await seconds(2.0)
	car.use_test_input = false
	var frozen := 0
	var sleeping := 0
	for it in main.items.get_children():
		if (it as RigidBody3D).freeze:
			frozen += 1
		elif (it as RigidBody3D).sleeping:
			sleeping += 1
	r["end_items_frozen"] = frozen
	r["end_items_sleeping"] = sleeping
	r["end_items_awake"] = main.items.get_child_count() - frozen - sleeping
	r["nodes"] = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	check("every item is in the world", main.items.get_child_count() >= Game.crowd)
	await _real_wait(2.0)   # the debugger sends its last frames before the game quits


## Lets `secs` of real time pass over a few frames, for the debugger's messages (it sends on a thread of its own,
## and reads what comes in once a frame). Spinning frames instead would run the game's own clock on by minutes under
## --fixed-fps.
func _real_wait(secs: float) -> void:
	if not EngineDebugger.is_active():
		return
	for i in 20:
		OS.delay_msec(int(secs * 50.0))
		await get_tree().process_frame


func _crowd_measure(phase_name: String, secs: float, r: Dictionary) -> void:
	_crowd_begin(phase_name)
	await seconds(secs)
	_crowd_end(phase_name, r)


func _crowd_begin(phase_name: String) -> void:
	print("@@phase %s %d" % [phase_name, Engine.get_process_frames() + 1])
	_crowd_frames.clear()
	_crowd_last = 0
	_crowd_phase = phase_name


func _crowd_end(phase_name: String, r: Dictionary) -> void:
	print("@@phase end %d" % (Engine.get_process_frames() + 1))
	_crowd_phase = ""
	var f := _crowd_frames.duplicate()
	if f.is_empty():
		return
	f.sort()
	var sum := 0
	for x in f:
		sum += x
	r[phase_name + "_frames"] = f.size()
	r[phase_name + "_frame_mean_ms"] = snappedf(sum / 1000.0 / f.size(), 0.001)
	r[phase_name + "_frame_p50_ms"] = snappedf(f[f.size() / 2] / 1000.0, 0.001)
	r[phase_name + "_frame_p95_ms"] = snappedf(f[int(f.size() * 0.95)] / 1000.0, 0.001)
	r[phase_name + "_frame_p99_ms"] = snappedf(f[int(f.size() * 0.99)] / 1000.0, 0.001)
	r[phase_name + "_frame_max_ms"] = snappedf(f[-1] / 1000.0, 0.001)
