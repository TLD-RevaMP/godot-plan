# Bug reports and the mod catalog on Godot (L5)

Godot 4.8 stable, the GDScript practice game's release build, RevaMP's loader (`practice/mods/revamp`). Checked
2026-12-13 on the test bench; `practice/tools/l5check.py` checks it from scratch. Both parts use only the engine, so
they would work the same in any Godot game: nothing in the game's code is hooked for them.

## The bug report bundle

`bugreport.gd`. **Ctrl+Insert** opens a note box (Enter saves, Escape cancels), as in RevaMP for the Unity beta;
mods and tests call `loader.bug_report(note)`. The bundle is a zip in `bugs/` next to the loader. It is never sent to
other players.

| File | What | How Godot gives it |
| --- | --- | --- |
| `REPORT.md` | The note, game and version, Godot, RevaMP, system, role, scene, camera position, mods | `ProjectSettings`, `Engine.get_version_info()` |
| `mods.json` | Every mod with version and file hash, the scripts the loader rebuilt, the loader's own errors | The loader |
| `log.txt` | The newest 400 log lines, from the very start | A `Logger` (`OS.add_logger`), added in the loader's `_init` |
| `errors.json` | The newest 200 errors and warnings, each with its script stack (file, line, function) | The same `Logger`'s `_log_error`, with its script backtraces |
| `inputs.json` | Every input action's changes, by physics frame, and the camera's position once a second | `InputMap.get_actions()` and `Input.get_action_strength()`, polled each physics frame |
| `bodies.json` | The physics bodies within 15 m of the camera: class, script, position, velocity, sleeping, freeze mode, layers, shapes, contacts; for a car its engine force, brake, steering and every wheel's rpm, skid and contact | `PhysicsBody3D`, `RigidBody3D`, `CharacterBody3D`, `VehicleBody3D`, `VehicleWheel3D` |
| `mp.json` | The session (host or joiner, peers), refused joiners, RevaMP's shared objects with owner and state | `MultiplayerAPI` and the loader's `mp.gd` |
| `screenshot.png` | What the player sees (not in a headless run) | The viewport's texture |
| Mods' own files | `world/now.json`: the world saved through the game's own save code at report time | `loader.add_report_part(name, callable)` |

What carries over from the Unity bundle: one key, a note, one local zip the player hands over, the world, the car's
physics state, and the actions recorded before the bug. What is easier on Godot:

- **The log is ours from the first line.** Godot 4.5 and later let a script add its own `Logger`. The loader adds one
  in `_init`, before any other autoload or the main scene, so the bundle has the game's whole log and every error
  with its script and line, without reading the log file (which two copies of a game would share).
- **A script's error needs call stacks on.** `_log_error`'s own file and line are where the engine raised the error:
  for a script's `push_error` that is Godot's C++ (`core/variant/variant_utility.cpp`). The script's file and line
  are in the backtraces passed with it, and a release build only keeps those with the project setting
  `debug/settings/gdscript/always_track_call_stacks` on. `override.cfg` can turn it on from outside, in the same file
  that adds the loader: with it, the test error reads `l5_test.gd:53 _bug`; without it, the stack is empty (both
  checked). What it costs a busy game is not measured yet.
- **The recorder needs no game code.** Every game's controls are input actions, and the loader polls all of them.
  Polling `Input` also sees actions a script presses (`Input.action_press`), which `_input` would miss.
- **The physics state is the engine's own classes**, so the Unity bundle's `car.json` becomes a generic
  `bodies.json` that covers cars, items and players alike.

**Privacy.** Every text file has the game's folder, the user-data folder and the home folder replaced by `<game>`,
`<user-data>` and `<home>`, and the user name by `<user>`. The world is in the bundle, so it still isn't for posting in
public. A joiner's bundle has no world (`world/now.json` is the host's).

## Installing mods from the catalog

`catalog.gd`. The same catalog format as RevaMP's Unity browser (format 1), with the "which game" field from
decision 4: a mod's `"game"`, where none means the Unity beta. This loader offers only its own game's mods, and
counts the rest. Trust works as in the Unity browser:

