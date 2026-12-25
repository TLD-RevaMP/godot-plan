# 9. Day one: December 25

Written 2026-12-19. The game's official YouTube channel posted "DECEMBER 25" on 2026-12-18, and the maintainer says the date
is on the game's Discord too ([01-what-we-know.md](01-what-we-know.md), source M). The post doesn't say what comes
out that day. It may be the Godot version, a test build, or something else. Nothing below depends on which:
it is what we do with the first Godot build we can run. That is [Phase 1](05-phases.md#phase-1-the-first-godot-build-we-can-run),
planned to the hour, with the tools ready and tested on games of our own.

## The line we don't cross

Same as today with the Unity game:

- **We don't redistribute the game's code or assets.** No recovered scripts, scenes, models, textures or sounds in
  any repository, issue, release, chat paste, screenshot of code or note. Notes describe what the game does in our
  own words, with names (a class or method name, a setting) only where a mod needs them.
- **Anything recovered stays on our machines,** in a folder outside every git checkout (`~/tld-godot-reading/`,
  see below), and is deleted when we no longer need it. RevaMP's loader keeps rebuilding scripts on the player's own
  machine from the player's own copy, as it does on the practice games.
- **If the game is encrypted, we stop and ask the maintainer** before reading or hooking it. The developer would have chosen
  to keep the code closed; whether we go further is a permission question, not a technical one
  ([notes/what-a-godot-game-ships.md](notes/what-a-godot-game-ships.md)).
- **No releases on day one** and no public claims about the game. What we learn goes into this repository as facts
  with the build number, the way [01-what-we-know.md](01-what-we-know.md) is written.
- **We never host game files**, not even an old Unity build.

## Before December 25

1. **Tools ready**: done (below). GDRE Tools 2.7.4 (stable) and 2.8.0-beta.2 sit on the test bench,
   checksums checked. `practice/tools/godotgame.py` (first look) and `practice/tools/recovercheck.py` (the rehearsal)
   are in this repository.
2. **Keep a copy of the Unity game: done.** The player guide is `docs/KEEP-UNITY.md` in the RevaMP repository
   (2026-12-19). On our machines the Unity builds (beta 16539689, the 2023 default branch) are frozen, and the copy
   tools and test tools take their game files from there (`TLD_GAME_SOURCE`), so a Steam update doesn't reach them.
   The maintainer says the Godot version comes on a separate Steam branch (second-hand, [01](01-what-we-know.md)): then the
   Unity branches stay, and the guide is a fallback.
3. **The catalog's "which game" field:** decided for later, when the first Godot mod exists.
4. **Bench room.** About 14 GB free on 2026-12-25 morning. A game of The Long Drive's size, plus a recovered copy,
   needs a few GB. Check `df -h ~` before copying it there.
5. **Dry run, 2026-12-25 morning: passes.** On the bench, fresh exports of the practice game for Linux and Windows,
   with Godot 4.8 and its templates:
   - the first look names 4.8.0, tokens format 101 and the `[autoload_prepend]` route;
   - GDRE 2.7.4 `--scripts-only` recovers all 10 scripts from either pack;
   - the loader with the probe mod hooks `car.gd::_physics_process`, on Linux and under Proton (GE-Proton 11-3), and
     the game's own checks pass.
6. **RevaMP's Unity files left in a Godot game folder are harmless.** Steam leaves files it didn't install when a
   player switches branch: `winhttp.dll`, `doorstop_config.ini`, `.doorstop_version` and `BepInEx/` (as RevaMP
   0.70.5's zip puts them). We put exactly those next to the Windows practice export and ran it under Proton:
   - plain, 39 s; with `WINEDLLOVERRIDES="winhttp=n,b"`, 38 s; without it, 38 s;
   - the game's checks passed all three times, and nothing was written into the game folder or `BepInEx/`;
   - Wine's DLL trace shows why: the Godot executable never loads `winhttp.dll`, so Doorstop never starts.
   - Not checked: a real Windows machine, and The Long Drive's own Godot executable. A game that loads `winhttp`
     itself (for example for web requests) would load Doorstop's copy; Doorstop would then find no Unity runtime.

## Day one, in order

Each step writes what it finds into [01-what-we-know.md](01-what-we-know.md) with the Steam build id.

| When | Step | Tool | Time |
| --- | --- | --- | --- |
| hour 0 | **What came out.** Steam news, the branches and their build ids, which depots (is there a Linux build?) | `api.steamcmd.net/v1/info/1017180`, the Steam news API (sources I and J in 01) | 10 min |
| hour 0 | **First look.** Engine version, GDScript or C#, scripts as text or tokens, encrypted or not, autoloads, physics engine, where saves go, plugins (GodotSteam, Godot Mod Loader, Steam multiplayer, OpenXR), native libraries | `python3 practice/tools/godotgame.py <game folder>` | 1 min |
| hour 0 | **Decide the route** (below). Encrypted: stop and ask the maintainer | | |
| hour 1 | **The matching editor.** Download the Godot version the first look names (.NET build for C#), for opening the recovered project and building mods against it | godotengine.org / GitHub releases | 15 min |
| hour 1 | **Read the game.** Recover it into `~/tld-godot-reading/<build id>/`, private. Scripts first (`recovercheck.py --scripts-only`, seconds), the whole project after, if the disk has room (a 3.9 GB pack: 59 s and 1.7 GB without textures and audio) | GDRE Tools `--recover` (GDScript and C#: its C# decompiler is built in) | minutes |
| hour 2 | **One line of our code in the game** (Phase 1 step 2): the loader with the probe mod, through the `override.cfg` section the first look names (`loader_route`), plus `application/run/flush_stdout_on_print=true` so a test run that gets killed keeps its log. Under Proton the log is only in the prefix (`AppData/Roaming/.../logs/godot.log`) | `mods/revamp` + `mods/probe` (`-- --revamp-probe=res://x.gd::method`); C#: the shim + `practice-cs/mods/probe` | 30 min |
| hour 2-6 | **Map RevaMP's systems** onto what the game has (below) | reading the recovered project in the matching editor | |
| day 2 | **RevaMP's loader on the real game**: rebuild every script (`--revamp-rebuild-all`) and run the game on them, then hook the methods the mapping needs | `mods/revamp` (L2b) or the C# shim (L3) | |
| day 2 | **Test bench**: the game in its own test copy and prefix, the launch guard and admission pointed at it | test tools | |

### The route in

| First look says | Route | Proven on |
| --- | --- | --- |
| GDScript, tokens or text, `override.cfg` allowed, Godot 4.6 or later | RevaMP's loader through `override.cfg` `[autoload_prepend]` (first autoload); hooks by rebuilding the player's scripts | L2, L2b, every export variant; a real 4.6.1 game (all 137 scripts rebuilt from tokens, the game runs on them) |
| The same, Godot 4.2 to 4.5 | `[autoload_prepend]` doesn't exist there and is ignored without a word: `[autoload]` with `*res://revamp/loader.gd`. The loader starts after the game's autoloads and reloads their hooked scripts in place. Before 4.5 bug reports have no log | a real 4.2.2 game, Linux and Proton ([tools-on-real-games](notes/tools-on-real-games.md)) |
| GDScript, `disable_project_settings_override` set | `override.cfg` is ignored. Other doors: a launch option `--main-pack` with a pack of ours that loads the game's; a patched pack (below). Ask the maintainer which is acceptable | `--pck-patch` rehearsal (below) |
| C# | Our shim (`LD_PRELOAD` on Linux, a proxy `avrt.dll` on Windows and Proton), then Harmony | L3, L3b; a real 4.7.2 .NET game, Linux and Proton |
| C# and GDScript both | Both: the shim for C#, the loader for GDScript | |
| Encrypted (pack or names) | Stop. Our loader would work (it reads through the engine), but that's a permission question for the maintainer | encrypted exports in [what-a-godot-game-ships](notes/what-a-godot-game-ships.md) |
| Godot Mod Loader built in | Work with it, not around it: RevaMP as a Mod Loader mod, if its hooks are on | [03-godot-modding.md](03-godot-modding.md#godot-mod-loader) |
| A custom engine build (no "official" in the version string) | Possible changes to the engine; check `override.cfg` still works (a template can be built with `disable_overrides`). Run `revamp/parsefind.gd` with the game first: the loader needs the GDScript of Godot 4.2 stable or later | a real 4.2-dev custom build: `override.cfg` read, GDRE fine, the loader refused (typed `for` variables, newer multiplayer constants) |

A template built with `disable_overrides` ignores `override.cfg` with no setting to show it, so step "one line of
our code" is the real test either way.

### Mapping RevaMP's systems

What to look for in the recovered project, and where RevaMP's Godot version plugs in. Each mapping is a guess until
we have read the game; the practice games show the pieces work.

| RevaMP system | Look for in the game | How it maps | Practice |
| --- | --- | --- | --- |
| **Multiplayer** (decided: the game's own, decision 7) | `multiplayer.multiplayer_peer =` (ENet, Steam via GodotSteam, WebRTC), `MultiplayerSpawner`, `MultiplayerSynchronizer`, `@rpc`, who owns cars and items, how a join happens | Mods that must match at join through Godot's join authentication; mods' shared objects on our own channel; admin tools and bug reports on top. If the game has no multiplayer, decision 7 is reopened | L4, netsync (smoothing, send rate) |
| **Settings** (one place, Settings > Revamp) | The game's settings menu scene and where it stores settings (`ConfigFile` in `user://`?) | A "RevaMP" tab added to the game's menu by the loader (a node added at run time, or a hook on the menu's `_ready`); our settings in our own file in `user://` | not yet: build on the practice game in week 1 |
| **Mods menu and catalog** | The main menu scene; any mods folder or Workshop | The F8 browser (L5) as a button in the game's menu; the catalog with the "which game" field | L5 |
| **Bug report bundle** | `user://logs`, how the game logs errors | Works without hooks (Godot's `Logger`) | L5 |
| **Saves** | `user://` folder name (first look: `custom_user_dir_name`), save format, version field | Mods' data under their own key, read with hooks on save and load | saving-a-big-world |
| **Test bridge** | nothing in the game needed | `--revamp-bridge`, through the loader | L6 |
| **Floating origin, far-out precision** | Whether the game shifts its origin, single or double precision (the first look's version string says `double` for a double build) | `world_of`, `local_of`, `origin_shifted` for mods | far-from-the-origin, a-long-journey |
| **Car handling** | `VehicleBody3D` or wheels of its own, its physics engine (first look) | Hooks where the real numbers live (engine torque, not wheel torque) | physics-engines-and-own-wheels, a-car-with-an-engine |

## The tools, tested on our own games

`practice/tools/recovercheck.py` exports nothing itself: it takes one of our exported practice games, runs the first
look, recovers it with GDRE Tools, compares what comes back with our source, runs the recovered project, and patches
the pack. Run on the test bench on 2026-12-19, Godot 4.8 stable:

| Export | First look | GDRE 2.7.4 `--recover` | Scripts back | Recovered project | Pack patch |
| --- | --- | --- | --- | --- | --- |
| GDScript, Linux, compressed tokens (Godot's default) | Godot 4.8.0, `4.8.stable.official`, GDScript, tokens format 101, 27 files | 3.3 s, 226 MB | 10 of 10 identical code, no name lost | imports in Godot 4.8 and passes the game's own single-player checks | a changed `car.gd` compiled and patched in: engine twice as strong (16,000 N against 8,000 N), every other check passes |
| GDScript, Windows (`.exe` + `.pck`) | the same | 3.6 s | 10 of 10 | | |
| GDScript, text scripts | text, 17 files | 3.1 s | 10 of 10 | | |
| C#, Linux | `4.8.stable.mono`, C#, `PracticeCs.dll` and a `.pdb` | 4.0 s, 268 MB | `Car.cs` and `Main.cs` decompiled with every name, plus two files of compiler-made helper types | | |

GDRE 2.8.0-beta.2 gave the same on all four exports. What it all means, and the tools' traps:
[notes/day-one-tools.md](notes/day-one-tools.md).

Run it again on the bench:

    python3 practice/tools/recovercheck.py --gdre GDRE/gdre_tools.x86_64 --godot GODOT \
        --game EXPORT_FOLDER --source practice [--run] [--patch] [--cs]

On four released games we didn't make (2026-12-20, [notes/tools-on-real-games.md](notes/tools-on-real-games.md)):
the first look and GDRE worked on all four (Godot 4.2-dev custom, 4.2.2, 4.6.1, 4.7.2 .NET; Linux and Windows
packs; a pack inside the `.exe`; a 3.9 GB pack: scripts in 7 s, everything but textures and audio in 59 s); the
loader or the shim got in and hooked methods on three, under Proton too. Fixed on the way: the first look in an
archive's subfolder and with Steam's executable `.pck`, false plugin matches, C# recovery judged by declared
names, the loader on engines before 4.6 and 4.5.

## Not checked

- GDRE Tools on an encrypted pack: it needs the key, which only the executable has. We won't go there without
  the maintainer's yes (above). None of the four real games was encrypted.
- Godot Mod Loader in a real game.
- A real game's own multiplayer with RevaMP's join check.
- The loader on real Windows (Proton only).
