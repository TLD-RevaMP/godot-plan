# Traps found building the practice game (L1)

Godot 4.8 stable, GDScript, the default physics engine (Godot Physics). Checked 2026-12-13 on the practice game
([../practice/](../practice/)), headless, with the scripted checks. Each trap has what we saw, why, and what we do.

## Physics

### A teleported body hits things with the speed of the jump

- **Seen:** after the player got out of the car and was moved 215 m (by setting its position), the car left at
  12,745 m/s. The car's contact list on that frame showed the player's body.
- **Why:** `CharacterBody3D`, like a frozen `RigidBody3D` in kinematic mode, is a *kinematic* body. When its
  position is set, the physics server gives it the velocity that jump would take in one physics step, and anything
  it touches on that step is hit at that speed.
- **What we do:** `Player.teleport()` turns the collision shape off, moves the body, calls
  `force_update_transform()`, and turns the shape on two physics frames later. Network copies of the car and the
  items freeze in **static** mode, not kinematic, so a position update from the network never throws local objects.
  Another machine's player is drawn but has no collision here (its own machine does its collisions). A carried item
  touches nothing.
- **For modding a real game:** anything a mod moves by setting a position (multiplayer copies, teleports, loading)
  has this problem. Check the freeze mode of every network copy.

### A new position reaches the physics server only at the end of the frame

- **Why:** Godot gathers transform changes and hands them to the physics server later in the frame.
- **What we do:** `force_update_transform()` right after a move when physics must see it at once (before turning a
  shape back on, or before a raycast from the new place).

### A moving rigid body can ignore a transform set from outside the physics step

- **Seen (2026-12-14, found through the L6 bridge):** loading a save with the load key while the car rolled left the
  car where it was; the game said "Loaded". The same load called from a script, or with the car standing, worked.
- **Why, as far as we can tell:** `place()` set `global_transform` and zeroed the velocities from an input handler;
  for a body in motion, the physics server's next step put back its own state.
- **What we do:** `place()` also keeps the transform and sets it again in `_integrate_forces` (on
  `PhysicsDirectBodyState3D`), once, on the next physics step, as Godot's documentation advises for changing a rigid
  body's state. The same key load then brings the car back to within 0.01 m.

### Other physics facts

- `VehicleBody3D` drives toward its **+Z** axis with a positive `engine_force` (measured: the car moved along +Z at a
  ratio of 1.00). Godot's usual "forward" is −Z, so a driver's seat is turned 180°.
- `HeightMapShape3D` heights are absolute: rays hit it at exactly the heights we put in (0.00 m off).
- A project that doesn't set `physics/3d/physics_engine` runs Godot Physics ("DEFAULT"). New projects made in the
  editor from Godot 4.6 on use Jolt. Every check passes on both; see
  [physics-engines-and-own-wheels.md](physics-engines-and-own-wheels.md), which also has the traps of a car with
  wheels of its own (velocity read at rest, impulses in turn, sleeping).

## Multiplayer

- **A synchronizer's authority must be set before `_ready`.** Godot refuses a `MultiplayerSynchronizer` whose
  authority changes in `_ready` on a spawned node ("unable to process the pending spawn since it has no network
  ID"). We create the synchronizer in `_init()` and set the authority in `_enter_tree()`, which passes it to the
  children. Any child node the synchronizer syncs (the head's rotation) must also exist by then, or Godot logs
  "Node 'Head:rotation' not found".
- **`multiplayer.get_unique_id()` before the connection is up** logs "The multiplayer instance isn't currently
  active" every call, and so does `is_multiplayer_authority()`, which asks for the id. A joiner's world objects call
  it every physics frame while connecting (about 200 errors in 3 seconds). Check
  `multiplayer_peer.get_connection_status()` first (`Main.online()` in the practice game).
- **"Ignoring sync data from non-authority"** appears once or twice when the holder of the car or an item changes:
  updates from the old holder that were already on their way. Harmless.
- **`rpc_id(1, ...)` with `call_local`** runs on the host itself, and also when playing alone (Godot's offline peer
  counts as the host, id 1). So one code path serves single player and multiplayer.
- A `MultiplayerSynchronizer` on a node that exists on every machine from the start (the car, the items) works
  without a spawner, as long as the node paths match everywhere.

## GDScript

- **Lambdas capture local variables by value.** `var me = null; f = func(): me = x` changes the lambda's own copy
  only. Read the value again outside the lambda instead.
- **A lambda's body ends at the end of its line**, even inside parentheses. A long condition split over lines
  inside a lambda is a parse error; use a named function.
- `class_name` scripts need the project's class cache: run `godot --headless --path <project> --import` once before
  the first headless run of a fresh copy.
- `godot --check-only --script <file>` doesn't load autoloads, so it reports every autoload name as unknown. Run
  the project instead.