- **The catalog only says what exists.** What may be installed is `approved.txt`, shipped with RevaMP: one line
  `<sha256> <id> <version>` per approved download. The catalog's hash must be approved for that id and version.
- **Downloads only from GitHub release assets** (`https://github.com/<owner>/<repo>/releases/download/<tag>/<file>`).
  Godot's `HTTPRequest` follows GitHub's redirect to its download host. A test can also allow a local address with
  `--revamp-catalog-test=`.
- **The download must match:** the catalog's size (`HTTPRequest.body_size_limit` stops a longer one while it
  downloads) and its SHA-256 (`HashingContext`).
- **Every file is checked before anything is written:** a safe path inside `<id>/`, an allowed file type (`.gd`,
  `.json`, `.txt`, `.md`, `.cfg`, `.png`, `.ogg`, `.wav`), and 8 MB at most unpacked. Godot's `ZIPReader` can't say
  how big a file is before it unpacks it, so the loader reads the sizes from the zip's own central directory first.
  The mod's `const VERSION` must say the catalog's version.
- **Installing is a swap:** the files go to a hidden `.<id>.new` folder, the old version moves to `.<id>.old`, the
  new folder takes its place, and the old one is removed. A refused or failed install leaves the old version as it
  was. The mod loads at the next start, because the loader rebuilds hooked scripts at start.

**F8** opens a small browser: one row per mod with Install, Update or Installed, greyed out with the reason as a
tooltip when it can't be installed.

A Godot mod is a folder of scripts, not one DLL, so the catalog's hash is the hash of the download itself (the Unity
catalog hashes the DLL inside the zip). Mod ids are lower case with dots, like the Unity catalog's.

## Results

All 54 checks of `l5check.py` pass (2026-12-13, run `l5-20261213-235032`); the runs logged no errors but the test's
own.

| Check | Result |
| --- | --- |
| Ctrl+Insert, a note, Enter | The note box opens; one bundle is written in 5 ms; Escape closes the box without a report |
| The bundle | REPORT.md (note, game, Godot, RevaMP, role), mods with hashes, the log from the loader's first line, the error with its script line, `forward` held for 52 physics frames, the camera once a second, the car 3.3 m away with its four wheels, the player, the session, the world saved at report time |
| Privacy | No file has the home folder or the user name |
| The browser (F8) | Lists only this game's 10 entries (2 for other games counted; one with a non-GitHub address dropped); greys out the unapproved and oversized ones; beacon's Install button installs it |
| Nine bad entries | Each refused for its own reason: not approved, hash differs, a `../` path, a file outside the mod's folder, a `.so` file, a version that doesn't match, a zip bomb (9 MB of zeros in 9 KB), too big in the catalog, longer than the catalog says |
| After them | Nothing written outside the mods folder, no half-installed folders |
| Updating | Beacon 0.1.0 loads at the next start; the browser offers an update; a broken update is refused and 0.1.0 stays whole; 0.2.0 installs, loads at the next start, and its files are the download's |
| RevaMP's real catalog | Reads; all 14 entries counted as the Unity beta's, none offered; its first release asset (76 KB) downloads over HTTPS through GitHub's redirect in about 0.3 s, with the catalog's size and the catalog's hash for the DLL inside |

## Not tested yet

- A joiner's bundle, and the screenshot (both runs were headless).
- A real GitHub release of a Godot mod: no release is made for this (the online check downloads an existing Unity
  release asset and hashes the DLL in it).
- Switching a mod off, removing one, and mods that need other mods.

## Traps

- **One download, one approval.** `approved.txt` maps a hash to one id and version, as in the Unity browser. Two
  catalog entries with byte-identical downloads can't both be approved: the later line wins. The first test run
  tripped on this with its own test files.
- **A parse error in a preloaded script stops the whole loader.** `var x := loader.something` can't infer a type
  from an untyped `loader` in Godot 4.8 and is a parse error; the loader then fails to compile (it preloads
  `bugreport.gd` and `catalog.gd`). Type such variables (`var x: String = ...`). A quick check before a full run:
  `load()` every script from a small `--script` on the bench.
- **A check script that is stopped leaves its game running.** One practice game from an interrupted run sat on the
  bench for three hours, holding an admission slot. Look for leftover `practice.x86_64` processes before a run.
