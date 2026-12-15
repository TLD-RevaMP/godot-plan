# A long journey: 100 km of streaming terrain and a moving origin

Godot 4.8 stable, the GDScript practice game (single precision, Jolt, the drivetrain car), headless on the test bench.
Checked 2026-12-15. [terrain-on-threads.md](terrain-on-threads.md) built the ground on threads while flying 1.25 km,
and [far-from-the-origin.md](far-from-the-origin.md) jumped to fixed distances. This step goes the whole way in one
go: does anything pile up, stay behind wrongly, or lose precision over 100 km of streaming and origin shifts?

We didn't drive it. Following the bench rule of no long drives, the player flies along the road at 300 m/s, the way a
noclip camera would (it is put on the road each physics step), so 100 km take 5.5 minutes.

## What `--test=journey` does

`practice/tools/journey.py [--km 100] [--speed 300] [--park-far 4096]`:

1. Waits until every item is asleep, notes where everything is in world coordinates, then flies the player down the
   lane opposite the parked car. The first runs flew through the car's lane and pushed it 1.6 m on the way out.
2. Every 10 km it records the terrain's chunks, Godot's node, object and resource counts, static memory and orphan
   nodes. Every step it checks that there is ground under the player and that the view 384 m ahead is drawn.
3. 100 km out it moves the origin to the player, brings the car over, gets in and drives it for 6 s, then drops a
   crate from 1.5 m.
4. It jumps back to the start in one go: the items left there must be where they were.

## Results

Runs `journey-20261215-101631` (the car parks when far, the default) and `journey-20261215-091550` (never parks):

| | parks when far | never parks |
| --- | --- | --- |
| origin shifts | 48 (one per 2048 m) | 48 |
| farthest any position got from this machine's origin | 2047 m | 2047 m |
| ground under the player | every step | every step |
| view 384 m ahead drawn | 94 % of steps | 93 % of steps |
| chunks in memory, at the 10 km marks | 172 to 225 | 401 to 450 |
| nodes / objects, 20 km against 100 km | same (±0) | same (±0) |
| static memory, 20 km → 100 km | 98.0 → 100.3 MB | 104.1 → 106.4 MB |
| orphan nodes | 0 | 0 |
| worst frame / worst frame with a shift | 12 to 79 ms / 12 to 79 ms (three runs) | 15 ms / 12 ms |
| the car parked at the start, after 100 km | 3 mm off | 3 mm off |
| 100 km out: drive 6 s / dropped crate | 61 m / lands and sleeps | 61 m |

- **Nothing piles up.** Over 80 km of streaming and 39 shifts, Godot's node, object and resource counts end where they
  started, and no node is left orphaned. Static memory rises by 2.3 MB over 80 km, either way. That is small, but it
  is not zero, and we don't know yet whether it levels off.
- **Positions stay small.** Nothing local gets further than the shift distance (2048 m), and the world position
  adds up to the metre after 100 km.
- **Streaming keeps the ground under the player** even at 300 m/s, six times the car's top speed. At that speed the
  far edge of the view (384 m ahead, about 1.3 s) lags in 6 % of steps; at 50 m/s it never did (terrain test).
- **A far car: parking it is about memory, not precision.** Every car keeps the ground around itself built, so a car
  left at the start kept 200 to 250 chunks alive the whole way. Parked further than `practice/world/park_far`
  (4096 m) from this machine's origin, it is frozen, keeps its world position in 64-bit and stops keeping ground.
  That halves the chunks and saves about 6 MB. The control run settled the precision question: simulated 98 km
  from the origin, the car moved 3 mm either way. Its earlier 1.6 m came from the flying player hitting it.

## Two bugs it found

- **An item put somewhere new stayed frozen.** The crate had been frozen at the start, where its ground was dropped.
  `Item.place` moved it, but nothing re-checked whether it should simulate, so it hung 1.5 m in the air 100 km out.
  `place` now wakes the item and re-checks it (`refresh`).
- **Items left 98 km behind came back a little off.** Asleep, an item's 32-bit local position has the precision of
  wherever it is relative to this machine's origin: about 8 mm steps 98 km out. Right after the jump back, five
  items were 2 to 6 mm off and one was 6 cm off. Nothing moved them later, so it was the jump, not physics. Items at
  rest now keep their world position in 64-bit (`Item._anchor`), and the origin moving puts them back from that.
  With that, those five came back 0.0 to 0.4 mm off.
- **One item is still 6 cm off, and it isn't precision.** Item4 (the thin box) comes back 6 cm off with or without
  the 64-bit anchor, and with the car parking or not. It was already off the moment the player jumped back, and it
  is asleep afterwards. So it moved sometime during the journey, not because of the origin. Not found yet. The
  journey's last check fails on it.

## For RevaMP

- In a game with a floating origin, anything a mod keeps in local coordinates for a long time (a marker, a parked
  object of its own) has the same problem. Keep world coordinates in 64-bit, and use the loader's `world_of`,
  `local_of` and `origin_shifted` (L6) to place things.
- The journey test is the kind of check RevaMP's own tests can run on the real game through the bridge: fly, count
  nodes and memory, come back, compare.

## Not checked

- Whether the 2.3 MB rise levels off over longer journeys.
- What moves Item4 (above).
- What makes one frame with a shift take 79 ms in one run and 12 ms in two others.
- Two players far apart (each on its own origin): later, with the two-player tests.
- A double-precision build on the same journey.
