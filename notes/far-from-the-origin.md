# Far from the origin

Godot 4.8 stable, the GDScript practice game, headless on the test bench. Checked 2026-12-14. The Long Drive is
one road you can drive for thousands of kilometres (RevaMP's Road End mod ends it after 5000 km), so how a Godot game
stays precise far from the world's origin matters for every system and every mod that touches positions.

## The problem, and Godot's two answers

`Vector3` holds 32-bit floats in Godot's normal builds (GDScript's own `float` is 64-bit) [1]. The further from the
origin, the coarser a position gets: about 0.5 mm steps at 5 km, 6 cm at 1000 km, 0.5 m at 5000 km. Godot's
documentation recommends staying within about 8 km for a first-person game, and says double precision "is usually
required" past 32 km [1]. It names two ways out:

- **Large world coordinates:** an engine built with `precision=double`, and export templates built the same way.
  The official downloads are not. GDExtensions must be rebuilt for it, and all players in a multiplayer game should
  run the same kind of build [1].
- **Origin shifting:** keep the world near the origin and move it back now and then. Works with normal builds but
  "introduces more complexity to game logic, especially in multiplayer games" [1].

The Unity game uses the second: it moves its world back every few kilometres (RevaMP's multiplayer notes describe
how, and what it cost us). We don't know which way the Godot version goes, so the practice game tries both.

## Measured: the normal build without either

`practice/tools/farcheck.py` runs `-- --test=far`: at 20 m, 1, 10, 100, 1000 and 5000 km down the road it measures
the smallest step a position can take, the parked car's and the standing player's jitter, an item dropped and looked
at, a 3 s drive at full throttle and braking. Run `far-before`:

| | 20 m | 1 km | 10 km | 100 km | 1000 km | 5000 km |
| --- | --- | --- | --- | --- | --- | --- |
| A 1 cm step in position comes out as | 1 cm | 1 cm | 0.98 cm | 0.78 cm | 0 (lost) | 0 (lost) |
| The car's speed jumps between frames (at full throttle) | 0.15 m/s | 0.14 | 0.18 | 0.47 | 3.7 | 30 |
| 3 s at full throttle | 33.0 m | 31.9 | 32.7 | 30.2 | 29.2 | 27.0 |
| Frames the standing player is off the floor (of 60) | 0 | 0 | 0 | 0 | 55 | 60 |
| The player looks at an item and sees it | yes | yes | yes | yes | yes | no |

At 1000 km the player can't stand (it hovers and drops, 0.19 m up and down); at 5000 km the car moves in 0.5 m
jumps, which its measured speed shows as 0 or 30 m/s from one frame to the next, and the look ray misses the item
in front of the player. Already at 100 km the car's speed jumps three times as much as near the origin.

## A floating origin in the practice game

- **Each machine has its own origin**, in whole chunks (64 m): `Main.origin`. World coordinates are local + origin ×
  64, in 64-bit floats. When this machine's player is 32 chunks (2048 m) out, `Main.shift` moves everything back by
  whole chunks: the car, the items, the players, mods' shared objects, and the terrain's chunk nodes. The chunks
  themselves are keyed by where they are in the world, so nothing is rebuilt.
- **How things move with it:** rigid bodies move and keep their speed. This machine's own player jumps like a
  teleport: its capsule is off for two physics frames, or the jump of a kinematic body would hit whatever it touches
  at the speed of the jump (a trap from L1). Another player's copy only moves.
- **Everything that leaves a machine is in world coordinates:** the synchronizers send `net_at`, the world position
  as 64-bit floats, instead of `position`; the RPCs that hand the car or an item over send world transforms; saves
  hold world transforms. Two machines with different origins agree on where everything is.
- **The ground** is made from world coordinates. On the 1 m grid those are whole numbers, which 32-bit floats hold
  exactly up to 16,777 km, so the noise sees exact inputs. Between grid points `height_at` interpolates, because a
  fraction of a metre is lost 5000 km out.
- **Before a teleport or a load**, the origin moves to where things will be (`Main.recentre`), so nothing is placed
  at a far, coarse position first. `Main.go_world(x, z)` puts the player at a world point (tests and the bridge).
- **For mods**, RevaMP's loader has `world_of(position)`, `local_of(world)` and an `origin_shifted(delta)` signal. Its
  shared objects travel in world coordinates and move with the origin by themselves; a mod with objects of its own
  in the world moves them on the signal. The loader learns the game's origin in one place (`_find_origin`): that is
  the part to write for a real game.

## Measured with the floating origin

Run `far-origin2`, the same places in the world:

| | 20 m | 1 km | 10 km | 100 km | 1000 km | 5000 km |
| --- | --- | --- | --- | --- | --- | --- |
| A 1 cm step in position comes out as | 1 cm | 1 cm | 1 cm | 1 cm | 1 cm | 1 cm |
| The car's speed jumps between frames | 0.15 m/s | 0.14 | 0.15 | 0.14 | 0.13 | 0.14 |
| 3 s at full throttle | 33.0 m | 31.9 | 32.6 | 30.2 | 28.8 | 31.9 |
| Frames the standing player is off the floor | 0 | 0 | 0 | 0 | 0 | 0 |
| The player looks at an item and sees it | yes | yes | yes | yes | yes | yes |

The distance driven differs between places because the road climbs differently at each; at the same place, 5000 km
out, it went from 27.0 m to 31.9 m. **Crossing the line at speed** (the player driving, the origin moving by 32
chunks under it): the car's speed in the world jumps 0.13 m/s between frames at most, the same as accelerating
anywhere, and the driver stays in.

