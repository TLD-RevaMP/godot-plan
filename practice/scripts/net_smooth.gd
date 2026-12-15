class_name NetSmooth
extends RefCounted
## Shows another machine's object smoothly: keeps the states it sent (its own clock, world position, rotation) and
## shows where it was a short, fixed time ago, between the two states around that moment. Godot's
## MultiplayerSynchronizer only sets properties when a packet arrives, so without this a copy moves in steps at the
## packet rate and stops whenever a packet is late or lost.
##
## The sender's clock is mapped to this machine's by the smallest gap seen between sending and arriving (the packet
## that was fastest): that gap is the travel time plus the clocks' offset, and it doesn't move with jitter.
## Project setting practice/net/smoothing (default off), practice/net/delay_ms (default 100).

const SETTING := "practice/net/smoothing"
const DELAY_SETTING := "practice/net/delay_ms"
const KEEP := 32               # states kept
const EXTRAPOLATE := 0.25      # s past the newest state it keeps going at the last speed before it stops
## Faster than this between two states (m/s) is a teleport (getting into a seat, a load): it snaps there instead of
## gliding, and never keeps going at that speed (the first netsync runs: a player getting into the car flew 12 m on).
const SNAP_SPEED := 70.0

var delay: float = float(ProjectSettings.get_setting(DELAY_SETTING, 100)) / 1000.0
var _states: Array = []        # [sender_time, PackedFloat64Array world position, Quaternion], oldest first
var _gap := INF                # the smallest (arrival - sender time) seen
var _gap_at := 0.0             # when it was last lowered: it is let up slowly, in case the clocks drift
var received := 0
var late := 0                  # states that came after a newer one (dropped)


static func enabled() -> bool:
	return bool(ProjectSettings.get_setting(SETTING, false))


## Seconds between the synchronizers' sends: project setting practice/net/send_hz (0, the default: every frame,
## which is Godot's default too: as often as the game draws).
static func send_interval() -> float:
	var hz := float(ProjectSettings.get_setting("practice/net/send_hz", 0))
	return 1.0 / hz if hz > 0.0 else 0.0


static func now() -> float:
	return Time.get_ticks_usec() / 1000000.0


func push(state: PackedFloat64Array) -> void:
	if state.size() < 8:
		return
	received += 1
	var t := state[0]
	var arrived := now()
	if arrived - t < _gap:
		_gap = arrived - t
		_gap_at = arrived
	elif arrived - _gap_at > 10.0:
		_gap += 0.001              # let it up 1 ms each 10 s, so a drift of the clocks can't hold it down for ever
		_gap_at = arrived
	if not _states.is_empty() and t <= float(_states[-1][0]):
		late += 1
		return
	_states.append([t, PackedFloat64Array([state[1], state[2], state[3]]), Quaternion(state[4], state[5], state[6], state[7])])
	if _states.size() > KEEP:
		_states.pop_front()


func has_state() -> bool:
	return not _states.is_empty()


## [world position (PackedFloat64Array), Quaternion] to show now.
func sample() -> Array:
	var t := now() - _gap - delay
	var n := _states.size()
	if t <= float(_states[0][0]):
		return [_states[0][1], _states[0][2]]
	for i in range(n - 1, 0, -1):
		var a: Array = _states[i - 1]
		var b: Array = _states[i]
		if t >= float(a[0]) and t <= float(b[0]):
			var f := (t - float(a[0])) / maxf(float(b[0]) - float(a[0]), 0.000001)
			if _snap(a, b):
				return [b[1], b[2]] if f >= 0.5 else [a[1], a[2]]
			return [_lerp(a[1], b[1], f), (a[2] as Quaternion).slerp(b[2], f)]
	# Newer than the newest state: keep going at its speed a little, then stop.
	var last: Array = _states[n - 1]
	if n < 2:
		return [last[1], last[2]]
	var prev: Array = _states[n - 2]
	if _snap(prev, last):
		return [last[1], last[2]]
	var span := float(last[0]) - float(prev[0])
	var ahead := minf(t - float(last[0]), EXTRAPOLATE)
	return [_lerp(prev[1], last[1], 1.0 + ahead / maxf(span, 0.000001)), last[2]]


static func _snap(a: Array, b: Array) -> bool:
	var p: PackedFloat64Array = a[1]
	var q: PackedFloat64Array = b[1]
	var d := Vector3(q[0] - p[0], q[1] - p[1], q[2] - p[2]).length()
	return d > SNAP_SPEED * maxf(float(b[0]) - float(a[0]), 0.001)


static func _lerp(a: PackedFloat64Array, b: PackedFloat64Array, f: float) -> PackedFloat64Array:
	return PackedFloat64Array([a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f])


## What the owner sends: its clock, its world position, its rotation.
static func state_of(main: Main, n: Node3D) -> PackedFloat64Array:
	var w := main.world_of(n.global_position) if main else PackedFloat64Array([n.global_position.x, n.global_position.y,
		n.global_position.z])
	var q := n.global_basis.get_rotation_quaternion()
	return PackedFloat64Array([now(), w[0], w[1], w[2], q.x, q.y, q.z, q.w])
