# 3. How Godot games are modded

Researched 2026-12-13. The current stable Godot is 4.8. Each point is marked:

- **[fact]**: from Godot's official docs, the engine's source, or a tool's own repository.
- **[reported]**: what modders of other games report; not checked by us.
- **[our view]**: our own reading of the facts.

We don't yet know which Godot version The Long Drive uses, or whether its code is GDScript or C#
(see [01-what-we-know.md](01-what-we-know.md)). That choice changes almost everything below.

## How a finished Godot game ships its code

- **GDScript in Godot 4.3 and later** [fact]: the scripts go into the game's `.pck` file as "binary tokens" by
  default (in our Godot 4.8 export, compressed with zstd). This is a tokenised form of the source, not compiled machine code. Names survive; comments don't.
  Godot 4.0 to 4.2 shipped plain text.
- **GDScript in Godot 3** [fact]: `.gdc` files (tokenised), or `.gde` if encrypted.
- **C# in Godot 4** [fact]: the game's code is a normal .NET assembly in a `data_<game>_<platform>` folder next to
  the executable, with .NET itself bundled. Any .NET decompiler can read it.
- **Encryption** [fact]: a developer can encrypt the `.pck` with AES-256, but only by building their own export
  templates with the key compiled in. Nothing is encrypted by default. The key can be recovered from the
  executable with some effort.
- **Recovering a project** [fact]: GDRE Tools (gdsdecomp) recovers whole projects from Godot 2, 3 and 4 games,
  including GDScript and C#.

We will not publish or share anything recovered from the game. Reading the game's code to find where to hook is
for our own analysis, as it is today with the Unity game.

## Ways in without the developer's help

- **`override.cfg`** [fact]: a file next to the executable can override any project setting, including adding an
  autoload: a script the engine starts with the game. This is how most Godot mod loaders get their first code to
  run. From Godot 4.6, an `[autoload_prepend]` section lets a mod loader start before the game's own autoloads.
- **Resource packs** [fact]: `ProjectSettings.load_resource_pack()` mounts a `.pck` or `.zip` over the game's
  files. A file with the same path replaces the original. It must happen early, before the game loads that file.
- **GDExtension** [fact]: native (C++, Rust) libraries the engine loads, listed in the game's pack or loaded at
  run time by a script. They see the same engine classes scripts see. They give no special access to the game's
  own GDScript functions.
- **Patching the `.pck`** [fact]: tools such as GodotPckTool and GDRE Tools can add or replace files inside it.

## Godot Mod Loader

