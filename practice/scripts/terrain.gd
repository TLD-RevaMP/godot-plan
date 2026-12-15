class_name Terrain
extends Node3D
## The ground: made from the world seed in square chunks around the players and the car, the same on every
## machine. The road runs north-south along x = 0, and the ground blends into the road's height beside it.
##
## Chunks are built on worker threads (WorkerThreadPool): a job computes the heights and the mesh's arrays, plain data
## only, with noise objects of its own. The main thread then makes the mesh, the nodes and the collision from them,
## within a time budget per frame. Godot allows no more off the main thread: the scene tree, resources shared between
## threads and the physics server are not thread-safe by default.
##
## Levels of detail: near a centre the mesh has a height every metre, further out every 2, 4 and 8 m. Collision is
## always every metre and only near a centre. Each mesh has a skirt, a strip hanging down from its edges, which hides
## the cracks where two levels meet.
##
## Chunks are keyed by where they are in the world (world chunks); their nodes sit where they are on this machine,
## relative to its floating origin (see Main.shift). Heights come from world coordinates, which on the 1 m grid are
## whole numbers that 32-bit floats hold exactly up to 16,777 km; between grid points height_at interpolates.

const CHUNK := 64            # metres per side
const STEPS := [1, 2, 4, 8]  # metres between heights, per level of detail
const VIEW := 7              # chunks drawn around each centre (a 15 x 15 square)
const COLLIDE := 2           # chunks with collision around each centre (5 x 5)
const MAX_JOBS := 3          # chunk jobs running at once
const COMMIT_BUDGET_USEC := 3000   # main-thread time per frame for turning finished jobs into chunks
const ROAD_HALF := 4.0       # half the road's width, metres
const SHOULDER := 24.0       # metres over which the ground blends into the road's height
const GROUND_AMPLITUDE := 25.0
const ROAD_AMPLITUDE := 12.0

var world_seed := 0
var noise := FastNoiseLite.new()
var road_noise := FastNoiseLite.new()
## A chunk got collision (has) or lost it (not has). Emitted on the main thread, before the next physics step.
signal ground_changed(k: Vector2i, has: bool)

## Vector2i -> {"node": Node3D, "level": int, "collide": bool}: the chunks built.
var chunks := {}
var ground_material := StandardMaterial3D.new()
var road_material := StandardMaterial3D.new()
var line_material := StandardMaterial3D.new()
var frame_usec := 0          # main-thread time the terrain took this frame (building included), for tests
var built := 0               # chunks built (or rebuilt at another level) so far
var origin := Vector2i.ZERO  # this machine's origin in world chunks (Main.origin)
## A double-precision build (precision=double) takes HeightMapShape3D.map_data as a PackedFloat64Array, not a
## PackedFloat32Array: properties of Godot's real_t change type with the build.
var _double := OS.has_feature("double")

var _jobs := {}              # Vector2i -> {"task": int, "level": int, "collide": bool}: jobs running
var _done := {}              # Vector2i -> a job's result; written by workers, so behind _lock
var _lock := Mutex.new()
var _want := {}              # Vector2i -> [level, collide, distance]: what the centres need
var _want_key := []          # the centres' chunks _want was worked out for
var _dirty := true           # something may need a job (the wants changed, or a job ended)


func setup(seed_value: int) -> void:
	world_seed = seed_value
	_setup_noise(noise, road_noise, seed_value)
	ground_material.albedo_color = Color(0.62, 0.55, 0.38)
	ground_material.roughness = 1.0
	road_material.albedo_color = Color(0.18, 0.18, 0.19)
	road_material.roughness = 0.9
	line_material.albedo_color = Color(0.9, 0.8, 0.3)


static func _setup_noise(ground: FastNoiseLite, road: FastNoiseLite, seed_value: int) -> void:
	ground.seed = seed_value
	ground.frequency = 0.004
	ground.fractal_octaves = 4
	road.seed = seed_value + 1
	road.frequency = 0.0015
	road.fractal_octaves = 1


