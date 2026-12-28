extends Camera3D
## Chase camera ported from updateCamera() in src/30_game.js: low, nearly level chase view with
## damped yaw, speed-dependent distance / FOV, shift kick, landing shake and slide roll.
## Phase 1 road is flat at y = 0; road height hooks arrive with the real route in Phase 2.

var target: RigidBody3D # car (reads state fields from scripts/car.gd)
var _cam_yaw := 0.0
var _inited := false


func _ready() -> void:
	name = "Camera3D"
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	fov = 60.0
	near = 0.08
	far = 900.0
	current = true


## Jump straight to the resting chase pose (on reset, so it doesn't fly in from the old position).
func snap() -> void:
	if target == null:
		return
	_cam_yaw = target.heading
	var fwd := _dir(_cam_yaw)
	var car_pos: Vector3 = target.global_position - Vector3(0.0, 0.5115, 0.0)
	global_position = car_pos - fwd * 7.0 + Vector3(0.0, 2.4, 0.0)
	look_at(car_pos + _dir(target.heading) * 6.2 + Vector3(0.0, 1.95, 0.0), Vector3.UP)
	fov = 60.0
	_inited = true


static func _dir(h: float) -> Vector3:
	# heading 0 = facing -Z; positive yaw turns left (Godot +Y rotation)
	return Vector3(-sin(h), 0.0, -cos(h))


func _process(delta: float) -> void:
	if target == null:
		return
	if not _inited:
		snap()
	var v_f: float = target.v_f
	var v_lat_left: float = target.v_lat_left
	var heading: float = target.heading
	var speed := absf(v_f)
	# render-time (physics-interpolated) car pose: smooth at any fps vs the 120 Hz physics clock
	var car_xf: Transform3D = target.get_global_transform_interpolated()
	var y_above := maxf(0.0, car_xf.origin.y - 0.5115) # P.y: visual height above the road (jump)
	var shift_kick: float = target.shift_kick
	var boosting: bool = target.in_boost
	var car_pos: Vector3 = car_xf.origin - Vector3(0.0, 0.5115, 0.0)

	# damped chase yaw
	_cam_yaw = JRUtil.damp_angle(_cam_yaw, heading, 5.5 + clampf(speed * 0.07, 0.0, 2.5), delta)
	var cfwd := _dir(_cam_yaw)
	var dist := 7.0 - v_f * 0.055 + shift_kick * 0.32
	var height := 2.4 + y_above * 0.8
	var target_xz := car_pos - cfwd * dist
	var pos := global_position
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
	global_position = pos

	# look ahead of the car (uses heading, not the damped chase yaw, like the web camera)
	var hfwd := _dir(heading)
	var look_a := 6.2 + speed * 0.06
	var look_target := car_pos + hfwd * look_a
	look_target.x += sx * 2.2
	look_target.y = 1.95 + sy * 1.5 + y_above * 0.8
	look_target.z += 0.0
	look_at(look_target, Vector3.UP)
	# slight roll into a slide
	rotate_object_local(Vector3(0.0, 0.0, 1.0), clampf(v_lat_left * 0.0045, -0.05, 0.05))

	var fov_t := 60.0 + clampf(speed * 3.6, 0.0, 210.0) * 0.055 + (5.0 if boosting else 0.0) + shift_kick * 0.55
	fov = JRUtil.damp(fov, fov_t, 3.5, delta)
