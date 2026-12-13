# 7. Open decisions for Volkan

Each has a suggestion. None blocks the Unity work. Questions 1 to 6 can be settled now; 7 to 10 wait for a Godot
build.

## Now

1. **Do we plan a Godot RevaMP at all?**
   Suggestion: yes, plan it, but commit to building it only after we have seen the first build (Phase 1).

2. **Who sees this plan, and when?** The repo is private for now.
   Suggestion: contributors and catalog-mod authors now; public once the first Godot build is out, so players
   can follow and nobody mistakes our guesses for news.

3. **The practice Godot game** (Phase 0, item 6): build it now?
   Suggestion: yes, small, on the test bench. It answers the hardest unknowns before the real build exists.

4. **The catalog's game field** (Phase 0, item 4): add it now?
   Suggestion: yes. It costs little and nothing changes for players.

5. **Licence for the Godot work.**
   Suggestion: GPL-3.0 as now. Godot itself is MIT, which is compatible.

6. **Contacting the developer.** Who, when, and what to ask.
   Suggestion: one short, polite message from Volkan after the first public Godot build, asking whether mod support is planned
   and whether a multiplayer mod is welcome. Not before: the developer has said talk means little until the
   update is out.

## When we have a build

7. **Multiplayer: build on the game's (M1) or our own (M2)?** See [04-options.md](04-options.md#multiplayer).
   Suggestion: M1 if the game's multiplayer exists and can be extended; otherwise M2.

8. **Name and home.** Keep the name "TLD RevaMP" for the Godot work? Same repository or a new one?
   Suggestion: same name; a new repository under the org when Godot code starts, so the Unity repo stays clean.

9. **Which of our mods first?** See [04-options.md](04-options.md#our-own-mods).
   Suggestion: HeadUnit and TvBrowser first.

10. **When does the Unity work go to fixes only?** See [05-phases.md](05-phases.md#when-does-the-unity-work-stop).
    Suggestion: when the Godot version is out, playable and RevaMP runs on it; fixes only for as long as players
    can get the Unity beta.
