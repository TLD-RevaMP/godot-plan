# The practice game

A small Godot 4 game of our own for learning Godot (see [../08-learning-godot.md](../08-learning-godot.md)): a car on
a road through hills, items to carry, saving and loading, and two or more players over Godot's own multiplayer. All
code and shapes are ours. Nothing here comes from The Long Drive.

It is GDScript only, so it runs with the standard Godot download. A C# version comes with milestone L3.

![The car on the road in the practice game](docs/l1-screenshot.png)

## Running it

You need [Godot 4.8](https://godotengine.org/download) (the standard build).

    godot --path practice                          # a menu: play alone, host, join
    godot --path practice -- --single              # straight into the world
    godot --path practice -- --host                # host on port 27150
    godot --path practice -- --join=192.0.2.10     # join a host

Keys: **WASD** walk or drive, **mouse** look, **E** get in or out of the car, **F** pick up or drop what you look
at, **Space** jump or brake, **F5** save, **F9** load (host only), **Esc** frees the mouse.

## What is in it

| File | What it does |
| --- | --- |
| `scripts/game.gd` | Autoload `Game`: command line, input actions |
| `scripts/main.gd` | The world, starting alone, hosting or joining, the host's say over who drives and carries what, saving and loading |
| `scripts/terrain.gd` | Ground from the seed in 64 m chunks around the players and the car, with the road along x = 0 |
| `scripts/car.gd` | The car (`VehicleBody3D`), simulated by whoever drives it |
| `scripts/item.gd` | Crates, canisters and tyres, simulated by whoever holds them, otherwise by the host |
| `scripts/player.gd` | Walking, looking, carrying, getting in and out, safe teleports |
| `scripts/test_runner.gd` | The scripted L1 checks |
| `tools/l1check.py` | Runs the checks headless: alone, then a host and a joiner together |

### How multiplayer works here

- The host runs the world. Each player moves their own body and sends its position.
- The car and the items have one **holder** each. The host decides who: a player asks (`request_take`), the host
  answers everyone (`set_holder`). The holder simulates the thing and sends its position through a
  `MultiplayerSynchronizer`; everyone else shows a frozen copy. When the holder lets go, it sends where the thing
  is and how fast it moves, and the host carries on from there.
- This is the same idea as RevaMP's ownership on the Unity game, built from Godot's own pieces.

## The checks

    python3 practice/tools/l1check.py --godot /path/to/godot

runs every check headless and prints one line per check:

- **alone:** the player stands on the ground; the car rests on the road, drives, stays upright, turns and stops;
  getting in and out; looking at an item, picking it up, carrying it, dropping it on the ground; saving, moving
  everything, loading it back.
- **together:** a host and a joiner on one machine. The joiner walks, drives the car and carries an item; the host
  carries one too. Both machines must agree where everything is, a held item can't be taken by another player, and
  both build the same ground.

`--only shot` takes one picture with the real renderer (it needs a display).

## Mods (milestone L2)

`mods/` holds mods for the *exported* game, for practice in modding a finished Godot game from outside:

- `mods/tinymod`: no loader. An `override.cfg` autoload that swaps the car's script for one with twice the engine
  force. `python3 practice/tools/l2check.py` exports the game, runs it without and with the mod, and checks the
  difference. It needs Godot's Linux release export template.
- `mods/savenote`: a [Godot Mod Loader](https://github.com/GodotModding/godot-mod-loader) mod with a hook on
  `Main.save_game`. It only works in a build with Mod Loader built in and text scripts; see the notes.

- `mods/revamp`: RevaMP's own loader (milestone L2b). It rebuilds the game's scripts from their binary tokens on
  this machine, adds the hooks its mods ask for (before, instead, after) and has the game load them.
  `mods/revamp/mods/hookdemo` hooks five methods. `python3 practice/tools/l2bcheck.py` exports the game and checks
  it: every script rebuilt, each hook kind, and two hooked players.

- `mods/revamp/mods/beacon`: a mod with a shared object (milestone L4): a coloured beacon every player sees. B puts
  one down, N recolours the nearest. `python3 practice/tools/l4check.py` checks the join check (matching and
  mismatched mods) and the beacon with a host and a joiner.

- `mods/revamp/bugreport.gd` and `mods/revamp/catalog.gd` (milestone L5): Ctrl+Insert writes a bug report bundle
  into `revamp/bugs/`; F8 opens a mod browser that installs mods from a catalog, checked against
  `revamp/approved.txt`. `mods/revamp/mods/worldnow` adds the world to bug reports. `python3 practice/tools/l5check.py`
  checks both with the test driver in `mods/l5test` and a local catalog server (`--no-online` skips the check
  against RevaMP's real catalog on GitHub).

- `mods/revamp/bridge.gd` (milestone L6): the test bridge. Start the game with `-- --revamp-bridge=0
  --revamp-bridge-file=port.txt`, then `python3 practice/tools/bridge.py $(cat port.txt) help`.
  `python3 practice/tools/l6check.py` drives the game alone and with two players through it.

- `scripts/wheel.gd`: car wheels of the game's own, in the style of Unity's WheelCollider, used when the project
  setting `practice/car/wheels` is `"own"` (otherwise Godot's VehicleWheel3D). `python3 practice/tools/physicscheck.py
  --physics jolt --wheels own` runs every check on a copy built with Jolt and those wheels;
  `python3 practice/tools/handling.py` measures the car in all four combinations (`-- --test=handling`).

- `scripts/terrain.gd`: the ground, built on worker threads with levels of detail. `python3
  practice/tools/terraincheck.py` flies a probe along the road and jumps it 5 km (`-- --test=terrain`); `-- --single
  --test=terrainshot --results=PATH` (with a display) takes three pictures of the ground.

- The floating origin (`Main.shift`, setting `practice/world/floating_origin`): `python3 practice/tools/farcheck.py`
  measures the game from 20 m to 5000 km down the road (`-- --test=far`); `--origin off` without it.
  `physicscheck.py --template PATH` runs the checks on a custom export template (a double-precision build, with
  `GODOT` set to the matching editor).

- Profiling: `python3 practice/tools/profile.py --crowd 2000` runs the crowd test (`-- --test=crowd --crowd=N`,
  with `--fixed-fps 60`) with Godot's own profiler through `tools/profile_listen.gd` (the editor's side of the
  remote debugger), as a plain debug run and as a release export; `--display CMD` draws it and adds the renderer's
  profiler. RevaMP's loader times game methods in a release build (`mods/revamp/perf.gd`,
  `-- --revamp-time=...`): `python3 practice/tools/perfcheck.py`.

- Exports: `python3 practice/tools/exportcheck.py` exports the game each way Godot offers (text, tokens, compressed
  tokens, embedded, encrypted with `--enc-template` and `--key-file`) and runs RevaMP's loader on each;
  `python3 practice/tools/pckls.py GAME.pck` lists a pack. For the C# game,
  `dotnet run --project practice-cs/tools/asmlist -- Game.dll Game.pdb` lists what its assembly shows.
- Day one: `python3 practice/tools/godotgame.py GAME_FOLDER` is a first look at any finished Godot 4 game (engine
  version, GDScript or C#, tokens or text, encryption, autoloads, settings, plugins), reading files only.
  `python3 practice/tools/recovercheck.py --gdre GDRE --game EXPORT --source practice [--run] [--patch] [--cs]`
  recovers one of our exports with GDRE Tools and checks what comes back (see `notes/day-one-tools.md`).

- A car with an engine (`scripts/drivetrain.gd`: torque curve, automatic clutch, five gears and reverse, open
  differential; settings `practice/car/wheels="own"` and `practice/car/drivetrain="engine"`, or `--wheels engine` in
  the tools): `python3 practice/tools/drivetrain.py` (`-- --test=drivetrain`). R and Q change gear by hand.
- A long journey: `python3 practice/tools/journey.py [--km 100 --speed 300]` flies the player down the road with the
  terrain streaming and the origin moving all the way, then uses the car and an item out there and jumps back
  (`-- --test=journey`). The car parks frozen further than `practice/world/park_far` from the origin.
- Other machines' copies under lag and loss: `python3 practice/tools/netsync.py` runs a host and a joiner through a
  delaying, dropping UDP proxy and compares each copy with its owner (`-- --test=netsync`). Settings
  `practice/net/smoothing`, `practice/net/delay_ms`, `practice/net/send_hz` (`scripts/net_smooth.gd`).
- Saving a big world: `python3 practice/tools/saveload.py [--items 10000]` (`-- --test=saveload --crowd=N`). Saves
  are version 2 (every item with its kind and whether it rests; version 1 still loads), as JSON, binary or zstd
  (`practice/save/format`), on the main thread or a worker (`Main.save_game_in_background`); loads all at once or
  nearest first within a time budget (`practice/save/load_budget_usec`).

What we found: [../notes/modding-an-exported-godot-game.md](../notes/modding-an-exported-godot-game.md) and
[../notes/hooks-on-a-token-build.md](../notes/hooks-on-a-token-build.md) and
[../notes/mod-multiplayer-on-godot.md](../notes/mod-multiplayer-on-godot.md) and
[../notes/bug-reports-and-catalog-on-godot.md](../notes/bug-reports-and-catalog-on-godot.md) and
[../notes/test-bridge-on-godot.md](../notes/test-bridge-on-godot.md) and
[../notes/physics-engines-and-own-wheels.md](../notes/physics-engines-and-own-wheels.md) and
[../notes/terrain-on-threads.md](../notes/terrain-on-threads.md) and
[../notes/far-from-the-origin.md](../notes/far-from-the-origin.md) and
[../notes/profiling-godot.md](../notes/profiling-godot.md) and
[../notes/what-a-godot-game-ships.md](../notes/what-a-godot-game-ships.md) and
[../notes/a-car-with-an-engine.md](../notes/a-car-with-an-engine.md) and
[../notes/a-long-journey.md](../notes/a-long-journey.md) and
[../notes/smoothing-other-players.md](../notes/smoothing-other-players.md) and
[../notes/saving-a-big-world.md](../notes/saving-a-big-world.md).
