# TLD RevaMP and the Godot version of The Long Drive

The Long Drive's developer is remaking the game in the Godot engine. Today's game, and everything TLD RevaMP and our
mods are built on, is Unity. This repository is our plan for what happens to RevaMP and the mods when the Godot
version comes out, so that everyone involved works from the same page.

This is a plan, not news about the game. Everything we say about the game has a source and a date. Guesses are
marked as guesses. Nothing here speaks for the developer.

## Status (2026-12-19)

- **December 25.** On 2026-12-18 the game's official YouTube channel posted a picture with "DECEMBER 25" and no
  words around it; it doesn't say what comes out or name the engine. There is no Steam news post or branch yet.
  What we do that day is [Day one](09-day-one.md). Everything else we know is in [what we know](01-what-we-know.md).
- **We plan a Godot RevaMP.** The maintainer settled the main questions on 2026-12-13: see [the decisions](07-decisions.md).
- **The current focus is learning Godot:** making games in it and modding them, on a practice game of our own, so we
  are ready on day one. See [08-learning-godot.md](08-learning-godot.md). Milestones L1 to L6 are done: the
  [practice game](practice/) has a car, a road, items, saving and two-player multiplayer; a mod gets into its
  release build from outside; RevaMP's own loader hooks the game's methods in a default (token) build; in the
  [C# practice game](practice-cs/) our own shim and Harmony patch a C# release build, on Linux and on Windows
  under Proton; (L4) mods share their own objects over the game's own multiplayer, and players whose mods differ
  are refused at join; (L5) RevaMP's bug report bundle and a catalog mod browser work on the practice game;
  (L6) our test scripts drive the game through RevaMP's test bridge; and every check passes on both of Godot's
  physics engines, also with car wheels of the game's own in the style of Unity's WheelCollider; the terrain
  is built on worker threads with levels of detail; and the game stays precise 5000 km out with a floating origin,
  in multiplayer and for mods.
- **RevaMP for the Unity beta carries on** until the Godot version is out. After that, full focus on Godot.

## Read in this order

1. [What we know](01-what-we-know.md): what the developer has said, with sources.
2. [What we have](02-inventory.md): every part of RevaMP and our mods, and what the switch does to it.
3. [How Godot games are modded](03-godot-modding.md): the ways in, and what they mean for multiplayer.
4. [Options](04-options.md): for multiplayer, the mod API, the catalog and our mods.
5. [Phases](05-phases.md): what we do now, and what waits for a build.
6. [Risks](06-risks.md).
7. [Decisions](07-decisions.md): what the maintainer decided, and what is still open.
8. [Learning Godot](08-learning-godot.md): the current focus. Notes go in [notes/](notes/).
9. [Day one](09-day-one.md): the plan for December 25, the tools, and the line we don't cross.

## In one paragraph

On Unity, RevaMP is a multiplayer mod and an optimisation mod. Neither carries over: the Godot version is rewritten
with multiplayer in mind, and our optimisations patch Unity code that is gone. So on Godot we build on the game's
own multiplayer, and RevaMP becomes quality-of-life fixes, the mod browser and catalog, a mod API on top of the
game's multiplayer, our mods, and what we learn about modding Godot, shared with other modders. To be ready when the
game comes out, we are learning Godot now.

## Licence

The practice game and any other code here are GPL-3.0 ([COPYING](COPYING)), like TLD RevaMP.

## Rules for this repository

- Every claim about the game has a source and a date. Guesses are marked.
- No game code or assets, from either version, ever. Our own analysis stays our own.
- Other people's mods are theirs: we plan for compatibility, never for porting or redistributing them.
- No names of private machines, accounts or playtesters.

## Contributing

Corrections and new sources are welcome as pull requests or issues. Please add the link and the date.