## The road's height at a distance along it (this machine's z).
func road_height(z: float) -> float:
	return world_road_height(z + origin.y * float(CHUNK))


## The road's height at a world z: between whole metres, interpolated, so it stays exact far out.
func world_road_height(wz: float) -> float:
	var z0 := floorf(wz)
	var f := wz - z0
	return lerpf(road_noise.get_noise_1d(z0), road_noise.get_noise_1d(z0 + 1.0), f) * ROAD_AMPLITUDE


## The ground's height anywhere on this machine. Every machine gets the same number for the same world point.
func height_at(x: float, z: float) -> float:
	return world_height(x + origin.x * float(CHUNK), z + origin.y * float(CHUNK))


## The ground's height at a world point: from the four whole-metre points around it (the collision's grid), so a
## fraction of a metre isn't lost 5000 km out, where a 32-bit float only steps by half a metre.
func world_height(wx: float, wz: float) -> float:
	var x0 := floorf(wx)
	var z0 := floorf(wz)
	var fx := wx - x0
	var fz := wz - z0
	var a := _height(noise, road_noise, x0, z0)
	var b := _height(noise, road_noise, x0 + 1.0, z0)
	var c := _height(noise, road_noise, x0, z0 + 1.0)
	var d := _height(noise, road_noise, x0 + 1.0, z0 + 1.0)
	return lerpf(lerpf(a, b, fx), lerpf(c, d, fx), fz)


## The same, with given noise objects: each job has its own, so no thread shares a resource with another.
static func _height(ground_noise: FastNoiseLite, road_noise_: FastNoiseLite, x: float, z: float) -> float:
	var road := road_noise_.get_noise_1d(z) * ROAD_AMPLITUDE
	var d := absf(x) - ROAD_HALF - 1.0
	if d <= 0.0:
		return road
	var ground := ground_noise.get_noise_2d(x, z) * GROUND_AMPLITUDE
	var t := clampf(d / SHOULDER, 0.0, 1.0)
	t = t * t * (3.0 - 2.0 * t)
	return lerpf(road, ground, t)


## The world chunk a point on this machine lies in.
func chunk_of(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / CHUNK), floori(p.z / CHUNK)) + origin


## The origin moved (Main.shift): every chunk's node moves with the world; the chunks themselves stay.
func shift_by(delta: Vector3) -> void:
	origin += Vector2i(roundi(delta.x / CHUNK), roundi(delta.z / CHUNK))
	for k: Vector2i in chunks:
		(chunks[k]["node"] as Node3D).position -= delta


## Whether the ground under this point is built with collision on this machine.
func has_ground(p: Vector3) -> bool:
	var k := chunk_of(p)
	return chunks.has(k) and chunks[k]["collide"]


## Whether this point has a ground mesh (what a player sees), at any level of detail.
func has_mesh(p: Vector3) -> bool:
	return chunks.has(chunk_of(p))


## How far around a centre the ground is drawn, in chunks.
func view_chunks() -> int:
	return VIEW


## The level of detail a chunk at this distance (in chunks, the larger of x and z) from a centre gets.
static func level_for(distance: int) -> int:
	if distance <= 1:
		return 0
	if distance == 2:
		return 1
	if distance <= 4:
		return 2
	return 3


## Builds the ground with collision around a point right away: for spawning, teleporting and loading. The missing
## chunks are built in parallel on the workers, and this waits for them.
func ensure_around(p: Vector3) -> void:
	var c := chunk_of(p)
	var keys: Array[Vector2i] = []
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var k := c + Vector2i(dx, dz)
			if not (chunks.has(k) and chunks[k]["collide"] and chunks[k]["level"] == 0):
				keys.append(k)
	for k in keys:
		if _jobs.has(k) and not (_jobs[k]["collide"] and _jobs[k]["level"] == 0):
			_finish(k)   # a job for something else: let it end, drop what it made
		if not _jobs.has(k):
			_start(k, 0, true, true)
	for k in keys:
		var result := _finish(k)
		if not result.is_empty():
			_commit(k, result)


