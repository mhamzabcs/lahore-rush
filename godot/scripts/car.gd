extends RigidBody3D
## Player roadster — ray-cast wheel vehicle on Jolt, ported from the web build's Rapier controller
## (src/27_rapier_car.js). The CFG constants, 6-speed auto gearbox, steering/yaw assist and
## sprung-body visuals follow the web version; see tests/physics_probe.gd for feel parity numbers.
##
## Frame: Godot standard — local -Z is forward, +Y up, +X right. Origin = centre of mass
## (REST_H above the road at rest). Wheel order: [FL, FR, RL, RR].

# ============================ CFG (src/27_rapier_car.js) ============================
const MASS := 1400.0
const G := 17.0
# chassis reference: body origin is the centre of mass, REST_H above the road at rest
const REST_H := 0.5115
const CONN_Y := 0.02
const REST_LEN := 0.34
const WHEEL_R := 0.31
const MAX_TRAVEL := 0.18
const STIFF := 34.0
const COMP := 4.2
const RELAX := 2.6
const MAX_SUSP_FORCE := 60000.0
const FRIC_F := 3.8 # web 3.2; steering asks for GRIP_USE of it, the rest is held in reserve
const FRIC_R := 3.8
const FRIC_HB_F := 3.2 # front tyres while the handbrake is on: more than this and the drift grips up
const FRIC_HB := 0.52 # web 1.2; lowered with YAW_HB_MUL to match the web's measured handbrake slip (~23 deg) and speed scrub
const SIDE_STIFF := 1.0
const HW := 0.86
const HH := 0.27
const HL := 2.05
const COL_Y := 0.14
const TRACK := 0.91
const FRONT_Z := 1.28 # web +Z forward: front axle at +1.28, rear at -1.22
const REAR_Z := -1.22
const WHEELBASE := 2.50
# powertrain
const A_NORM := 14.5
const A_BOOST := 23.0
const VMAX := 46.5
const VMAX_BOOST := 57.0
const BRAKE := 150.0
const HB_BRAKE := 4.0
const REVERSE_ACC := 11.0
const REVERSE_VMAX := 8.5
# 6-speed gearbox
const GEAR_TOPS := [30.0, 56.0, 85.0, 117.0, 153.0, 310.0]
const GEAR_PULL := [1.30, 1.24, 1.18, 1.13, 1.08, 1.0]
const GEAR_DOWN := 0.82
const SHIFT_UP_T := 0.20
const SHIFT_DOWN_T := 0.08
const SHIFT_DRAG := 1.2
const SHIFT_SURGE := 0.14
const SHIFT_SURGE_T := 0.34
const SHIFT_KICK_UP := 480.0
const SHIFT_KICK_DOWN := 140.0
# driver aids / feel
const K_YAW := 40.0
const K_YAW_HB := 28.0
const K_YAW_AIR := 2.0
const K_YAW_KICK_DECAY := 3.5
const KICK_MAX := 2.2
const STEER_RATE := 35.0 # front wheels follow in_steer closely; how gradual a turn is comes from smooth_steer
# how fast a key press turns into steering: lower = more gradual, higher = sharper
const STEER_IN_SLOW := 16.0 # standing still
const STEER_IN_FAST := 10.0 # at VMAX
const STEER_IN_HB := 40.0 # handbrake on: quick, to throw the car into a drift
const STEER_UNWIND := 1.4 # times faster when letting go or steering the other way
const K_AIR_ATT := 1.8
const K_GROUND_ATT := 1.5
const GRIP_USE := 0.72 # web 1.0: full lock at speed no longer uses up all the grip
const YAW_HB_MUL := 1.5 # web 1.45 (see FRIC_HB)
const YAW_CAP := 2.6
const YAW_CAP_HB := 2.6
const STEER_MAX := 0.55
const YAW_LOW := 1.1
const CURVE_FAST := 0.056 # web 0.058; below 0.052 the 20 m bends on DHA Rahbar need a crawl
# Calibrated against the web sim: brake force per Rapier brake-unit (N), matched to the web's 160->0 stop (2.08 s, 44.9 m)
const BRAKE_N_PER_UNIT := 122.0

const REST_SUSP := REST_H + CONN_Y - WHEEL_R
const WHEEL_COUNT := 4
# jump thrusters: the kick is the same for a tap; holding the key burns on for more height
const LIFT_ACC := 10.0
const LIFT_FROM := 0.10 # s after the kick, so a tap stays a small hop
const LIFT_TO := 0.35
const BODY_Y := 0.42 # body pivot above the road
const DIP_MAX := 0.12 # the bumper is 0.2 above the road
const JET_KICK_T := 0.24 # jets show at least this long
# road-edge clamp inset (web: halfWid 1.04 + 0.05); the boundaries come from Route
const ROAD_INSET := 1.09
const ROUTE_END := 3.0 # metres kept clear at each end of the route
const GRASS_DRAG := 0.3 # extra drag per second on the grass, well below road speed

# local wheel positions (Godot frame: front = -Z)
const WHEELS := [
	{"x": -TRACK, "z": -FRONT_Z, "front": true},
	{"x": TRACK, "z": -FRONT_Z, "front": true},
	{"x": -TRACK, "z": -REAR_Z, "front": false},
	{"x": TRACK, "z": -REAR_Z, "front": false},
]

signal shift_cut(up: bool)
signal shift_engaged(up: bool, gear: int)
signal landed(impact: float)
signal scraped(speed: float)

const RaceCar := preload("res://scripts/race_car.gd")
const CAR_COLOR_PAINT := Color(0.72, 0.065, 0.055)
const DAMAGE_PER_HIT := 0.032 # dent(): uniform damage added per m/s of closing speed
const HUD_CYAN := Color("5fe3f0")

# ============================ inputs (set by Main each physics tick) ============================
var in_throttle := 0.0
var in_brake := 0.0
var in_steer := 0.0 # +1 right, -1 left (set through smooth_steer)
var in_handbrake := false
var in_lift := false # jump key held
var in_boost := false # only true while nitro is actually firing
var cond_factor := 1.0
var push := 0.0

# route / road coordinates (set by Main; route == null = flat test plane, e.g. physics_probe)
var route: Route = null
var road_i := 0
var road_s := 0.0
var road_d := 0.0
var road_angle := 0.0
var road_y := 0.0
var road_slope := 0.0

