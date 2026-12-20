# Day-one tools: reading a finished Godot game

Godot 4.8 stable, our own practice games exported for Linux and Windows, GDRE Tools 2.7.4 and 2.8.0-beta.2 on the
test bench (Linux). Checked 2026-12-19. These are the tools for the first hours with The Long Drive's Godot build
([09-day-one.md](../09-day-one.md)), rehearsed on games we made ourselves. Nothing here comes from The Long Drive.
The same tools on four released games we didn't make (2026-12-20), and what had to change:
[tools-on-real-games.md](tools-on-real-games.md).

## The tools

| Tool | What for | Where |
| --- | --- | --- |
| `practice/tools/godotgame.py` | **First look**, in a minute, reading only file names, the pack's directory, the project settings and the executable's version string: engine version, GDScript or C#, tokens or text, encryption, autoloads, physics engine, where saves go, plugins and native libraries | this repository, standard library only |
| `practice/tools/pckls.py` | Every file in a pack, with its kind | this repository |
| **GDRE Tools** ("Godot RE Tools", MIT) [1] | Recovers a whole project from a game: scripts from tokens back to text, C# from the assembly (ILSpy built in), scenes and resources back to text, `project.godot`. Also compiles scripts to tokens and patches packs | GitHub releases, checked against the release's SHA-256 |
| The matching Godot editor | Opening the recovered project, and building mods against the same engine | godotengine.org; the first look names the version, `.NET` for C# |
| `practice/tools/recovercheck.py` | The rehearsal: first look, recover, compare with our source, run the recovered project, patch the pack | this repository |

GDRE Tools for Linux, as downloaded (the zip's SHA-256 from GitHub's release data):

| Version | Released | Linux zip SHA-256 |
| --- | --- | --- |
| 2.7.4 (stable) | 2026-10-11 | `3dc4f1244dda62e41e0c952ac00a69e60e07f3b0d5a211164806bf9d41a54758` |
| 2.8.0-beta.2 | 2026-10-14 | `99f2d4b9f25f9f717ca51763a9cabc3e6454101906b5a3b9558c8c5aff706b0e` |

It runs without a display: `gdre_tools.x86_64 --headless --recover=GAME.pck --output=DIR`. Its other commands
(`--list-files`, `--extract`, `--decompile`, `--compile`, `--pck-patch`, `--list-bytecode-versions`) are in its
README [1].

## What the rehearsal showed

`recovercheck.py` on four exports of the practice games (made by Godot 4.8.0; details in the table in
[09-day-one.md](../09-day-one.md#the-tools-tested-on-our-own-games)):

- **Versions are told apart from outside.** The pack header says which Godot made it (4.8.0), and the executable
  carries its build's version string (`4.8.stable.official`, `4.8.stable.mono` for C#; a custom build would show
  its own). GDRE agrees, and names the script token format it detects ("bytecode revision 4.5.0-stable", format
  101: Godot hasn't changed it since 4.5).
- **Scripts come back whole.** From compressed tokens (Godot's default), every script's code came back identical
  to ours, every name included; only comments, blank lines and layout are gone, and some numbers are written
  differently (`0.000001` as `1e-06`). From a text export they are simply there. The Windows build's pack gives the
  same as the Linux one.
- **The recovered project is a working project.** Opened (imported) by the matching Godot editor, it ran the
  practice game's own single-player checks and passed them, as our source does.
- **C# comes back too.** GDRE decompiles the game's assembly (ILSpy inside) into C# with every class, method and
  field name, plus two files of helper types the C# compiler made. Constants are folded in (`Mathf.Pi` comes back
  as its number), as with any .NET decompiler.
- **Patching the pack works.** GDRE compiled a changed `car.gd` (twice the engine force) to tokens for the game's
  engine version and put it into a copy of the pack. The patched game's engine pushed twice as hard
  (16,000 N against 8,000 N) and all its other checks passed.
- **It's quick.** 3 to 5 s and about 220 to 270 MB of memory per recovery, on packs of 2 to 176 KB. The
  real game's pack will be larger; we don't know by how much.

## What it means for day one

- On a GDScript game, the first hour gives us the game's code as readable text, for reading in the matching
  editor. That is for us only (the line in [09-day-one.md](../09-day-one.md#the-line-we-dont-cross)): nothing
  recovered leaves our machines.
- **Patching the pack is a way in, but not ours.** It changes the player's game files: Steam's file check and every
  game update undo it, and two mods patching the same file clash. RevaMP's loader gets in through `override.cfg`
  and rebuilds scripts in memory instead. A patched pack stays the fallback if the game switches `override.cfg` off.
- **Godot Mod Loader:** the first look lists it if the game ships it (an `addons/mod_loader` folder or its
  autoload). If it does, RevaMP works with it ([03-godot-modding.md](../03-godot-modding.md#godot-mod-loader)).

## Traps

- **`project.binary` holds only the settings the developer changed.** A setting missing from the first look is at
  Godot's default.
- **Export presets leave files out.** Our `mods/` folder isn't in the practice game's export; a comparison must
  only count what the pack holds.
- **A clean C# export broke** because `practice-cs/tools/asmlist/Program.cs` (12-15) was compiled into the game.
  `PracticeCs.csproj` now leaves `tools/` out. No clean C# export had run since then, so nobody noticed.
- **Check the bench's `~/QUIET-WINDOW` before every heavy step,** not only at the start. The first export run
  here started inside another session's window; the bench script now waits before each step.

## Sources

- [1] GDRE Tools, GDRETools/gdsdecomp, README and releases: <https://github.com/GDRETools/gdsdecomp>
- [2] Godot source 4.8-stable: `core/config/project_settings.cpp` (`project.binary`, `override.cfg` and
  `application/config/disable_project_settings_override`), `SConstruct` (`disable_overrides`), `core/io/marshalls.cpp`,
  `modules/gdscript/gdscript_tokenizer_buffer.h` (token format 101)
