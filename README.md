# TLD RevaMP and the Godot version of The Long Drive

The Long Drive's developer is remaking the game in the Godot engine. Today's game, and everything TLD RevaMP and our
mods are built on, is Unity. This repository is our plan for what happens to RevaMP and the mods when the Godot
version comes out, so that everyone involved works from the same page.

This is a plan, not news about the game. Everything we say about the game has a source and a date. Guesses are
marked as guesses. Nothing here speaks for the developer.

## Status (2026-12-13)

- **The Godot version has no release date.** It hasn't been announced through Steam news, and no Steam branch has it.
  What we know comes from the developer's forum replies and test videos.
- **RevaMP for the Unity beta carries on as before.** Releases, fixes and mods continue.
- **We are in Phase 0:** preparing what is useful whatever the new game turns out to be. Most real work has to
  wait for a build we can run.

## Read in this order

1. [What we know](01-what-we-know.md): what the developer has said, with sources.
2. [What we have](02-inventory.md): every part of RevaMP and our mods, and what the switch does to it.
3. [How Godot games are modded](03-godot-modding.md): the ways in, and what they mean for multiplayer.
4. [Options](04-options.md): for multiplayer, the mod API, the catalog and our mods.
5. [Phases](05-phases.md): what we do now, and what waits for a build.
6. [Risks](06-risks.md).
7. [Open decisions](07-decisions.md): the questions for Volkan.

## In one paragraph

Almost none of RevaMP's code will run on the Godot game: it patches the Unity game's own code, and that code is
gone. What carries over is what we learned: how to keep a shared world in sync with players far apart, how
ownership moves between players, how mods must match, how a catalog installs mods, how to test all of it. The
developer says multiplayer is one reason for choosing Godot, so the game may well have its own. Our first choice is to
build on it rather than compete; our own multiplayer is the fallback.

## Rules for this repository

- Every claim about the game has a source and a date. Guesses are marked.
- No game code or assets, from either version, ever. Our own analysis stays our own.
- Other people's mods are theirs: we plan for compatibility, never for porting or redistributing them.
- No names of private machines, accounts or playtesters.

## Contributing

Corrections and new sources are welcome as pull requests or issues. Please add the link and the date.