# ============================ state (read by camera / HUD) ============================
var v_f := 0.0 # forward speed, m/s (+ forward)
var v_lat_left := 0.0 # lateral velocity, + = sliding left
var heading := 0.0 # yaw, rad (0 = facing -Z)
var yaw_rate := 0.0
var grounded := true
var contacts := 4
var air_time := 0.0
var gear := 1
var rpm := 0.18
var shifting := false
var shift_dir := 0
var surge := 0.0
var shift_start := 0 # one-physics-frame events: +1 up, -1 down
var shift_engage := 0
var shift_kick := 0.0
var shift_jerk := 0.0
var cam_shake := 0.0
var susp: Array[float] = [REST_SUSP, REST_SUSP, REST_SUSP, REST_SUSP]
var steer: Array[float] = [0.0, 0.0, 0.0, 0.0]
var wheel_rot: Array[float] = [0.0, 0.0, 0.0, 0.0]
var on_ground: Array[bool] = [true, true, true, true]
var braking := false
var land_event := 0.0 # one-tick events consumed by Main (dust / audio): landing impact speed
const TOUCH_GAP := 0.25 # shorter breaks than this are still the same contact
var _touches := {} # vehicle id -> [hardest blow, last contact, axis]
var scrape_event := 0.0 # kerb scrape speed

# ============================ internals ============================
var _steer_cmd := 0.0
var _steer_angle := 0.0
var _shift_t := 0.0
var _shift_dir := 0
var _surge_t := 0.0
var _disturb_t := 0.0
var _spin_kick := 0.0
var _has_stepped := false
var _wheel_susp: Array[float] = [REST_SUSP, REST_SUSP, REST_SUSP, REST_SUSP]
var _prev_susp: Array[float] = [REST_SUSP, REST_SUSP, REST_SUSP, REST_SUSP]
var _was_grounded := true
var jet_glow := 0.0 # 0..1, eased thruster flames
var _jumped := false # in the air because of a jump
var _jump_t := 0.0 # s since the kick
var _lift_on := false # key not let go since the kick
var _jets: Node3D
var _air_pitch := 0.0
var _dip := 0.0 # how far the body is shown below its resting height, m
var _prev_vy_before_step := 0.0

# visuals
var damage := 0.0 # uniform paint damage 0..1, raised by dent(), cleared by reset_at()
var _visual: Node3D
var _body_pivot: Node3D
var _wheel_pivots: Array[Node3D] = []
var _wheel_spins: Array[Node3D] = []
var _shell_mi: MeshInstance3D
var _orig_shell_mesh: ArrayMesh
var _dent_count := 0
var _paint_mats: Array[ShaderMaterial] = []
var _city_world: Node = null
var _rim_t := 0.0
var _led_rear_mat: ShaderMaterial
var _tail_glow_mat: StandardMaterial3D
var _head_beam_mat: StandardMaterial3D
var _flames: Node3D
var _brake_glow := 0.5
var _lean_roll := 0.0
var _lean_pitch := 0.0
var _shift_pitch := 0.0
var _prev_vf := 0.0
var _t := 0.0
var _boost_glow := 0.0


func _ready() -> void:
	mass = MASS
	gravity_scale = 1.0
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp = 0.0
	can_sleep = false
	continuous_cd = true
	contact_monitor = false
	collision_layer = 2
	collision_mask = 1
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3.ZERO
	var shape := CollisionShape3D.new()
	shape.name = "Chassis"
	var box := BoxShape3D.new()
	box.size = Vector3(HW * 2.0, HH * 2.0, HL * 2.0)
	shape.shape = box
	shape.position = Vector3(0.0, COL_Y, 0.0)
	add_child(shape)
	_build_visuals()
	reset_at(Vector3.ZERO, 0.0)


# ============================ public API ============================

func reset_at(ground_pos: Vector3, yaw: float) -> void:
	global_transform = Transform3D(Basis(Vector3.UP, yaw), ground_pos + Vector3(0.0, REST_H, 0.0))
	reset_physics_interpolation()
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	_steer_angle = 0.0
	_shift_t = 0.0
	_shift_dir = 0
	_surge_t = 0.0
	_disturb_t = 0.0
	_spin_kick = 0.0
	_has_stepped = false
	_gear_reset()
	_was_grounded = true
	_jumped = false
	_lift_on = false
	in_lift = false
	jet_glow = 0.0
	_air_pitch = 0.0
	_prev_vy_before_step = 0.0
	_brake_glow = 0.5
	_lean_roll = 0.0
	_lean_pitch = 0.0
	_shift_pitch = 0.0
	_prev_vf = 0.0
	_boost_glow = 0.0
	land_event = 0.0
	scrape_event = 0.0
	_touches.clear()
	if _dent_count > 0 and _shell_mi != null and _orig_shell_mesh != null:
		_shell_mi.mesh = _orig_shell_mesh.duplicate()
		_dent_count = 0
	damage = 0.0
	_apply_damage_uniform()
	in_throttle = 0.0
	in_brake = 0.0
	in_steer = 0.0
	_steer_cmd = 0.0
	in_handbrake = false
	in_boost = false
	contacts = 4
	grounded = true
	air_time = 0.0
	v_f = 0.0
	v_lat_left = 0.0
	heading = yaw
	yaw_rate = 0.0
	shift_start = 0
	shift_engage = 0
	shift_kick = 0.0
	shift_jerk = 0.0
	for i in WHEEL_COUNT:
		susp[i] = REST_SUSP
		_wheel_susp[i] = REST_SUSP
		_prev_susp[i] = REST_SUSP
		steer[i] = 0.0
		on_ground[i] = true
	_sync_visual_pose(0.0)


func reset_on_route(s: float, d: float) -> void:
	var fr := route.frame_at(s, d)
	reset_at(Vector3(fr.x, fr.y, fr.z), float(fr.a) + PI)
	road_i = int(s)
	road_s = s
	road_d = d
	road_angle = fr.a
	road_y = fr.y
	road_slope = 0.0


