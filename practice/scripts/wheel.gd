class_name Wheel
extends Node3D
## A wheel of the game's own, the kind a game writes when it ports its car handling from Unity instead of using
## Godot's VehicleBody3D. It follows Unity's documented WheelCollider: the same parameters (spring, damper, suspension
## distance, wheel mass, damping rate, motor and brake torque), the defaults its manual lists, and the same shape of
## friction curve (rising to an extremum, falling to an asymptote, times a stiffness). It is not PhysX's code: the slip
## definitions, the low-speed handling and the order of things are ours. Nothing here comes from The Long Drive.
##
## The car calls simulate() from its _integrate_forces, once per physics step, for each wheel. The wheel casts a ray
## down from its mount, works out the spring and damper's push, turns the motor and brake torque into the wheel's spin,
## and works out the tyre's pull along the ground by the friction curves. It returns impulses; the car applies them all
## after every wheel has read the same state (applied at once, each wheel would read a velocity the wheels before it
## had already changed). Everything goes through the body's physics state, so it works the same with either engine.

# Unity's WheelCollider defaults as its manual lists them; the radius and the sideways curve are ours (the manual gives
# one set of curve defaults, used here forward; sideways we use a sharper curve).
var radius := 0.35
var wheel_mass := 20.0
var suspension_distance := 0.3
var spring := 35000.0          # N/m
var damper := 4500.0           # N s/m
var damping_rate := 0.25       # N m s: the wheel's own spin damping
var forward_friction := {"extremum_slip": 0.4, "extremum_value": 1.0, "asymptote_slip": 0.8, "asymptote_value": 0.5,
	"stiffness": 1.0}
var sideways_friction := {"extremum_slip": 0.2, "extremum_value": 1.0, "asymptote_slip": 0.5, "asymptote_value": 0.75,
	"stiffness": 1.0}

# Inputs, set by the car.
var motor_torque := 0.0        # N m, positive drives the car toward its front
var brake_torque := 0.0        # N m
var steer_angle := 0.0         # radians about the car's up axis, positive = left
var drive_inertia := 0.0       # kg m^2 the drivetrain adds while the engine turns with this wheel (Drivetrain)

# State, readable by anyone (the bug report, a mod).
var spin := 0.0                # rad/s
var compression := 0.0         # m, 0 = fully out
var grounded := false
var load := 0.0                # N, the suspension's push
var forward_slip := 0.0
var sideways_slip := 0.0
var holding := false           # the brake holds the wheel still and the tyre sticks

var _mesh: Node3D
var _last_step := -10          # the physics frame of the last simulate(); a gap (frozen, placed) resets the damper
var _turn := 0.0               # the mesh's roll angle


func _ready() -> void:
	var mi := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = 0.25
	var tyre := StandardMaterial3D.new()
	tyre.albedo_color = Color(0.05, 0.05, 0.05)
	cyl.material = tyre
	mi.mesh = cyl
	mi.rotation = Vector3(0, 0, PI / 2)
	_mesh = Node3D.new()
	_mesh.add_child(mi)
	add_child(_mesh)


## Unity's curve shape: from 0 up to (extremum_slip, extremum_value), then down to (asymptote_slip, asymptote_value),
## flat after that, all times the stiffness. Our pieces: a parabola up, a smoothstep down.
static func friction(curve: Dictionary, slip: float) -> float:
	var s := absf(slip)
	var ext: float = curve["extremum_slip"]
	var ev: float = curve["extremum_value"]
	var asy: float = curve["asymptote_slip"]
	var av: float = curve["asymptote_value"]
	var v: float
	if s < ext:
		var t := s / ext
		v = ev * (2.0 * t - t * t)
	elif s < asy:
		v = lerpf(ev, av, smoothstep(ext, asy, s))
	else:
		v = av
	return v * float(curve["stiffness"])


