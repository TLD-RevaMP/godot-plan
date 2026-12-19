# 8. Learning Godot (the current focus)

Decided 2026-12-13: before the Godot version is out, we learn Godot inside out, for making games and for modding
them. When the game comes out, the modders who already know Godot will move first. We want to be among them,
with RevaMP's quality-of-life fixes, our mods, and tools other modders can use.

We learn on **a practice game of our own**: our own code and art, nothing from The Long Drive. When we need
someone else's game to practise on, we use open-source Godot games under their licences, never a commercial game.

Notes from each step go in [notes/](notes/) in this repository, so what we learn is written down once and others
can use it.

## Which Godot

Godot 4, the newest stable release. The Long Drive is very likely on Godot 4.6 or later
([01-what-we-know.md](01-what-we-know.md)); once we know its exact version, the practice game moves to it.

## Track 1: making a game in Godot

The things The Long Drive is made of, built small:

1. **The basics:** scenes and nodes, scripts in GDScript and in C#, signals, resources, autoloads, the editor.
2. **A car on a road:** vehicle physics with both physics engines Godot offers, wheels, a simple engine.
3. **A big world:** terrain made on threads, levels of detail, a road, and what Godot does about precision far from
   the origin (its double-precision builds).
4. **Items:** pick up, carry, drop, put into a car.
5. **Saving and loading** the world.
6. **Multiplayer with Godot's own system:** two players, the car, the items. This is the part that matters most,
   because RevaMP will build on the game's own multiplayer.
7. **Profiling:** Godot's profiler and monitors, so we can find what is slow in the real game later.
8. **Exporting:** a release build in GDScript and one in C#, to see exactly what a finished game ships.

## Track 2: modding a finished Godot game

All on the exported practice game, as if we didn't have its source:

1. **Getting code in:** an `override.cfg` autoload; a resource pack; Godot Mod Loader (self setup, script
   extensions, script hooks); a GDExtension.
2. **Changing behaviour:** hook a method of the game (before, after, instead) and change what it does.
3. **The C# build:** load our own .NET code into it and patch it with Harmony. Nobody offers a ready-made way to do
   this, so this is where we can lead.
4. **Joining the game's multiplayer from a mod:** send our own messages over the game's session; share an object a
   mod adds; check that both players have the same mods.
5. **Reading a finished game:** what recovery tools show of our own export, so we know what modders see and what a
   developer can hide.
6. **Linux:** the same on a native Linux export and under Proton.

## Track 3: our tools on Godot

1. **A bridge:** a mod that lets our test scripts drive the game (commands in, state out), like the Unity dev
   bridge.
2. **The test bench:** launch Godot games in their own copies with the same guards as now.
3. **The bug report bundle** as the first real RevaMP feature on Godot.
4. **The catalog and installer:** install a mod into the practice game from the catalog.

## Milestones

| | Done when |
| --- | --- |
| L1 | The practice game runs: a car on a road, items, save and load, two players over Godot's multiplayer |
| L2 | A mod gets into the exported GDScript build from outside and changes what a game method does |
| L2b | Our own loader puts a hook inside a method of a token build (before, after or instead), by rebuilding that script on the player's machine from the game's own tokens; no game code shipped |
| L3 | The same in the C# build, with our own loader and Harmony |
| L3b | The same C# loader for a Windows build, also under Proton: the shim as a proxy DLL next to the game |
| L4 | A mod shares its own object over the game's multiplayer session, and a mismatched mod is refused at join |
| L5 | The bug report bundle and a catalog install work on the practice game |
| L6 | A test script drives the practice game through the bridge on the test bench |