## Raw key (-1 left .. +1 right) -> in_steer. Call once per physics tick.
func smooth_steer(cmd: float, delta: float) -> void:
	var rate := lerpf(STEER_IN_SLOW, STEER_IN_FAST, clampf(absf(v_f) / VMAX, 0.0, 1.0))
	if in_handbrake:
		rate = STEER_IN_HB
	elif absf(cmd) < absf(in_steer) or cmd * in_steer < 0.0:
		rate *= STEER_UNWIND
	# two stages, so the turn eases in as well as out
	_steer_cmd = JRUtil.damp(_steer_cmd, cmd, rate, delta)
	in_steer = JRUtil.damp(in_steer, _steer_cmd, rate, delta)


func jump(vy: float) -> void:
	apply_central_impulse(Vector3.UP * MASS * vy)
	_jumped = true
	_lift_on = true
	_jump_t = 0.0


func height() -> float:
	return maxf(0.0, global_position.y - REST_H - road_y)


## Shift the car sideways or back without losing speed. The node is one physics step behind the body, so
## writing global_position between steps would throw that step away: a 0.4 m jerk back at 180 km/h.
func nudge(x: float, z: float) -> void:
	if x == 0.0 and z == 0.0:
		return
	var xf: Transform3D = PhysicsServer3D.body_get_state(get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM)
	xf.origin += Vector3(x, 0.0, z)
	PhysicsServer3D.body_set_state(get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, xf)


## Contact with another vehicle, reported every frame it lasts. One crash is one crash: true only for its
## first blow, or a later one clearly harder than what this contact has already seen.
func touch(other: Object, power: float, along: bool) -> bool:
	var id := other.get_instance_id()
	var c: Array = _touches.get(id, [0.0, -9.0, along]) # hardest blow, last contact, push along the road?
	var apart := _t - float(c[1])
	var peak: float = float(c[0]) * exp(-1.5 * maxf(0.0, apart - TOUCH_GAP)) # fades only once apart
	var fresh := power > 1.8 and power > (peak + 1.5 if peak > 0.3 else 0.0)
	_touches[id] = [maxf(peak, power) if fresh else peak, _t, along]
	return fresh


func touched(other: Object, within: float) -> bool:
	var c = _touches.get(other.get_instance_id())
	return c != null and _t - float(c[1]) < within


## Bumper or door? Stays what it was while the cars are in contact, so sliding along a side does not
## turn into a head-on blow at the corner.
func contact_along(other: Object, along: bool, o_s: float, o_d: float) -> bool:
	if touched(other, TOUCH_GAP):
		var was: bool = _touches[other.get_instance_id()][2]
		if (o_s if was else o_d) < 0.7:
			return was
	return along


func add_yaw_kick(k: float) -> void:
	_spin_kick = clampf(_spin_kick + k, -KICK_MAX, KICK_MAX)
	_disturb_t = 0.7
	angular_velocity.y = clampf(angular_velocity.y + k, -3.2, 3.2)


# ============================ physics ============================

func _physics_process(delta: float) -> void:
	shift_start = 0
	shift_engage = 0
	_read_state(delta)
	_substep(delta)
	shift_kick = maxf(0.0, shift_kick - delta * 3.0)
	shift_jerk = JRUtil.damp(shift_jerk, 0.0, 7.0, delta)


func _gear_reset() -> void:
	gear = 1
	rpm = 0.18
	shifting = false
	shift_dir = 0
	surge = 0.0
	_gear = 1


var _gear := 1


func _read_state(delta: float) -> void:
	var xf := global_transform
	var b := xf.basis
	var fwd := -b.z
	var lin := linear_velocity
	var ang := angular_velocity
	heading = atan2(-fwd.x, -fwd.z)
	var right := b.x
	v_f = lin.dot(fwd)
	v_lat_left = -lin.dot(right)
	yaw_rate = ang.y
	var grounded0 := contacts > 0

	# ---- road coordinates + kerb / road-edge clamp (ported from web updatePlayer lines ~896-937)
	if route != null:
		_update_road(xf.origin)
		# the ground stops at both ends of the route: hold the car on it
		var past := maxf(ROUTE_END - road_s, road_s - (route.L - ROUTE_END))
		if past > 0.0:
			var way_out := -1.0 if road_s < ROUTE_END else 1.0
			var tan := Vector3(route.TX[road_i], 0.0, route.TZ[road_i]) * way_out
			lin -= tan * maxf(0.0, lin.dot(tan))
			xf.origin -= tan * past
			global_transform = xf
			linear_velocity = lin
			v_f = lin.dot(fwd)
			_update_road(xf.origin)
		var inset := ROAD_INSET
		var lo_d := (0.0 if route.divided else -route.road_half - route.verge) + inset
		var hi_d := route.road_half + route.verge - inset
		if not route.rails.is_empty():
			var lim := route.rail_limits(road_s, road_d, lo_d, hi_d, inset)
			lo_d = lim.x
			hi_d = lim.y
		if road_d > hi_d or road_d < lo_d:
			var sgn := 1.0 if road_d > hi_d else -1.0
			var over := (road_d - hi_d) if sgn > 0.0 else (lo_d - road_d)
			var nx := route.NX[clampi(road_i, 0, route.N - 2)]
			var nz := route.NZ[clampi(road_i, 0, route.N - 2)]
			var vn := (lin.x * nx + lin.z * nz) * sgn # velocity into the wall
			var yaw_err := wrapf(heading - (road_angle + PI), -PI, PI) # car yaw relative to road direction
			var end_s := -1.0 if v_f < -0.2 else 1.0
			var into := end_s * sgn * sin(yaw_err) # 0 parallel, 1 nose-on into the wall
			var new_heading := heading
			if vn > 0.0:
				if into > 0.0 and grounded0:
					var way := 0.0
					if into < 0.7:
						way = -end_s * sgn * signf(cos(yaw_err))
					elif absf(in_steer) > 0.2:
						way = -end_s * signf(in_steer)
					else:
						way = -end_s * sgn
					var a := way * minf(1.6, into * 4.0 + 0.25) * delta
					new_heading = heading + a
					b = Basis(Vector3.UP, a) * b
				lin.x -= nx * sgn * vn * 1.08
				lin.z -= nz * sgn * vn * 1.08
				if absf(vn) > 3.5 and grounded0:
					cam_shake = maxf(cam_shake, 0.18)
					scrape_event = maxf(scrape_event, absf(vn))
					scraped.emit(absf(vn))
					if absf(vn) > 6.0:
						dent(0.0, 0.5 * sgn, 0.0, sgn, absf(vn) * 0.45)
			# stay on the boundary while the nose still points into it (keeps turning it every tick);
			# once parallel or pointing away, step 5 cm onto the road so the car peels off cleanly
			var extra := 0.0 if into > 0.0 else 0.05
			var pos := xf.origin
			pos.x -= nx * sgn * (over + extra)
			pos.z -= nz * sgn * (over + extra)
			var scrub := exp(-0.9 * delta) * (1.0 - 0.5 * delta * minf(1.0, absf(vn) * 0.2 + 0.3))
			lin.x *= scrub
			lin.z *= scrub
			global_transform = Transform3D(b, pos)
			linear_velocity = lin
			heading = new_heading
			fwd = -b.z
			right = b.x
			v_f = lin.dot(fwd)
			v_lat_left = -lin.dot(right)
			yaw_rate = angular_velocity.y
			_update_road(pos)

	grounded = contacts > 0
	if grounded and not _was_grounded:
		_jumped = false
		var impact := -_prev_vy_before_step
		if impact > 3.5:
			cam_shake = maxf(cam_shake, clampf(0.08 + impact * 0.014, 0.0, 0.3))
			land_event = maxf(land_event, impact)
			landed.emit(impact)
		air_time = 0.0
	_was_grounded = grounded
	if not grounded:
		air_time += delta
	rpm = _calc_rpm(gear, v_f)
	shifting = _shift_t > 0.0
	shift_dir = _shift_dir
	surge = (_surge_t / SHIFT_SURGE_T) if _surge_t > 0.0 else 0.0


