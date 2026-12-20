# Physics engines and the game's own wheels

Godot 4.8 stable, the GDScript practice game's release build and its project run headless. Checked 2026-12-14 on the
test bench. Two questions:

1. **Godot has two 3D physics engines** (Godot Physics and Jolt). Do our checks and RevaMP's Godot loader work on
   both?
2. **What if the game doesn't use Godot's car at all?** The Unity game's cars run on Unity's `WheelCollider`
   (RevaMP's Unity fixes patch them). The maintainer expects the developer to port the car handling, so the cars feel
   familiar to players. That means wheel code of the game's own, not Godot's `VehicleBody3D`. Does that change
   anything for us?

## What Godot says about Jolt

- Jolt is built into Godot. The 4.5 documentation still calls the built-in module "not finished" and "experimental";
  from 4.6 on, the documentation says new projects use Jolt by default [1]. A project picks its engine with one
  setting, `physics/3d/physics_engine`. A project that doesn't set it gets Godot Physics.
- Known differences on Jolt [1]: some joint properties aren't supported (a warning if set), ray hits report no face
  index by default, and contact impulses are estimated, not measured.
- We don't know which engine The Long Drive uses. If its project was created in Godot 4.6 or later and the setting
  was never changed, it would be Jolt. That is a guess, not a fact.

## How we check it

- `practice/tools/physicscheck.py --physics jolt|godot --wheels vehicle|own` copies the practice game (and the C#
  game for L3), sets the engine and the kind of wheels in the copy's `project.godot`, and runs every check (L1, L2,
  L2b, L3, L4, L5, L6) on it, the way a game built like that would be. The checks themselves don't change.
- `practice/tools/handling.py` measures the car in all four combinations: settling, full throttle for 4 s, braking,
  a 3 s turn at full lock, and parking with the brake on the steepest bit of road.
- **The game's own wheels** (`practice/scripts/wheel.gd`, setting `practice/car/wheels="own"`) follow Unity's
  documented `WheelCollider`: the same parameters, with the default values its manual lists (spring 35,000 N/m,
  damper 4,500 N s/m, suspension distance 0.3 m, wheel mass 20 kg, damping rate 0.25), and the same shape of friction
  curve (up to an extremum, down to an asymptote, times a stiffness) with the manual's default points forward (0.4/1.0
  to 0.8/0.5) [2]. The radius (0.35 m), the sideways curve (0.2/1.0 to 0.5/0.75) and the suspension's rest point
  are ours. It is not PhysX's code: the slip definitions and the low-speed handling are ours too. Each wheel casts a ray, and the car
  applies the suspension and tyre forces as impulses in its `_integrate_forces`. Nothing in it comes from The Long
  Drive.

## Results

### Every check, every combination

Every check passes in all four combinations (runs `physics-godot-own-20261214-101257`,
`physics-jolt-own-20261214-101936`, `physics-godot-vehicle-20261214-102617`, `physics-jolt-vehicle-20261214-103406`):

| | VehicleBody3D, Godot Physics | VehicleBody3D, Jolt | own wheels, Godot Physics | own wheels, Jolt |
| --- | --- | --- | --- | --- |
| L1 game alone, host and joiner | pass | pass | pass | pass |
| L2 a mod from outside (`override.cfg`) | pass | pass | pass | pass |
| L2b RevaMP's loader and hooks | pass | pass | pass | pass |
| L3 the C# game, Harmony | pass | pass | pass | pass |
| L4 mods in the game's multiplayer | pass | pass | pass | pass |
| L5 bug reports and the catalog | pass | pass | pass | pass |
| L6 the test bridge | pass | pass | pass | pass |
| L1 drive, 8 s full throttle | 172.9 m | 173.5 m | 117.8 m | 117.8 m |
| L2 with twice the engine | 299.5 m | 300.0 m | 113.0 m | 113.0 m |

The own-wheel column passed only after the fixes under "What it means" and "Traps" below: the engine mods, the
item check, the script count and one name in the bug report's wheel list (`contact`, as `VehicleWheel3D` reports
it). The engine never made a difference.

### Handling

Runs `handling-20261214-095049` and `handling-20261214-100945` (the same numbers):

| | VehicleBody3D, Godot Physics | VehicleBody3D, Jolt | own wheels, Godot Physics | own wheels, Jolt |
| --- | --- | --- | --- | --- |
| settles after spawning | not still within 10 s | not still within 10 s | 1.78 s | 1.78 s |
| ride height (m) | 0.256 | 0.256 | 0.280 | 0.280 |
| 4 s full throttle | 55.4 m, 24.4 m/s | 55.0 m, 24.3 m/s | 36.2 m, 16.3 m/s | 36.2 m, 16.3 m/s |
| braking | 24.4 m/s to 0 in 25.4 m, 2.22 s | 24.3 m/s to 0 in 25.2 m, 2.22 s | 16.3 m/s to 0 in 17.4 m, 2.23 s | the same |
| 3 s at full lock from 10 m/s | 266°, 7.4 m/s at the end | 266°, 7.4 m/s | 107°, 9.0 m/s | 107°, 9.0 m/s |
| most body roll in that turn | 15.2° | 15.2° | 6.5° | 6.5° |
| parked, brake on, 5% grade | creeps 0.216 m in 10 s | creeps 0.216 m in 10 s | 0.000 m | 0.000 m |

