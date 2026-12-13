# 5. Phases

What we can do now, and what has to wait for a real Godot build. No phase has a date: the game has none
(see [01-what-we-know.md](01-what-we-know.md)).

**The Unity work goes on as it is through every phase.** RevaMP for the Unity beta keeps its releases, fixes and
mods. Nothing here takes work away from it until Volkan decides otherwise.

## Phase 0: before any Godot build (now)

Small, cheap steps that are useful whatever the game turns out to be.

1. **This plan.** Keep [01-what-we-know.md](01-what-we-know.md) current: check the sources about once a month and
   when Steam shows a new post or branch.
2. **Keep the Unity beta playable.** Write a player guide for keeping the current beta after Steam switches the
   game over: back up the game folder, and how to fetch the beta build again from Steam with the player's own
   account (the same way `docs/OLD2023-FROM-STEAM.md` fetches the 2023 build). We never host game files.
3. **Mod API, next version, written down.** Describe what the API does in engine-neutral terms (registering, records,
   edits, ownership, events, clock, settings, limits). No code yet.
4. **Catalog field.** Add an optional field to `packaging/mods.json` saying which game a mod is for, defaulting to the
   Unity beta. The Unity browser keeps working unchanged.
5. **Engine-free code, gradually.** When we touch one of the 48 engine-free networking files anyway, keep it free of
   Unity and game types and covered by unit tests. No big refactor for this.
6. **A practice target.** Make a tiny Godot 4 driving test game of our own (a car, items, a road; our own code and
   art, nothing from The Long Drive). Use it to try the ways in:
   - an `override.cfg` autoload and Godot Mod Loader hooks, in a GDScript build;
   - our own .NET injector and Harmony, in a C# build;
   - a test session with two copies on one machine.

   This turns the unknowns in [03-godot-modding.md](03-godot-modding.md) into things we have tried, and gives the
   test bench a Godot target. It runs on the test bench only.
7. **Tell people.** Let contributors and the authors of catalog mods know this plan exists, once Volkan decides who
   sees it.

## Phase 1: the first Godot build we can run

This may be a beta branch, a playtest or the release itself.

1. **Find out what it is** (a day or two): Godot version, GDScript or C#, whether the pack is encrypted, whether it
   has multiplayer, Steam integration, a mods folder, a Linux build, how saves are stored. Write it into
   [01-what-we-know.md](01-what-we-know.md) with the build number.
2. **Load one line of our code.** The smallest mod that starts and writes to a log, by the route that fits
   (see [04-options.md](04-options.md#how-our-code-gets-into-the-game)).
3. **Decide.** With Volkan: M1 (build on the game's multiplayer) or M2 (our own), the loader route, and the API
   language. See [07-decisions.md](07-decisions.md).
4. **Test bench.** Point the bench's launch guard and admission at the new game, in its own test copies and
   prefixes, as now.

## Phase 2: the core

1. Loader and settings.
2. Bug report bundle (the most useful tool for players and for us, and small).
3. Mod browser and catalog, installing into whatever loader we use.
4. Multiplayer: either the add-ons on top of the game's own (M1) or our own session (M2), starting with players
   seeing each other, then cars and items.
5. The mod API, on the decided base.
6. Tests: a bridge for driving the game from scripts, then the two-player checks we rely on now.

## Phase 3: mods and the rest

1. Our own mods, in the order agreed (see [04-options.md](04-options.md#our-own-mods)).
2. Help other catalog authors move their mods, if they want to.
3. Fixes and performance work for the new game, measured first.
4. VR, replay, cinematic camera: only if the game doesn't already do them.

## When does the Unity work stop?

Not before the Godot version is out and playable, and not before Volkan says so. Until then, RevaMP keeps releasing
for the Unity beta. After that, a reasonable default is fixes only for as long as players can still get the beta.