func _update_road(pos: Vector3) -> void:
	var wr := route.world_to_road(pos.x, pos.z, road_i)
	road_i = int(wr.i)
	road_s = wr.s
	road_d = wr.d
	road_angle = route.road_angle(road_s)
	road_y = route.height_at(road_s)
	var yaw_err := wrapf(heading - (road_angle + PI), -PI, PI)
	road_slope = -atan(route.grade_at(road_s)) * cos(yaw_err)


func _calc_rpm(g: int, vf: float) -> float:
	var kmh := absf(vf) * 3.6
	if g <= 0:
		return clampf(0.2 + 0.8 * kmh / 30.0, 0.0, 1.0)
	var lo: float = 0.0 if g <= 1 else GEAR_TOPS[g - 2]
	var hi: float = GEAR_TOPS[g - 1]
	var t := clampf((kmh - lo) / maxf(1.0, hi - lo), 0.0, 1.0)
	return clampf(0.18 + 0.82 * t, 0.0, 1.0)


func _start_shift(dir: int, dur: float) -> void:
	_gear = clampi(_gear + dir, 1, GEAR_TOPS.size())
	if dir > 0:
		dur *= 0.82 + 0.18 * float(_gear - 2) / maxf(1.0, float(GEAR_TOPS.size() - 2))
	_shift_dir = dir
	_shift_t = dur
	_surge_t = 0.0
	shift_start = dir
	shift_cut.emit(dir > 0)


func _engage_shift() -> void:
	var dir := _shift_dir
	if dir == 0:
		return
	_shift_dir = 0
	# gentle pitch settle on the sprung chassis: upshift lifts the nose, downshift dips it
	var up := dir > 0
	var idx := clampf(float(_gear - 2) / maxf(1.0, float(GEAR_TOPS.size() - 2)), 0.0, 1.0) if up else 0.0
	var j := (-SHIFT_KICK_UP * (0.38 + 0.62 * idx)) if up else SHIFT_KICK_DOWN
	apply_torque_impulse(global_transform.basis.x * j)
	if up:
		_surge_t = SHIFT_SURGE_T
	shift_engage = dir
	shift_engaged.emit(up, _gear)
	# feel events for camera / HUD (web: updatePlayer on S.shiftEngage)
	var gi := clampf(float(_gear - 2) / 4.0, 0.0, 1.0)
	shift_kick = (0.35 if up else 0.12)
	shift_jerk = (0.35 + 0.5 * gi) if up else -0.22
	cam_shake = maxf(cam_shake, (0.02 + 0.004 * minf(6.0, float(_gear))) if up else 0.012)