**Two players** (`practice/tools/l6check.py`, through the test bridge): both 5000 km out at the same origin, the host
sees the joiner walk where the joiner is. With the joiner 3 km further on, on another origin, the host still sees it
in the same place in the world, and a beacon the joiner puts down there (a mod's shared object) is in the same world
place on both. A pin the beacon mod puts down for this machine only (an object of the mod's own, not shared), which
the mod moves itself on the loader's `origin_shifted`, stays at its place in the world while the joiner's origin
moves by 46 chunks (0.0000 m off; checked 2026-12-15).

Every check (L1 to L6) passes with the floating origin in: Godot's car on Godot Physics, and the own wheels on Jolt
(runs `physics-godot-vehicle-20261215-004842`, `physics-jolt-own-20261215-013049`), with the three far checks in
L6 passing in both. The car's handling numbers are unchanged. The terrain test passed alone; a second run with
another session's Unity game on the bench (184% CPU) starved the worker threads, and is not a result.

## A double-precision Godot

We built Godot 4.8 from its official source (checked against the release's SHA-512) with `precision=double`, on the
test bench: a headless editor and the Linux release template, without display, sound or renderer (`x11=no
wayland=no vulkan=no opengl3=no` and the like), which the headless checks don't need. On 4 cores at low priority,
with other sessions' games on the same machine, the editor took about two hours and the template as long again.
Two build traps: SCons isn't packaged there (we ran it from its wheel, checked against PyPI's hash), and Godot links
the C++ library statically by default, which needs the static `libstdc++` (`use_static_cpp=no` links it
dynamically).

**The first run on it failed at once:** `HeightMapShape3D.map_data` refused the terrain's `PackedFloat32Array`. In a
double-precision build, properties built on Godot's `real_t` take 64-bit arrays: game or mod code that is right on
the normal build can fail on a double one. The terrain now makes the array the build wants (`OS.has_feature("double")`
tells which build it runs on; the tests, the bridge's `ping` and bug reports now say it).

Then the far test, run `far-double-noorigin` (the floating origin off, so the double build on its own) and
`far-double-origin` (both):

| | 20 m | 1 km | 10 km | 100 km | 1000 km | 5000 km |
| --- | --- | --- | --- | --- | --- | --- |
| Double, no floating origin: the car's speed jumps between frames | 0.147 m/s | 0.142 | 0.148 | 0.137 | 0.130 | 0.145 |
| Double, no floating origin: player off the floor / sees the item | 0 / yes | 0 / yes | 0 / yes | 0 / yes | 0 / yes | 0 / yes |
| Double with the floating origin: the car's speed jumps between frames | 0.147 m/s | 0.142 | 0.148 | 0.137 | 0.130 | 0.145 |

On its own, the double build is as precise 5000 km out as near the origin, with positions of 5,000,000 m: Godot's
documentation holds. With the floating origin too, nothing changes, and crossing the line at speed still works
(0.156 m/s at most between frames).

**Every check on the double-precision build** (export with the double template; the C# game left out, as it would
need a double .NET build of its own): L1, L2, L2b, L4, L5 and L6 all pass, with the floating origin in (run
`physics-godot-vehicle-template-20261215-015943`; the exported games report `4.8.stable.double`). RevaMP's loader
rebuilds and hooks the game's scripts there too: GDScript's binary tokens are the same in both builds.

## What it means for RevaMP on Godot

- **Whichever way the game goes, mods must never send local positions.** With a floating origin, each machine's
  local positions differ; the loader's `world_of` and `local_of` are the way. A mod that keeps objects of its own in
  the world has to move them when the origin moves.
- **If the game uses large world coordinates instead**, nothing in GDScript changes, but every native part (a
  GDExtension, RevaMP's C# shim if the game is C#) must be built for it, and players can't mix builds.
- The Unity game's floating origin was the hardest part of RevaMP's multiplayer: one origin per process, every
  generator and spawner converting through it. In Godot, as here, the game decides it; the loader only needs to
  find it.

## Not checked

- **A host simulating something far from its own player.** When a player leaves the car 5000 km from the host's
  player, the host simulates it at 5000 km on its own machine, with coarse positions. RevaMP's Unity design gives
  physics to the nearest player instead; the practice game doesn't.
- What a floating origin looks like when drawn (the checks run headless).
- What double precision costs in drawing and memory. Its cost in frame time on the CPU's side was measured later: none
  beyond run-to-run noise ([profiling-godot.md](profiling-godot.md), 2026-12-15).
- A double-precision C# game (it needs a double build of Godot's .NET side too), and a double build on Windows.

## Traps

- **A position sent between machines with different origins lands in the wrong place**, and nothing complains. Send
  world coordinates, as 64-bit floats: `Vector3` loses them.
- **Properties built on `real_t` change type in a double-precision build** (`HeightMapShape3D.map_data` takes a
  `PackedFloat64Array` there). Code that hands them a `PackedFloat32Array` works on the normal build and fails on the
  double one; check `OS.has_feature("double")`.
- **A test that teleports far must move the origin first**, or the game places things at coarse positions and then
  shifts them.
- **Don't compare how far a car drives between two places** to judge precision: the road climbs differently. Compare
  the same place before and after.

## Sources

- [1] Godot documentation, "Large world coordinates": <https://docs.godotengine.org/en/4.6/tutorials/physics/large_world_coordinates.html>
