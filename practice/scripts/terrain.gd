class_name Terrain
extends Node3D
## The ground: made from the world seed in square chunks around the players and the car, the same on every
## machine. The road runs north-south along x = 0, and the ground blends into the road's height beside it.

const CHUNK := 64            # metres per side; one height sample per metre
const RADIUS := 2            # chunks kept around each centre (a 5 x 5 square)
const BUILD_PER_FRAME := 2   # chunks built per frame, nearest first
const ROAD_HALF := 4.0       # half the road's width, metres
const SHOULDER := 24.0       # metres over which the ground blends into the road's height
const GROUND_AMPLITUDE := 25.0
const ROAD_AMPLITUDE := 12.0

var world_seed := 0
var noise := FastNoiseLite.new()
var road_noise := FastNoiseLite.new()
var chunks := {}             # Vector2i -> Node3D
var ground_material := StandardMaterial3D.new()
var road_material := StandardMaterial3D.new()
var line_material := StandardMaterial3D.new()


func setup(seed_value: int) -> void:
	world_seed = seed_value
	noise.seed = seed_value
	noise.frequency = 0.004
	noise.fractal_octaves = 4
	road_noise.seed = seed_value + 1
	road_noise.frequency = 0.0015
	road_noise.fractal_octaves = 1
	ground_material.albedo_color = Color(0.62, 0.55, 0.38)
	ground_material.roughness = 1.0
	road_material.albedo_color = Color(0.18, 0.18, 0.19)
	road_material.roughness = 0.9
	line_material.albedo_color = Color(0.9, 0.8, 0.3)


## The road's height at a distance along it.
func road_height(z: float) -> float:
	return road_noise.get_noise_1d(z) * ROAD_AMPLITUDE


## The ground's height anywhere. Every machine gets the same number for the same seed.
func height_at(x: float, z: float) -> float:
	var road := road_height(z)
	var d := absf(x) - ROAD_HALF - 1.0
	if d <= 0.0:
		return road
	var ground := noise.get_noise_2d(x, z) * GROUND_AMPLITUDE
	var t := clampf(d / SHOULDER, 0.0, 1.0)
	t = t * t * (3.0 - 2.0 * t)
	return lerpf(road, ground, t)


func chunk_of(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / CHUNK), floori(p.z / CHUNK))


## Whether the ground under this point is built (has collision) on this machine.
func has_ground(p: Vector3) -> bool:
	return chunks.has(chunk_of(p))


## Builds the chunks around a point right away: for spawning, teleporting and loading.
func ensure_around(p: Vector3) -> void:
	var c := chunk_of(p)
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			_ensure(c + Vector2i(dx, dz))


func _process(_delta: float) -> void:
	var centres: Array[Vector3] = []
	for n in get_tree().get_nodes_in_group("terrain_centre"):
		centres.append((n as Node3D).global_position)
	if centres.is_empty():
		return
	# Build the nearest missing chunks.
	var missing: Array = []
	for p in centres:
		var c := chunk_of(p)
		for dz in range(-RADIUS, RADIUS + 1):
			for dx in range(-RADIUS, RADIUS + 1):
				var k := c + Vector2i(dx, dz)
				if not chunks.has(k) and not missing.has(k):
					missing.append(k)
	if not missing.is_empty():
		var first := chunk_of(centres[0])
		missing.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
			return (a - first).length_squared() < (b - first).length_squared())
		for i in mini(BUILD_PER_FRAME, missing.size()):
			_ensure(missing[i])
	# Drop chunks far from every centre.
	for k: Vector2i in chunks.keys():
		var near := false
		for p in centres:
			var c := chunk_of(p)
			if absi(k.x - c.x) <= RADIUS + 1 and absi(k.y - c.y) <= RADIUS + 1:
				near = true
				break
		if not near:
			chunks[k].queue_free()
			chunks.erase(k)