func _substep(dt: float) -> void:
	var xf := global_transform
	var b := xf.basis
	var fwd := -b.z
	var right := b.x
	var vF := v_f
	var avF := absf(vF)
	var grounded_now := contacts > 0
	var hb := in_handbrake

	if _jumped:
		_jump_t += dt
		_lift_on = _lift_on and in_lift and _jump_t < LIFT_TO
		if _lift_on and _jump_t > LIFT_FROM:
			apply_central_impulse(Vector3.UP * MASS * LIFT_ACC * dt)

	if _disturb_t > 0.0:
		_disturb_t -= dt
		_spin_kick *= exp(-K_YAW_KICK_DECAY * dt)
		if _disturb_t <= 0.0:
			_disturb_t = 0.0
			_spin_kick = 0.0

	# ---- 6-speed gearbox: finish an in-progress shift, then check for the next one
	if _shift_t > 0.0:
		_shift_t -= dt
		if _shift_t <= 0.0:
			_shift_t = 0.0
			_engage_shift()
	if _surge_t > 0.0:
		_surge_t = maxf(0.0, _surge_t - dt)
	var kmh := avF * 3.6
	if vF < -0.5:
		if _gear != 0:
			_gear = 0
			_shift_t = 0.0
			_shift_dir = 0
			_surge_t = 0.0
	elif _gear == 0:
		_gear = 1
	if grounded_now and _shift_t <= 0.0 and _gear >= 1:
		if in_brake <= 0.0 and in_throttle > 0.0 and _gear < GEAR_TOPS.size() and kmh >= GEAR_TOPS[_gear - 1] - 0.3:
			_start_shift(1, SHIFT_UP_T)
		elif _gear > 1 and kmh <= GEAR_TOPS[_gear - 2] * GEAR_DOWN:
			_start_shift(-1, SHIFT_DOWN_T)
	gear = _gear
	var shifting_now := _shift_t > 0.0
	shifting = shifting_now
	shift_dir = _shift_dir

	# ---- steering target: one curvature drives both yaw rate and visible wheel angle
	var hb_mul := YAW_HB_MUL if hb else 1.0
	var grip := FRIC_HB_F if hb else FRIC_F * GRIP_USE
	var curve := maxf(CURVE_FAST, minf(tan(STEER_MAX) / WHEELBASE, YAW_LOW / maxf(avF, 0.1)))
	var yaw_base := minf(2.0, minf(avF * curve, (grip * G) / maxf(avF, 1.0)))
	var yaw_max := yaw_base * hb_mul * (1.0 if grounded_now else 0.28)
	var yaw_des := -in_steer * yaw_max * (-1.0 if vF < 0.0 else 1.0) + (_spin_kick if _disturb_t > 0.0 else 0.0)
	var max_angle := minf(STEER_MAX, atan(WHEELBASE * hb_mul * (yaw_base / avF if avF > 1.0 else curve)))
	var steer_target := -in_steer * max_angle
	_steer_angle += (steer_target - _steer_angle) * (1.0 - exp(-STEER_RATE * dt))

	# ---- engine / brakes / reverse (drive is cut while a shift is in progress)
	var engine_total := 0.0
	var brake_val := 0.0
	if grounded_now and not shifting_now:
		if in_brake > 0.0 and vF > 0.4:
			brake_val = BRAKE * in_brake
		elif in_brake > 0.0:
			if vF > -REVERSE_VMAX:
				engine_total = -MASS * REVERSE_ACC * cond_factor * in_brake
		elif in_throttle > 0.0:
			var vmax := (VMAX_BOOST if in_boost else VMAX) * cond_factor
			var ratio := clampf(maxf(0.0, vF), 0.0, vmax) / vmax
			var pull: float = GEAR_PULL[clampi(_gear, 1, GEAR_TOPS.size()) - 1] if _gear >= 1 else 1.0
			var surge_mul := 1.0
			if _surge_t > 0.0:
				var u := clampf(1.0 - _surge_t / SHIFT_SURGE_T, 0.0, 1.0)
				surge_mul = 1.0 + SHIFT_SURGE * sin(PI * u)
			engine_total = MASS * (A_BOOST if in_boost else A_NORM) * cond_factor * maxf(0.0, 1.0 - ratio * 0.72) * in_throttle * pull * surge_mul
	braking = brake_val > 0.0 or hb

	# ---- ray-cast suspension + wheels
	var dir_susp := -b.y
	var space := get_world_3d().direct_space_state
	var contacts_now := 0
	var wheel_grounded: Array[bool] = [false, false, false, false]
	var hit_points: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
	var normal_forces: Array[float] = [0.0, 0.0, 0.0, 0.0]

	for i in WHEEL_COUNT:
		var w: Dictionary = WHEELS[i]
		var conn_w: Vector3 = xf * Vector3(w.x, CONN_Y, w.z)
		var ray_len := REST_LEN + WHEEL_R
		var q := PhysicsRayQueryParameters3D.create(conn_w, conn_w + dir_susp * ray_len, 1)
		var hit := space.intersect_ray(q)
		var susp_len := REST_LEN
		var f_n := 0.0
		if not hit.is_empty():
			var hit_pos: Vector3 = hit.position
			var ray_dist := (hit_pos - conn_w).dot(dir_susp)
			susp_len = clampf(ray_dist - WHEEL_R, REST_LEN - MAX_TRAVEL, REST_LEN)
			var s_vel := (susp_len - _prev_susp[i]) / dt
			var comp := REST_LEN - susp_len
			var c_damp := COMP if s_vel < 0.0 else RELAX
			f_n = STIFF * MASS * comp - c_damp * MASS * s_vel
			f_n = clampf(f_n, 0.0, MAX_SUSP_FORCE) if comp > 0.0 else 0.0
			contacts_now += 1
			wheel_grounded[i] = true
			hit_points[i] = hit_pos
			normal_forces[i] = f_n
			# suspension impulse pushes the chassis away from the road
			if f_n > 0.0:
				_apply_impulse_at(-dir_susp * f_n * dt, hit_pos)
		_wheel_susp[i] = susp_len
		_prev_susp[i] = susp_len

	# ---- tyre forces at the contact patches (engine drive, brakes, lateral grip)
	var steer_basis := Basis(Vector3.UP, _steer_angle)
	for i in WHEEL_COUNT:
		if not wheel_grounded[i]:
			continue
		var w: Dictionary = WHEELS[i]
		var front: bool = w.front
		var hit_pos := hit_points[i]
		var f_n := normal_forces[i]
		var mu := FRIC_F if front else FRIC_R
		if hb:
			mu = FRIC_HB_F if front else FRIC_HB
		var wf_local: Vector3 = steer_basis * Vector3(0.0, 0.0, -1.0) if front else Vector3(0.0, 0.0, -1.0)
		var wl_local: Vector3 = steer_basis * Vector3(1.0, 0.0, 0.0) if front else Vector3(1.0, 0.0, 0.0)
		var fw := (b * wf_local).normalized()
		var lat := (b * wl_local).normalized()
		var offset := hit_pos - global_position

		# lateral grip: cancel sideways contact velocity, capped by friction
		var v_c := linear_velocity + angular_velocity.cross(offset)
		var v_lat := v_c.dot(lat)
		var j_lat := clampf(-v_lat * (MASS * 0.25) * SIDE_STIFF, -mu * f_n * dt, mu * f_n * dt)
		if j_lat != 0.0:
			_apply_impulse_at(lat * j_lat, hit_pos)

		# engine drive through the tyres (traction-capped)
		if engine_total != 0.0:
			var j_drive := engine_total * 0.25 * dt
			var cap := mu * f_n * dt
			j_drive = clampf(j_drive, -cap, cap)
			_apply_impulse_at(fw * j_drive, hit_pos)

		# brakes / handbrake
		var b_wheel := 0.0
		if hb:
			b_wheel = HB_BRAKE * (0.25 if front else 1.0)
		if brake_val > 0.0:
			b_wheel = brake_val * (0.55 if front else 0.45)
		if b_wheel > 0.0:
			v_c = linear_velocity + angular_velocity.cross(offset)
			var v_long := v_c.dot(fw)
			var cap := b_wheel * BRAKE_N_PER_UNIT * dt
			var j_brake := clampf(-v_long * (MASS * 0.25), -cap, cap)
			if j_brake != 0.0:
				_apply_impulse_at(fw * j_brake, hit_pos)

	# ---- aerodynamic drag + rolling resistance (central impulses)
	var lin := linear_velocity
	var sp := Vector2(lin.x, lin.z).length()
	if sp > 0.01:
		var kd := (0.018 + 0.00065 * sp) if grounded_now else (0.004 + 0.00025 * sp)
		if grounded_now and route != null and route.verge > 0.0 and absf(road_d) > route.road_half + 0.4:
			kd += GRASS_DRAG
		var dv := minf(sp, kd * sp * dt)
		apply_central_impulse(Vector3(-lin.x / sp * dv * MASS, 0.0, -lin.z / sp * dv * MASS))
	if grounded_now and in_throttle <= 0.0 and in_brake <= 0.0:
		var roll := (2.2 + avF * 0.045) * dt
		var dv := minf(avF, roll) * signf(vF)
		if dv != 0.0:
			apply_central_impulse(-fwd * dv * MASS)
	# hills / slipstream push along the nose (web: push = G * sin(slope) * 2.4 + draft).
	# On the real 3D road the trimesh already adds 1x gravity downhill, so add 1.4x to feel like the web's 2.4x.
	var push_total := push
	if route != null:
		push_total += G * sin(road_slope) * 1.4
	if grounded_now and push_total != 0.0 and avF > 1.0:
		apply_central_impulse(fwd * push_total * dt * MASS)
	# clutch / engine braking during the shift pause
	if shifting_now and grounded_now and avF > 0.01:
		var dv := minf(avF, SHIFT_DRAG * dt) * signf(vF)
		apply_central_impulse(-fwd * dv * MASS)

	# ---- stability / yaw assist: track the steering target, hold attitude
	var av := angular_velocity
	var k_yaw := (K_YAW_HB if hb else K_YAW) if grounded_now else K_YAW_AIR
	var y := av.y
	if grounded_now and _disturb_t > 0.0:
		y = yaw_des
	else:
		y = av.y + (yaw_des - av.y) * (1.0 - exp(-k_yaw * dt))
	if grounded_now and _disturb_t <= 0.0:
		var cap := YAW_CAP_HB if hb else YAW_CAP
		y = clampf(y, -cap, cap)
	var att := (K_GROUND_ATT if grounded_now else K_AIR_ATT) + 0.6 # +0.6 = Rapier chassis angular damping
	var damp_f := exp(-att * dt)
	# Settle onto the road. `av` is the velocity from before this tick's suspension impulses, so writing
	# it back drops their torque; without this the car kept any lean a collision gave it.
	var up := Vector3.UP
	if contacts_now == WHEEL_COUNT:
		up = (hit_points[3] - hit_points[0]).cross(hit_points[1] - hit_points[2]).normalized()
		if up.y < 0.0:
			up = -up
	var level := xf.basis.y.cross(up) * (8.0 if grounded_now else 1.5)
	var settle := 1.0 - exp(-(14.0 if grounded_now else 2.0) * dt)
	angular_velocity = Vector3(lerpf(av.x * damp_f, level.x, settle), y, lerpf(av.z * damp_f, level.z, settle))

	# ---- bookkeeping for next tick
	_prev_vy_before_step = linear_velocity.y
	contacts = contacts_now
	for i in WHEEL_COUNT:
		on_ground[i] = wheel_grounded[i]
		susp[i] = _wheel_susp[i]
		steer[i] = _steer_angle if WHEELS[i].front else 0.0
	_has_stepped = true


