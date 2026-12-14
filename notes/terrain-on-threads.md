# Terrain on threads, with levels of detail

Godot 4.8 stable, the GDScript practice game (`practice/scripts/terrain.gd`), headless on the test bench (4 cores).
Checked 2026-12-14. The Long Drive's world is one endless procedural road through terrain built as the player drives,
so building ground without stalling the game is one of the things its Godot version has to do well, and one that
RevaMP's Unity work had to fight (terrain distance, ground under objects at load).

## Before

Every chunk (64 × 64 m, a height every metre, with collision) was built on the main thread, two per frame, as the
players and the car moved. Each took about 17 ms in GDScript, almost all of it noise. The ground was drawn 160 m
around each player.

## What Godot allows on other threads

Godot's documentation [1]: working with the scene tree from another thread is not safe; resources used by more than
one thread risk "unexpected behaviors or crashes"; the physics server is thread-safe only when it runs on a thread
of its own (a project setting); creating nodes outside the tree in one thread is fine. So:

- **Workers compute plain data only:** the heights, and the mesh's vertices, normals and indices, as packed arrays.
  Each job makes its own two noise objects with the world's seed, so no resource is shared between threads.
- **The main thread does the rest:** the `ArrayMesh`, the nodes, the `HeightMapShape3D`. It takes finished jobs
  within a budget of 3 ms a frame.
- **Every `WorkerThreadPool` task is waited for once** (`wait_for_task_completion`), as the documentation of
  `add_task` asks [2]: right after it is seen finished, so it never blocks.

## Levels of detail

| Distance from a player or the car | Mesh | Collision |
| --- | --- | --- |
| next chunk (up to 1) | a height every 1 m | every 1 m |
| 2 chunks | every 2 m | every 1 m |
| 3 to 4 chunks | every 4 m | none |
| 5 to 7 chunks | every 8 m | none |

The chunks the road runs through never go coarser than 2 m (see "The road" below).

- The ground is drawn 7 chunks out (480 m), three times as far as before, for less work: most chunks are far ones,
  and an 8 m chunk has 81 heights instead of 4,225.
- Where two levels meet, the coarser edge doesn't follow the finer one, which leaves cracks. Each mesh has a
  **skirt**: a strip hanging 1 m plus one step down from its edges, drawn from both sides, which hides them.
- A chunk that changes level keeps its old mesh until the new one is ready, so there are never holes.
- Jobs start nearest first, collision before looks, three at a time (one core is left for the main thread).
- **A teleport or a load** (`ensure_around`) needs ground at once: it starts the nine chunks around the point at
  once, in parallel, and waits for them.

## Results

`practice/tools/terraincheck.py` runs `-- --test=terrain`: a probe (a terrain centre, like a player) flies along
the road at 50 m/s for 25 s, then jumps 5 km. The game is held to 60 frames a second (`Engine.max_fps`), as a game
that draws at 60 would be. Run alone on the bench; runs `terrain-before` and `terrain-after3` (two runs each):

| | Before (main thread) | After (threads, levels of detail) |
| --- | --- | --- |
| Ground drawn around a player | 160 m | 480 m |
| Flying: steps without ground under the probe | 0 | 0 |
| Flying: the terrain's longest frame | 35.7 to 36.5 ms | 3.9 to 4.4 ms |
| Flying: the terrain's average per frame | 1.0 to 1.2 ms | 0.37 to 0.43 ms |
| Flying: frames over 25 ms, in 25 s | 30 to 36 | 0 |
| Flying: chunks built | 95 | 730 (levels changing as the probe moves) |
| A 5 km jump: ground under the probe | 112 to 114 ms | 29 to 41 ms |
| A 5 km jump: the whole view built | 0.14 s (25 chunks) | 1.27 s (225 chunks) |

The terrain test is now a check with limits: no step without ground, the view ahead always drawn, no terrain frame
over 8 ms, no frame over 25 ms, ground at a jump within 80 ms, the whole view within 5 s.

Every other check passes on the new terrain too: all of L1 to L6 with Godot's car on Godot Physics, and with the
own wheels on Jolt (runs `physics-godot-vehicle-20261214-201453`, `physics-jolt-own-20261214-202234`, and L1 and
L6 again after the road fix). The car's handling numbers didn't change.

## The road

Pictures help where checks can't: `-- --test=terrainshot` (with a real display; on the bench through gamescope)
takes three pictures 3 km down the road once the view is built: at eye level, from 120 m up, and the same in
wireframe, where the levels of detail show as rings of finer and coarser mesh.

The first pictures showed the far road disappearing for a stretch:

![the far road hidden by the ground](img/terrain-road-hidden.png)

With 8 m between heights, the mesh's first height beside the road's centre is 8 m out, where the ground already
rises; the straight line between the two passes above the road's edge (4 m out). Along the road, 8 m steps also
cut the road's curve, which has a height every 2 m. The chunks the road runs through now never go coarser than 2 m:
then the mesh has a height at the road's edge and follows its curve. After that:

![from above](img/terrain-high.png)

![the same in wireframe: finer chunks near the player and along the road](img/terrain-wire.png)

![at eye level, along the road](img/terrain-eye.png)

No cracks show where two levels meet.

## What it means for RevaMP on Godot

- The worker-thread pattern (data on workers, nodes and resources on the main thread, a budget per frame) is what
  any of our Godot mods that build things at runtime should follow, for example a mod that builds terrain or
  scenery.
- **Ground under objects** is still the trap it was in Unity: collision only exists near players and the car. An
  object far from all of them has no ground; the practice game freezes it (`has_ground`). A mod that moves objects
  far from players must wait for ground the same way.
- A jump still costs about 40 ms on one frame, because the ground there has to exist before the frame ends. Less
  would mean building only the chunk under the point at once and the other eight after, or carrying on a frame
  later.

## Not checked

- **What it looks like in motion.** The pictures are still frames at one place. Whether chunks visibly pop when
  they change level, while driving, nobody has looked at.
- Real game numbers: the practice terrain is much simpler than The Long Drive's (no objects, trees, roadside props).

## Traps

- **A thread that uses the world's noise object can break**, because a resource used by several threads is not
  safe. Each job makes its own noise objects from the seed: the same heights on every thread and every machine.
- **A replaced chunk must leave the tree before the new one comes in**, or the new node gets another name
  (`@Chunk...`): tools that look a chunk up by its name, like the tests' ground probe, then miss it.
- **Collision is only every metre, for every level.** A height map shape with coarser steps than the mesh, or the
  other way round, would put objects above or below the ground they show.

## Sources

- [1] Godot documentation, "Thread-safe APIs": <https://docs.godotengine.org/en/4.6/tutorials/performance/thread_safe_apis.html>
- [2] Godot class reference, `WorkerThreadPool`: <https://docs.godotengine.org/en/4.6/classes/class_workerthreadpool.html>
