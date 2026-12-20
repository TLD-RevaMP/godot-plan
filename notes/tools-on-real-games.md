# The day-one tools on real games

Checked 2026-12-20 on the test bench (Linux, GE-Proton 11-3 for Windows builds), GDRE Tools 2.7.4. Until now the
day-one tools ([day-one-tools.md](day-one-tools.md)) and RevaMP's loaders had only met games we built ourselves.
This is the rehearsal on four released Godot games we didn't make, picked to cover what The Long Drive's build may be:

| Game | Where from, terms | Engine | Language, scripts | Pack |
| --- | --- | --- | --- | --- |
| **Thrive 2.0.0** | GitHub release, GPLv3 with an explicit exception for mods; ships its own source | 4.7.2 .NET (`4.7.2.stable.mono`), .NET 10 | C#, 3,527 types; a native GDExtension; its own mod loader | Linux and Windows, 1.7 GB unpacked |
| **Tanks of Freedom II 1.0.8** | itch.io, free; MIT, source on GitHub (tag 1.0.8) | 4.2.2 official | GDScript as **text**; online multiplayer autoloads | Linux and Windows, 84 MB |
| **A Windows-only demo** of a small commercial game | itch.io, free demo | **custom build**, `4.2.dev.custom_build` | GDScript as text | inside the `.exe` |
| **The free demo of a commercial 3D survival game** | Steam, free demo | 4.6.1 official | GDScript as tokens (format 101), 137 scripts; physics at 120 Hz | Windows only, **3.9 GB** |

Nothing recovered from them is in this repository, and nothing about the two closed games beyond what the first
look reads from outside: everything recovered stayed in a private folder on the test bench and was deleted after.

## What happened

| | Thrive | Tanks of Freedom II | Custom 4.2-dev demo | 3.9 GB demo |
| --- | --- | --- | --- | --- |
| First look | after a fix: the game sits in a folder of the archive's own | works | works (pack in the exe) | works; after a fix (Steam marks the `.pck` executable) |
| Encrypted | no | no | no | no |
| GDRE recovery | 218 s, peak 1.2 GB, 2.3 GB written | 22-40 s, peak 0.5 GB | 5 s | scripts only 7 s (peak 0.3 GB); everything but textures and audio 59 s, peak 0.7 GB, 1.7 GB written |
| Against the published source | 7,282 of 7,290 declared types and methods back by name (see below) | 292 of 292 scripts identical code, 0 names lost; 661 of 661 scenes | 83 of 83 scripts, 62 of 62 scenes (no source to compare) | 137 of 137 scripts (no source to compare) |
| RevaMP's way in | the C# shim: Linux `LD_PRELOAD` **and** Windows build under Proton (proxy `avrt.dll`) | the GDScript loader, Linux **and** Windows under Proton | `override.cfg` is read, but the loader doesn't parse on this engine | the GDScript loader under Proton |
| One hooked method | Harmony postfixes on `MainMenu._Ready`, `_Process` and the game's own `ModLoader._Ready`: all called | the main menu's `_ready` and the settings autoload's `get_option` (19,000 calls in 30 s): all called | | the menu's `_ready` and an autoload's `_ready`: called; **all 137 scripts rebuilt from tokens** (427 ms) and the game runs on them |

## What we learnt, and fixed

- **`[autoload_prepend]` came in Godot 4.6** (godotengine/godot pull request 113078). Older engines ignore the
  section without a word, and the loader never starts. Before 4.6 the loader goes in `[autoload]`
  (`RevaMPLoader="*res://revamp/loader.gd"`), which starts it **after** the game's own autoloads. Their scripts are
  then already compiled, so hooks on them didn't run. The loader now reloads such scripts in place from the rebuilt
  text (`GDScript.reload(true)`, the instances keep their state), and its check after start says when a hooked
  script still runs the game's own copy instead of counting it as active. The first look now names the route
  (`loader_route`).
- **The loader used newer engine API than it needed.** The bug report's Logger subclass (Godot 4.5) made the whole
  loader fail to parse on 4.2; it is now its own file, loaded only when the engine has `Logger` (before 4.5 bug
  reports go without the log). `Vector3.snappedf` (4.4) is gone. The core (token reader, hooker, multiplayer,
  catalog, bridge) parses on 4.2.2. Typed `for` loop variables need 4.2 stable: a 4.2 **pre-release** custom
  build refuses most of the loader. `revamp/parsefind.gd` finds the lines a game's own engine refuses (a release
  build says only "Parse error"); the first look says to run it on an old or custom engine.
- **A test run of a real game has no log unless it flushes.** Godot buffers its output; a game a test kills (a
  timeout, the test tools) loses all of it, its own `godot.log` included. Our practice games always quit by
  themselves. Tests put `application/run/flush_stdout_on_print=true` in `override.cfg`; it changes nothing else.
- **Under Proton a Windows build's output is only in the prefix:**
  `pfx/drive_c/users/steamuser/AppData/Roaming/<Godot/app_userdata/>NAME/logs/godot.log` (a game with its own user
  folder name drops `Godot/app_userdata/`). The C# probe writes its own `probe.log` next to itself.
- **Judging C# recovery.** The share of all identifiers is misleading: local variable names, constants (folded into
  numbers), `nameof()` and compile-time-only attributes never survive compiling, with any .NET decompiler. What a mod
  needs are the declared types and methods, and a published source is rarely exactly the build: of 63 declared names
  not found, 55 aren't in the shipped assemblies at all. `recovercheck.py` now counts declared names, and only
  those the shipped assemblies contain.
- **A big pack.** `--scripts-only` (GDRE's own flag, now in `recovercheck.py`) reads all 137 scripts of a 3.9 GB pack
  in 7 s. A full recovery writes several times what is useful for reading: 1.7 GB without textures and audio.
- **Plugin detection matched pictures.** The first look listed "Discord SDK" for a Discord button image and "Epic
  Online Services" for an `assets/videos/` folder. It now looks only at code and libraries.
- **Two mod systems side by side.** Thrive's own mod loader and our shim both started; ours patched the other's
  `_Ready`. Neither got in the other's way with no mods of Thrive's installed.

## Tools added

- `practice/mods/probe/` (GDScript, for the loader) and `practice-cs/mods/probe/` (C#, Harmony): log, and hook the
  methods named at launch (`-- --revamp-probe=res://x.gd::method,...` or `REVAMP_PROBE="Type::Method;..."`). Nothing
  of a game is in them, so they are the first mod to put into any game.
- `practice/mods/revamp/parsefind.gd`: `GAME --headless --script res://revamp/parsefind.gd`.

## Not checked

- An encrypted pack (none of the four was).
- Godot Mod Loader in a real game: the only free Godot 4 game with it ships it in its paid builds only.
- A real game's multiplayer with RevaMP's join check (Tanks of Freedom II has online play through a relay server).
- GDRE 2.8.0-beta.2 on these games (2.7.4 needed nothing more).
- RevaMP's loader on a real Windows machine (Proton only).