func _apply_impulse_at(impulse: Vector3, world_point: Vector3) -> void:
	apply_impulse(impulse, world_point - global_position)


# ============================ visuals ============================

func _build_visuals() -> void:
	_paint_mats.clear()
	_city_world = null
	_rim_t = 0.0
	_visual = Node3D.new()
	_visual.name = "Visual"
	_visual.position = Vector3(0.0, -REST_H, 0.0)
	_visual.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(_visual)

	_body_pivot = Node3D.new()
	_body_pivot.name = "BodyPivot"
	_body_pivot.position = Vector3(0.0, BODY_Y, 0.0)
	_visual.add_child(_body_pivot)

	var shell := _build_shell()
	_body_pivot.add_child(shell)
	_build_wheels()
	_build_lights()
	_flames = RaceCar.add_flames(_visual)
	_jets = RaceCar.add_jets(_body_pivot)
	_jets.position.y = -_body_pivot.position.y


func _build_shell() -> Node3D:
	var holder := Node3D.new()
	holder.name = "Shell"
	holder.position = Vector3(0.0, -0.42, 0.0)
	holder.rotation.y = PI * 0.5 # model: +X forward -> Godot -Z forward
	# the player's shell gets its own mesh copy so dents never touch the one the rivals share
	_shell_mi = MeshInstance3D.new()
	_shell_mi.mesh = RaceCar.mesh(RaceCar.BODY).duplicate()
	_orig_shell_mesh = _shell_mi.mesh.duplicate() as ArrayMesh
	_shell_mi.lod_bias = 4.0
	holder.add_child(_shell_mi)
	var mats := RaceCar.body_mats(CAR_COLOR_PAINT, 27, damage)
	_paint_mats.assign([mats.paint, mats.dark, mats.chrome])
	_led_rear_mat = mats.ledR
	RaceCar.dress(_shell_mi, mats)
	return holder


## Online everyone sees this car in its room colour, its driver too. No arguments: back to red 27.
func set_livery(color := CAR_COLOR_PAINT, number := 27) -> void:
	var paint: ShaderMaterial = _paint_mats[0]
	paint.set_shader_parameter("base_color", color)
	for m in _paint_mats:
		m.set_shader_parameter("number", number)


