# The C# practice game

A small Godot 4.8 C# game of our own for milestone L3 (see [../08-learning-godot.md](../08-learning-godot.md)): a car
on a road, and a test that drives it for 8 seconds. It exists to practise modding a finished Godot **C#** game from
outside, the way BepInEx and Harmony mod the Unity game today. All code is ours; nothing comes from The Long Drive.

## What is in it

| Path | What it is |
| --- | --- |
| `Main.cs`, `Car.cs` | The game. `-- --test=drive --results=PATH` drives the car and writes how far it went |
| `mods/loader/shim.c` | The native shim (Linux, `LD_PRELOAD`) that gets our .NET code into the game |
| `mods/loader/avrt_proxy.c`, `avrt.def` | The same shim for a Windows build: a proxy `avrt.dll` next to the game's `.exe` (also under Proton) |
| `mods/loader/Boot.cs` | The boot assembly the shim starts: loads the mods into the game's load context |
| `mods/turbo/` | A Harmony mod: twice the engine force (postfix), a prefix on every message (static method) |
| `mods/hookprobe/` | A probe showing that .NET's own `DOTNET_STARTUP_HOOKS` doesn't run in a Godot game |
| `tools/l3check.py` | Exports the game, builds everything, and checks it from scratch (Linux build) |
| `tools/l3bcheck.py` | The same for a Windows build under Proton (needs llvm-mingw and a Proton) |

## Running the check

You need Godot 4.8 (.NET build) with its Linux release export template, the .NET 10 SDK and a C compiler:

    GODOT_MONO=/path/to/Godot_v4.8-stable_mono_linux.x86_64 DOTNET_ROOT=/path/to/dotnet python3 practice-cs/tools/l3check.py

Running a modded game by hand, after the check has built everything into `build/l3-*/`:

    LD_PRELOAD=$PWD/loader/librevamp_shim.so REVAMP_BOOT=$PWD/loader/RevaMPBoot.dll ./game/practice-cs.x86_64

What we found: [../notes/modding-a-godot-csharp-game.md](../notes/modding-a-godot-csharp-game.md).
