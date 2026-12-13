# 6. Risks

What could go wrong, how likely we think it is, and what we do about it. "Likely" and "unlikely" are our guesses.

| Risk | How likely | What we do |
| --- | --- | --- |
| **No date, a long wait.** The Godot version may take a year or more | Likely | Keep Phase 0 small. Keep the Unity work going. Don't build much for a game we can't run |
| **The game changes often at first.** Early builds update a lot; every update can break our hooks. The Unity beta never moved, so we are not used to this | Likely | Few hooks, each with a check that says loudly when it no longer fits. Prefer the developer's own mod support. Test on each new build before releasing |
| **The game has its own multiplayer, and ours is not needed** | Possible | That is fine. Build on it (option M1) instead of competing |
| **The game's multiplayer can't be extended** | Possible | Fall back to our own (M2), or offer only add-ons that don't touch sessions |
| **No way in for C# code.** If the game is C# and loads no mods, we must build an injector; Harmony has had trouble in exported Godot games | Possible | Try it early on our practice game (Phase 0). Ask the developer for a mods folder |
| **The pack is encrypted or the developer is against mods** | Unlikely, unknown | Respect it. Ask first; don't fight it. Without the developer's tolerance a big mod isn't worth building |
| **GDScript is slower.** Per-frame sync in GDScript may cost more than our C# does now | Possible | Measure before rework. Keep hot code in C# or a native extension if the game allows it |
| **Saves don't carry over** | Unknown | Nothing for us to fix; tell players plainly. Don't promise a converter |
| **The Unity beta disappears from Steam** | Possible | The player guide for keeping it (Phase 0). We never host game files |
| **Players split** between the Unity and Godot versions, and between our multiplayer and the game's | Likely for a while | Say clearly in the README which version each release is for. One catalog with a game field |
| **Our effort splits** between two codebases | Likely | The Unity side goes to fixes only once the Godot side is real, and only when Volkan decides |
| **Our tests don't carry over.** Most game-driving tests are for the Unity game | Certain | Write test cases down as plain steps now; the bench's machine-side guards carry over |
| **Wrong facts spread.** People quote our plan as news about the game | Possible | Every claim here has a source and a date. Guesses are marked. Nothing here speaks for the developer |
| **Legal and respect.** Reading or sharing the game's code, using its assets | Low if we keep our rules | Same rules as now: never ship or post the game's code or assets; recovered code is for our own analysis only; other people's mods are never ported or redistributed |
| **Privacy** | Low if we keep our rules | Same rules as now: no machine or host names, no friends' names, in anything public |