func _ensure(c: Vector2i) -> void:
	if chunks.has(c):
		return
	var node := _build_chunk(c)
	chunks[c] = node
	add_child(node)


func _build_chunk(c: Vector2i) -> Node3D:
	var n := CHUNK + 1
	var ox := c.x * CHUNK
	var oz := c.y * CHUNK
	# Heights with a one-sample border, for the normals.
	var b := n + 2
	var hb := PackedFloat32Array()
	hb.resize(b * b)
	for j in b:
		for i in b:
			hb[j * b + i] = height_at(ox + i - 1, oz + j - 1)
	var heights := PackedFloat32Array()
	heights.resize(n * n)
	var verts := PackedVector3Array()
	verts.resize(n * n)
	var normals := PackedVector3Array()
	normals.resize(n * n)
	for j in n:
		for i in n:
			var h := hb[(j + 1) * b + (i + 1)]
			heights[j * n + i] = h
			verts[j * n + i] = Vector3(i, h, j)
			var hl := hb[(j + 1) * b + i]
			var hr := hb[(j + 1) * b + i + 2]
			var hd := hb[j * b + i + 1]
			var hu := hb[(j + 2) * b + i + 1]
			normals[j * n + i] = Vector3(hl - hr, 2.0, hd - hu).normalized()
	var indices := PackedInt32Array()
	for j in CHUNK:
		for i in CHUNK:
			var a := j * n + i
			indices.append_array([a, a + 1, a + n, a + 1, a + n + 1, a + n])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, ground_material)

	var node := Node3D.new()
	node.name = "Chunk_%d_%d" % [c.x, c.y]
	node.position = Vector3(ox, 0, oz)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	node.add_child(mi)

	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var hm := HeightMapShape3D.new()
	hm.map_width = n
	hm.map_depth = n
	hm.map_data = heights
	shape.shape = hm
	shape.position = Vector3(CHUNK / 2.0, 0, CHUNK / 2.0)
	body.add_child(shape)
	node.add_child(body)

	if c.x == 0 or c.x == -1:
		node.add_child(_build_road(c))
	return node


## The road's surface (a strip just above the ground) and its centre line, for the half of the road in this chunk.
func _build_road(c: Vector2i) -> MeshInstance3D:
	var ox := c.x * CHUNK
	var oz := c.y * CHUNK
	var x0 := maxf(-ROAD_HALF, ox) - ox
	var x1 := minf(ROAD_HALF, ox + CHUNK) - ox
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_material(road_material)
	var step := 2.0
	var z := 0.0
	while z < CHUNK:
		var ya := road_height(oz + z) + 0.04
		var yb := road_height(oz + z + step) + 0.04
		_quad(st, Vector3(x0, ya, z), Vector3(x1, ya, z), Vector3(x0, yb, z + step), Vector3(x1, yb, z + step))
		z += step
	var mesh := st.commit()
	# Centre line: 3 m dashes every 9 m, on the chunk east of x = 0.
	if c.x == 0:
		var lt := SurfaceTool.new()
		lt.begin(Mesh.PRIMITIVE_TRIANGLES)
		lt.set_material(line_material)
		var d := 0.0
		while d < CHUNK:
			var ya := road_height(oz + d) + 0.06
			var yb := road_height(oz + d + 3.0) + 0.06
			_quad(lt, Vector3(-0.08, ya, d), Vector3(0.08, ya, d), Vector3(-0.08, yb, d + 3.0), Vector3(0.08, yb, d + 3.0))
			d += 9.0
		mesh = lt.commit(mesh)
	var mi := MeshInstance3D.new()
	mi.name = "Road"
	mi.mesh = mesh
	return mi


func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	# a b on the near edge, c d on the far edge (larger z); clockwise seen from above.
	st.set_normal(Vector3.UP)
	st.add_vertex(a)
	st.add_vertex(b)
	st.add_vertex(c)
	st.add_vertex(b)
	st.add_vertex(d)
	st.add_vertex(c)
