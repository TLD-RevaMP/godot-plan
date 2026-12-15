# A car with an engine, a clutch and gears

Godot 4.8 stable, the GDScript practice game, headless on the test bench, Godot Physics and Jolt. Checked 2026-12-15.
The next step after [physics-engines-and-own-wheels.md](physics-engines-and-own-wheels.md): the own wheels (in the
style of Unity's `WheelCollider`) got the parts a driving game puts between the throttle and the tyres, so the
practice car drives the way players of a driving game expect: an engine speed, gears, engine braking, a clutch.

Every number is ours (a small 1000 kg car of about 75 kW), not The Long Drive's, and nothing comes from its code.
What a Godot version of the game has inside its cars we don't know; this is what one would be made of, and what it
means for mods.

## What it is

`practice/scripts/drivetrain.gd`, on with the project settings `practice/car/wheels="own"` and
`practice/car/drivetrain="engine"` (`physicscheck.py --wheels engine` builds the game that way):

- **Engine:** a full-throttle torque curve (92 N m at idle to 138 N m at 3800 rpm), idle at 850 rpm held by a small
  governor, a limiter at 6300 rpm, and engine braking when the throttle closes (10 N m plus 0.005 N m per rpm).
- **Clutch:** an automatic one (closed between 1100 and 2400 rpm, like a centrifugal clutch), holding 300 N m, so the
  car pulls away and stops in gear without stalling.
- **Gearbox:** reverse, neutral and five gears (3.3, 2.0, 1.36, 1.0, 0.82; final drive 3.9). Automatic by default
  (up at 5700 rpm, down at 2100 rpm, at least 0.8 s in a gear so it doesn't hunt); R and Q change gear by hand.
- **Open differential:** both driven wheels get the same torque and may turn at different speeds.
- **Air drag and rolling resistance** of a small real car (0.42 v² N and 1.5 % of its weight).

### How it stays stable at 60 steps a second

The wheels already solve their spin implicitly against the tyre's grip (the own wheels' trick for 60 Hz). The
drivetrain keeps that:

- **Clutch locked** (not slipping): the engine turns with the driven wheels, so its inertia is handed to them through
  the gears (inertia × ratio², shared between the wheels) and its torque too (torque × ratio). The wheels' own solver
  then moves the engine with them. Afterwards the engine speed is read back from the wheels.
- **Clutch slipping** (pulling away, a gear change, more torque than it holds): it passes its friction torque to the
  wheels and the engine runs on its own.
- It locks when the speeds would cross within the step and the torque needed fits within what the clutch holds.

## What the test shows

`practice/tools/drivetrain.py` (`--test=drivetrain`), run `drivetrain-20261215-084048`, every check passing on both
physics engines with the same numbers:

| | Godot Physics and Jolt |
| --- | --- |
| idle | 897 rpm, clutch open, car still |
| 0 to 50 km/h | 4.45 s |
| 0 to 100 km/h | 13.7 s |
| upshifts at full throttle | 1→2 at 52 km/h, 2→3 at 88 km/h, 3→4 at 133 km/h; never back down |
| top speed | 155 km/h in fourth at 4700 rpm: the engine can't pull fifth (an overdrive) |
| engine against the driven wheels, clutch locked | 0.000 % apart |
| engine against the car's speed | up to 19.7 % apart: the tyres' slip (below) |
| slowed in 4 s from 70 km/h | 3.8 m/s in gear (engine braking), 1.8 m/s in neutral |
| braked to a stop in gear | back in first, 897 rpm, not stalled |
| reverse, 3 s | 4.3 m backwards |
| first gear held, full throttle | 6351 rpm at most (the limiter), 62 km/h |
| hill start, 5 % grade | 29.6 m in 5 s |
| open differential in a turn | the outer rear wheel turns 1.23 times as fast as the inner one |

The first runs found two things worth knowing:

- **Godot damps every rigid body's speed by default.** `physics/3d/default_linear_damp` is 0.1 per second [1]. Godot's
  own documentation says it doesn't simulate air resistance, but for a 1000 kg car at 75 km/h it is a hidden 2 kN
  of drag, more than the air's. The car topped out at 76 km/h in second gear until its body got
  `linear_damp_mode = REPLACE`, `linear_damp = 0`. Any game with its own drag has to switch Godot's off.
- **Unity's default friction curve slips a lot.** With the manual's forward curve (peak at a slip of 0.4), the
  driven tyres slip 5 to 14 % under full throttle, so the engine speed is up to 20 % above what the car's speed and
  gear give. That is a property of the curve, not of the drivetrain.

## What it means for mods

- **The throttle is the engine force.** The car still sets `engine_force` from the input each physics frame, and the
  drivetrain reads it as the throttle (`engine_force / ENGINE_FORCE`, possibly over 1). The L2 and L2b turbo mods, which
  double `engine_force` after `_physics_process`, still double the engine's torque. A mod that doubles the wheels'
  `motor_torque` instead now does nothing, because the drivetrain sets it inside the physics step. Where the "real"
  number lives decides where a mod has to hook. In a game with a drivetrain that is the engine's torque, not the
  wheels'.
- **Other machines get the engine's speed and gear** (`net_engine`, synchronized with the car) for their engine sound
  and gauges, and the bug report's bodies list now has the drivetrain's state (`drivetrain_info()`).

## Not checked

- L3 to L6 with the drivetrain on. L1 (alone, host and joiner), L2 and L2b pass with it on Jolt
  (`physicscheck.py --physics jolt --wheels engine --checks l1,l2,l2b`, run `physics-jolt-engine-20261215-102232`).
- A manual gearbox driven by a player; a real clutch pedal; stalling.
- A limited-slip or locked differential, four-wheel drive.
- Two players: the joiner's copy of a car with a drivetrain (later, with the two-player tests).

## Sources

- [1] Godot source 4.8-stable, `servers/physics_3d/physics_server_3d.cpp` (`physics/3d/default_linear_damp`, 0.1) and
  `doc/classes/ProjectSettings.xml` (what it does)
- [2] Unity documentation, "Wheel Collider component reference" (the friction curve's parameters and defaults):
  <https://docs.unity3d.com/Manual/class-WheelCollider.html>
