# The test bridge on Godot (L6)

Godot 4.8 stable, the GDScript practice game's release build, RevaMP's loader (`practice/mods/revamp/bridge.gd`).
Checked 2026-12-14 on the test bench; `practice/tools/l6check.py` checks it from scratch, and `practice/tools/bridge.py`
is the client. Like RevaMP's Unity dev bridge, it lets a test script drive the game and read its state. Nothing in the
game's code is hooked for it, and its commands only use the engine, so it would work the same in another Godot game.

## How it works

- **Off unless asked.** `-- --revamp-bridge=PORT` turns it on (0: any free port); `--revamp-bridge-file=PATH` writes
  the port it got, so two games on one machine never collide.
- **127.0.0.1 only.** Anything that reaches the port can call any method in the game, so it never listens on the
  network.
- **A line in, a JSON line out**, as in Unity. Values go in Godot's own text format (`Vector3(1, 2, 3)`), read with an
  `Expression` that may only build values, not call anything. Replies give the value as JSON and as Godot text.
- **No threads.** The Unity bridge needs a listener thread and a queue onto Unity's main thread. Godot's `TCPServer`
  and `StreamPeerTCP` can be polled every frame instead, and each command runs on the main thread as a coroutine, so
  a command can wait for frames before it answers (`hold forward 4` answers when the key is let go). One
  connection's commands run one after another; another connection is answered meanwhile.
- **Input goes in as the player's would.** `press`, `release`, `tap` and `hold` send an `InputEventAction` through
  `Input.parse_input_event`: it reaches the game's input handlers (getting in the car with `use`) and sets the state
  that `Input.get_axis` reads (driving). `key` sends real key events (Ctrl+Insert, F8).

| Command | What |
| --- | --- |
| `ping`, `help`, `mods` | Game, Godot, RevaMP, frame, fps; the commands; the mods |
| `tree [path] [depth]` | Node names and classes |
| `get <node> <property>`, `set <node> <property> <value>` | Any property, also sub-properties (`position:x`) |
| `call <node> <method> [[args]]` | Any method; waits for it if it awaits |
| `press`, `release`, `tap`, `hold <action> <s>`, `key <name> [ctrl]` | Input |
| `frames <n>`, `wait <s>` | Answers after n physics frames, or s seconds of game time |
| `bodies`, `mp`, `log`, `errors`, `bug [note]` | The bug report's parts, on demand |
| `quit [code]` | Ends the game |
| A mod's own | `loader.add_bridge_command(name, callable)`; the beacon mod adds `beacon put/next/list` |

## Results

All 29 checks of `l6check.py` pass (run `l6-20261214-010223`):

| Check | Result |
| --- | --- |
| Alone, through the bridge only | Walks 4.99 m in `hold forward 1` (the player's 5 m/s); `frames 60` takes 1.00 s; gets in the car with `tap use`; drives 55.6 m in 4 s; brakes to 0.1 m/s; saves with the save key; drives 32 m on; loads with the load key, and the car is back within 0.01 m |
| Bad commands | Unknown command, missing node, missing method, a value that doesn't parse, arguments that aren't a list, an unknown action: each answers with the reason, and the game carries on |
| Two connections | One waits 1.5 s, the other answers meanwhile (10 ms) |
| Two players, a bridge each | The joiner's `beacon put #2060ff` (the mod's own command) puts one down; the host sees it, blue, the joiner's. The joiner walks; the host sees it in the same place (0.000 m) |
| Who can reach it | Not on the machine's network address; not at all without `--revamp-bridge`; the game's own L1 checks pass with it in |

## The first bug it found

The first run failed one check: **loading with the load key while the car was rolling left the car where it was**,
though the game said "Loaded". The bridge then took it apart in a few commands:

- Loading through `call /root/Main load_game [...]` worked, rolling or not.
- Loading with the key worked when the car stood still.
- Loading with the key while the car rolled didn't.

The game's own L1 test only ever loaded with the car parked, so it never saw this. `place()` set the rigid body's
transform from outside the physics step, and with the car moving, the physics server's next step put it back.
Godot's documentation says to change a rigid body's state in `_integrate_forces`. `place()` now also sets it there,
once, on the next step (`scripts/car.gd`, `scripts/item.gd`). With that, the same key load brings the car back. That
is the kind of bug this bridge is for: one a player hits, between two systems, that no scripted test inside the game
had looked for.

## Next to the Unity bridge

The Unity bridge has hundreds of game-specific commands (multiplayer, vehicles, VR, terrain, replays). This one has
the general ones a Godot game gets for free from the engine (`get`, `set`, `call` on any node), and mods add the rest
the way the beacon does. What a test needs from a real game's code, its node paths and methods, has to be learnt per
game: `tree` and `get` are how.

## Traps

- **A key the game reads in `_unhandled_input` needs an event, not `Input.action_press`.** `action_press` only sets
  the state that `Input.is_action_pressed` reads; handlers never hear of it. The bridge sends an `InputEventAction`,
  which does both.
- **A test that times a command should time the reply, not the request.** Commands answer when they're done, so
  `hold` and `frames` are their own clocks.
