# 4. Options

What we could do, for multiplayer and for mods, and what each costs. The final choice waits for a real Godot build
(see [05-phases.md](05-phases.md)); this page is so we can choose fast when it comes.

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

### What we suggest

Get ready for **M1** first, and keep **M2** as the fallback. The developer says multiplayer is one reason for choosing
Godot, so the game's own multiplayer is likely. Building a competitor before we have seen it would waste work.
Prepare the parts that are useful in both cases: the engine-free code, the mod API design, the catalog.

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

Port by value, after the core works. A first guess at the order, for Volkan to change:

1. **HeadUnit and TvBrowser**: they use the mod API the most and show best what it does. The TV browser's host
   program carries over.
2. **CarTrailer and TrailerHitches**: only if the new game doesn't already have what they add.
3. **MountAnything, CarEditor, BusGut, Maintenance**: YujiroX2 wrote all four and decides about them.
4. **RoadEnd**: the developer plans an optional single long road; RoadEnd may still add its ending.
5. **TerrainChoice**: tied to the Unity game's terrains; probably not ported.
6. **RayTrace**: not maintained; not ported.

## Workshop mods

RevaMP's compat layer for the TLD Loader's Workshop mods is Unity-only. If the new game gets Workshop support or a
community loader, we work with it, as we do now: compatibility only, never porting or redistributing other people's
mods.