func _process(_delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_update(t0)
	frame_usec = Time.get_ticks_usec() - t0


func _exit_tree() -> void:
	for k: Vector2i in _jobs.keys():
		_finish(k)


func _update(t0: int) -> void:
	var centres: Array[Vector2i] = []
	for n in get_tree().get_nodes_in_group("terrain_centre"):
		var k := chunk_of((n as Node3D).global_position)
		if not centres.has(k):
			centres.append(k)
	if centres.is_empty():
		return
	centres.sort()
	if centres != _want_key:
		_want_key = centres
		_work_out_want(centres)
		_dirty = true

	# Finished jobs: into the scene, within the budget, in the order they were started (nearest first).
	for k: Vector2i in _jobs.keys():
		if Time.get_ticks_usec() - t0 > COMMIT_BUDGET_USEC:
			break
		if not WorkerThreadPool.is_task_completed(_jobs[k]["task"]):
			continue
		var result := _finish(k)
		_dirty = true
		if _want.has(k) and not result.is_empty():
			_commit(k, result)

	# New jobs for what is missing or at the wrong level, nearest first, collision before looks.
	if _dirty and _jobs.size() < MAX_JOBS:
		var todo: Array = []
		for k: Vector2i in _want:
			var w: Array = _want[k]
			if _jobs.has(k):
				continue
			if chunks.has(k) and chunks[k]["level"] == w[0]:
				if chunks[k]["collide"] == w[1]:
					continue
				if not w[1]:
					_drop_collision(k)
					continue
			todo.append([0 if w[1] else 1, w[2], k])
		_dirty = not todo.is_empty()
		todo.sort()
		for item: Array in todo.slice(0, MAX_JOBS - _jobs.size()):
			var w: Array = _want[item[2]]
			_start(item[2], w[0], w[1], false)

	# Chunks no centre wants any more.
	for k: Vector2i in chunks.keys():
		if not _want.has(k):
			var node: Node3D = chunks[k]["node"]
			remove_child(node)
			node.queue_free()
			var had: bool = chunks[k]["collide"]
			chunks.erase(k)
			if had:
				ground_changed.emit(k, false)


func _work_out_want(centres: Array[Vector2i]) -> void:
	_want.clear()
	for c in centres:
		for dz in range(-VIEW, VIEW + 1):
			for dx in range(-VIEW, VIEW + 1):
				var k := c + Vector2i(dx, dz)
				var d := maxi(absi(dx), absi(dz))
				var level := level_for(d)
				# The road's chunks never coarser than 2 m: with 8 m between heights, the ground between the road's
				# centre and the first height beside it rose over the road's edge and hid the road (seen in the
				# terrainshot pictures). At 2 m the mesh has a height at the road's edge (4 m) and follows its curve.
				if k.x == 0 or k.x == -1:
					level = mini(level, 1)
				var collide := d <= COLLIDE
				if _want.has(k):
					var w: Array = _want[k]
					_want[k] = [mini(w[0], level), w[1] or collide, mini(w[2], d)]
				else:
					_want[k] = [level, collide, d]


func _start(k: Vector2i, level: int, collide: bool, urgent: bool) -> void:
	var task := WorkerThreadPool.add_task(_job.bind(k, level, collide, world_seed), urgent, "terrain chunk")
	_jobs[k] = {"task": task, "level": level, "collide": collide}


## Waits for a chunk's job (every WorkerThreadPool task must be waited for once) and takes its result.
func _finish(k: Vector2i) -> Dictionary:
	WorkerThreadPool.wait_for_task_completion(_jobs[k]["task"])
	_jobs.erase(k)
	_lock.lock()
	var result: Dictionary = _done.get(k, {})
	_done.erase(k)
	_lock.unlock()
	return result


## On a worker thread: the chunk's heights and arrays. Plain data only; nothing here touches the scene or a shared
## resource.
func _job(k: Vector2i, level: int, collide: bool, seed_value: int) -> void:
	var ground := FastNoiseLite.new()
	var road := FastNoiseLite.new()
	_setup_noise(ground, road, seed_value)
	var step: int = STEPS[level]
	var ox := k.x * CHUNK
	var oz := k.y * CHUNK
	var result := {"level": level, "collide": collide}

	# Collision: a height every metre, in the array type this build's HeightMapShape3D takes.
	var fine: Variant = PackedFloat64Array() if _double else PackedFloat32Array()
	if collide:
		fine.resize((CHUNK + 1) * (CHUNK + 1))
		for j in CHUNK + 1:
			for i in CHUNK + 1:
				fine[j * (CHUNK + 1) + i] = _height(ground, road, ox + i, oz + j)
		result["heights"] = fine

	# The mesh: a height every `step` metres, with a one-sample border for the normals.
	var n := CHUNK / step + 1
	var b := n + 2
	var hb := PackedFloat32Array()
	hb.resize(b * b)
	for j in b:
		for i in b:
			var gi := i - 1
			var gj := j - 1
			if collide and gi >= 0 and gj >= 0 and gi < n and gj < n:
				hb[j * b + i] = fine[(gj * step) * (CHUNK + 1) + gi * step]
			else:
				hb[j * b + i] = _height(ground, road, ox + gi * step, oz + gj * step)
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	verts.resize(n * n)
	normals.resize(n * n)
	for j in n:
		for i in n:
			verts[j * n + i] = Vector3(i * step, hb[(j + 1) * b + i + 1], j * step)
			var hl := hb[(j + 1) * b + i]
			var hr := hb[(j + 1) * b + i + 2]
			var hd := hb[j * b + i + 1]
			var hu := hb[(j + 2) * b + i + 1]
			normals[j * n + i] = Vector3(hl - hr, 2.0 * step, hd - hu).normalized()
	var indices := PackedInt32Array()
	indices.resize((n - 1) * (n - 1) * 6)
	var w := 0
	for j in n - 1:
		for i in n - 1:
			var a := j * n + i
			indices[w] = a
			indices[w + 1] = a + 1
			indices[w + 2] = a + n
			indices[w + 3] = a + 1
			indices[w + 4] = a + n + 1
			indices[w + 5] = a + n
			w += 6
	_skirt(verts, normals, indices, n, 1.0 + step)
	result["verts"] = verts
	result["normals"] = normals
	result["indices"] = indices

	if k.x == 0 or k.x == -1:
		result["road"] = _road_verts(k, road)
		if k.x == 0:
			result["line"] = _line_verts(k, road)

	_lock.lock()
	_done[k] = result
	_lock.unlock()


## A strip hanging `depth` metres down from the mesh's edges, drawn from both sides, to hide cracks next to a chunk
## at another level of detail.
static func _skirt(verts: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array, n: int,
		depth: float) -> void:
	var edge: Array[int] = []
	for i in n:
		edge.append(i)                       # z = 0
	for j in range(1, n):
		edge.append(j * n + n - 1)           # x = far
	for i in range(n - 2, -1, -1):
		edge.append((n - 1) * n + i)         # z = far
	for j in range(n - 2, 0, -1):
		edge.append(j * n)                   # x = 0
	edge.append(0)
	var first := verts.size()
	for e in edge:
		verts.append(verts[e] - Vector3(0, depth, 0))
		normals.append(normals[e])
	for m in edge.size() - 1:
		var a := edge[m]
		var bb := edge[m + 1]
		var c := first + m
		var d := first + m + 1
		indices.append_array([a, bb, c, bb, d, c, a, c, bb, bb, c, d])


## The road's surface (a strip just above the ground) for the half of the road in this chunk.
static func _road_verts(k: Vector2i, road: FastNoiseLite) -> PackedVector3Array:
	var ox := k.x * CHUNK
	var oz := k.y * CHUNK
	var x0 := maxf(-ROAD_HALF, ox) - ox
	var x1 := minf(ROAD_HALF, ox + CHUNK) - ox
	var verts := PackedVector3Array()
	var z := 0.0
	while z < CHUNK:
		var ya := road.get_noise_1d(oz + z) * ROAD_AMPLITUDE + 0.04
		var yb := road.get_noise_1d(oz + z + 2.0) * ROAD_AMPLITUDE + 0.04
		_quad(verts, Vector3(x0, ya, z), Vector3(x1, ya, z), Vector3(x0, yb, z + 2.0), Vector3(x1, yb, z + 2.0))
		z += 2.0
	return verts


## The centre line: 3 m dashes every 9 m, on the chunk east of x = 0.
static func _line_verts(k: Vector2i, road: FastNoiseLite) -> PackedVector3Array:
	var oz := k.y * CHUNK
	var verts := PackedVector3Array()
	var d := 0.0
	while d < CHUNK:
		var ya := road.get_noise_1d(oz + d) * ROAD_AMPLITUDE + 0.06
		var yb := road.get_noise_1d(oz + d + 3.0) * ROAD_AMPLITUDE + 0.06
		_quad(verts, Vector3(-0.08, ya, d), Vector3(0.08, ya, d), Vector3(-0.08, yb, d + 3.0), Vector3(0.08, yb, d + 3.0))
		d += 9.0
	return verts


static func _quad(verts: PackedVector3Array, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	# a b on the near edge, c d on the far edge (larger z); clockwise seen from above.
	verts.append_array([a, b, c, b, d, c])


## On the main thread: a job's arrays into a chunk (mesh, collision, road), replacing the chunk there before.
func _commit(k: Vector2i, r: Dictionary) -> void:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = r["verts"]
	arrays[Mesh.ARRAY_NORMAL] = r["normals"]
	arrays[Mesh.ARRAY_INDEX] = r["indices"]
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, ground_material)

	var node := Node3D.new()
	node.position = Vector3((k.x - origin.x) * CHUNK, 0, (k.y - origin.y) * CHUNK)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	node.add_child(mi)
	if r["collide"]:
		var body := StaticBody3D.new()
		body.name = "Ground"
		var shape := CollisionShape3D.new()
		var hm := HeightMapShape3D.new()
		hm.map_width = CHUNK + 1
		hm.map_depth = CHUNK + 1
		hm.map_data = r["heights"]
		shape.shape = hm
		shape.position = Vector3(CHUNK / 2.0, 0, CHUNK / 2.0)
		body.add_child(shape)
		node.add_child(body)
	if r.has("road"):
		var road_mesh := ArrayMesh.new()
		road_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _flat_arrays(r["road"]))
		road_mesh.surface_set_material(0, road_material)
		if r.has("line"):
			road_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _flat_arrays(r["line"]))
			road_mesh.surface_set_material(1, line_material)
		var rmi := MeshInstance3D.new()
		rmi.name = "Road"
		rmi.mesh = road_mesh
		node.add_child(rmi)

	var had: bool = chunks.has(k) and chunks[k]["collide"]
	if chunks.has(k):
		var old: Node3D = chunks[k]["node"]
		remove_child(old)
		old.queue_free()
	node.name = "Chunk_%d_%d" % [k.x, k.y]
	add_child(node)
	chunks[k] = {"node": node, "level": r["level"], "collide": r["collide"]}
	built += 1
	if had != r["collide"]:
		ground_changed.emit(k, r["collide"])


static func _flat_arrays(verts: PackedVector3Array) -> Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	normals.fill(Vector3.UP)
	arrays[Mesh.ARRAY_NORMAL] = normals
	return arrays


## A chunk that no longer needs collision keeps its mesh and loses its body.
func _drop_collision(k: Vector2i) -> void:
	var node: Node3D = chunks[k]["node"]
	var body := node.get_node_or_null("Ground")
	if body:
		node.remove_child(body)
		body.queue_free()
	var had: bool = chunks[k]["collide"]
	chunks[k]["collide"] = false
	if had:
		ground_changed.emit(k, false)
