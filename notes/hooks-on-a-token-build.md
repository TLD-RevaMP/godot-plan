# Hooks on a binary token build: RevaMP's own loader (L2b)

Godot 4.8 stable, Linux release export, GDScript as binary tokens (Godot's default). Checked 2026-12-13 on the
practice game ([../practice/](../practice/)) on the test bench. The code is in
[`practice/mods/revamp`](../practice/mods/revamp); `practice/tools/l2bcheck.py` checks all of it from scratch.

## The idea

A Godot game exported with default settings ships its scripts as tokens, not text. Godot Mod Loader's hooks need
the text, so they don't work on such a game (see [modding-an-exported-godot-game.md](modding-an-exported-godot-game.md)).
Our loader turns the game's own token files back into text **on the player's machine**, adds the hooks to that
text, and has the game load the result. A mod ships only its own code and the names of the methods it hooks;
nothing of the game is in a mod or in RevaMP.

## How it works

1. `override.cfg` next to the game's executable makes `revamp/loader.gd` the first autoload (by absolute path).
   Its `_init` runs before every other autoload is loaded and before the main scene.
2. It loads each mod (`revamp/mods/<name>/mod.gd`) and calls `register(loader)`, in which the mod adds its hooks:
   `loader.add_hook("res://scripts/car.gd", "_physics_process", "after", callable)`.
3. For each game script with a hook, it reads the game's `.remap` file to find the token file (`.gdc`) in the pack,
   and rebuilds its text (`detok.gd`).
4. `hooker.gd` renames each hooked method `m` to `__rv_m` and adds a new `m` with the same parameters, which calls
   `RevaMPLoader.run(...)` with the game's method as a Callable.
5. The rebuilt text goes into a zip in the game's user folder, **at the script's own path**, together with a new
   `.remap` file pointing at it. The loader mounts the zip over the game's files. When the game loads the script,
   it gets ours.
6. On the first frame the loader checks that each rebuilt script is the one the game loaded. A script compiled
   from text keeps its `source_code`; the game's token copy has none.

Hook kinds: **before** (can change the arguments), **instead** (gets a `next` to call the game's method or the next
hook, and returns the result), **after** (gets the result and returns the one the caller sees). Static methods and
methods that use `await` work too (no "instead" for `await` yet).

## The token format (Godot 4.8, version 101)

From Godot's `modules/gdscript/gdscript_tokenizer_buffer.cpp`:

- Header: `GDSC`, the format version, and the unpacked size (0 means not compressed; otherwise zstd follows).
  Godot 4.8's default export compresses them: all 7 files in the practice game's pack are zstd, and the loader
  unpacks them with `PackedByteArray.decompress`.
- Four counts: identifiers, constants, line entries, tokens.
- Identifiers: a length, then UTF-32 characters with every byte XOR `0xb6`.
- Constants: Godot's binary Variant encoding (what `bytes_to_var` reads).
- Line entries for the first token of each line: its line number, and its column. The column is the indentation:
  1 means none, plus one per tab or space.
- Tokens: 5 bytes (type, line), or 8 bytes when the token points at an identifier or a constant
  (type | 0x80 | index << 8, then the line).

No comments, no blank lines and no spacing are stored. So the text we rebuild has one space between tokens and
tabs for indentation, which Godot compiles the same way.

## Results

| Check | Result |
| --- | --- |
| Every game script rebuilt from its tokens, no hooks | 7 scripts in 31 ms; the game runs on all 7 (its autoload too) and every single-player check passes |
| before, `Main.say` | Every message starts with "[hooked]" |
| instead, `Main.spawn_point` | Runs through the hook; the player starts a metre further along |
| after, static `Main._xf_to_array` | 8 calls when saving (car, 6 items, player) |
| after, `Car._physics_process` | Twice the engine force: 300 m instead of 173 m |
| after, `Main.save_game` | Writes the hooks' report next to the save |
| Only hooked scripts rebuilt | 2 scripts, 10 to 13 ms at start |
| Two players, both hooked | Every two-player check passes |

## Traps found

- **A rebuilt `class_name` script must sit at the game's own path.** At any other path (even behind a remap),
  Godot refuses it: "Class "Main" hides a global script class". So the zip holds `scripts/main.gd` itself, plus a
  `scripts/main.gd.remap` pointing at that same path, which replaces the game's remap to the token file.
- **A mod's `mod.gd` must not name the game's classes** (`var car: Car`). It is compiled before the zip is mounted;
  naming `Car` would load the game's own `car.gd` first, and our hooked copy would never be used. Use `Object`
  there, and the game's classes in files the mod loads later.
- **Two copies of the game at once** (a host and a joiner from one folder) would write the same zip. Each running
  game writes its own (`rebuilt-<pid>.zip`), and old ones are cleared.
- The rebuilt scripts stay in the game's user folder as a zip until the next start clears them. That copy of the
  game's code is the player's own and must never be shared.

## Limits (for now)

- Only top-level methods, not methods of inner classes.
- Hooks go around a whole method (before, instead, after), not into its middle. Hooks in the middle would edit
  the rebuilt text the same way, but need a way to say where; not tried yet.
- Tied to the token format: version 101 is Godot 4.8's. Another Godot version may need a small update.
  The game will stay on one Godot version for a while.
- `%UniqueNode` shorthand written back with spaces might not compile; not seen in the practice game.