[fact] [GodotModding/godot-mod-loader](https://github.com/GodotModding/godot-mod-loader) is the main community
loader for GDScript games (v6 for Godot 3, v7 for Godot 4). Games that ship it include Brotato and Dome Keeper.

- Mods are zips in a `mods` folder, from the Steam Workshop or from Thunderstore.
- A developer can build it in, or players can set it up themselves ("self setup", through `override.cfg`).
  **Our test (L2):** on a Godot 4.8 Linux release build, self setup doesn't run, and its `override.cfg` can't reach
  files outside the pack. Built in with default export settings, its hooks don't work either. See
  [notes/modding-an-exported-godot-game.md](notes/modding-an-exported-godot-game.md).
- **Script extensions**: a mod's script extends one of the game's scripts and replaces it. Not for scripts the game
  preloads, and not for scripts with `class_name`.
- **Script hooks** (v7, Godot 4 only): run code before, after or instead of a game method. Hooks work on preloaded
  scripts only if the developer turns on the hook preprocessor when exporting.

## Harmony-style patching for Godot C#

- [fact] Harmony 2.3 and later supports .NET 7 and 8.
- [reported] Slay the Spire 2 (Godot 4.5, C#) ships Harmony and an official mod loader; its mods patch the game
  with Harmony much as BepInEx mods do in Unity games. So Harmony can run in a released Godot C# game when the
  developer loads mods.
- [fact] Harmony's tracker has reports of patches failing in exported Godot games (issue #572, 2024, with a
  follow-up in November 2025). There were workarounds, but this needs testing early.
- [fact] BepInEx does not support Godot. We found no port of it (2026-12-25).
- [our view] **Porting BepInEx is an option for a C# game** (suggested by a friend of the project, 2026-12-25). We
  have only read its code, not tried it. BepInEx 6 (LGPL-2.1) already keeps its core and preloader core apart from the
  engine; the Unity part is a runtime of its own, and there is a small one for plain .NET programs. That one starts
  through a .NET startup hook, which doesn't run inside Godot, so our shim (below) would have to start it.
- [our view] For a **GDScript game** a port doesn't help: BepInEx and Harmony patch .NET code only. There we keep our
  own loader and borrow what modders know from BepInEx: a plugin folder, one settings file per mod, clear logs and
  declared dependencies.
- [our view] We found no ready-made injector that loads C# mods into a Godot C# game that doesn't load mods
  itself. **We built one (L3):** a native shim in front of Godot's lookup of the .NET host, for Linux builds; see
  [notes/modding-a-godot-csharp-game.md](notes/modding-a-godot-csharp-game.md).

## Networking in Godot

[fact] Godot has a high-level multiplayer system (`MultiplayerAPI`, remote procedure calls, spawners and
synchronisers) over pluggable transports: ENet, WebSocket, WebRTC. GodotSteam adds Steam. C# games can also use
Steamworks.NET or Facepunch.Steamworks.

## What this means for multiplayer

Multiplayer needs four things from a mod:

1. Code that runs early (an autoload, or a loaded library).
2. Its own network transport. This is the easy part: our own ENet or Steam connection works whatever the game does.
3. Hooks where the game changes shared state: spawning, picking up, driving, breaking, saving, loading.
4. A way to stop the game simulating things another player owns: a car someone else drives must not run its own
   physics on your machine. This needs control at the level of single functions, not just access to nodes.

Points 3 and 4 are what Harmony gives us today. In Godot it depends on the game:

| The game is | How hard | Why |
| --- | --- | --- |
| Godot 4, GDScript | Getting in: done (L2). Hooks: our own work | `override.cfg` gets our code in, and swapping a node's script changes its methods (tested). Hooks in the middle of methods and on static code need our own loader (see below). GDScript is slower per frame than our C# |
| Godot 4, C# | Getting in and Harmony: done (L3, L3b) | Our own native shim starts our .NET code before the game's, and Harmony 2.4.3 patches the game on .NET 10 (tested on Linux builds, and on a Windows build under Proton with the shim as a proxy `avrt.dll`). Mixed games (C# code, GDScript UI) need both toolsets |
| Godot 3 | Doable, older tools | Mod Loader v6 has no hooks, only script extensions |

**Decided (2026-12-13): we plan on our own.** We don't expect official mod support, a mod loader or hooks from the
developer, and we don't plan around asking for them. Godot Mod Loader can't set itself up on a release build (our
test), so for a GDScript game the way in is our own loader.

## Sources

- Godot docs, exporting packs, patches and mods: <https://docs.godotengine.org/en/stable/tutorials/export/exporting_pcks.html> (4.8 docs, read 2026-12-13)
- Godot docs, script encryption: <https://docs.godotengine.org/en/stable/engine_details/development/compiling/compiling_with_script_encryption_key.html> (4.8)
- Godot docs, GDExtensionManager: <https://docs.godotengine.org/en/stable/classes/class_gdextensionmanager.html> (4.8)
- Godot docs, the .NET data folder: <https://docs.godotengine.org/en/4.4/contributing/development/compiling/compiling_with_dotnet.html>
- Godot PR #113078, `[autoload_prepend]` (merged 2025-12-01, Godot 4.6): <https://github.com/godotengine/godot/pull/113078>
- Godot Mod Loader: <https://github.com/GodotModding/godot-mod-loader>; wiki: <https://wiki.godotmodding.com/>
- GDRE Tools: <https://github.com/GDRETools/gdsdecomp>
- Harmony: <https://github.com/pardeike/Harmony>; issue #572: <https://github.com/pardeike/Harmony/issues/572>
- BepInEx and Mono/Unity: <https://github.com/BepInEx/BepInEx/issues/67>
- Slay the Spire 2 modding setup (community tutorial, 2026-03-07): <http://tutorials.sts2modding.com/docs/01-env-setup/>
- GodotSteam: <https://github.com/GodotSteam/GodotSteam>
