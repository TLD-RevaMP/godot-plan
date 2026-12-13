# Mods in the game's own multiplayer (L4)

Godot 4.8 stable, the GDScript practice game's release build, RevaMP's loader (`practice/mods/revamp`). Checked
2026-12-13 on the test bench with a host and a joiner on one machine; `practice/tools/l4check.py` checks it from
scratch. The game's own multiplayer is Godot's `SceneMultiplayer` over ENet. Nothing in the game's code is hooked
for any of this.

## Mods must match

Godot has a step for checking a joiner before the game hears about it: `SceneMultiplayer.auth_callback`. RevaMP's
loader sets it at start (`mp.gd`):

1. When the joiner connects, its loader sends its identity: RevaMP's version and, for every mod, its name, its
   version (`const VERSION` in the mod) and a hash of its files.
2. The host's loader compares that with its own. If they match, it lets the joiner in (`complete_auth`). If not, it
   sends the reason and disconnects the joiner a second later.
3. The game's own `peer_connected` fires only for joiners that were let in, so the game never makes a player for a
   refused joiner.

The reason is written for people: "beacon is 0.1.0 here, 0.2.0 on the joiner", "the joiner lacks X", "the joiner has
Y, the host doesn't", or "the same version but not the same files".

This works because `auth_callback` lives on the MultiplayerAPI object, which the game keeps; the game only swaps the
network peer in it. If a real game set its own `auth_callback` (for Steam tickets, say), we would have to chain onto
it, which needs a hook.

## Shared mod objects

A mod registers a type, then shares objects of it (`mp.gd`, `shared_object.gd`):

```gdscript
func register(loader):
	loader.register_type("beacon", _create, _apply)   # what it looks like; how a new state shows

# later, on any machine:
loader.mp.share("beacon", position, {"colour": "#ff3020"})
loader.mp.edit(beacon, {"colour": "#2060ff"})
```

- **Creating:** the host creates every shared object through a `MultiplayerSpawner` that lives under the loader's
  own node, at the same path on every machine. A joiner's `share` is a request to the host. Godot's spawner also
  replays existing objects to players who join later (Godot's behaviour; not tested here).
- **Owning:** the player who shared an object owns it. Their machine sends its position (always) and its state
  (when it changes) through a `MultiplayerSynchronizer`.
- **Changing:** the owner changes the state directly. Anyone else's `edit` is a request sent to the owner, who
  carries it out; the new state then reaches everyone.
- **Limits:** only registered types, finite positions, at most 100 objects per player.

## Results

| Check | Result |
| --- | --- |
| The game's own two-player checks, with the join check and the beacon mod on both machines | All pass |
| The joiner shares a red beacon | It appears on both machines, owned by the joiner, in exactly the same place |
| The joiner makes it blue | The host sees blue |
| The host asks for green (not its beacon) | The owner carries it out; both machines see green |
| A joiner whose beacon says 0.2.0 joins a host with 0.1.0 | Refused, with the reason on both machines; the game never makes a player for it |

## Next to the Unity MpApi

| Unity MpApi | Here |
| --- | --- |
| `RegisterMod`, mods must match at join | Mod identity and Godot's join check |
| `RegisterType`, `Share` | `register_type`, `share` |
| Records (Write/Read) | A state Dictionary, synced when it changes |
| `RequestEdit`, `OnEdit` | `edit` (no veto by the owner yet) |
| Ownership hand-over, the host taking over when an owner leaves | **Not yet.** A leaving player's objects keep a gone owner |
| Events, shared clock, session settings, replay channels, far store | **Not yet** |

## Traps

- **Disconnect only a joiner that is still waiting** (`get_authenticating_peers()`). A joiner can already be gone when
  the delayed disconnect runs, and Godot logs an error.
- **A test driver in the mod, not in the game.** The game's own test runner doesn't know about mods; the beacon mod
  carries its own two-player test, started with `--revamp-test=l4`.
