# Profiling a Godot game

Godot 4.8 stable, the GDScript practice game, headless and drawn, on the test bench and a second machine. Checked
2026-12-15. Track 1 step 7 in [08-learning-godot.md](../08-learning-godot.md): how to find what is slow, in our
own builds and later in The Long Drive's, which will be a release build without Godot's editor or debugger.

## What Godot offers

- **The editor's profiler** (Debugger > Profiler, Visual Profiler, Monitors). The running game sends its data to the
  editor over the remote debugger: per frame, the frame's process and physics times, the time of every script
  function, the physics server's stages, and the renderer's CPU and GPU time per stage. **Only debug builds have the
  debugger**: a release template refuses `--remote-debug` ("compiled without debug", `main/main.cpp`).
- **The `Performance` monitors**, in every build: frames per second, process and physics time, object and node
  counts, physics bodies, draw calls, memory; and custom monitors (`Performance.add_custom_monitor`).
  **`TIME_PROCESS` and `TIME_PHYSICS_PROCESS` are the longest of the last second, not the last frame**: the main
  loop keeps the maximum and hands it over once a second (`main/main.cpp`, `Main::iteration`).
- **Native profilers** in a custom build: Godot 4.8's build has `profiler=tracy|perfetto|instruments` (its
  `SConstruct`), with zones already placed in the main loop. Not tried here.
- `--print-fps`, `--gpu-profile`, and `--fixed-fps` (see below).

## Godot's profiler without the editor

The practice checks run headless on the bench, with no editor to look at. `practice/tools/profile_listen.gd` is the
editor's side of the remote debugger, as a small headless Godot script: the game connects to it
(`--remote-debug tcp://127.0.0.1:PORT`), it turns the profilers on, collects what comes and writes it to JSON.
`practice/tools/profile.py` runs a test that way and prints the tables below.

The protocol, read from Godot's source (`core/debugger/remote_debugger*.cpp`, `servers/debugger/servers_debugger.cpp`):
every message is a 32-bit length and a Variant (`var_to_bytes`): `[message, thread id, data]`.
`"profiler:servers" [true, [max functions per frame, native calls]]` turns on the profiler the editor's Profiler
tab shows; frames then come as `"servers:profile_frame"`, function names once each as
`"servers:function_signature"`, and the monitors once a second as `"performance:profile_frame"`.
`"profiler:visual" [true]` adds the renderer's stages (`"visual:profile_frame"`).

## The crowd test

`-- --test=crowd --crowd=N` scatters N items (crates, canisters, tyres) along 1.5 km of road, as The Long Drive's
world is full of loose things, then the player stands for 5 s and drives 20 s through them. It runs with
**`--fixed-fps 60`**: every frame advances the game by exactly one physics step and the next frame starts at once,
so a frame's wall time is what it costs, in any build, with or without a profiler, and the game does the same
work every run. The test prints `@@phase NAME FRAME` lines; the listener splits the profile at them.

### What it found

2000 items, Godot Physics, on a second machine with many cores, so the game's main thread has a core of its own.
The test bench gave the same picture with two to six times the numbers (release build standing: 6.4 to 12.1 ms
before, 2.0 to 2.8 ms after), but its 4 cores were shared with other sessions' games (load averages of 5 to 14
during the runs), so its numbers aren't used below. Godot's profiler, standing (ms per frame):

