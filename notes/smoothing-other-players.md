# How other machines' cars and players look, under lag and loss

Godot 4.8 stable, the GDScript practice game (with the drivetrain car, Jolt), a host and a joiner headless on one
machine of the test bench. Checked 2026-12-15. The practice game shares the car and the players with Godot's
`MultiplayerSynchronizer` (L1): each packet sets the copy's position. This measures what that looks like when the
network isn't perfect, and what showing copies a little in the past changes.

## How it is measured

`practice/tools/netsync.py` runs the host and the joiner and puts a small UDP proxy of our own between them
(Python, standard library). The proxy delays each packet by a fixed time plus a random jitter, each way, and drops a
share of them. The host drives the car, weaving; the joiner walks in circles. Both games record, every frame they
draw (60 a second), where the car and each player are, in world coordinates, with the computer's clock. On one
machine the clock is the same for both, so the tool can compare each copy with where its owner really had it at
that same moment. Per copy:

- **error**: how far the copy is from where the owner had it at that moment (lag included);
- **fits delay**: the delay that makes the copy fit the owner's path best, and **error at fit**: what is left then,
  which is the copy's shape, not its lag;
- **still frames**: frames where the copy didn't move while the owner did (stutter);
- **bytes/s**: what the proxy carried each way, with packet headers.

Conditions: clean (no proxy delay), lan (30 ± 10 ms each way), bad (120 ± 40 ms each way, 3 % lost).

## Results

Runs `netsync-20261215-083011` and `netsync-20261215-085409`, 15 s of driving each. The host's car on the joiner
(the players' copies behave the same):

| | sent | error mean | fits delay | error at fit | still frames | to the joiner | to the host |
| --- | --- | --- | --- | --- | --- | --- | --- |
| as before, clean | every frame | 0.04 m | 5 ms | 0.014 m | 0 % | 30.6 KB/s | 6.7 KB/s |
| as before, lan | every frame | 0.42 m | 35 ms | 0.046 m | 17.6 % | 30.5 KB/s | 6.7 KB/s |
| as before, bad | every frame | 1.30 m | 120 ms | 0.150 m | 48.9 % | 29.4 KB/s | 6.3 KB/s |
| smoothed, clean | every frame | 1.26 m | 115 ms | 0.017 m | 0 % | 33.3 KB/s | 7.0 KB/s |
| smoothed, bad | every frame | 2.24 m | 210 ms | 0.022 m | 0 % | 31.2 KB/s | 7.1 KB/s |
| smoothed, clean | 20 a second | 1.31 m | 120 ms | 0.016 m | 0 % | 9.4 KB/s | 2.3 KB/s |
| smoothed, bad | 20 a second | 2.15 m | 200 ms | 0.009 m | 0 % | 9.1 KB/s | 2.2 KB/s |

- **As before, even a little jitter shows.** With 30 ± 10 ms, a copy stands still in about one frame of six, and
  moves two steps in the next. With a bad connection, every other frame. Packets arrive unevenly and each one simply
  sets the position.
- **Smoothed** (`practice/scripts/net_smooth.gd`, `practice/net/smoothing`): the owner sends its clock with each
  state, and the copy shows where the owner was 100 ms ago, between the two states around that moment. The copy
  never stands still and follows the owner's path within 1 to 2 cm, even on the bad connection. The cost is the
  100 ms on top of the network's own delay. Mapping the clocks uses the smallest gap seen between sending and
  arriving, which jitter can't push around.
- **Godot sends every frame by default.** `replication_interval` 0 means "every network process frame" [1], which is
  every frame the game draws. At 60 fps that is 31 KB/s from the host for one car, two players and six items. At
  20 a second (`practice/net/send_hz`), smoothing hides the gaps and the copies look as good, for 9 KB/s. At 144 fps
  the default would send 144 a second.
- **Items at rest are sent too.** `REPLICATION_MODE_ALWAYS` (what the practice game uses) sends every interval,
  changed or not. `ON_CHANGE` with its own `delta_interval` [1] would send only what moves. Not tried yet.
- **Teleports snap.** A state too far from the previous one for the time between them (over 70 m/s) is a teleport
  (getting into the car's seat): the copy jumps there instead of gliding, and doesn't keep going at that speed. The
  13 m "biggest jump" of the host's player in the smoothed runs is that jump, from where it stood to the car.

## For RevaMP

- The Long Drive's Godot multiplayer may look like this. If its copies stutter, a mod can smooth them the same way,
  as long as it can see each state arrive (a hook on the property's setter) and the owner's clock (a field the
  mod adds to what is sent, which both sides need: a mods-must-match case, see L4).
- The send rate is a property on each synchronizer, readable and settable by a mod without any hook.

## Open

- **One 8.7 m one-frame jump** of the joiner's player on the host, in one bad-connection run (every frame sent),
  not in the run at 20 a second. Not explained yet.
- Players over a real network, between two machines: later, with the two-player tests.
- `ON_CHANGE` for items; the drivetrain's engine speed smoothed too.

## Sources

- [1] Godot source 4.8-stable, `modules/multiplayer/doc_classes/MultiplayerSynchronizer.xml` (`replication_interval`
  and `delta_interval`: 0, the default, means every network process frame)