L1 and L2 come first. L2b and L3 are the two ways in for the real game (GDScript or C#); we prove both before the
release, because we won't know the game's language until then and won't get a loader from the developer.
The order of the rest can change once we know the language.

### Status

- **L1: done (2026-12-13).** The practice game is in [practice/](practice/): GDScript, Godot 4.8. Its scripted
  checks pass headless on the test bench, alone and with a host and a joiner. What we learned:
  [notes/godot-physics-and-multiplayer-traps.md](notes/godot-physics-and-multiplayer-traps.md).
- **L2: done (2026-12-13).** A mod with no loader gets into the exported release build through `override.cfg` and
  changes the car's physics method, with no game file changed (`practice/tools/l2check.py`). Godot Mod Loader can't
  set itself up on a release build, and its hooks need text scripts or its export plugin. Details:
  [notes/modding-an-exported-godot-game.md](notes/modding-an-exported-godot-game.md).
- **L2b: done (2026-12-13).** RevaMP's own loader rebuilds the game's scripts from their (compressed) binary
  tokens on the player's machine, adds hooks, and has the game load them: before, instead and after hooks, on a
  physics method and a static method, alone and with two players, all checks passing (`practice/tools/l2bcheck.py`).
  Details: [notes/hooks-on-a-token-build.md](notes/hooks-on-a-token-build.md).
- **L3: done (2026-12-13), Linux builds.** A native shim (`LD_PRELOAD`) gets our boot assembly into the exported C#
  game before the game's own code loads; it loads mods into the game's load context, and Harmony 2.4.3 patches an
  instance and a static method on .NET 10. .NET's own startup hooks don't run in Godot (tested). Check:
  `practice-cs/tools/l3check.py`. Details: [notes/modding-a-godot-csharp-game.md](notes/modding-a-godot-csharp-game.md).
  Windows and Proton need the shim as a proxy DLL (L3b).
- **L3b: done (2026-12-13), under Proton.** The shim as a proxy `avrt.dll` next to the Windows build's `.exe`: it
  passes avrt's 14 functions through and redirects the game's `GetProcAddress`. Same boot assembly and mods as on
  Linux; Harmony patches as before; no launch option needed under Proton, and no game file changes
  (`practice-cs/tools/l3bcheck.py`). Not yet tried on a real Windows machine.
- **L4: done (2026-12-13).** On top of the game's own multiplayer, with nothing in the game hooked: mods must match
  at join (Godot's join authentication; a joiner with another mod version is refused with the reason), and a mod
  shares its own objects (the beacon: shared by the joiner, recoloured by both, same place on both machines).
  `practice/tools/l4check.py`. Details: [notes/mod-multiplayer-on-godot.md](notes/mod-multiplayer-on-godot.md).
- **L5: done (2026-12-13).** RevaMP's bug report bundle on Godot: Ctrl+Insert and a note give one local zip with
  the log from the first line and every error with its script line (Godot's `Logger`), the input actions recorded
  before the bug, the physics bodies near the camera (car wheels included), the session, the mods and the world.
  The mod catalog with the "which game" field: an F8 browser installs and updates mods from GitHub release assets,
  checked against an approved list, with nine kinds of bad download refused. Nothing in the game is hooked for
  either. `practice/tools/l5check.py`. Details:
  [notes/bug-reports-and-catalog-on-godot.md](notes/bug-reports-and-catalog-on-godot.md).
- **L6: done (2026-12-14).** RevaMP's test bridge: `--revamp-bridge` opens a line-based command port on
  127.0.0.1 (no threads: polled each frame, each command a coroutine that may wait for frames). A test script walks,
  drives, saves and loads the release build with nothing but bridge commands, drives two players at once, and uses a
  mod's own command (`practice/tools/l6check.py`, client `practice/tools/bridge.py`). Its first run found a real bug
  in the practice game, now fixed: loading with the key while the car rolled left the car where it was. Details:
  [notes/test-bridge-on-godot.md](notes/test-bridge-on-godot.md).
- **Physics engines and own wheels: done (2026-12-14).** Every check (L1 to L6) passes on Jolt as on Godot
  Physics. The practice car can also run on wheels of the game's own in the style of Unity's WheelCollider (a game
  porting its Unity handling would write those), and every check passes with them on both engines too. The car's
  handling is the same on both engines; what the engine changes is contacts, settling and joints.
  `practice/tools/physicscheck.py`, `practice/tools/handling.py`. Details:
  [notes/physics-engines-and-own-wheels.md](notes/physics-engines-and-own-wheels.md).
- **Terrain on threads with levels of detail: done (2026-12-14).** Chunks are computed on worker threads and only
  turned into nodes on the main thread, within a budget; the mesh gets coarser with distance (1, 2, 4, 8 m), with
  skirts against cracks. Flying at 50 m/s, the terrain's worst frame went from 36 ms to about 4 ms, with the
  ground drawn three times as far (480 m). `practice/tools/terraincheck.py`; pictures with `--test=terrainshot`.
  Details: [notes/terrain-on-threads.md](notes/terrain-on-threads.md).
- **Far from the origin: done (2026-12-14).** In a normal (single-precision) build the practice game breaks down far
  out: 5000 km down the road the car moves in 0.5 m jumps and the player can't stand. A floating origin of the
  game's own fixes it, with two players on different origins agreeing on where everything is, mods' shared objects
  included; RevaMP's loader gives mods `world_of`, `local_of` and `origin_shifted`. A double-precision Godot, built
  from source, was checked too. `practice/tools/farcheck.py`. Details:
  [notes/far-from-the-origin.md](notes/far-from-the-origin.md).
- **Profiling: done (2026-12-15).** Godot's own profiler, headless: `practice/tools/profile_listen.gd` is the
  editor's side of the remote debugger, so a debug run on the bench sends its per-function script times, physics
  stages and renderer times to a file. A crowd test (2000 loose items along the road, run with `--fixed-fps` so a
  frame's wall time is its cost) found two real problems in the practice game and both are fixed: every item
  checked its state every physics frame (frames 2.9 ms → 0.43 ms standing in the release build), and every item
  made its own mesh and material, which stopped Godot's renderer from drawing them together (1719 → 257 draw
  calls driving through them). For release builds, where Godot's profiler doesn't exist, RevaMP's loader now
  records frame times for bug reports and times the game's methods by name (`--revamp-time=`); it ranks the same
  methods first. Jolt ran the crowd about a quarter faster than Godot Physics. Details:
  [notes/profiling-godot.md](notes/profiling-godot.md).
- **Exporting, and reading a finished game: done (2026-12-15).** What a GDScript and a C# export ship, every way
  Godot offers to export scripts (text, tokens, compressed tokens, embedded, encrypted with a template built with
  a key), and what can be read back: tokens give back every name, a C# build ships its whole .NET runtime and a
  `.pdb` with the build machine's paths. RevaMP's loader hooks the game in every variant, encrypted included,
  because it reads through the engine; it now deletes its rebuilt scripts when the game ends. Whether to hook an
  encrypted game is a question of permission, left open. `practice/tools/exportcheck.py`, `pckls.py`,
  `practice-cs/tools/asmlist`. Details: [notes/what-a-godot-game-ships.md](notes/what-a-godot-game-ships.md).
- **Track 2 step 6, Linux and Proton: done (2026-12-15).** The GDScript game's Windows build under Proton gets
  RevaMP's loader through `override.cfg` with a path relative to the game's folder (or the `Z:` path), not the Linux
  path; the relative path works everywhere. `practice/tools/protoncheck.py`. Details: "Windows builds under Proton"
  in [notes/modding-an-exported-godot-game.md](notes/modding-an-exported-godot-game.md).
- Track 1 and Track 2 are done on the practice games; Track 3's tools (bridge, bench, bug reports, catalog) are
  in place. What is left are the "Not checked" lists in the notes, and the real game.

### The next phase (from 2026-12-15)

The parts of a game like The Long Drive, built further on the practice game:

- **A car with an engine: done (2026-12-15).** Torque curve, automatic clutch, five gears and reverse, open
  differential, on the own wheels. 0 to 100 km/h in 13.7 s, 155 km/h, engine braking, hill starts; all checks on both
  physics engines, and L1, L2 and L2b pass with it. Godot's default linear damping is a hidden 2 kN of drag on a car.
  `practice/tools/drivetrain.py`. Details: [notes/a-car-with-an-engine.md](notes/a-car-with-an-engine.md).
- **100 km of streaming terrain and a moving origin: done, one item open (2026-12-15).** Flying 100 km at 300 m/s:
  48 shifts, ground always there, node and object counts flat. Two bugs fixed: an item placed somewhere new stayed
  frozen; items at rest far from the origin lost precision, so they now keep their world position in 64-bit. Cars
  far away park frozen, which halves the chunks kept. One item still comes back 6 cm off for a reason not found.
  `practice/tools/journey.py`. Details: [notes/a-long-journey.md](notes/a-long-journey.md).
- **Car and player sync under lag and loss: done (2026-12-15), headless on one machine.** Through a delaying,
  dropping proxy: as before, copies stand still in 18 % of frames at 30 ± 10 ms jitter and half of them on a bad
  connection. Shown 100 ms in the past between the owner's states, they never stand still and stay within 1 to 2 cm
  of the owner's path; 20 sends a second instead of every frame cuts the host's upload from 31 to 9 KB/s.
  `practice/tools/netsync.py`. Details: [notes/smoothing-other-players.md](notes/smoothing-other-players.md).
- **Saving a world of 10,000 items: done (2026-12-15).** Save version 2 (every item; version 1 still loads), JSON,
  binary or zstd (1.2 MB, 0.74 MB, 0.25 MB), on a worker thread, and loading nearest first within a time budget.
  Everything comes back exactly, even 5000 km out. Saving costs 33 ms of gathering on the main thread; loading
  costs about 28 µs an item. `practice/tools/saveload.py`. Details:
  [notes/saving-a-big-world.md](notes/saving-a-big-world.md).

### Day one (2026-12-19)

- **Tools for December 25: ready and rehearsed.** A first look at a finished game (`practice/tools/godotgame.py`)
  and GDRE Tools 2.7.4 and 2.8.0-beta.2, run on four exports of our own games (`practice/tools/recovercheck.py`):
  versions told apart from outside, every script's code back identical from tokens, the recovered project runs and
  passes its own checks, C# decompiled with its names, a pack patch that works. The plan for the day:
  [09-day-one.md](09-day-one.md). Details: [notes/day-one-tools.md](notes/day-one-tools.md).

## Where it runs

Editing and building can happen anywhere. The practice game's test runs go on the test bench, like every game
test now.
