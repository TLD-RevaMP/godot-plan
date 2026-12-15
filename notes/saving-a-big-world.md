# Saving and loading a world of many objects

Godot 4.8 stable, the GDScript practice game, headless on the test bench (Jolt, the drivetrain car). Checked
2026-12-15. The Long Drive's world fills up with things players leave behind. Until now, the practice game saved only
its six named items. This step saves 10,006 items, loads them back every way, and measures what each way costs.

## The save, version 2

`Main.save_data()` holds the car, the player, and every item with its name, kind, whether it was at rest (asleep, or
frozen with no ground under it), and its transform in world coordinates (64-bit, see
[far-from-the-origin.md](far-from-the-origin.md)). Items are kept as flat packed arrays: one list of names, one of
kinds, one of rest bits, and one of numbers, 7 per item.

- **Formats** (`practice/save/format`): `json` (text), `binary` (Godot's `var_to_bytes`), `zstd` (the same,
  compressed). Loading tells them apart by their first bytes.
- **Writing** goes to `<save>.new`, which is then renamed over the old save, so a crash while writing leaves the old
  save whole.
- **Loading** puts every item where the save says: it moves the ones that exist, makes the missing ones, and removes
  the ones the save doesn't have. Items that were at rest are put back to sleep, so a loaded world doesn't wake up
  everything to fall and settle again. A version 1 save (the six named items) still loads.
- **In the background** (`Main.save_game_in_background`): only gathering the world happens on the main thread.
  Encoding and writing run on a worker thread (`WorkerThreadPool`), and `save_written` is signalled when done.
- **Budgeted loading** (`practice/save/load_budget_usec`): the items are put into rings of 16 m around where the
  player will be. The nearest ones are made at once and the rest a few milliseconds a frame, nearest first.

## Results

`practice/tools/saveload.py` (`--test=saveload --crowd=10000`), run `saveload-20261215-100218`, every check passing:

| Saving 10,006 items | file | main thread | of which gathering | encoding |
| --- | --- | --- | --- | --- |
| JSON | 1.22 MB | 65 ms | 38 ms | 27 ms |
| binary | 0.74 MB | 36 ms | 33 ms | 3.0 ms |
| zstd | 0.25 MB | 40 ms | 33 ms | 7.5 ms |
| zstd, in the background | 0.25 MB | 33 ms | 33 ms | (worker: 9 ms; written 6 frames later) |

| Loading into a changed world (about 860 moved, 1000 removed, 5 added) | main thread | of which decoding |
| --- | --- | --- |
| JSON | 287 ms | 29 ms |
| binary | 277 ms | 5 ms |
| zstd | 283 ms | 9 ms |
| binary, budgeted (4 ms a frame) | first frame 36 ms, then 4 ms frames; all made in 1.8 s (253 frames) | 4 ms |

- **Every item comes back** in each format: none missing, none extra, right kinds, positions to under a millimetre
  (rotations within 0.06°).
- **Position 5000 km out:** all three formats keep it exactly. JSON needs `full_precision`: Godot's JSON otherwise
  writes about 14 significant digits (here 1 nm off; at greater distances with finer detail, more).
- **Packed arrays in JSON:** Godot's `JSON.stringify` doesn't write a packed array as a JSON array, and loading it
  back failed. The JSON save turns them into plain arrays first.
- **Asleep again after loading:** 8 of the 9984 items at rest moved more than 5 cm in the 2 s after loading. They
  were pushed by the 22 items that were still moving when the world was saved, which carry on, as they should.

### What costs what

- **Gathering is the cost of saving**, not the format: 33 ms on the main thread to read 10,000 transforms and convert
  them to world coordinates in GDScript. Encoding JSON adds 27 ms; binary 3 ms. A background save takes the encoding
  and the disk off the main thread, but not the gathering.
- **Loading is the cost of nodes**: about 28 µs an item to find it by name, place it and put it to sleep, or to make
  it. Decoding is small next to that (5 ms binary, 9 ms zstd, 29 ms JSON).
- **Budgeted loading** makes the 30 m around the player at once (18 items here) and the rest over 1.8 s, with frames
  of 12 ms at worst. Its first frame is still 36 ms, a sixth of loading everything at once, but more than the budget:
  sorting 10,000 entries into rings in GDScript is the cost. That part could move to a worker thread.

## For RevaMP

- A mod that adds objects to the world needs its own place in the save. The practice game's save is a dictionary, so
  a hook on `save_data` (after) can add a key and a hook on `load_game` can read it. A save with a key the game
  doesn't know still loads in the unmodded game, because the game reads only its own keys.
- Saves in world coordinates and 64-bit numbers keep far-out worlds exact. A game that saved 32-bit local positions
  would not, and a mod could fix that only with hooks on both sides.

## Not checked

- Mods' data in saves (above); a save from a newer version (refused, as now).
- Saving while items are carried, or while another player is in the game (later, with the two-player tests).
- Loading on a worker thread (only the decoding could go there; nodes must be made on the main thread).

## Sources

- Godot source 4.8-stable, `core/io/json.cpp` (`full_precision`) and `core/variant/variant_utility.cpp`
  (`var_to_bytes`, `bytes_to_var`).