| | Before | After |
| --- | --- | --- |
| frame | 5.23 | 0.52 |
| physics (scripts' `_physics_process` and the physics step) | 5.14 | 0.46 |
| `Item._physics_process`, self (2006 calls a frame before; 51 after) | 1.34 | 0.009 |
| `Main.online`, self (2008 calls) | 0.64 | none |
| `Terrain.has_ground`, self (2008 calls) | 0.38 | none |
| `Terrain.chunk_of`, self (2010 calls) | 0.20 | 0.007 |
| the physics engine's own stages | 0.44 | 0.31 |

**Every item asked every physics frame whether it should simulate**: am I online, am I the authority, does the
ground under me have collision, then set `freeze` and its collision layer, even lying still. Four GDScript calls
per item per frame, 8000 calls a frame for 2000 items: about 2.5 ms of the release build's 2.9 ms frame (see below).
The physics engine itself was never the problem.

**The fix** (practice/scripts/item.gd, main.gd, terrain.gd): an item works its state out when something that
decides it changes, not every frame. The terrain says when a chunk gets or loses collision (`ground_changed`);
Main keeps the items by chunk and tells those in it; the host's word on who holds an item, going online, and the
body waking up or falling asleep (`sleeping_state_changed`) do the rest. Only an item that moves and is simulated
here keeps a physics callback, to notice when it rolls onto another chunk. It is the same lesson as RevaMP's
Unity work on big worlds: a loop over every object every frame is what makes a full world slow.

**Frame times without a profiler** (the test's own, ms, three runs each, before and after alternating):

| | Release build, before | Release build, after | Debug run, before | Debug run, after |
| --- | --- | --- | --- | --- |
| standing, mean | 2.88 to 2.95 | 0.41 to 0.45 | 3.16 to 3.48 | 0.44 to 0.49 |
| standing, 99th percentile | 4.6 to 5.7 | 0.8 to 1.5 | 4.7 to 7.6 | 0.5 to 1.0 |
| driving, mean | 3.08 to 3.16 | 0.67 to 0.68 | 3.27 to 3.88 | 0.69 to 0.77 |
| driving, 99th percentile | 5.0 to 6.5 | 1.8 to 2.2 | 5.3 to 6.2 | 1.6 to 1.9 |

Every run passed its checks. Spawning the 2000 items got a little slower (95 to 115 ms in all), because each item
now files itself under its chunk.

- **The profiler costs what it measures**: the profiled run before the fix took 5.2 ms a frame against 3.2 to
  3.5 ms for the same debug run without it, about 0.3 µs for each of the 6000 extra calls; after the fix, with few
  calls, 0.52 against 0.44 to 0.49 ms. Read its numbers as where the time goes, not as how long a frame takes.
- **A debug run is barely slower than the release build here** (3.2 to 3.5 against 2.9 ms before; the same after):
  the GDScript is the same, and a debug build mainly adds checks around it.

## RevaMP's profiling in a release build

The Long Drive will be a release build: no debugger, so none of Godot's profiler. What RevaMP can do there, in
`mods/revamp/perf.gd`:

- **Frame times of its own**, the last minute of them, from the start: the bridge's `perf` command and every bug
  report (`perf.json`: frame times, the slowest frames and how long before the report, the monitors). A player's
  "it stutters" report then carries the numbers.
- **Timing game methods** named at start: `-- --revamp-time=res://scripts/item.gd::_physics_process,...`, or a mod's
  `loader.time_method(path, method)`, or `--revamp-time=all`. The loader already rebuilds the game's scripts from
  their tokens to hook methods (L2b); a timed method gets a wrapper that reads the clock before and after and
  calls the game's method directly. Methods that await (the time would include the wait) and methods with an
  annotation like `@rpc` (the annotation would stay on the renamed method) are left alone and listed.

`practice/tools/perfcheck.py` runs the crowd test on the exported release build with the loader timing nothing,
`Item._physics_process`, or everything. On the version before the fix (2000 items, ms per frame):

| | Timing nothing | Timing `Item._physics_process` | Timing all 139 methods |
| --- | --- | --- | --- |
| standing, mean | 2.88 | 4.23 | 7.42 |
| driving, mean | 3.33 | 4.38 | 7.84 |

The flat profile (`all`) puts the same methods first as Godot's profiler: `Item._physics_process`,
`Terrain.has_ground`, `Main.online`, `Terrain.chunk_of`, and the terrain's worker-thread jobs. Its times include
the methods each one calls, like the profiler's "total" column, and they include the timing itself: about
0.7 µs per timed call (two clock reads, a call, and a lock, because worker threads call timed methods too). Timing
one method that runs 2000 times a frame adds 1.4 ms; timing everything more than doubles the frame. So: time
everything to find where to look, then time a few methods to measure them.

After the fix, the flat profile's top is the terrain's jobs on worker threads (1.1 ms a frame, off the main thread),
then `Terrain._update` (0.11 ms) and the items that are awake (0.12 ms): nothing left worth chasing in this test.

## Drawing

`profile.py --display "gamescope --backend headless -W 1280 -H 720 --"` runs the crowd test drawn, at 1280 × 720,
with the renderer's own profiler on (CPU and GPU time per stage) and the draw calls counted.

Every item used to make its own mesh, material and collision shape in `_ready`. Now the items of a kind share one
of each (`Item._look`). 2000 items, two runs each (the renderer's time per drawn frame; draw calls at the end of the
drive, deep in the crowd):

| | Own mesh and material per item | Shared per kind |
| --- | --- | --- |
| standing: draw calls / renderer CPU / GPU | 179 / 0.40 to 0.48 ms / 0.36 to 0.56 ms | 179 / 0.30 to 0.44 ms / 0.38 to 0.63 ms |
| driving: draw calls | 1719 | 257 |
| driving: renderer CPU | 2.19 to 2.27 ms | 0.65 to 0.80 ms |
| driving: renderer GPU | 0.55 to 0.58 ms | 0.44 to 0.68 ms |
| spawning 2000 items | 164 to 181 ms | 75 to 80 ms |

Standing, few items are in view and nothing changes. In the crowd, **Godot's renderer draws identical things
together**: its Forward+ render list puts surfaces with the same mesh and material next to each other and draws a
run of them as one instanced draw (`render_forward_clustered.cpp`: "this element is the same as the previous one,
count repeats to draw it using instancing"; not for MultiMeshes or skinned meshes). Two items that look the same
but each made their own `StandardMaterial3D` are two different materials to it. Sharing cut the draw calls by
almost seven times and the renderer's CPU time by about three. The GPU time barely moved: on this machine the GPU's
largest stage is the sun's shadows.

The test bench, with other sessions' games on its CPU and GPU, shows the same: 1719 against 257 draw calls, the
renderer's CPU time driving 4.5 against 1.6 ms, spawning 502 against 186 ms (one run each).

The first drawn run, with 300 items standing, showed the same draw calls both ways, and we nearly wrote down that
Godot doesn't merge separate meshes: the scene had too few items in view to show it.

## Physics engines and precision under load

The crowd test's release build on Godot Physics and on Jolt (`--physics`), 2000 items, two runs each, ms per frame:

| | Godot Physics | Jolt |
| --- | --- | --- |
| standing, mean | 0.46 to 0.49 | 0.37 to 0.39 |
| driving, mean | 0.73 to 0.76 | 0.55 to 0.57 |
| driving, 99th percentile | 1.7 to 2.0 | 2.1 |
| items still moving at the end / asleep | 188 to 190 / 271 to 273 | 67 to 105 / 355 to 356 |

Jolt is about a quarter faster here and puts items to sleep sooner. **Jolt doesn't fill in the physics monitors**:
`PHYSICS_3D_ACTIVE_OBJECTS`, `PHYSICS_3D_COLLISION_PAIRS` and `PHYSICS_3D_ISLAND_COUNT` are always 0 on it
(`JoltPhysicsServer3D::get_process_info` returns 0). Godot's profiler does show Jolt's own stages (FindCollisions,
FinalizeIslands, SolveVelocityConstraints and so on) instead of Godot Physics' ones.

**What double precision costs** ([far-from-the-origin.md](far-from-the-origin.md) left this open): the crowd test's
release build on two Linux templates built from the same source, with the same compiler and the same options
(headless, see that note), one with `precision=double`; three runs each, alternating, ms per frame:

| | Single precision | Double precision |
| --- | --- | --- |
| standing, mean | 0.44 to 0.45 | 0.45 to 0.46 |
| driving, mean | 0.67 to 0.68 | 0.67 to 0.72 |
| driving, 99th percentile | 1.4 to 1.7 | 1.7 to 1.8 |

No difference beyond what runs differ by among themselves, for the CPU's side of a frame (scripts, physics). A
first comparison on the test bench, the official template against our double build, showed the same, but
compared two different builds; this one changes precision alone. Drawing wasn't measured (the double build is
headless) and memory wasn't either.

## What it means for RevaMP on Godot

- **The Long Drive's Godot version will be a release build**: no Godot profiler, no remote debugger. What we will
  have is what RevaMP brings: frame times from the start in every bug report and on the bridge, and timing of the
  game's own methods by name through the loader, which the crowd test shows finds the same hot spots as Godot's
  profiler. For a C# game the loader's GDScript timing doesn't apply; .NET's own tools would (not tried).
- **The two things that cost most here are the classic ones**, and the first places to look in the real game and in
  our own mods: script work on every object every frame (the practice game's items, the Unity game's big-world
  loops), and objects that each make their own mesh or material (no instanced drawing). RevaMP's Godot mods
  should work on events and share resources from the start.
- **Profile with something like the real world in it.** 300 items standing hid both problems; 2000 items and a
  drive through them showed them.
- **Measure on a machine of its own.** The bench's numbers swung by up to two times between runs with other sessions' games on
  it; the order of things held, the sizes didn't.

## Not checked

- Profiling a C# game (.NET's own tools, `dotnet-trace` and the like) and Godot's native profilers (Tracy,
  Perfetto: custom builds).
- Memory: what leaks or grows over a long drive (the monitors have the numbers; no test looks at them yet).
- A host with several players and many shared objects: multiplayer's own cost per object.
- Windows, and the GPU side of a real scene (the practice world is simple; the GPU did little).

## Traps

- **`Performance.TIME_PROCESS` is a maximum over the last second**, updated once a second, though the class
  reference calls it the "time it took to complete one frame". A per-frame graph of it shows steps, not frames.
  Measure frames yourself (RevaMP's `perf.gd` does).
- **Messages to the game must carry its main thread's id** (`[message, thread id, data]`), or the game drops them
  (`Condition "cmd.size() != 3"`, then nothing). The main thread is 1 in Godot 4.
- **A profiler that waits for the game's first monitor message starts a second late**, and under `--fixed-fps`
  a second is a thousand frames. Turn it on as soon as the game connects.
- **The debugger's last frames are lost if the game quits at once**: give it a moment of real time (a few frames
  with a short sleep). Spinning frames instead runs the game's own clock on by minutes under `--fixed-fps`, and a
  test's time limit in game time fires.
- **The script profiler counts worker threads into the frame.** The terrain's jobs run on `WorkerThreadPool`, and
  their functions show up in the frame they finished in: the "script time" of a frame can be longer than the frame.
  Per frame, compare main-thread functions only.
- **The visual profiler's numbers are times since the frame began**, not the stage's own time: a stage takes until
  the next one starts.
- **Under gamescope's headless backend, vsync can't be turned off** (`--disable-vsync` falls back to vsync): drawn
  frames wait to 16.7 ms. Use the renderer's own CPU and GPU times there, not wall time.
- **A timing wrapper runs on whatever thread calls the method**: the terrain's `_height` runs on worker threads.
  The counters need a lock.
- **`pkill -f PATTERN` in a shell whose own command line holds PATTERN kills that shell.**

## Sources

- Godot source 4.8-stable: `main/main.cpp` (the main loop's timing, `--remote-debug` in release builds,
  `--fixed-fps`, `--disable-vsync`), `core/debugger/remote_debugger.cpp` and `remote_debugger_peer.cpp` (the
  protocol), `servers/debugger/servers_debugger.cpp` (the profiler's frames), `SConstruct` (`profiler=`).
- Godot documentation, "The profiler": <https://docs.godotengine.org/en/4.6/tutorials/scripting/debug/the_profiler.html>
- Godot class reference, `Performance`: <https://docs.godotengine.org/en/4.6/classes/class_performance.html>
