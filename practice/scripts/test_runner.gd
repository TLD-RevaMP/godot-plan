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
	var limit_s := 1500.0 if Game.test == "journey" else 240.0
	var limit := get_tree().create_timer(limit_s, true, false, true)
	limit.timeout.connect(func() -> void:
		check("finished in time", false, "stopped after %.0f s" % limit_s)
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
		"drivetrain":
			results["role"] = "single"
			await _drivetrain()
		"terrain":
			results["role"] = "single"
			await _terrain()
		"saveload":
			results["role"] = "single"
			await _saveload()
		"journey":
			results["role"] = "single"
			await _journey()
		"far":
			results["role"] = "single"
			await _far()
		"terrainshot":
			results["role"] = "shot"
			await _terrain_shot()
		"crowd":
			results["role"] = "single"
			await _crowd()
		"netsync":
			results["role"] = "host" if multiplayer.is_server() else "joiner"
			await _netsync()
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
	var data = Main.decode_save(FileAccess.get_file_as_bytes(path))
	check("the save holds all items", typeof(data) == TYPE_DICTIONARY and Array(data["items"]["names"]).size() == main.ITEM_COUNT)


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


# --- drivetrain: engine, clutch, gears (practice/car/drivetrain = "engine") ------------------------------------------

## The car with the drivetrain (scripts/drivetrain.gd), through what a player does with it: idling, pulling away,
## going through the gears to top speed, engine braking against coasting in neutral, stopping in gear, reversing,
## a manual gear on the limiter, a hill start, and the open differential in a turn. tools/drivetrain.py runs it.
func _drivetrain() -> void:
	var car := main.car
	var dtr := car.drivetrain
	check("the car has the drivetrain", dtr != null, "practice/car/drivetrain must be \"engine\" with own wheels")
	if dtr == null:
		return
	var h := {}
	results["info"]["drivetrain"] = h
	var r: float = car.own_wheels[0].radius
	var rpm_max := [0.0]
	var rpm_min := [1e9]
	var watch := func() -> void:
		rpm_max[0] = maxf(rpm_max[0], dtr.rpm)
		rpm_min[0] = minf(rpm_min[0], dtr.rpm)
	get_tree().physics_frame.connect(watch)
	await _wait_rest(car, 10.0)
	car.use_test_input = true

	# Idling, brake on.
	await _start_at(Vector3(2.0, 0.0, 20.0))
	car.braking = true
	await seconds(3.0)
	h["idle_rpm"] = snappedf(dtr.rpm, 1.0)
	check("idles with the clutch open", absf(dtr.rpm - dtr.idle_rpm) < 150.0 and car_speed < 0.1 and dtr.clutch_closed() < 0.05,
		"%.0f rpm, %.2f m/s, clutch %.2f" % [dtr.rpm, car_speed, dtr.clutch_closed()])
	car.braking = false

	# Full throttle from standing to top speed: the times, every gear change, and the engine speed against the car's.
	rpm_min[0] = 1e9
	rpm_max[0] = 0.0
	var start_shifts: int = dtr.shifts
	var ups: Array = []
	var last_gear: int = dtr.gear
	var to := {"t50": -1.0, "t100": -1.0}
	var worst_match := 0.0
	var worst_lock := 0.0
	var downs := 0
	var speeds: Array = []
	car.throttle = 1.0
	for i in 60 * 50:
		await get_tree().physics_frame
		var sec := (i + 1) / 60.0
		if dtr.gear != last_gear and dtr.gear > last_gear:
			ups.append({"to": dtr.gear_name(), "at_s": snappedf(sec, 0.01), "speed_kmh": snappedf(car_speed * 3.6, 0.1)})
		elif dtr.gear < last_gear:
			downs += 1
		last_gear = dtr.gear
		if to["t50"] < 0.0 and car_speed >= 50.0 / 3.6:
			to["t50"] = sec
		if to["t100"] < 0.0 and car_speed >= 100.0 / 3.6:
			to["t100"] = sec
		# With the clutch locked: the engine turns exactly with the driven wheels through the gears; and against the
		# car's speed, the difference is the tyres' slip.
		if dtr.locked and dtr.gear >= 2 and sec > 1.0:
			var carrier := 0.0
			for w: Wheel in car.driven:
				carrier += w.spin / car.driven.size()
			var by_wheels := carrier * dtr.total_ratio() * 60.0 / TAU
			if by_wheels > 1500.0:
				worst_lock = maxf(worst_lock, absf(dtr.rpm - by_wheels) / by_wheels)
			var want := car_speed / r * dtr.total_ratio() * 60.0 / TAU
			if want > 1500.0:
				worst_match = maxf(worst_match, absf(dtr.rpm - want) / want)
		speeds.append(car_speed)
		if (i + 1) % 120 == 0:
			var rw: Wheel = car.driven[0]
			print("[drivetrain] %5.1f s %5.1f km/h %s %4.0f rpm locked %s engine %5.1f clutch %5.1f N m | rear: slip %.3f load %.0f spin %.1f"
				% [sec, car_speed * 3.6, dtr.gear_name(), dtr.rpm, dtr.locked, dtr.engine_torque, dtr.clutch_torque,
				rw.forward_slip, rw.load, rw.spin])
	var top := 0.0
	for v: float in speeds.slice(speeds.size() - 300):
		top = maxf(top, v)
	h["0_50_kmh_s"] = snappedf(to["t50"], 0.01)
	h["0_100_kmh_s"] = snappedf(to["t100"], 0.01)
	h["upshifts"] = ups
	h["top_speed_kmh"] = snappedf(top * 3.6, 0.1)
	h["top_gear"] = dtr.gear_name()
	h["top_rpm"] = snappedf(dtr.rpm, 1.0)
	h["rpm_range_while_accelerating"] = [snappedf(rpm_min[0], 1.0), snappedf(rpm_max[0], 1.0)]
	h["worst_rpm_vs_speed"] = snappedf(worst_match, 0.0001)
	h["worst_rpm_vs_wheels"] = snappedf(worst_lock, 0.0001)
	h["downshifts_at_full_throttle"] = downs
	check("pulls away without stalling", rpm_min[0] > 600.0 and to["t50"] > 0.0,
		"lowest %.0f rpm, 0-50 km/h in %.2f s" % [rpm_min[0], to["t50"]])
	# Not necessarily into top gear: the car may not have the power to pull it (its top speed comes in fourth).
	check("changes up through the gears and never back down at full throttle", ups.size() >= 3 and downs == 0,
		"%d upshifts, %d downshifts, in %s at the end" % [ups.size(), downs, dtr.gear_name()])
	check("never past the limiter", rpm_max[0] < dtr.limiter_rpm + 200.0, "%.0f rpm most" % rpm_max[0])
	check("in gear, the engine turns with the driven wheels", worst_lock < 0.001,
		"worst %.3f %% off; against the car's speed %.1f %% (the tyres' slip)" % [worst_lock * 100.0, worst_match * 100.0])
	check("reaches 100 km/h", to["t100"] > 0.0, "in %.2f s; %.0f km/h top in %s at %.0f rpm" % [to["t100"], top * 3.6,
		h["top_gear"], dtr.rpm])
	print("[drivetrain] 0-100 km/h %.2f s, top %.1f km/h, upshifts %s" % [to["t100"], top * 3.6, str(ups)])

	# Engine braking against coasting in neutral, each from 70 km/h for 4 s on the same piece of road.
	var coast := {}
	for way in ["in gear", "neutral"]:
		await _start_at(Vector3(2.0, 0.0, 20.0))
		dtr.automatic = true
		car.throttle = 1.0
		await wait_until(func() -> bool: return car_speed >= 70.0 / 3.6, 20.0)
		var from := car_speed
		car.throttle = 0.0
		if way == "neutral":
			dtr.automatic = false
			dtr.shift_to(1)
		await seconds(4.0)
		coast[way] = snappedf(from - car_speed, 0.01)
		if way == "in gear":
			h["engine_braking_gear"] = dtr.gear_name()
	dtr.automatic = true
	h["slowed_4s_from_70_kmh"] = coast
	check("engine braking slows the car more than coasting in neutral", coast["in gear"] > coast["neutral"] + 0.5,
		"%.2f m/s against %.2f m/s in 4 s" % [coast["in gear"], coast["neutral"]])

	# Braking to a stop in gear: back down to first, the engine back at idle, not stalled.
	await _start_at(Vector3(2.0, 0.0, 20.0))
	car.throttle = 1.0
	await wait_until(func() -> bool: return car_speed >= 60.0 / 3.6, 20.0)
	car.throttle = 0.0
	car.braking = true
	await wait_until(func() -> bool: return car_speed < 0.1, 20.0)
	await seconds(2.0)
	h["stopped_in"] = dtr.gear_name()
	h["stopped_rpm"] = snappedf(dtr.rpm, 1.0)
	check("stops in gear without stalling, back in first", dtr.gear == 2 and absf(dtr.rpm - dtr.idle_rpm) < 150.0,
		"%s, %.0f rpm" % [dtr.gear_name(), dtr.rpm])
	car.braking = false

	# Reverse.
	var at := car.global_position
	car.throttle = -0.6
	await seconds(3.0)
	var back := (car.global_position - at).dot(car.global_basis.z)
	h["reverse_3s_m"] = snappedf(back, 0.01)
	check("reverses", dtr.gear == 0 and back < -2.0, "%s, %.2f m along its front" % [dtr.gear_name(), back])
	car.throttle = 0.0
	car.braking = true
	await wait_until(func() -> bool: return car_speed < 0.1, 10.0)
	car.braking = false

	# A manual first gear held on the limiter.
	await _start_at(Vector3(2.0, 0.0, 20.0))
	dtr.automatic = false
	dtr.shift_to(2)
	await seconds(0.5)
	rpm_max[0] = 0.0
	car.throttle = 1.0
	await seconds(6.0)
	h["manual_first_rpm_max"] = snappedf(rpm_max[0], 1.0)
	h["manual_first_speed_kmh"] = snappedf(car_speed * 3.6, 0.1)
	check("held in first, the limiter holds the engine", dtr.gear == 2 and rpm_max[0] < dtr.limiter_rpm + 200.0 and
		rpm_max[0] > dtr.limiter_rpm - 300.0, "%.0f rpm most, %.0f km/h" % [rpm_max[0], car_speed * 3.6])
	car.throttle = 0.0
	dtr.automatic = true

	# A hill start on the steepest bit of road in the first 400 m, uphill.
	var best_z := 20.0
	var best := 0.0
	var up_dir := 1.0
	for z in range(20, 400):
		var grade := (main.terrain.road_height(z + 1.0) - main.terrain.road_height(z - 1.0)) / 2.0
		if absf(grade) > best:
			best = absf(grade)
			best_z = z
			up_dir = signf(grade)
	await _start_at(Vector3(2.0, 0.0, best_z - up_dir * 3.0))
	var hill_from := car.global_position
	# Facing uphill: the car faces +Z; downhill-facing roads drive backwards, so use reverse there.
	car.throttle = 1.0 if up_dir > 0.0 else -1.0
	await seconds(5.0)
	var climbed := car.global_position.y - hill_from.y
	h["hill_grade"] = snappedf(best, 0.001)
	h["hill_start_5s_climbed_m"] = snappedf(climbed, 0.01)
	h["hill_start_5s_m"] = snappedf(car.global_position.distance_to(hill_from), 0.1)
	check("pulls away uphill", climbed > 0.3 and dtr.rpm > 600.0, "%.0f %% grade: %.1f m in 5 s, %.2f m higher" % [best * 100.0,
		h["hill_start_5s_m"], climbed])
	car.throttle = 0.0
	car.braking = true
	await wait_until(func() -> bool: return car_speed < 0.1, 10.0)
	car.braking = false

	# The open differential in a left turn: the outer (right) rear wheel turns faster than the inner one.
	await _start_at(Vector3(2.0, 0.0, 20.0))
	car.throttle = 0.6
	await wait_until(func() -> bool: return car_speed >= 8.0, 10.0)
	car.throttle = 0.25
	car.steer_input = 1.0
	await seconds(1.5)
	var inner := 0.0
	var outer := 0.0
	for w: Wheel in car.driven:
		if w.name.ends_with("Left"):
			inner = w.spin
		else:
			outer = w.spin
	h["turn_rear_spin_outer_over_inner"] = snappedf(outer / inner if inner != 0.0 else 0.0, 0.001)
	check("the open differential lets the outer wheel turn faster", inner > 0.0 and outer / inner > 1.02,
		"outer/inner %.3f" % h["turn_rear_spin_outer_over_inner"])
	car.steer_input = 0.0
	car.throttle = 0.0
	car.braking = true
	await wait_until(func() -> bool: return car_speed < 0.1, 10.0)
	get_tree().physics_frame.disconnect(watch)
	car.use_test_input = false
	car.braking = false


# --- netsync: how another machine's car and player look, under lag and loss (tools/netsync.py) ------------------

## Both machines record, every frame they draw, where the car and each player are (world coordinates) with this
## computer's clock: tools/netsync.py runs both on one machine, so the clocks are the same, and compares each copy with
## its owner's own record. The host drives the car, weaving, for --netsync-seconds; the joiner walks in circles.
func _netsync() -> void:
	Engine.max_fps = 60
	var host := multiplayer.is_server()
	var me := await _local_player()
	var both := await wait_until(func() -> bool: return main.players.get_child_count() >= 2, 30.0)
	check("both players are in", me != null and both)
	if not both:
		return
	await seconds(2.0)
	var secs := _user_arg("netsync-seconds", 20.0)
	var rows: Array = []
	var rec := func() -> void:
		var t := Time.get_unix_time_from_system()
		var c := main.world_of(main.car.global_position)
		rows.append([t, "car", c[0], c[1], c[2]])
		for p: Node3D in main.players.get_children():
			var w := main.world_of(p.global_position)
			rows.append([t, "p" + String(p.name), w[0], w[1], w[2]])
	get_tree().process_frame.connect(rec)
	if host:
		var car := main.car
		me.teleport(car.global_position + car.global_basis.x * 2.5)
		await seconds(0.2)
		me.use()
		var in_car := await wait_until(func() -> bool: return me.driving == car, 5.0)
		check("the host drives the car", in_car)
		car.use_test_input = true
		car.braking = false
		var t0 := Engine.get_physics_frames()
		while (Engine.get_physics_frames() - t0) < int(secs * 60.0):
			var s := (Engine.get_physics_frames() - t0) / 60.0
			car.throttle = 0.7
			car.steer_input = sin(s * 1.3) * 0.6
			await get_tree().physics_frame
		car.throttle = 0.0
		car.steer_input = 0.0
		car.braking = true
		await seconds(3.0)
	else:
		me.use_test_input = true
		me.test_move = Vector2(0, 1)
		var t0 := Engine.get_physics_frames()
		while (Engine.get_physics_frames() - t0) < int((secs + 3.0) * 60.0):
			me.rotation.y += 0.02
			await get_tree().physics_frame
		me.test_move = Vector2.ZERO
	get_tree().process_frame.disconnect(rec)
	results["info"]["netsync"] = {"smoothing": NetSmooth.enabled(), "send_interval": NetSmooth.send_interval(),
		"delay_ms": int(ProjectSettings.get_setting(NetSmooth.DELAY_SETTING, 100)), "me": "p%d" % multiplayer.get_unique_id(),
		"rows": rows}
	if not host:
		# The joiner has sent all its records before the host's game ends: wait for the host to leave.
		await wait_until(_joiner_done, 30.0)
	else:
		await seconds(1.0)


# --- saveload: a world of many items, saved and loaded every way (tools/saveload.py) ----------------------------

## Where every item is, by name: [kind, world position, rotation].
func _world_items() -> Dictionary:
	var d := {}
	for it: Item in main.items.get_children():
		if not it.is_queued_for_deletion():
			d[String(it.name)] = [it.kind, main.world_of(it.global_position), it.global_basis.get_rotation_quaternion()]
	return d


## The biggest difference between two such lists: [missing, extra, wrong kind, worst metres, worst rotation degrees,
## how many moved over 5 cm, the one that moved most].
func _items_diff(a: Dictionary, b: Dictionary) -> Array:
	var moved := 0
	var worst_name := ""
	var missing := 0
	var kind := 0
	var worst := 0.0
	var worst_rot := 0.0
	for n: String in a:
		if not b.has(n):
			missing += 1
			continue
		if a[n][0] != b[n][0]:
			kind += 1
		var p: PackedFloat64Array = a[n][1]
		var q: PackedFloat64Array = b[n][1]
		var dist := Vector3(p[0] - q[0], p[1] - q[1], p[2] - q[2]).length()
		if dist > 0.05:
			moved += 1
		if dist > worst:
			worst = dist
			worst_name = n
		worst_rot = maxf(worst_rot, rad_to_deg((a[n][2] as Quaternion).angle_to(b[n][2])))
	var extra := 0
	for n: String in b:
		if not a.has(n):
			extra += 1
	return [missing, extra, kind, worst, worst_rot, moved, worst_name]


## Moves, removes and adds items, so a load has to put back, make and remove.
func _stir_world() -> void:
	var i := 0
	for it: Item in main.items.get_children():
		i += 1
		if i % 10 == 0:
			main.items.remove_child(it)
			it.queue_free()
		elif i % 7 == 0:
			it.place(Transform3D(Basis(), it.global_position + Vector3(3, 2, 0)))
	for k in 5:
		var it := Item.new()
		it.name = "Extra%d" % k
		it.kind = k % 3
		it.position = Vector3(-10, main.terrain.height_at(-10, 30 + k * 2) + 1.0, 30 + k * 2)
		main.items.add_child(it)


func _frame_worst_ms(secs: float) -> float:
	var worst := 0
	var last := Time.get_ticks_usec()
	for i in int(secs * Engine.physics_ticks_per_second):
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		worst = maxi(worst, now - last)
		last = now
	return worst / 1000.0


func _saveload() -> void:
	var n := Game.crowd if Game.crowd > 0 else 10000
	var r := {"items": n + Main.ITEM_COUNT}
	results["info"]["saveload"] = r
	var me := await _local_player()
	check("the player spawns", me != null)
	if me == null:
		return
	_spawn_crowd(n)
	await seconds(6.0)          # the items near the ground fall and settle
	var ref := _world_items()
	# The items at rest when saved (the rest may still be rolling: they go on after a load, as they should).
	var at_rest := {}
	for it: Item in main.items.get_children():
		if it.sleeping or it.freeze:
			at_rest[String(it.name)] = ref[String(it.name)]
	r["items_at_rest_when_saved"] = at_rest.size()
	var dir := Game.save_path.get_base_dir()

	# Saving, each format, on the main thread.
	var formats := ["json", "binary", "zstd"]
	for fmt: String in formats:
		main.save_format = fmt
		var ok := main.save_game(dir.path_join("save-%s.dat" % fmt))
		check("saves as %s" % fmt, ok)
		r["save_" + fmt] = _rounded(main.save_stats["save"])
	# Saving on a worker thread: what the main thread still pays.
	main.save_format = "zstd"
	var bg_path := dir.path_join("save-background.dat")
	check("starts a save in the background", main.save_game_in_background(bg_path))
	var bg_frames := 0
	var waited := [false]
	main.save_written.connect(func(_p: String, _ok: bool) -> void: waited[0] = true, CONNECT_ONE_SHOT)
	while not waited[0] and bg_frames < 600:
		await get_tree().process_frame
		bg_frames += 1
	r["save_background"] = _rounded(main.save_stats["save"])
	r["save_background"]["frames_until_written"] = bg_frames
	check("the background save is written", waited[0] and FileAccess.get_file_as_bytes(bg_path) == \
		FileAccess.get_file_as_bytes(dir.path_join("save-zstd.dat")), "%d frames" % bg_frames)

	# Loading each format into a stirred world: everything back, nothing extra, each item where it was.
	for fmt: String in formats:
		_stir_world()
		await seconds(0.5)
		check("loads its %s save" % fmt, main.load_game(dir.path_join("save-%s.dat" % fmt)))
		var got := _world_items()
		var d := _items_diff(ref, got)
		var lr := _rounded(main.save_stats["load"])
		lr["worst_frame_next_2s_ms"] = snappedf(await _frame_worst_ms(2.0), 0.01)
		var settled := _items_diff(at_rest, _world_items())
		lr["moved_in_2s_after_m"] = snappedf(settled[3], 0.0001)
		r["load_" + fmt] = lr
		check("%s: every item back, none extra, right kinds, in place" % fmt,
			d[0] == 0 and d[1] == 0 and d[2] == 0 and d[3] < 0.001 and d[4] < 0.2,
			"missing %d, extra %d, wrong kind %d, worst %.4f m %.3f deg" % d.slice(0, 5))
		lr["at_rest_moved_over_5cm"] = settled[5]
		# Items at rest when saved go back to sleep. A few touching one that still moved may be pushed.
		check("%s: the loaded world stays put (items at rest stay asleep)" % fmt, settled[5] <= at_rest.size() / 1000,
			"%d of %d items at rest moved over 5 cm in 2 s; most %.3f m (%s)" % [settled[5], at_rest.size(), settled[3], settled[6]])

	# The same load without putting items back to sleep: what waking them all costs.
	_stir_world()
	await seconds(0.5)
	main.load_game(dir.path_join("save-binary.dat"))
	for it: Item in main.items.get_children():
		it.sleeping = false
	r["load_awake_worst_frame_next_2s_ms"] = snappedf(await _frame_worst_ms(2.0), 0.01)
	await seconds(3.0)

	# A budgeted load: the nearest items at once, the rest a few milliseconds a frame.
	for it: Item in main.items.get_children():
		if String(it.name).begins_with("Crowd"):
			main.items.remove_child(it)
			it.queue_free()
	await seconds(0.5)
	main.load_budget_usec = 4000
	var tl := Time.get_ticks_msec()
	main.load_game(dir.path_join("save-binary.dat"))
	var first := _rounded(main.save_stats["load"])
	var near := 0
	var near_missing := 0
	for nm: String in ref:
		var p: PackedFloat64Array = ref[nm][1]
		var w := main.world_of(me.global_position)
		if Vector2(p[0] - w[0], p[2] - w[2]).length() < 30.0:
			near += 1
			if main.items.get_node_or_null(nm) == null:
				near_missing += 1
	var worst := 0
	var last := Time.get_ticks_usec()
	var frames := 0
	while not main._pending.is_empty() and frames < 3000:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		worst = maxi(worst, now - last)
		last = now
		frames += 1
	first["frames_until_all_made"] = frames
	first["s_until_all_made"] = snappedf((Time.get_ticks_msec() - tl) / 1000.0, 0.01)
	first["worst_frame_while_making_ms"] = snappedf(worst / 1000.0, 0.01)
	first["near_items"] = near
	r["load_budgeted"] = first
	check("budgeted load: every item within 30 m is there at once", near > 0 and near_missing == 0,
		"%d near, %d missing" % [near, near_missing])
	var d2 := _items_diff(ref, _world_items())
	var d3 := _items_diff(at_rest, _world_items())
	check("budgeted load: in the end every item is back, those at rest where they were", main._pending.is_empty() and
		d2[0] == 0 and d2[1] == 0 and d3[5] <= at_rest.size() / 1000,
		"%d frames, missing %d, extra %d, %d at rest moved over 5 cm" % [frames, d2[0], d2[1], d3[5]])
	# The first frame still goes through the whole list in GDScript (decoding, sorting into rings): a fraction of
	# loading everything at once, not yet the budget.
	var all_at_once: float = r["load_binary"]["main_thread_ms"]
	check("budgeted load: the first frame takes under a third of loading all at once",
		float(first["main_thread_ms"]) < all_at_once / 3.0,
		"%.1f ms against %.1f ms (decoding the file %.1f ms)" % [first["main_thread_ms"], all_at_once, first["decode_ms"]])
	main.load_budget_usec = 0

	# Precision far out: a transform 5000 km down the road through each format and back.
	var far := [1234.56789012, 101.25, 5000000.123456789, 0.0, 0.38268343, 0.0, 0.92387953]
	var data := main.save_data()
	data["car"] = far
	for fmt: String in formats:
		var back = Main.decode_save(Main.encode_save(data, fmt))
		var c: Array = back["car"]
		var err := 0.0
		for k in 3:
			err = maxf(err, absf(float(c[k]) - float(far[k])))
		r["far_roundtrip_%s_m" % fmt] = err
		check("%s keeps a position 5000 km out to the micrometre" % fmt, err < 0.000001, "%.9f m off" % err)
	var short = JSON.parse_string(JSON.stringify({"z": far[2]}))
	r["json_default_precision_off_m"] = absf(float(short["z"]) - float(far[2]))

	# A first-format save (version 1, the game's own six items by name) still loads.
	var v1 := {"version": 1, "seed": Game.world_seed, "car": main.world_xf(main.car.global_transform), "items": {}}
	for i in Main.ITEM_COUNT:
		var it := main.items.get_node("Item%d" % i) as Item
		v1["items"]["Item%d" % i] = main.world_xf(Transform3D(it.global_basis, it.global_position + Vector3(0, 0, 0.5)))
	var v1path := dir.path_join("save-v1.json")
	var f := FileAccess.open(v1path, FileAccess.WRITE)
	f.store_string(JSON.stringify(v1))
	f.close()
	var item0 := main.items.get_node("Item0") as Item
	var want0 := Vector3(v1["items"]["Item0"][0], v1["items"]["Item0"][1], v1["items"]["Item0"][2])
	check("a version 1 save still loads", main.load_game(v1path))
	var at0 := main.world_of(item0.global_position)
	check("version 1: the game's items go where it says", Vector3(at0[0], at0[1], at0[2]).distance_to(want0) < 0.01)


func _rounded(d: Dictionary) -> Dictionary:
	var out := {}
	for k: String in d:
		out[k] = snappedf(d[k], 0.01) if typeof(d[k]) == TYPE_FLOAT else d[k]
	return out


# --- journey: 100 km down the road in one go, streaming and moving the origin all the way ------------------------

func _user_arg(arg_name: String, default: float) -> float:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % arg_name):
			return a.get_slice("=", 1).to_float()
	return default