"Still" means under 5 cm/s for a whole second, measured from the car's movement. The two kinds of wheels are
different cars (Unity's friction values let the own-wheel car spin its tyres at full throttle, while Godot's
`wheel_friction_slip` of 2.5 grips harder), so compare the engines, not the columns of the two cars.

- **The engine hardly matters for a car.** With our own wheels, the numbers on Jolt are the same as on Godot Physics
  to the last digit we print. `VehicleBody3D` differs by at most 0.4 m. Both cars do their wheel work themselves: a
  ray per wheel and impulses on the body. `VehicleBody3D` does it in Godot's scene code too
  (`scene/3d/physics/vehicle_body_3d.cpp` [3]), not inside the physics engine.
- **What the engine does change** is everything that touches: contacts, items settling, joints. A loose item took
  5.87 s to come to rest after the L1 drop on Godot Physics and 6.38 s on Jolt. The joint properties Jolt lacks
  matter to anything built from joints (in the Unity game: RevaMP's trailer hitch, mounted items).
- **`VehicleBody3D`'s brake doesn't hold a parked car.** It creeps downhill (2 cm/s on a 5% grade) on both engines,
  and it never sits still enough to count as settled. Its brake only caps a rolling friction impulse [3]. The own
  wheels hold, because a braked wheel at low speed sticks: its tyre pushes exactly as hard as stops the car, up to the
  friction peak.

## What it means for RevaMP on Godot

- If the game ports its handling into its own wheel code, the car's feel lives in the game's scripts, not in the
  engine. Mods that change how cars drive then hook the game's wheel methods, with the same method hooks as any other
  game code (L2b). The engine underneath barely matters for them.
- **A mod has to change a value before the game uses it.** Our two engine mods (L2's script swap, L2b's "after" hook
  on `Car._physics_process`) double `engine_force` after the car's `_physics_process`. With `VehicleBody3D` that
  works, because the engine reads `engine_force` later, in the physics step. With the own wheels the car has already
  handed it to the wheels as torque, so the first run of every check with own wheels showed no change at all. Both
  mods now double the wheels' torque too. On the real game, a car mod has to hook where the game uses the value, and
  that takes reading the game's car code, not only its properties.
- **More engine isn't always further.** The own-wheel car's tyres already slip at full throttle (the engine's
  8,000 N against about 4,900 N of grip at the rear), so twice the engine only spins them more. L2 and L2b now check
  that the engine pushes twice as hard at the wheels (`Car.drive_force()`), and only report the distance.
- A tool that knows only the engine sees the own wheels as plain child nodes. RevaMP's bug report lists a body's
  wheels when they are `VehicleWheel3D`, or any child with a `wheel_info()` method. On the real game, a small
  game-aware part does that job (like the car parts of RevaMP's Unity bug report).
- The things the engine does change (contacts, sleeping, joints) are the ones to check again once we know the game's
  engine. Every practice check passes on both, so nothing we have built so far depends on it.

## Traps

- **A car pushed by impulses in its physics callback reads a velocity while standing still.** Both kinds of wheel
  read about 0.1 to 0.16 m/s at rest; for the own wheels it is exactly g/60, the push against the next step's
  gravity. Measure a car's speed from how far it moves (the practice tests now do, `car_speed` and `_wait_rest`).
- **An impulse applied through the physics state changes its velocity at once.** Four wheels that each read the
  velocity and push in turn see what the wheels before them did: together they stop less than they should, and the
  order adds a bias. The own-wheel car first lets every wheel read the same state, then applies all the impulses.
  Before that fix, it crept 0.2 m in 10 s parked with the brake on; after it, 0.000 m.
- **A sleeping body gets no `_integrate_forces`.** A car whose wheels run there never wakes up when the throttle
  is pressed. The own-wheel car sets `can_sleep = false`.
- **A tyre model stepped at 60 Hz needs the wheel's spin solved implicitly.** Near zero slip, the tyre's pull on the
  wheel is stiff enough that a plain step overshoots and shakes below about 10 m/s. `wheel.gd` solves the new spin
  against the linearised pull, then applies the full friction curve.
- **A check that aims at an item's centre from a slope can fail by chance.** The player's capsule rests on a slope at
  one of two heights 5 cm apart (touching with its side or not, depending on how it landed; 0.4 m × (1/cos 26.6° − 1)
  = 0.047 m), and from the higher one the ground on the road's shoulder hid Item0's centre. The own-wheel runs hit
  it every time, because the car's different path changed the timing before. The check now aims at the item's top.
- **A count written into a check goes stale.** L2b expected "rebuilt 7 scripts"; `wheel.gd` made 8. It now counts
  the game's scripts.
- **`PhysicsServer3D.get_class()` says "PhysicsServer3D" on both engines.** The engine in use is the project setting:
  the practice game reports it in its test results, in the bridge's `ping`, and in bug reports.

## Sources

- [1] Godot documentation, "Using Jolt Physics": 4.5 <https://docs.godotengine.org/en/4.5/tutorials/physics/using_jolt_physics.html>,
  4.6 <https://docs.godotengine.org/en/4.6/tutorials/physics/using_jolt_physics.html>
- [2] Unity documentation, WheelCollider: <https://docs.unity3d.com/Manual/class-WheelCollider.html> and
  WheelFrictionCurve: <https://docs.unity3d.com/ScriptReference/WheelFrictionCurve.html>
- [3] Godot source, `scene/3d/physics/vehicle_body_3d.cpp` (4.6-stable):
  <https://github.com/godotengine/godot/blob/4.6-stable/scene/3d/physics/vehicle_body_3d.cpp>