## One physics step. `share` is the part of the car's mass this wheel carries (for sticking at low speed). Returns
## [impulse, offset from the body's origin] pairs, for the car to apply.
func simulate(state: PhysicsDirectBodyState3D, body: RigidBody3D, share: float) -> Array:
	var dt := state.step
	var xf := state.transform
	var up := xf.basis.y.normalized()
	var mount := xf * position
	var reach := suspension_distance + radius
	var inertia := 0.5 * wheel_mass * radius * radius + drive_inertia
	var query := PhysicsRayQueryParameters3D.create(mount, mount - up * reach)
	query.exclude = [body.get_rid()]
	var hit := state.get_space_state().intersect_ray(query)
	var continued := Engine.get_physics_frames() - _last_step <= 1
	_last_step = Engine.get_physics_frames()
	var before := compression
	if hit.is_empty():
		grounded = false
		holding = false
		compression = 0.0
		load = 0.0
		forward_slip = 0.0
		sideways_slip = 0.0
		spin += (motor_torque - damping_rate * spin) * dt / inertia
		spin = _braked(spin, brake_torque * dt / inertia)
		_show(dt)
		return []

	grounded = true
	var contact: Vector3 = hit["position"]
	var normal: Vector3 = hit["normal"]
	compression = clampf(reach - mount.distance_to(contact), 0.0, suspension_distance)
	if not continued:
		before = compression
	load = maxf(0.0, spring * compression + damper * (compression - before) / dt)
	var at := contact - xf.origin

	# The wheel's directions on the ground; the car's front is +Z.
	var heading := xf.basis.z.rotated(up, steer_angle)
	var fwd := (heading - normal * heading.dot(normal)).normalized()
	var side := normal.cross(fwd).normalized()
	var v := state.get_velocity_at_local_position(at)
	var v_fwd := v.dot(fwd)
	var v_side := v.dot(side)
	var gravity := state.total_gravity
	var scale := maxf(absf(v_fwd), 1.0)

	# Spin, solved implicitly against the tyre's pull so it stays stable at 60 steps a second: near zero slip the
	# tyre pulls with stiffness c per unit of slip, slip = (spin * radius - v_fwd) / scale.
	var c := load * float(forward_friction["stiffness"]) * 2.0 * float(forward_friction["extremum_value"]) \
		/ float(forward_friction["extremum_slip"])
	var k := dt / inertia
	var drive := motor_torque - damping_rate * spin
	var denominator := 1.0 + k * radius * radius * c / scale
	var free := (spin + k * (drive + radius * c * v_fwd / scale)) / denominator
	var braked := (spin + k * (drive - signf(free) * brake_torque + radius * c * v_fwd / scale)) / denominator
	# The brake holds the wheel when it would turn the spin past zero.
	holding = brake_torque > 0.0 and absf(free) <= k * brake_torque / denominator
	spin = 0.0 if holding else braked

	# Along the wheel: the friction curve over slip, or, held by the brake and nearly still, whatever stops it
	# (static friction), up to the curve's peak.
	var peak := load * float(forward_friction["extremum_value"]) * float(forward_friction["stiffness"])
	var stop_fwd := -share * (v_fwd / dt + gravity.dot(fwd))
	var f_fwd: float
	if holding and absf(v_fwd) < 0.5 and absf(stop_fwd) <= peak:
		forward_slip = 0.0
		f_fwd = stop_fwd
	else:
		forward_slip = (spin * radius - v_fwd) / scale
		f_fwd = signf(forward_slip) * load * friction(forward_friction, forward_slip)

	# Across the wheel: the friction curve over the slip angle, never more than stops the sideways motion in one step;
	# nearly still, static friction up to the peak.
	var side_peak := load * float(sideways_friction["extremum_value"]) * float(sideways_friction["stiffness"])
	var stop_side := -share * (v_side / dt + gravity.dot(side))
	var f_side: float
	if absf(v_side) < 0.5 and absf(v_fwd) < 0.5 and absf(stop_side) <= side_peak:
		sideways_slip = 0.0
		f_side = stop_side
	else:
		sideways_slip = atan2(v_side, scale)
		f_side = -signf(sideways_slip) * load * friction(sideways_friction, sideways_slip)
		f_side = clampf(f_side, -absf(stop_side), absf(stop_side))

	_show(dt)
	return [[(up * load + fwd * f_fwd + side * f_side) * dt, at]]


static func _braked(w: float, change: float) -> float:
	return 0.0 if absf(w) <= change else w - signf(w) * change


func _show(dt: float) -> void:
	if _mesh == null:
		return
	_turn = wrapf(_turn + spin * dt, -PI, PI)
	_mesh.position = Vector3(0, -(suspension_distance - compression), 0)
	_mesh.rotation = Vector3(_turn, steer_angle, 0)


## For the bug report (its bodies part lists any child of a body that has this method).
func wheel_info() -> Dictionary:
	return {"name": String(name), "contact": grounded, "rpm": snappedf(spin * 60.0 / TAU, 0.1),
		"load": snappedf(load, 1.0), "compression": snappedf(compression, 0.001),
		"forward_slip": snappedf(forward_slip, 0.001), "sideways_slip": snappedf(sideways_slip, 0.001),
		"motor_torque": motor_torque, "brake_torque": brake_torque, "steer_angle": snappedf(steer_angle, 0.001),
		"holding": holding}
