# 5. Phases

What we do now, and what has to wait for a real Godot build. The game's YouTube channel has posted "December 25"
(2026-12-18) without saying what comes out (see [01-what-we-know.md](01-what-we-know.md)). Phase 1, planned to the
hour for that day, is [09-day-one.md](09-day-one.md).

Until the Godot version is out, RevaMP for the Unity beta carries on as now. After it is out, full focus moves to
Godot (see [the end of this page](#after-the-godot-release)).

## Phase 0: before any Godot build (now)

1. **Learn Godot. This is the main work now.** Make games in it and mod them, on a practice game of our own. The
   tracks and milestones are in [08-learning-godot.md](08-learning-godot.md).
2. **Keep this plan current.** Check the sources in [01-what-we-know.md](01-what-we-know.md) about once a month,
   and when Steam or the game's YouTube channel shows something new.
3. **The catalog's game field.** Add a field to `packaging/mods.json` saying which game a mod is for, defaulting to
   the Unity beta, and ship a Unity release whose browser understands it.
4. **A stable catalog address** (only if the repository is renamed; decision 8 is reopened, see
   [07-decisions.md](07-decisions.md)). Installed Unity builds read their catalog from the `TLD-RevaMP/TLD-RevaMP`
   repository's `dev` branch. Before that repository is renamed (decision 8), a Unity release must read the catalog
   from an address that won't move. See [06-risks.md](06-risks.md).
5. **The mod API, next version, written down.** What it does in engine-neutral terms (registering, records, edits,
   ownership, events, clock, settings, limits), on top of a game that has its own multiplayer. No code until L4 in
   [08-learning-godot.md](08-learning-godot.md) shows how a mod joins Godot's multiplayer.
6. **Keep the Unity beta playable: done (2026-12-19),** `docs/KEEP-UNITY.md` in the RevaMP repository. A short player guide for keeping the current beta after Steam switches the game
   over: back up the game folder, and fetch the beta build again with the player's own Steam account (the same way
   `docs/OLD2023-FROM-STEAM.md` fetches the 2023 build). We never host game files.
7. **Tell people.** The plan is public; point the RevaMP README and the community at it.

## Phase 1: the first Godot build we can run

This may be a beta branch, a playtest or the release itself.

1. **Find out what it is** (a day or two): Godot version, GDScript or C#, whether the pack is encrypted, how its
   multiplayer works, Steam integration, a mods folder, a Linux build, how saves are stored. Write it into
   [01-what-we-know.md](01-what-we-know.md) with the build number.
2. **Load one line of our code.** The smallest mod that starts and writes to a log, by the route that fits (see
   [04-options.md](04-options.md#how-our-code-gets-into-the-game)). If Phase 0 went well, this takes hours, not weeks.
3. **Decide the loader route and the API language** with the maintainer, now that we know the game's language.
4. **Test bench.** Point the bench's launch guard and admission at the new game, in its own test copies, as now.

## Phase 2: the core

1. Loader, settings and the in-game mod browser with the catalog.
2. The bug report bundle.
3. **Quality-of-life fixes**: play the game, list what players miss, measure, fix. This is what our community will
   look for first.
4. The mod API over the game's own multiplayer: shared mod objects, mods that must match at join.
5. Tests: the bridge for driving the game from scripts, then two-player checks.

## Phase 3: mods and the rest

1. Our mods, all that make sense on Godot (see [04-options.md](04-options.md#our-own-mods)).
2. Help other catalog authors move their mods, if they want to.
3. Performance work, only where the new game is measured slow.
4. Admin tools, replay, cinematic camera, VR as a separate mod: only where the game lacks them.

## After the Godot release

Full focus on Godot. The Unity version gets fixes only, and only when something is badly broken: few players are
expected to stay on it if the Godot version takes off. The Unity repository is renamed then (decision 8), after the
catalog address is safe.
