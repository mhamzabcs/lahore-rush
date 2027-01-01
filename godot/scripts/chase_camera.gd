extends Camera3D
## Chase camera ported from updateCamera() in src/30_game.js: low, nearly level chase view with
## damped yaw, speed-dependent distance / FOV, shift kick, landing shake, slide roll, and road
## height / slope following for the curved route (underpass, flyover ramps).

const BACK_DIST := 6.8 # look-back camera: metres in front of the car centre
const BACK_MIN := 2.6 # just clear of the nose (2.14)

var target: RigidBody3D # car (reads state fields from scripts/car.gd)
var title_mode := false # title screen: slow orbit around the parked car (web updateCamera TITLE branch)
var _buzz_t := 0.0
var _cam_yaw := 0.0
var _pos := Vector3.ZERO # damped chase position; kept apart from global_position for the look-back view
var _back_dist := BACK_DIST
var _inited := false
var _title_t := 0.0


func _ready() -> void:
	name = "Camera3D"
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	fov = 60.0
	near = 0.08
	far = 1100.0
	current = true


func _ground_y() -> float:
	return target.road_y if target.route != null else 0.0


## Jump straight to the resting chase pose (on reset, so it doesn't fly in from the old position).
func snap() -> void:
	if target == null:
		return
	_cam_yaw = target.heading
	var fwd := _dir(_cam_yaw)
	var gy := _ground_y()
	var pos := Vector3(target.global_position.x, gy, target.global_position.z)
	global_position = pos - fwd * 7.0 + Vector3(0.0, 2.4, 0.0)
	_pos = global_position
	var look := pos + _dir(target.heading) * 6.2
	look.y = gy - tan(target.road_slope) * 6.2 * 0.7 + 1.95
	look_at(look, Vector3.UP)
	fov = 60.0
	_inited = true


static func _dir(h: float) -> Vector3:
	# heading 0 = facing -Z; positive yaw turns left (Godot +Y rotation)
	return Vector3(-sin(h), 0.0, -cos(h))


## How far in front of the car the look-back camera can sit before it is inside the vehicle ahead.
func _free_ahead(from: Vector3, fwd: Vector3) -> float:
	var free := BACK_DIST
	var main := get_parent()
	for list: Array in [main.traffic.vehicles, main.rivals.rivals]:
		for e in list:
			if not e.node.visible:
				continue
			var to: Vector3 = e.node.global_position - from
			var along := to.dot(fwd)
			if along > 0.0 and absf(to.cross(fwd).y) < e.half_wid + 0.4:
				free = minf(free, along - e.half_len - 0.4)
	return maxf(free, BACK_MIN)


