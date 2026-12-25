# 7. Decisions

The maintainer decided these on 2026-12-13. The few questions still open are at the end.

## Decided

1. **We plan a Godot RevaMP.** We have to: if the Godot version takes off, players will expect RevaMP there, at
   least its quality-of-life fixes.

2. **The plan is public.** Players and other modders can read and follow it.

3. **We learn Godot now.** This is the current focus: Godot's ins and outs, for making games and for modding them,
   with a practice game of our own. It is what gives us a head start in the Godot modding scene. See
   [08-learning-godot.md](08-learning-godot.md).

4. **The catalog gets a "which game" field.** One catalog, with each mod marked for the Unity beta or for Godot.

5. **The licence stays GPL-3.0.** Godot itself is MIT, which is compatible.

6. **We plan on our own.** We don't expect official mod support, a mod loader or hooks from the developer, and
   nothing in this plan waits for them. RevaMP brings its own loader (see
   [04-options.md](04-options.md#how-our-code-gets-into-the-game)). The maintainer may still write to the developer, with no
   expectations.

7. **Multiplayer: we build on the game's own.** The Godot version was rewritten with multiplayer in mind, so we
   don't write our own session. RevaMP adds to it where that helps (mods that must match, shared mod objects,
   admin tools, bug reports). Our own multiplayer (option M2 in [04-options.md](04-options.md)) is no longer
   planned.

8. **Reopened (2026-12-25): one repository or two.** First decided (2026-12-13): the Godot work keeps the name
   "TLD RevaMP" and the Unity repository is renamed (for example `TLD-RevaMP-Unity`), after the catalog trap in
   [06-risks.md](06-risks.md) is dealt with (installed Unity builds read their catalog from the current repository's
   name). The maintainer now leans to **one repository, TLD-RevaMP, with a Unity branch and a Godot branch**, and no rename.
   That also removes the catalog trap. Not settled yet.

9. **We port all our mods that make sense on Godot.** Not ported: TerrainChoice and a terrain mod still in
   development, because they are built on the Unity game's own terrain. RayTrace isn't maintained and isn't ported.

10. **After the Godot release, full focus is on Godot.** The Unity version gets fixes only, and not much of that: few
    players are expected to stay on it if the Godot version takes off.

## Also settled

- **Optimisations don't carry over.** RevaMP's performance work targets the Unity game's code. On Godot we measure
  the new game first and only fix what is slow there.
- **VR:** if the game has no VR mode, a VR mod could be a separate mod in the catalog, not part of RevaMP. Not
  planned for now. The developer has named VR as one reason for choosing Godot
  ([01-what-we-know.md](01-what-we-know.md)), so the game may get its own.

## Still open

- **Two more mods that may not port.** The maintainer expects two more besides TerrainChoice and the terrain mod; to be named
  once we see the game.
- **When the Unity repository is renamed.** Suggestion: only after a Unity release that reads its catalog from a
  stable address (see [06-risks.md](06-risks.md)), and not before the Godot version is out.
- **What else RevaMP offers on Godot.** A first list is in [04-options.md](04-options.md#revamp-on-godot); it is
  settled once we have seen the game.
