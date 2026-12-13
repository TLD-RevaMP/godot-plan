# 4. Options

What we could do, for multiplayer and for mods, and what each costs. Volkan's decisions of 2026-12-13 are marked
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

- **For:** far less code; the developer keeps the core working through updates; one way to play for everyone.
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

This depends on the game, and we can only test it on a real build. In order of preference:

1. **The developer's own mod support**, if there is any (a mods folder, a mod loader, hooks). Use it, don't
   replace it.
2. **Godot Mod Loader**, if the game is GDScript. It is the community standard for Godot games. Our catalog would
   install into its `mods` folder rather than ship a competing loader.
3. **Our own loader**, if the game is C# and loads no mods: a small injector that starts .NET code, then Harmony.
   This is the most work and the least proven (see [03-godot-modding.md](03-godot-modding.md)).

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

## Mod browser and catalog

- **One catalog for both games.** Add a field saying which game a mod is for (`unity-beta` or `godot`), and the
  RevaMP version or game version it needs. The Unity browser ignores Godot entries.
- **Same release flow:** a mod is a GitHub release; the catalog points at it; adding a mod still needs the review
  we do now (README claims, leaks and costs, checked in game).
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
  developer's own Godot terrain tests already have biomes), and RayTrace (not maintained). Volkan expects about two
  more that won't fit; they are named once we see the game.

## Workshop mods

RevaMP's compat layer for the TLD Loader's Workshop mods is Unity-only. If the new game gets Workshop support or a
community loader, we work with it, as we do now: compatibility only, never porting or redistributing other people's
mods.
