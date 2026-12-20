# What a finished Godot game ships

Godot 4.8 stable, the practice games (GDScript and C#) exported for Linux, on our own machines. Checked 2026-12-15.
What a player (and a modder) gets on disk when a Godot game is released, what can be read out of it, and what
that means for RevaMP's loader. Track 1 step 8 (exporting) and Track 2 step 5 (reading a finished game) in
[08-learning-godot.md](../08-learning-godot.md).

Everything below was read from our own exports only. We didn't run any recovery tool: the best-known one is GDRE
Tools ("Godot reverse engineering tools", MIT licence) [5]; what we show is what Godot's own file formats and
.NET's own metadata reader give anyone, and what RevaMP's loader already does.

## A GDScript game

**Two files**: the executable (Godot's release template, unchanged: 74 MB for Linux) and a pack, `game.pck`, with
everything of the game's own. The pack can also be put inside the executable (`binary_format/embed_pck`): then
there is one file, and the pack sits at its end [1].

`practice/tools/pckls.py` lists a pack (Godot's pack format, read from Godot's source [3]; standard library only).
The practice game's, exported the default way:

| In the pack | What it is |
| --- | --- |
| `scripts/*.gdc` | each script as **binary tokens**, compressed (Godot's default) |
| `scripts/*.gd.remap` | text: "this script is at that .gdc" |
| `.godot/exported/.../*.scn` | each scene, as a binary resource |
| `project.binary` | the project settings, binary |
| `.godot/global_script_class_cache.cfg` | text: every `class_name`, its script and base class |
| `.godot/uid_cache.bin` | resource ids |

Nothing in it is hidden: every file's path, size and place are in the pack's directory, and the scripts' tokens
carry every name the developer wrote.

### Scripts: text, tokens or compressed tokens

The export preset's script mode has three choices [4]: text, binary tokens ("faster loading"), and compressed
binary tokens ("smaller files", the default). The practice game's pack: 113 KiB with text scripts, 270 KiB with
tokens, 86 KiB with compressed tokens.

**What tokens keep:** `tools/exportcheck.py` lets RevaMP's loader turn every script back into text from its tokens
(as it does to hook a method, milestone L2b) and compares that with the game's source:

| Script | Lines | Comment lines | Lines rebuilt | Names missing from the rebuilt text |
| --- | --- | --- | --- | --- |
| car.gd | 226 | 21 | 183 | none |
| main.gd | 471 | 38 | 369 | none |
| terrain.gd | 490 | 51 | 370 | none |
| test_runner.gd | 1044 | 71 | 862 | none |
| (all 8 scripts) | | | | none |

Every class, method, variable and constant name comes back, with the code's whole structure; only the comments,
blank lines and the layout within a line are gone. Tokens are a faster format, not a protection.

### Encryption

Godot can encrypt a pack with a 256-bit AES key, but only with export templates the developer builds from source
with that key compiled in; the official templates can't read an encrypted pack. Godot's documentation says it
plainly: "the key needs to be stored in the binary" [2]. A filter chooses which files are encrypted (none by
default), and the pack's directory (file names, sizes) can be encrypted too.

We built a Linux release template with a key (from Godot's source, about 10 minutes on 6 cores) and exported the
practice game encrypted:

| | Files an outside reader sees | Their names | Their contents |
| --- | --- | --- | --- |
| not encrypted | 23 | yes | yes |
| encrypted, directory readable | 23 | yes | no |
| encrypted, directory encrypted too | only how many | no | no |

**RevaMP's loader still works on an encrypted game**, both ways: it rebuilt and hooked the scripts and the game's
checks passed. The loader runs inside the game and reads the game's files through Godot, which decrypts them for
it with the key in the executable. Encryption keeps out tools that read the pack from outside, not code the game
itself runs.

That has a consequence we fixed: the loader writes the scripts it hooks, as text, into a zip in the game's user
folder and mounts it over the game's own. With an encrypted game, that zip is the developer's code made readable.
The loader now deletes it when the game ends (a crash leaves it until the next start, which removes old ones).

**For RevaMP this is a decision for later, not a technical problem**: if The Long Drive's Godot version ships
encrypted, the developer has said they don't want its code read. Hooking it would still work; whether we should
is for the maintainer and, ideally, the developer.

### Every export variant, with RevaMP's loader

`tools/exportcheck.py` exports the practice game each way and runs it with RevaMP's loader and the hookdemo mod
(one hook of each kind, as L2b checks):

| Variant | Pack | The loader hooks the game |
| --- | --- | --- |
| text scripts | 113 KiB, scripts as `.gd` text | yes |
| binary tokens | 270 KiB | yes |
| compressed binary tokens (the default) | 86 KiB | yes |
| pack embedded in the executable | none: inside the executable | yes |
| encrypted (custom template) | 87 KiB, contents encrypted | yes |
| encrypted, directory too | 87 KiB, names encrypted | yes |

The first run with text scripts failed: the loader's hooker expected the detokenizer's spacing (`func say (`), not
hand-written text (`func say(text: String)`). It now reads both. A game that ships text scripts is the easiest case
for modders anyway: the source is right there.

## A C# game

**The executable, a small pack and a folder**, `data_<Game>_linuxbsd_x86_64/`:

- The pack (2 KB for the practice game) holds the scenes and settings, and each C# script only as a one-byte
  placeholder: the code isn't in it.
- The folder holds **the whole .NET runtime**: 192 files, 86 MB (CoreCLR, the JIT, the class library), Godot's
  `GodotSharp.dll`, and the game's own assembly (`PracticeCs.dll`) with its `.pdb` (debug symbols).

`practice-cs/tools/asmlist/` (a small program on .NET's own `System.Reflection.Metadata`, no packages) lists what
the assembly shows: every type, field and method by name, each method's compiled code (IL), and the string
literals. IL is what .NET decompilers turn back into C#: for a C# game, that is the normal way modders read it
(RevaMP's L3 patches it with Harmony at runtime, from the same names).

**The `.pdb` that Godot's export puts next to the game** adds, for the practice game:

- the source file of every method and the line of every statement (191 line mappings);
- the full source of the 16 files Godot's C# source generators make (not the developer's own `.cs` files);
- **the absolute paths of the source files on the machine that built the game**, 20 of 20: whatever the
  developer's folders are called, user name included, ships to every player unless the `.pdb` is left out.

## What it means for RevaMP on Godot

- **GDScript game, any export mode, even encrypted:** RevaMP's loader gets in and hooks methods; no file of the game
  changes. Mods see the game's names exactly as the developer wrote them, so hooks by name are stable as long as
  the developer doesn't rename things.
- **C# game:** the game's code is a normal .NET assembly with full names next to the executable. L3's way in
  (our shim, Harmony) needs nothing more.
- **Modders will read the game's code**, from tokens or IL, as they read the Unity game's today. RevaMP's rule that
  we never ship or publish the game's code stays: the loader rebuilds scripts on the player's machine, from the
  player's copy, and now removes them again.
- **Encryption is the one open question**, and it is about permission, not technique (see above).

## Not checked

- A Windows export (the pack format is the same; the executable and the .NET folder differ).
- Exports for consoles or the web.
- What the third-party recovery tools do with the same files.
- Pack patches (Godot 4.6+ can ship delta patches to a pack: `FILE_DELTA` in the format): no practice export used
  them.

## Traps

- **`func m(` and `func m (`**: code that edits GDScript text must not assume one spacing. Detokenized text has a
  space between all tokens; hand-written text doesn't.
- **Parameter names**: `text: String` (hand-written) and `text : String` (detokenized) must give the same name.
- **A decrypted copy outlives the game** if a tool that reads through the engine writes files: clean them up.
- **The `.pdb` is exported by default** with a C# game; what's in it (paths, generated sources) is easy to miss.

## Sources

- [1] Godot documentation, "Exporting projects" (PCK files, embedding): <https://docs.godotengine.org/en/4.6/tutorials/export/exporting_projects.html>
- [2] Godot documentation, "Compiling with PCK encryption key": <https://docs.godotengine.org/en/4.6/engine_details/development/compiling/compiling_with_script_encryption_key.html>
- [3] Godot source 4.8-stable, `core/io/file_access_pack.cpp` and `.h` (the pack format, versions 2 to 4)
- [4] Godot source 4.8-stable, `editor/export/editor_export_preset.h` and `editor/export/project_export.cpp` (script
  export modes; compressed binary tokens is the default)
- [5] GDRE Tools: <https://github.com/GDRETools/gdsdecomp>
