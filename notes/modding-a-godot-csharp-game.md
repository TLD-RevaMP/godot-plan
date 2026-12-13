# Modding an exported Godot C# game: our own injector and Harmony (L3)

Godot 4.8 stable (.NET build), Linux release export template, .NET 10 SDK, Lib.Harmony 2.4.3. Checked 2026-12-13
on the C# practice game ([../practice-cs/](../practice-cs/)) on the test bench. The code is in
[`practice-cs/mods`](../practice-cs/mods); `practice-cs/tools/l3check.py` checks all of it from scratch.

## What a C# release build ships

- `practice-cs.x86_64`, `practice-cs.pck`, and `data_PracticeCs_linuxbsd_x86_64/` with **.NET bundled**
  (192 files: `libhostfxr.so`, `libcoreclr.so`, `GodotSharp.dll`, the game's own `PracticeCs.dll` and the .NET
  libraries). 158 MB for a tiny game.
- Godot 4.8's C# API (`GodotSharp` 4.8.0) targets **.NET 10**, so mods must too.
- The game's code is an ordinary .NET assembly: any .NET decompiler reads it, as with the Unity game today.
- Exporting from the command line needs a solution file (`.sln`) with Godot's three configurations (Debug,
  ExportDebug, ExportRelease); the editor normally writes it.

## How Godot starts .NET, and why .NET's own hook doesn't help

From Godot's `modules/mono/mono_gd/gd_mono.cpp`: an exported game finds `libhostfxr.so` in its data folder, calls
`hostfxr_initialize_for_dotnet_command_line`, gets the "load assembly and get function pointer" delegate through
`hostfxr_get_runtime_delegate`, and uses it to call `GodotPlugins.Game.Main.InitializeFromGameProject` in the game's
assembly. .NET runs as a component; there is no `Main`.

.NET's `DOTNET_STARTUP_HOOKS` only runs for apps started with a `Main`. **Tested: it doesn't run in a Godot game.**

## What worked: a native shim, a boot assembly, Harmony

1. **The shim** ([`mods/loader/shim.c`](../practice-cs/mods/loader/shim.c), about 70 lines of C). Started with
   `LD_PRELOAD`, it stands in front of `dlsym`. When Godot looks up `hostfxr_get_runtime_delegate`, it gets the
   shim's. That calls the real one, and the first time Godot gets the "load assembly" delegate, the shim uses it to
   load `RevaMPBoot.dll` and call `RevaMP.Boot.Init`. That is before Godot loads the game's assembly. It is the same
   idea as BepInEx's doorstop for Unity.
2. **The boot assembly** ([`mods/loader/Boot.cs`](../practice-cs/mods/loader/Boot.cs)). It listens for assemblies
   loading. When the game's own assembly loads (the one with Godot's generated `GodotPlugins.Game.Main`), it loads
   every mod in `mods/` **into the game's load context** and calls each mod's `Load(Assembly game)`. Libraries the
   mods need (Harmony) come from `mods/lib/`.
3. **The mod** ([`mods/turbo/Turbo.cs`](../practice-cs/mods/turbo/Turbo.cs)). Plain Harmony, as in a BepInEx mod:
   a postfix on `Car._PhysicsProcess` (twice the engine force) and a prefix on the static `Main.Say`.

Result: unmodded, the car drives 167.7 m in the test; with the mod, 297.3 m. Every message starts with
"[harmony]". The game's files are untouched; the whole setup is two environment variables:

    LD_PRELOAD=/path/librevamp_shim.so REVAMP_BOOT=/path/RevaMPBoot.dll ./game.x86_64

As a Steam launch option that is the same kind of line players already use for RevaMP on Linux today.

## Load contexts: the trap to know

.NET loads each component into its own `IsolatedComponentLoadContext`: our boot assembly into one, the game's
assembly into another. A mod loaded next to the boot assembly would get its own copy of `GodotSharp`, and its
`VehicleBody3D` would not be the game's `VehicleBody3D`. So the boot assembly loads mods into the **game's** context
(`AssemblyLoadContext.GetLoadContext(gameAssembly)`), and adds a `Resolving` handler there for Harmony.

## Harmony on .NET 10 inside Godot

- Lib.Harmony 2.4.3 patched an instance method (a postfix) and a static method (a prefix with `ref` argument) with no
  trouble.
- We patch while the game's assembly is loading, before any of its code has run. That matters: once a small method
  has been compiled into its callers (inlined), patching it may miss those callers. Harmony issue #572 (2024) saw
  patches fail in exported Godot games; the workaround reported there was loading the mod through an
  `AssemblyLoadContext`, which is what our boot assembly does. We saw no such failure.

## Limits and what's next

- **Linux builds only.** `LD_PRELOAD` doesn't exist for Windows programs, and under Proton the game is a Windows
  program. Windows (and Proton) needs the same shim as a proxy DLL next to the executable (like BepInEx's
  `winhttp.dll`), standing in front of `GetProcAddress` instead of `dlsym`. Not built yet: next step for this track.
- Mods are found by folder and call `Load(Assembly game)`; no versions, dependencies or catalog yet.
- The patched methods are the practice game's; a real game needs its methods found by name, as with the Unity game.
