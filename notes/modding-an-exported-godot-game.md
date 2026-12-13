# Modding an exported Godot game from outside (L2)

Godot 4.8 stable, Linux release export template, GDScript. Checked 2026-12-13 on the practice game
([../practice/](../practice/)) on the test bench. "Outside" means without changing the game's files and without the
game's help.

## What a release build ships

- `practice.x86_64` (the export template) and `practice.pck` (everything else), with the pack not embedded.
- Scripts are **binary tokens** (`.gdc`), compressed with zstd: Godot 4.8's default export mode. There is no
  source text in the pack. Scenes are converted to binary `.scn`. Each original path gets a `.remap` file pointing to the
  converted one.
- The pack is not encrypted unless the developer builds their own templates with a key.

## What worked: our own mod with no loader

[`practice/mods/tinymod`](../practice/mods/tinymod) doubles the car's engine force. Two files plus one line of setup:

1. An `override.cfg` next to the executable:

   ```ini
   [autoload_prepend]

   TinyMod="*/absolute/path/to/mods/tinymod/tinymod.gd"
   ```

   `[autoload_prepend]` (Godot 4.6 and later) starts our script before the game's own autoloads. The path has to be
   **absolute**; see below.
2. The autoload listens to `SceneTree.node_added`. When a node with the game's `res://scripts/car.gd` appears, it
   swaps that node's script for `car_turbo.gd`, which `extends "res://scripts/car.gd"` and overrides
   `_physics_process` (calls `super`, then doubles `engine_force`). The swap happens before the node's `_ready`,
   so nothing is lost.

Result (`tools/l2check.py`): unmodded, the car drives 172.9 m in the test; with the mod, 299.5 m. Every other check
still passes.

What this technique can and can't do:

- **Can:** change any method of a script attached to nodes, including `class_name` scripts and scripts shipped as
  binary tokens. It needs no source text: the subclass extends the compiled script.
- **Can't:** change static functions, scripts used without a node (resources, helpers called directly), code inside
  a method other than by replacing the whole method, or a node the game creates before our autoload runs.

## What didn't work without the game's help: Godot Mod Loader

[Godot Mod Loader](https://github.com/GodotModding/godot-mod-loader) 7.0.1, the community loader for GDScript games.

- **Its self-setup doesn't run on a release build.** The documented way, `game --script addons/mod_loader/mod_loader_setup.gd`,
  is ignored: a release template starts the game instead of the script. Seen with a one-line test script too.
- **`res://` doesn't reach files next to the executable.** An autoload at `res://mods/...` that isn't in the pack
  fails with "File not found". So the `override.cfg` that the setup would write, pointing at
  `res://addons/mod_loader/...`, can't work either. Absolute paths do work (as tinymod shows).
- What's left is patching the game's pack (Mod Loader's "injection" mode uses GDRE Tools for that; its setup only
  knows the Windows build of GDRE). That changes the game's files, which we want to avoid.

## Mod Loader built into the game: hooks need source text

We also built the practice game the way a developer would ship Mod Loader: its two autoloads first in
`project.godot`. Then a Mod Loader mod ([`practice/mods/savenote`](../practice/mods/savenote)) hooks
`Main.save_game` to write a note next to each save.

| Export mode | Mod loads | Hook works |
| --- | --- | --- |
| Binary tokens (Godot's default) | Yes | **No.** "No new hooks were created in main.gd": the hooks are built by rewriting the script's source text at run time, and a token build has none |
| Text scripts | Yes | **Yes**, from the second start. The first start builds `mod-hooks.zip`, shows a restart notice and restarts the game mid-session |

So a developer who ships Mod Loader with the default export settings gives modders script extensions but not hooks.
Hooks need either text scripts or Mod Loader's export plugin, which builds the hooks in when the game is exported
(we haven't tried the plugin yet).

## What this means for The Long Drive

- If the Godot version is GDScript, **we can get code in and change methods on node scripts on day one**, with no
  help from the developer: an `override.cfg` autoload and script swaps. Multiplayer needs more (static helpers,
  code in the middle of methods), so this is a start, not the whole answer.
- We don't expect the developer to ship Godot Mod Loader (decided 2026-12-13). If a game does ship it with the
  default export settings, its hooks won't work; only text scripts or its export plugin make them work.
- So for hooks we need our own loader: one that rebuilds the game's scripts on the player's machine from the
  game's own tokens, with our hooks added. Built and working: [hooks-on-a-token-build.md](hooks-on-a-token-build.md).
- Everything here applies to GDScript. A C# game is milestone L3.
