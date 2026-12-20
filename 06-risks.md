# 6. Risks

What could go wrong, how likely we think it is, and what we do about it. "Likely" and "unlikely" are our guesses.

| Risk | How likely | What we do |
| --- | --- | --- |
| **No date.** The maintainer reads the latest screenshots as a nearly finished game, at least three months away; the developer has given no date | Unknown | Learn Godot now (it is useful whenever the game comes). Don't build much for a game we can't run yet |
| **The Unity repository is renamed and a new repository takes its name.** Installed Unity builds read their catalog from `raw.githubusercontent.com/TLD-RevaMP/TLD-RevaMP/refs/heads/dev/packaging/mods.json`. GitHub stops redirecting an old name once a new repository uses it, so every old Unity install would read the Godot repository's catalog, or none | Certain if we rename without preparing | Before the rename: ship a Unity release that reads the catalog from an address that won't move; keep a Unity-compatible `packaging/mods.json` on the new repository's `dev` branch for older installs (Unity entries only, or Godot entries marked so older builds refuse them) |
| **Our community expects RevaMP on Godot quickly**, with its quality-of-life fixes | Likely if the game takes off | Learn Godot now, so Phase 1 takes days. Be honest about what isn't ready |
| **The game changes often at first.** Early builds update a lot; every update can break our hooks. The Unity beta never moved, so we are not used to this | Likely | Few hooks, each with a check that says loudly when it no longer fits. Prefer the developer's own mod support. Test on each new build before releasing |
| **The game's multiplayer is better than ours could be** | Likely | That is fine; we decided to build on it (M1) |
| **The game's multiplayer can't be extended by mods** | Possible | Offer the parts that don't need it (fixes, catalog, mods that work alone). Mods that must match can still be checked before joining |
| **No way in for C# code.** If the game is C# and loads no mods, we must build an injector; Harmony has had trouble in exported Godot games | Possible | Try it early on our practice game (milestone L3) |
| **No help from the developer** | Likely | Decided: we plan on our own loader and test it on our practice game before the release |
| **The pack is encrypted, or the developer objects to mods** | Unlikely, unknown | Respect it; don't fight it. If the developer asks us to stop, we stop |
| **Our own hook loader is harder than it looks.** Rebuilding scripts from the game's binary tokens depends on Godot's token format, which changes between Godot versions | Possible | Prove it on the practice game (L2b) before the release. The game will stay on one Godot version for a while, and we follow it |
| **GDScript is slower.** Per-frame sync in GDScript may cost more than our C# does now | Possible | Measure before rework. Keep hot code in C# or a native extension if the game allows it |
| **Saves don't carry over** | Unknown | Nothing for us to fix; tell players plainly. Don't promise a converter |
| **The Unity beta disappears from Steam** | Possible | The player guide for keeping it (Phase 0). We never host game files |
| **Players split** between the Unity and Godot versions | Likely for a while | Say clearly in each README which version a release is for. One catalog with a game field |
| **Our effort splits** between two codebases | Likely | Decided: after the Godot release, full focus on Godot; the Unity side gets fixes only |
| **Our tests don't carry over.** Most game-driving tests are for the Unity game | Certain | Write test cases down as plain steps now; the bench's machine-side guards carry over |
| **Wrong facts spread.** People quote our plan as news about the game | Possible | Every claim here has a source and a date. Guesses are marked. Nothing here speaks for the developer |
| **Legal and respect.** Reading or sharing the game's code, using its assets | Low if we keep our rules | Same rules as now: never ship or post the game's code or assets; recovered code is for our own analysis only; other people's mods are never ported or redistributed |
| **Privacy** | Low if we keep our rules | Same rules as now: no machine or host names, no friends' names, in anything public |