func _std_mat(albedo: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = albedo
	m.metallic = metallic
	m.roughness = roughness
	return m


func _apply_damage_uniform() -> void:
	for m in _paint_mats:
		if m != null:
			m.set_shader_parameter("damage", damage)


func _build_wheels() -> void:
	var caliper_mat := _std_mat(Color(0.45, 0.07, 0.06), 0.0, 0.5)
	for i in WHEEL_COUNT:
		var w: Dictionary = WHEELS[i]
		var side := 1.0 if w.x > 0.0 else -1.0
		var pivot := Node3D.new()
		pivot.name = "Wheel%d" % i
		pivot.position = Vector3(w.x, WHEEL_R, w.z)
		_visual.add_child(pivot)
		_wheel_pivots.append(pivot)
		_wheel_spins.append(RaceCar.add_wheel(pivot, side, 1.0 if w.front else RaceCar.WIDE_REAR))
		# brake caliper: fixed to the pivot, seen through the spokes
		var cal_mesh := BoxMesh.new()
		cal_mesh.size = Vector3(0.045, 0.10, 0.12)
		cal_mesh.material = caliper_mat
		var cal := MeshInstance3D.new()
		cal.mesh = cal_mesh
		cal.position = Vector3(-side * (RaceCar.WHEEL_INSET + 0.012), 0.08, 0.095)
		cal.rotation.x = -0.75
		pivot.add_child(cal)


func _build_lights() -> void:
	var glow_tex := JRUtil.make_radial_tex(64, 2.2)
	var beam_tex := JRUtil.make_beam_tex()

	# headlight halos at the nose fenders: fixed quads facing forward, so they read from the front
	# (oncoming/rivals) and are back-face culled from the chase camera like the web build's halos
	for sx in [] if RaceCar.clean else [-0.66, 0.66]: # by day the lamps themselves are enough
		var halo_mat := StandardMaterial3D.new()
		halo_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		halo_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		halo_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		halo_mat.albedo_texture = glow_tex
		halo_mat.albedo_color = Color(0.42, 0.50, 0.62) # soft: the LEDs in the lamp stay visible
		var qm := QuadMesh.new()
		qm.size = Vector2(0.60, 0.36)
		qm.material = halo_mat
		var halo := MeshInstance3D.new()
		halo.mesh = qm
		halo.position = Vector3(sx, 0.47, -2.06)
		halo.rotation.y = PI # QuadMesh faces +Z; flip to face forward (-Z)
		_visual.add_child(halo)

	# warm headlight throw on the road ahead
	_head_beam_mat = StandardMaterial3D.new()
	_head_beam_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_head_beam_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_head_beam_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_head_beam_mat.albedo_texture = beam_tex
	_head_beam_mat.albedo_color = Color(0.15, 0.2, 0.28)
	_head_beam_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var beam := MeshInstance3D.new()
	beam.name = "HeadlightBeam"
	beam.layers = 2 # road decal: main camera only (skipped by the wet-road mirror pass)
	var beam_mesh := PlaneMesh.new()
	beam_mesh.size = Vector2(11.5, 34.0)
	beam_mesh.material = _head_beam_mat
	beam.mesh = beam_mesh
	beam.position = Vector3(0.0, 0.06, -19.3)
	_visual.add_child(beam)

	# real spotlight for the headlights
	var spot := SpotLight3D.new()
	spot.name = "Headlight"
	spot.position = Vector3(0.0, 0.68, -1.8)
	spot.rotation_degrees = Vector3(-3.5, 0.0, 0.0)
	spot.light_color = Color(0.78, 0.9, 1.0)
	spot.light_energy = 11.0
	spot.spot_range = 56.0
	spot.spot_angle = 33.0
	spot.spot_angle_attenuation = 1.0
	spot.spot_attenuation = 1.05
	spot.light_volumetric_fog_energy = 0.3
	spot.shadow_enabled = false
	_visual.add_child(spot)

	# tail light wash on the road just behind the car (flares on braking)
	_tail_glow_mat = StandardMaterial3D.new()
	_tail_glow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_tail_glow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_tail_glow_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_tail_glow_mat.albedo_texture = glow_tex
	_tail_glow_mat.albedo_color = Color(0.23, 0.014, 0.032)
	var tail_pool := MeshInstance3D.new()
	tail_pool.name = "TailPool"
	tail_pool.layers = 2
	var tp_mesh := PlaneMesh.new()
	tp_mesh.size = Vector2(3.3, 5.0)
	tp_mesh.material = _tail_glow_mat
	tail_pool.mesh = tp_mesh
	tail_pool.position = Vector3(0.0, 0.06, 2.8)
	_visual.add_child(tail_pool)

	# soft city bounce so the body never goes fully black between lamps (replaces the web env map)
	var fill := OmniLight3D.new()
	fill.name = "BodyFill"
	fill.position = Vector3(0.0, 2.2, 4.2)
	fill.light_color = Color(1.0, 0.84, 0.70)
	fill.light_energy = 3.2
	fill.omni_range = 9.0
	fill.omni_attenuation = 1.2
	fill.light_volumetric_fog_energy = 0.0
	fill.shadow_enabled = false
	_visual.add_child(fill)

	# subtle cool ground bounce just ahead of the nose (sells the headlight wash lighting the car)
	var bounce := OmniLight3D.new()
	bounce.name = "GroundBounce"
	bounce.position = Vector3(0.0, 0.38, -3.0)
	bounce.light_color = Color(0.6, 0.8, 1.0)
	bounce.light_energy = 0.8
	bounce.omni_range = 5.5
	bounce.omni_attenuation = 1.3
	bounce.light_volumetric_fog_energy = 0.0
	bounce.shadow_enabled = false
	_visual.add_child(bounce)


## Crumple the shell around a road-coordinate impact: (ds, dd) = contact offset from the car centre
## (along the road / to the left), (push_s, push_d) = push direction on the car, hit = closing speed m/s.
func dent(ds: float, dd: float, push_s: float, push_d: float, hit: float) -> void:
	if hit < 2.0:
		return
	damage = clampf(damage + hit * DAMAGE_PER_HIT, 0.0, 1.0)
	_apply_damage_uniform()
	if _shell_mi == null or not (_shell_mi.mesh is ArrayMesh):
		return
	var mesh := _shell_mi.mesh as ArrayMesh
	var impact := Vector3(ds, 0.52, -dd) # shell/model frame: +X forward, +Y up, +Z = right (-dd)
	var push := Vector3(push_s, 0.0, -push_d)
	if push.length() < 0.01:
		return
	push = push.normalized()
	var radius := 0.62
	var depth := clampf(hit * 0.011, 0.02, 0.13)
	var new_mesh := ArrayMesh.new()
	for si in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(si)
		if arr.size() == 0 or arr[Mesh.ARRAY_VERTEX] == null:
			continue
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		for vi in verts.size():
			var dist := (verts[vi] - impact).length()
			if dist < radius:
				var w := 1.0 - dist / radius
				verts[vi] += push * depth * w * w
		arr[Mesh.ARRAY_VERTEX] = verts
		new_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		new_mesh.surface_set_material(si, mesh.surface_get_material(si))
	_shell_mi.mesh = new_mesh
	_dent_count += 1


func _process(delta: float) -> void:
	_t += delta
	_sync_visual_pose(delta)
	_update_neon_rim(delta)


## Cheap coloured rim from the nearest neon building on the flank facing it (no extra lights).
func _update_neon_rim(delta: float) -> void:
	_rim_t -= delta
	if _rim_t > 0.0:
		return
	_rim_t = 0.12
	if _paint_mats.is_empty():
		return
	if _city_world == null and get_parent() != null:
		_city_world = get_parent().get_node_or_null("CityWorld")
	if _city_world == null:
		return
	var spots: Variant = _city_world.get("_neon_spots")
	if not (spots is Array) or (spots as Array).is_empty():
		return
	var best_w := 0.0
	var best_col := Color(1.0, 0.28, 0.58)
	var best_side := 0.0
	for ns in (spots as Array):
		var s0 := float(ns.s0)
		var s1 := float(ns.s1)
		var ds := 0.0
		if road_s < s0:
			ds = s0 - road_s
		elif road_s > s1:
			ds = road_s - s1
		if ds >= 34.0:
			continue
		var w := 1.0 - ds / 34.0
		w *= w
		if w <= best_w:
			continue
		best_w = w
		var col: Color = ns.color
		# soft pink or teal rim, from the nearest building's neon family
		best_col = Color(1.0, 0.28, 0.58) if col.r >= col.b else Color(0.16, 0.82, 0.88)
		best_side = -1.0 if int(ns.side) == 0 else 1.0
	for m in _paint_mats:
		if m != null:
			m.set_shader_parameter("neon_rim_color", best_col)
			m.set_shader_parameter("neon_rim_side", best_side)
			m.set_shader_parameter("neon_rim_strength", best_w * 0.85)


func _sync_visual_pose(delta: float) -> void:
	if _visual == null:
		return
	# sprung-body lean / squat / shift settle (web updatePlayer)
	var roll_t := clampf(v_f * yaw_rate * 0.0024, -0.11, 0.11)
	var a_long := (v_f - _prev_vf) / delta if delta > 0.0 else 0.0
	_prev_vf = v_f
	var squat_t := clampf(a_long * 0.0034, -0.075, 0.055)
	_lean_roll = JRUtil.damp(_lean_roll, roll_t, 6.0, delta)
	_lean_pitch = JRUtil.damp(_lean_pitch, squat_t, 6.0, delta)
	_shift_pitch = JRUtil.damp(_shift_pitch, shift_jerk * 0.03, 16.0, delta)
	# Godot axes: +X right, -Z forward. Turning left (yaw>0) leans body to the right (outside).
	_body_pivot.rotation.z = -_lean_roll
	# jump: nose up on the way up, down on the way down, level again at the road
	var air_t := clampf(linear_velocity.y * 0.018, -0.10, 0.13) * smoothstep(0.0, 1.0, height()) if _jumped else 0.0
	_air_pitch = JRUtil.damp(_air_pitch, air_t, 25.0 if grounded else 11.0, delta)
	_body_pivot.rotation.x = _lean_pitch + _shift_pitch + _air_pitch
	# a landing drives the chassis up to 0.4 m down, through the road: show at most DIP_MAX of it
	var sink := maxf(0.0, road_y + REST_H - get_global_transform_interpolated().origin.y) if route != null else 0.0
	_dip = DIP_MAX * (1.0 - exp(-sink / DIP_MAX))
	_visual.position.y = -REST_H + sink - _dip

	for i in WHEEL_COUNT:
		wheel_rot[i] += v_f / WHEEL_R * delta
		var pivot := _wheel_pivots[i]
		pivot.position.y = maxf(REST_H + CONN_Y - (REST_SUSP + (susp[i] - REST_SUSP) * 0.65), WHEEL_R + _dip if sink > 0.0 else 0.0) - pivot.position.z * sin(_air_pitch) * smoothstep(0.0, 0.3, height())
		if WHEELS[i].front:
			pivot.rotation.y = steer[i]
		_wheel_spins[i].rotation.x = -wheel_rot[i]

	# brake light flare
	var brake_target := 1.7 if (in_brake > 0.0 and v_f > 0.4) or (in_handbrake and v_f > 0.5) else 0.5
	_brake_glow = JRUtil.damp(_brake_glow, brake_target, 30.0 if brake_target > 1.0 else 9.0, delta)
	if _led_rear_mat != null:
		_led_rear_mat.set_shader_parameter("energy", 2.4 * _brake_glow)
	if _tail_glow_mat != null:
		var g2 := _brake_glow * _brake_glow
		_tail_glow_mat.albedo_color = Color(0.9 * g2, 0.05 * g2, 0.12 * g2)

	# afterburner flames
	_boost_glow = JRUtil.damp(_boost_glow, 1.0 if in_boost else 0.0, 18.0 if in_boost else 10.0, delta)
	RaceCar.update_flames(_flames, _boost_glow, _t)

	# jump thrusters: the kick, the hold, and a short burst to catch the car above the road
	var h := height()
	var catching := linear_velocity.y < -3.0 and h < 1.3
	var jets_on := _jumped and (_jump_t < JET_KICK_T or _lift_on or catching)
	jet_glow = JRUtil.damp(jet_glow, 1.0 if jets_on else 0.0, 30.0 if jets_on else 12.0, delta)
	RaceCar.update_jets(_jets, jet_glow, _t, h)
	# the light lies flat on the road whatever the body does
	(_jets.get_child(0) as Node3D).global_transform = _visual.global_transform.translated_local(Vector3(0.0, 0.055 - h + _dip, 0.0))
