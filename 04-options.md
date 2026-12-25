# 4. Options

What we could do, for multiplayer and for mods, and what each costs. The maintainer's decisions of 2026-12-13 are marked
**Decided**; the full list is in [07-decisions.md](07-decisions.md).

## RevaMP on Godot

On Unity, RevaMP is a multiplayer mod and an optimisation mod. On Godot neither carries over: the game has its own
multiplayer, written with multiplayer in mind, and our optimisations target code that is gone. So RevaMP on Godot
is something else. A first list, settled once we have seen the game:

- **Quality-of-life fixes** for the new game: what players miss, measured and fixed there. This is what our community
  will expect first.
- **The mod browser and catalog:** find, install, update and switch mods from inside the game, for our mods and
  anyone else's.
- **The mod API:** shared mod objects over the game's own multiplayer, and mods that must match when a player joins.
- **Our mods,** ported (see [Our own mods](#our-own-mods)).
- **Bug reports:** the one-key report bundle.
- **Tools for other modders:** what we learn about modding Godot (see [08-learning-godot.md](08-learning-godot.md)),
  written down and shared.
- **Maybe:** admin tools, replay and the cinematic camera, if the game lacks them; a VR mod as a separate catalog mod
  if the game has no VR.

## Multiplayer

### M1. Build on the game's own multiplayer

If the Godot version ships with multiplayer, RevaMP adds what it lacks: more players, players far apart, a
dedicated server, mods that must match, mod objects shared through our API, admin tools, bug reports.

- **For:** far less code; the game keeps its own multiplayer working through updates; one way to play for everyone.
- **Against:** we depend on how open the game's multiplayer is. If it can't be extended, M1 shrinks to small add-ons.
- **Carries over:** the mod API's shape, mods-must-match, the catalog, admin and bug-report designs.

### M2. Our own multiplayer again, as a mod

Rebuild the RevaMP session for the Godot game: our own transport, our own protocol (version 1 again), hooks into
the game's code.

- **For:** we control everything; we already know how to do it, and much of the design and the engine-free code
  carries over.
- **Against:** the biggest job by far. Every game update can break our hooks, and unlike the frozen Unity beta the
  Godot version will change often at first. If the game has its own multiplayer, ours competes with it.
- **When it makes sense:** the game has no multiplayer, or its multiplayer can't do what players want and can't be
  extended.

### M3. Stay on Unity

Keep RevaMP as the Unity beta's multiplayer and do no multiplayer work on Godot.

- **For:** no new work; RevaMP keeps doing what it does well.
- **Against:** players move to the new version; RevaMP slowly loses its players.
- **Note:** this isn't either/or. The Unity work goes on anyway for as long as people play it (see
  [05-phases.md](05-phases.md)).

### Decided: M1

We build on the game's own multiplayer. The Godot version was rewritten with multiplayer in mind, and a competing
session would waste work and split players. M2 stays written down here only in case the game ships without
multiplayer after all.

## How our code gets into the game

**Decided (2026-12-13): our own loader.** We don't count on the developer for mod support, and Godot Mod Loader
can't set itself up on a release build ([notes/modding-an-exported-godot-game.md](notes/modding-an-exported-godot-game.md)).
So RevaMP brings its own way in, for either language:

- **GDScript game:** a small start-up script added through `override.cfg` (tested in L2). It loads RevaMP and the
  mods, and changes the game's methods by swapping node scripts. For hooks inside methods and on static code, the
  loader rebuilds the game's scripts **on the player's own machine** from the game's own files, with our hooks added,
  and loads those instead. We never ship the game's code: only the instructions for where a hook goes. This is the
  Godot version of what Harmony does for us today, and nobody offers it yet. **Proven on the practice game
  (L2b, 2026-12-13):** see [notes/hooks-on-a-token-build.md](notes/hooks-on-a-token-build.md).
- **C# game:** our own injector that starts .NET code, then Harmony. **Proven (2026-12-13)** on a Linux build (L3) and on a
  Windows build under Proton, with the shim as a proxy `avrt.dll` that players just copy into the game folder (L3b). See
  [notes/modding-a-godot-csharp-game.md](notes/modding-a-godot-csharp-game.md).
- **Open: a BepInEx port on top of our injector,** if the game is C#. Modders already know BepInEx. For GDScript it
  can't patch the game, so there our loader only follows its style. To be decided once we have seen the game; see
  [03-godot-modding.md](03-godot-modding.md#harmony-style-patching-for-godot-c).
- **If the game ever gets official mod support or ships a loader,** we work with it instead of around it.

## The mod API

The current API (`TLDRevamp.Multiplayer.dll`, API 8) is small and its ideas are engine-free: register a mod and its
object types, records, edits asked of the owner, ownership, events, a shared clock, session settings.

### A1. Same API, Godot types

Keep the names and the shape; swap Unity's `GameObject` and `Vector3` for Godot's `Node3D` and `Vector3`.

- **For:** our own mods and other authors' mods port with the least thinking. The docs mostly carry over.
- **Against:** if the game is GDScript, a C# API doesn't fit; we would need a GDScript version as well or instead.

### A2. Built on the game's multiplayer

If the game has its own multiplayer, the API becomes a thin layer over it (its spawners and synchronisers), with our
rules on top (limits, mods must match, ownership).

- **For:** small, and it moves with the game.
- **Against:** depends entirely on what the game offers.

### What we suggest

Write the next API down now in engine-neutral terms (what it does, not which types it uses), so it can become A1 or
A2 quickly. Keep the same limits and the same rules for mods that must match.

**First version built on the practice game (L4, 2026-12-13):** mods must match at join, and shared mod objects with
owners and edits, all on top of Godot's own multiplayer (option A2). What is still missing next to the Unity MpApi
is listed in [notes/mod-multiplayer-on-godot.md](notes/mod-multiplayer-on-godot.md#next-to-the-unity-mpapi).

## Mod browser and catalog

- **One catalog for both games.** Add a field saying which game a mod is for (`unity-beta` or `godot`), and the
  RevaMP version or game version it needs. The Unity browser ignores Godot entries.
- **Same release flow:** a mod is a GitHub release; the catalog points at it; adding a mod still needs the review
  we do now (README claims, leaks and costs, checked in game).
- **A first version is built** on the practice game (L5): the field is `"game"`, a mod without it is for the Unity
  beta, and the browser offers only its own game's mods. See
  [notes/bug-reports-and-catalog-on-godot.md](notes/bug-reports-and-catalog-on-godot.md).
- **The in-game browser** is redrawn for the new game. If the game or Godot Mod Loader already has a mod list, we
  feed our catalog into it instead.

## Our own mods

**Decided:** we port all our mods that make sense on the Godot game, after the core works. Order to be set once we
have seen the game.

- **HeadUnit and TvBrowser**: they use the mod API the most and show best what it does. The TV browser's host
  program carries over.
- **CarTrailer and TrailerHitches**: ported unless the new game already has what they add.
- **MountAnything, CarEditor, BusGut, Maintenance**: YujiroX2 wrote all four and decides about them.
- **RoadEnd**: the developer plans an optional single long road; RoadEnd may still add its ending.
- **Not ported:** TerrainChoice and a terrain mod still in development (both built on the Unity game's terrain; the
  developer's own Godot terrain tests already have biomes), and RayTrace (not maintained). The maintainer expects about two
  more that won't fit; they are named once we see the game.

## Workshop mods

RevaMP's compat layer for the TLD Loader's Workshop mods is Unity-only. If the new game gets Workshop support or a
community loader, we work with it, as we do now: compatibility only, never porting or redistributing other people's
mods.