func _process(delta: float) -> void:
	if target == null:
		return
	if title_mode:
		_title_t += delta
		var car_xf: Transform3D = target.get_global_transform_interpolated()
		var gy: float = target.road_y if target.route != null else 0.0
		var base := Vector3(car_xf.origin.x, gy, car_xf.origin.z)
		var a: float = target.road_angle
		var ang := a + PI + 0.5 + sin(_title_t * 0.22) * 0.45
		var rad := 8.6 + sin(_title_t * 0.13) * 1.0
		var tx := base.x + sin(ang) * rad
		var tz := base.z + cos(ang) * rad
		var p := global_position
		p.x = JRUtil.damp(p.x, tx, 2.5, delta)
		p.z = JRUtil.damp(p.z, tz, 2.5, delta)
		p.y = JRUtil.damp(p.y, gy + 2.0 + sin(_title_t * 0.1) * 0.25, 2.5, delta)
		global_position = p
		fov = JRUtil.damp(fov, 50.0, 3.0, delta)
		look_at(Vector3(base.x + sin(a) * 0.6, gy + 0.95, base.z + cos(a) * 0.6), Vector3.UP)
		_inited = true
		return
	if not _inited:
		snap()
	var v_f: float = target.v_f
	var v_lat_left: float = target.v_lat_left
	var heading: float = target.heading
	var speed := absf(v_f)
	# render-time (physics-interpolated) car pose: smooth at any fps vs the 120 Hz physics clock
	var car_xf: Transform3D = target.get_global_transform_interpolated()
	var com := car_xf.origin
	var gy := _ground_y() # road height under the car (physics tick; ramps are smooth)
	var jump_h := maxf(0.0, com.y - 0.5115 - gy) # height above the road (jump / landing)
	var slope: float = target.road_slope
	var shift_kick: float = target.shift_kick
	var boosting: bool = target.in_boost
	var car_ground := Vector3(com.x, com.y - 0.5115, com.z)

	# damped chase yaw
	_cam_yaw = JRUtil.damp_angle(_cam_yaw, heading, 5.5 + clampf(speed * 0.07, 0.0, 2.5), delta)
	var cfwd := _dir(_cam_yaw)
	var dist := 7.0 - v_f * 0.055 + shift_kick * 0.32
	var height := gy + 2.4 + jump_h * 0.8
	var target_xz := car_ground - cfwd * dist
	var pos := _pos
	pos.x = JRUtil.damp(pos.x, target_xz.x, 14.0, delta)
	pos.z = JRUtil.damp(pos.z, target_xz.z, 14.0, delta)
	pos.y = JRUtil.damp(pos.y, height, 8.0, delta)

	# camera shake (shift engagement, hard landings)
	var shake: float = target.cam_shake
	var sx := 0.0
	var sy := 0.0
	if shake > 0.001:
		var a := shake * 0.45
		sx = (randf() - 0.5) * a
		sy = (randf() - 0.5) * a
		target.cam_shake = JRUtil.damp(shake, 0.0, 5.0, delta)
	pos.x += sx * 0.3
	pos.y += sy * 0.3
	_pos = pos
	global_position = pos

	# look ahead of the car (uses heading, not the damped chase yaw, like the web camera)
	var hfwd := _dir(heading)
	var look_a := 6.2 + speed * 0.06
	var look_target := car_ground + hfwd * look_a
	look_target.x += sx * 2.2
	look_target.y = gy - tan(slope) * look_a * 0.7 + 1.95 + sy * 1.5 + jump_h * 0.8
	# held: straight cut to a view of the car's nose with the road behind it. The chase view keeps
	# running underneath for the cut back.
	var back := Input.is_action_pressed("look_back")
	if back:
		var free := _free_ahead(car_ground, cfwd)
		# in at once so it never enters a vehicle, out again gently
		_back_dist = minf(free, JRUtil.damp(_back_dist, free, 4.0, delta))
		var rise := -tan(slope) # road height per metre ahead
		global_position = car_ground + cfwd * _back_dist + Vector3(sx * 0.3, rise * _back_dist + 2.2 + sy * 0.3, 0.0)
		look_target = car_ground - cfwd * 4.0 + Vector3(sx, 0.9 - rise * 4.0 + sy, 0.0)
	else:
		_back_dist = BACK_DIST
	# fine road buzz from 200 km/h, full at 300: a few hundredths of a metre, so steering stays readable
	var buzz := smoothstep(55.0, 83.0, speed) * (0.03 if target.grounded else 0.0)
	if buzz > 0.0:
		_buzz_t += delta
		var off := Vector3(sin(_buzz_t * 71.0) + sin(_buzz_t * 43.0), sin(_buzz_t * 83.0) + sin(_buzz_t * 57.0), 0.0) * 0.5 * buzz
		global_position += global_basis * (off * 0.5)
		look_target += global_basis * (off * 1.6)
	look_at(look_target, Vector3.UP)
	# slight roll into a slide
	rotate_object_local(Vector3(0.0, 0.0, 1.0), clampf(v_lat_left * 0.0045, -0.05, 0.05) * (-1.0 if back else 1.0))

	var fov_t := 60.0 + clampf(speed * 3.6, 0.0, 300.0) * 0.055 + 5.0 * smoothstep(42.0, 83.0, speed) + (7.0 if boosting else 0.0) + shift_kick * 0.55 + 6.0 * smoothstep(0.3, 2.0, jump_h)
	fov = JRUtil.damp(fov, fov_t, 3.5, delta)