func _memory_now() -> Dictionary:
	return {"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"objects": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		"resources": int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)),
		"static_mb": snappedf(Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0, 0.1),
		"orphans": int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))}


## The player flies down the road (as a noclip camera would: put on the road each step) for --journey-km at
## --journey-speed m/s, so the terrain streams and the origin moves all the way. Checks that nothing grows (chunks,
## nodes, objects, memory), that positions stay small on this machine, then brings the car over, drives it and drops
## an item 100 km out, and goes back to the start: what was left there must be where it was.
func _journey() -> void:
	var km := _user_arg("journey-km", 100.0)
	var speed := _user_arg("journey-speed", 300.0)
	var t := main.terrain
	var me := await _local_player()
	check("the player spawns", me != null)
	if me == null:
		return
	var car := main.car
	await _wait_rest(car, 10.0)
	# Everything left behind at rest first (asleep), so what moves later is the journey's doing.
	var all_asleep := func() -> bool:
		for it: Item in main.items.get_children():
			if not it.sleeping and not it.freeze:
				return false
		return true
	var asleep: bool = await wait_until(all_asleep, 20.0)
	var j := {"km": km, "speed": speed, "items_asleep_at_start": asleep, "park_far": car.park_far}
	results["info"]["journey"] = j
	# Where the things left at the start are, in the world.
	var left := {}
	for it: Item in main.items.get_children():
		left[String(it.name)] = main.world_of(it.global_position)
	var car_world := main.world_of(car.global_position)
	var start_world := main.world_of(me.global_position)

	_probe_node = Node3D.new()           # only so _process records frame times; not a terrain centre
	_probe_node.name = "JourneyFrames"
	main.add_child(_probe_node)
	_frames.clear()
	_terrain_frames.clear()
	var shifts := [0]
	var shift_frames: Array[int] = []
	var on_shift := func(_d: Vector3) -> void:
		shifts[0] += 1
		shift_frames.append(_frames.size())
	main.origin_shifted.connect(on_shift)
	var checkpoints: Array = []
	var no_ground := 0
	var no_view := 0
	var most_chunks := 0
	var farthest_local := 0.0
	var steps := int(km * 1000.0 / speed * Engine.physics_ticks_per_second)
	var per_step := speed / Engine.physics_ticks_per_second
	var next_mark := 10.0
	var t0 := Time.get_ticks_msec()
	var world_z := float(start_world[2])
	for i in steps:
		world_z += per_step
		var lz := world_z - main.origin.y * float(Terrain.CHUNK)
		# The other lane from the parked car (x = 2): flying through it would push it (the first runs did).
		me.global_position = Vector3(-2.0, t.road_height(lz) + 1.0, lz)
		me.velocity = Vector3.ZERO
		await get_tree().physics_frame
		if not t.has_ground(me.global_position):
			no_ground += 1
		if not t.has_mesh(me.global_position + Vector3(0, 0, (t.view_chunks() - 1) * Terrain.CHUNK)):
			no_view += 1
		most_chunks = maxi(most_chunks, t.chunks.size())
		farthest_local = maxf(farthest_local, Vector2(me.global_position.x, me.global_position.z).length())
		var done_km := (world_z - float(start_world[2])) / 1000.0
		if done_km >= next_mark:
			var m := _memory_now()
			m["km"] = next_mark
			m["chunks"] = t.chunks.size()
			m["shifts"] = shifts[0]
			m["wall_s"] = snappedf((Time.get_ticks_msec() - t0) / 1000.0, 0.1)
			checkpoints.append(m)
			print("[journey] %s" % str(m))
			next_mark += 10.0
	main.origin_shifted.disconnect(on_shift)
	j["wall_s"] = snappedf((Time.get_ticks_msec() - t0) / 1000.0, 0.1)
	j["checkpoints"] = checkpoints
	j["shifts"] = shifts[0]
	j["steps"] = steps
	j["no_ground_steps"] = no_ground
	j["view_ahead_missing_steps"] = no_view
	j["most_chunks"] = most_chunks
	j["farthest_local_m"] = snappedf(farthest_local, 0.1)
	var shift_ms: Array = []
	for f in shift_frames:
		if f < _frames.size():
			shift_ms.append(_frames[f] / 1000.0)
	shift_ms.sort()
	j["shift_frame_max_ms"] = snappedf(shift_ms[-1] if not shift_ms.is_empty() else 0.0, 0.01)
	j.merge(_frame_stats("fly", _frames, _terrain_frames))
	var me_world := main.world_of(me.global_position)
	j["world_z_end"] = snappedf(me_world[2], 0.001)

	var expect_shifts := int(km * 1000.0 / (Main.SHIFT_CHUNKS * Terrain.CHUNK))
	check("the origin moved all the way", absi(shifts[0] - expect_shifts) <= 1,
		"%d shifts for %.0f km (about %d expected)" % [shifts[0], km, expect_shifts])
	check("positions on this machine stay near the origin", farthest_local < (Main.SHIFT_CHUNKS + 1) * Terrain.CHUNK + 10.0,
		"%.0f m at most" % farthest_local)
	check("the world position adds up", absf(float(me_world[2]) - (float(start_world[2]) + km * 1000.0)) < 1.0,
		"%.3f m off" % (float(me_world[2]) - float(start_world[2]) - km * 1000.0))
	if checkpoints.size() >= 3:
		var a: Dictionary = checkpoints[1]
		var b: Dictionary = checkpoints[-1]
		j["growth_from_km_%d" % int(a["km"])] = {"nodes": b["nodes"] - a["nodes"], "objects": b["objects"] - a["objects"],
			"resources": b["resources"] - a["resources"], "static_mb": snappedf(b["static_mb"] - a["static_mb"], 0.1)}
		check("nothing piles up on the way (nodes, objects, resources)", absi(b["nodes"] - a["nodes"]) < 200 and
			absi(b["objects"] - a["objects"]) < 2000 and absi(b["resources"] - a["resources"]) < 500,
			str(j["growth_from_km_%d" % int(a["km"])]))
		check("memory doesn't grow on the way", b["static_mb"] - a["static_mb"] < 16.0,
			"%.1f MB at %d km, %.1f MB at %d km" % [a["static_mb"], a["km"], b["static_mb"], b["km"]])
	check("the chunks in memory stay bounded", most_chunks <= 3 * (2 * Terrain.VIEW + 1) * (2 * Terrain.VIEW + 1),
		"%d at most" % most_chunks)
	# How well streaming keeps up at this speed: a number, not a check (the game's own speeds are 50 m/s and less, see
	# the terrain test).
	print("[journey] %.0f km at %.0f m/s in %.0f s: %d shifts, no ground under the player in %d of %d steps, view ahead "
		% [km, speed, j["wall_s"], shifts[0], no_ground, steps] + "missing in %d" % no_view)

	# The car parked at the start all along (as a terrain centre, it kept its ground): did it stay put far from this
	# machine's origin, simulated at coarse positions?
	var car_now := main.world_of(car.global_position)
	j["parked_car_drift_m"] = snappedf(Vector3(car_now[0] - car_world[0], car_now[1] - car_world[1], car_now[2] - car_world[2]).length(), 0.001)
	j["parked_car_local_m"] = snappedf(car.global_position.length(), 0.1)
	check("the car parked at the start stayed where it was", j["parked_car_drift_m"] < 0.1,
		"%.3f m, %.0f m from this machine's origin" % [j["parked_car_drift_m"], j["parked_car_local_m"]])

	# 100 km out: the car comes over, the player drives it, and an item dropped there lands. The origin moves to the
	# player first, so the drive doesn't cross a shift (drive() measures in local metres).
	main.shift(Vector2i(floori(me.global_position.x / Terrain.CHUNK), floori(me.global_position.z / Terrain.CHUNK)))
	me.teleport(me.global_position)
	await seconds(0.5)
	var here := me.global_position
	var car_at := Vector3(here.x, t.height_at(here.x, here.z + 6.0) + 0.9, here.z + 6.0)
	t.ensure_around(car_at)
	car.place(Transform3D(Basis(), car_at))
	await seconds(1.5)
	await _wait_rest(car, 5.0)
	var drove := await drive(me, 6.0, false)
	j["drive_6s_m_far"] = snappedf(drove, 0.1)
	check("100 km out, the car drives", drove > 30.0, "%.1f m in 6 s" % drove)
	# A crate (0.6 m) dropped from 1.5 m, 4 m from the car on the side away from the player.
	var item := main.items.get_node("Item0") as Item
	var drop := car.global_position - car.global_basis.x * 4.0
	drop.y = t.height_at(drop.x, drop.z) + 1.5
	item.place(Transform3D(Basis(), drop))
	await seconds(5.0)
	var above := item.global_position.y - t.height_at(item.global_position.x, item.global_position.z)
	j["item_rest_above_ground_m"] = snappedf(above, 0.01)
	j["item_rest_speed"] = snappedf(item.linear_velocity.length(), 0.001)
	check("100 km out, a dropped item lands on the ground", above > 0.0 and above < 0.6 and
		(item.sleeping or item.linear_velocity.length() < 0.05),
		"centre %.2f m above the ground, sleeping %s, %.3f m/s" % [above, item.sleeping, item.linear_velocity.length()])

	# Back to the start in one jump: the items left there are where they were.
	main.go_world(float(start_world[0]), float(start_world[2]))
	await get_tree().physics_frame
	# Right after the jump back (what the origin's move did to them) and 3 s later (what physics did after).
	var at_jump := {}
	for it: Item in main.items.get_children():
		if left.has(String(it.name)) and it != item:
			var was: PackedFloat64Array = left[String(it.name)]
			var now := main.world_of(it.global_position)
			at_jump[String(it.name)] = snappedf(Vector3(now[0] - was[0], now[1] - was[1], now[2] - was[2]).length(), 0.0001)
	j["items_left_right_after_jump_m"] = at_jump
	await seconds(3.0)
	var later := {}
	var worst := 0.0
	var worst_name := ""
	for it: Item in main.items.get_children():
		if it == item or not left.has(String(it.name)):
			continue
		var was: PackedFloat64Array = left[String(it.name)]
		var now := main.world_of(it.global_position)
		var d := Vector3(now[0] - was[0], now[1] - was[1], now[2] - was[2]).length()
		later[String(it.name)] = [snappedf(d, 0.0001), it.sleeping, it.freeze]
		if d > worst:
			worst = d
			worst_name = String(it.name)
	j["items_left_worst_m"] = snappedf(worst, 0.001)
	j["items_left_3s_later"] = later
	check("back at the start, the items left there are where they were", worst < 0.05, "%s %.3f m" % [worst_name, worst])
	j["memory_end"] = _memory_now()
	_probe_node.queue_free()
	_probe_node = null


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


## Items scattered beside the first 1.5 km of road, the same ones every time (the crowd and save tests).
func _spawn_crowd(n: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in n:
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
	var t0 := Time.get_ticks_usec()
	_spawn_crowd(Game.crowd)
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
