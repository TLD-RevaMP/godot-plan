# Hand-over: learning Godot (2026-12-15)

Where the Godot learning work stands, what could come next, and how to try the practice games yourself.
The plan itself is [08-learning-godot.md](08-learning-godot.md). Every finding has a note in [notes/](notes/).

## Done

- **Tracks 1 to 3, milestones L1 to L6.** All are on the two practice games, and every check passes on Godot Physics
  and Jolt. They cover:
  - a car, items and two players (L1);
  - modding the exported game with and without a loader, RevaMP's own hook loader included (L2, L2b);
  - Harmony mods in a C# build, on Linux and under Proton (L3, L3b);
  - mods in multiplayer (L4), bug reports and the mod catalog (L5), and the test bridge (L6).

  On the way: physics engines and own wheels, terrain on threads, the floating origin, profiling, exporting, and
  Windows builds under Proton. Status and links are in the "Status" section of
  [08-learning-godot.md](08-learning-godot.md).
- **The next phase**, all four parts on the GDScript practice game:

  | Part | Note | Result |
  | --- | --- | --- |
  | A car with an engine, a clutch and gears | [a-car-with-an-engine.md](notes/a-car-with-an-engine.md) | Every check passes |
  | 100 km of streaming terrain with a moving origin | [a-long-journey.md](notes/a-long-journey.md) | Passes, but one item comes back 6 cm off |
  | Car and player sync under lag and loss | [smoothing-other-players.md](notes/smoothing-other-players.md) | Every check passes; one unexplained jump in one run |
  | Saving and loading 10,000 items | [saving-a-big-world.md](notes/saving-a-big-world.md) | Every check passes |

## Open, and what could come next

Each note ends with a "Not checked" list. The most useful items:

1. **Find what moves Item4 on the journey** (`practice/tools/journey.py`). Item4, the thin box, comes back 6 cm off.
   It isn't the origin shift; something moves it during the trip.
2. **Find the 8.7 m one-frame jump** seen once in `netsync.py` on the "bad" network. Repeat runs until it shows up
   again.
3. **Run L3 to L6 with the engine car on** (`physicscheck.py --wheels engine`).
4. **Items synced only when they change** (ON_CHANGE), instead of every send.
5. **Move the budgeted load's preparation to a worker thread.** Its first frame now takes 36 ms.
6. **Two players on two machines,** for the sync, the far origins and the drivetrain on the joiner's copy. This
   waits until two-machine tests are allowed again.
7. After that, the real game, as the plan's phases say ([05-phases.md](05-phases.md)).

## Trying the practice games yourself

You need [Godot 4.8](https://godotengine.org/download), the standard build. Everything below runs from a checkout
of this repository.

### The GDScript game

    godot --path practice                    # menu: play alone, host, join
    godot --path practice -- --single        # straight into the world
    godot --path practice -- --host          # host on port 27150
    godot --path practice -- --join=127.0.0.1

You can also open `practice/project.godot` in the Godot editor and press F5. That is the best way to look at the
scenes and scripts.

Keys:

| Key | Does |
| --- | --- |
| WASD | walk or drive |
| Mouse | look |
| E | get in or out of the car |
| F | pick up or drop |
| Space | jump or brake |
| F5 | save |
| F9 | load |
| Esc | free the mouse |

With the engine car, R and Q change gear by hand. With RevaMP's loader in an exported build:

- B puts down a beacon;
- Ctrl+Insert writes a bug report;
- F8 opens the mod browser.

**Turning on the next phase's features.** They are off by default, so the older checks run unchanged. To turn them
on, put a file named `override.cfg` next to `practice/project.godot`:

    [practice]

    car/wheels="own"
    car/drivetrain="engine"
    net/smoothing=true
    net/send_hz=20
    save/format="zstd"

    [physics]

    3d/physics_engine="Jolt Physics"

Delete the file to go back to the defaults. Don't commit it.

The settings:

- `car/wheels` and `car/drivetrain` give the engine car.
- `net/smoothing` and `net/send_hz` give smoothed copies of other players.
- `save/format` chooses JSON, binary or zstd saves.

To see the smoothing, start a host and a joiner on one machine, as shown above.

### The checks

Every check is a Python script that runs the game headless and prints one line per check. For example:

    python3 practice/tools/l1check.py --godot /path/to/godot
    python3 practice/tools/drivetrain.py --godot /path/to/godot
    python3 practice/tools/saveload.py --godot /path/to/godot

How to run each one is in [practice/README.md](practice/README.md). Some checks need more than Godot:

- The export-based checks (L2, L2b, L4 to L6) need Godot's Linux release export template.
- The C# game needs the .NET build of Godot and the .NET 10 SDK; see [practice-cs/README.md](practice-cs/README.md).

Some checks are heavy: the journey, the 10,000-item save, the profiling crowd. Run them while nothing else big is
running.
