extends SceneTree
## Feel-parity probe: runs the car physics through scripted manoeuvres and prints the same metrics
## as the web reference (tools/ref: src/27_rapier_car.js in Rapier), so the Godot port can be tuned
## against it. Runs headless at fixed 120 Hz:
##   godot --headless --path godot --fixed-fps 120 --script res://tests/physics_probe.gd

const DT := 1.0 / 120.0
const WARMUP := 0.5

var car: RigidBody3D


func _init() -> void:
	call_deferred("_run")


func _setup_world() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var sb := StaticBody3D.new()
	sb.collision_layer = 1
	sb.collision_mask = 0
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(8000.0, 1.0, 8000.0)
	cs.shape = box
	cs.position = Vector3(0.0, -0.5, 0.0)
	sb.add_child(cs)
	world.add_child(sb)
	var body := RigidBody3D.new()
	body.set_script(load("res://scripts/car.gd"))
	world.add_child(body)
	car = body


func _reset() -> void:
	car.reset_at(Vector3.ZERO, 0.0)
	await _drive(WARMUP)


func _drive(seconds: float, thr := 0.0, brk := 0.0, steer_cmd := 0.0, hb := false, boost := false) -> void:
	var n := int(round(seconds / DT))
	for i in n:
		car.in_throttle = thr
		car.in_brake = brk
		car.smooth_steer(steer_cmd, DT)
		car.in_handbrake = hb
		car.in_boost = boost and car.v_f > 4.0
		await physics_frame


func _run() -> void:
	_setup_world()
	await physics_frame
	await physics_frame
	print("=== GODOT CAR PROBE (Jolt, 120 Hz) ===")

	# 0. idle settle
	await _reset()
	await _drive(3.0)
	print("rest: y=%.3f susp=%s contacts=%d" % [car.global_position.y, str(car.susp.map(func(v: float) -> float: return snappedf(v, 0.001))), car.contacts])

	# 1. full throttle from rest
	await _reset()
	var t := 0.0
	var t100 := -1.0
	var t160 := -1.0
	var trace: Array = []
	var next_log := 0.2
	while t < 30.0:
		await _drive(DT, 1.0)
		t += DT
		var kmh: float = car.v_f * 3.6
		if t100 < 0.0 and kmh >= 100.0:
			t100 = t
		if t160 < 0.0 and kmh >= 160.0:
			t160 = t
		if t <= 3.2 and t >= next_log:
			trace.append("[%.1f,%.1f,%d,%d]" % [t, kmh, car.gear, 1 if car.shifting else 0])
			next_log += 0.2
	print("flat out: 0-100=%.2fs 0-160=%.2fs speed@30s=%.1f km/h gear=%d" % [t100, t160, car.v_f * 3.6, car.gear])
	print("launch [t,kmh,gear,shifting]: ", "".join(trace))

	# 2. boost top speed
	await _reset()
	await _drive(25.0, 1.0, 0.0, 0.0, false, true)
	print("boost 25s: speed=%.1f km/h gear=%d" % [car.v_f * 3.6, car.gear])

	# 3. brake from ~160
	await _reset()
	t = 0.0
	while car.v_f * 3.6 < 160.0 and t < 30.0:
		await _drive(DT, 1.0)
		t += DT
	var v0: float = car.v_f
	var z0: float = car.global_position.z
	t = 0.0
	var v_01: float = v0
	while car.v_f > 0.2 and t < 10.0:
		await _drive(DT, 0.0, 1.0)
		t += DT
		if t <= DT * 1.5:
			v_01 = v0
		if t > 0.1 and v_01 == v0:
			v_01 = car.v_f
	var dist: float = absf(car.global_position.z - z0)
	print("brake %.0f km/h -> 0: %.2fs %.1fm (0.1s decel %.1f m/s2)" % [v0 * 3.6, t, dist, (v0 - v_01) / 0.1])

	# 4. brake from ~100, instantaneous decel
	await _reset()
	while car.v_f * 3.6 < 100.0:
		await _drive(DT, 1.0)
	v0 = car.v_f
	await _drive(0.1, 0.0, 1.0)
	print("brake @100: decel=%.1f m/s2" % ((v0 - car.v_f) / 0.1))

	# 5. coast 2s from 100
	await _reset()
	while car.v_f * 3.6 < 100.0:
		await _drive(DT, 1.0)
	v0 = car.v_f
	await _drive(2.0)
	print("coast 2s: %.1f -> %.1f km/h" % [v0 * 3.6, car.v_f * 3.6])

	# 6. handbrake straight 1s from 100
	await _reset()
	while car.v_f * 3.6 < 100.0:
		await _drive(DT, 1.0)
	v0 = car.v_f
	await _drive(1.0, 0.0, 0.0, 0.0, true)
	print("handbrake straight 1s: %.1f -> %.1f km/h" % [v0 * 3.6, car.v_f * 3.6])

	# 7. reverse 4s
	await _reset()
	await _drive(4.0, 0.0, 1.0)
	print("reverse 4s: %.1f km/h gear=%d" % [car.v_f * 3.6, car.gear])

	# 8. steering at speeds (full right steer: yaw negative)
	for target in [30.0, 60.0, 100.0, 160.0]:
		await _reset()
		while car.v_f * 3.6 < target:
			await _drive(DT, 1.0)
		var h0: float = car.heading
		var yaw_sum := 0.0
		var n := 0
		var max_vl := 0.0
		t = 0.0
		while t < 2.0:
			var thr: float = 1.0 if car.v_f * 3.6 < target else 0.0
			await _drive(DT, thr, 0.0, 1.0)
			yaw_sum += car.yaw_rate
			n += 1
			max_vl = maxf(max_vl, absf(car.v_lat_left))
			t += DT
		print("steer @%.0f: avg yaw=%.2f rad/s heading change=%.2f rad in 2s max|vL|=%.2f" % [target, yaw_sum / n, car.heading - h0, max_vl])

	# 8b. how gradually the turn builds, dies away and reverses, at a held speed
	for target in [60.0, 100.0, 160.0]:
		await _turn_in(target)

	# 9. handbrake turn at 100
	await _reset()
	while car.v_f * 3.6 < 100.0:
		await _drive(DT, 1.0)
	var yaw_sum2 := 0.0
	var n2 := 0
	var max_slip := 0.0
	var hb_log: Array = []
	t = 0.0
	var next_hb := 0.0
	while t < 1.5:
		await _drive(DT, 0.0, 0.0, 1.0, true)
		yaw_sum2 += car.yaw_rate
		n2 += 1
		max_slip = maxf(max_slip, absf(atan2(car.v_lat_left, maxf(1.0, car.v_f))))
		if t >= next_hb:
			hb_log.append("{t:%.2f kmh:%.0f yaw:%.2f vL:%.1f}" % [t, car.v_f * 3.6, car.yaw_rate, car.v_lat_left])
			next_hb += 0.25
		t += DT
	print("handbrake @100 1.5s: avg yaw=%.2f max slip=%.1f deg %s" % [yaw_sum2 / n2, rad_to_deg(max_slip), " ".join(hb_log)])

	# 10. jump (8.2 m/s impulse)
	await _reset()
	car.jump(8.2)
	var max_y := 0.0
	var air := 0.0
	t = 0.0
	while t < 2.0:
		await _drive(DT)
		max_y = maxf(max_y, car.global_position.y - 0.5115)
		if car.contacts == 0:
			air += DT
		t += DT
	print("jump: max body y=%.2f air time=%.2fs" % [max_y, air])

	print("=== PROBE DONE ===")
	quit(0)


func _hold(kmh: float, cmd: float) -> void:
	await _drive(DT, 1.0 if car.v_f * 3.6 < kmh else 0.0, 0.0, cmd)


func _turn_in(kmh: float) -> void:
	await _reset()
	while car.v_f * 3.6 < kmh:
		await _drive(DT, 1.0)
	var x0: float = car.global_position.x
	var yaw: Array[float] = []
	var t_side := -1.0
	var slide := 0.0
	for i in 180:
		await _hold(kmh, 1.0)
		yaw.append(-car.yaw_rate)
		# rear axle's own sideways speed: the centre of mass always swings a little in a turn
		slide = maxf(slide, absf(car.v_lat_left + car.yaw_rate * car.REAR_Z))
		if t_side < 0.0 and car.global_position.x - x0 > 3.5:
			t_side = (i + 1) * DT
	var full: float = yaw[-1]
	var jump := 0.0
	for i in range(1, yaw.size()):
		jump = maxf(jump, (yaw[i] - yaw[i - 1]) / DT)
	var t63 := yaw.find_custom(func(y: float) -> bool: return y > full * 0.63) * DT
	var t90 := yaw.find_custom(func(y: float) -> bool: return y > full * 0.9) * DT
	var t_rev := 0.0
	while -car.yaw_rate > -0.63 * full and t_rev < 3.0:
		await _hold(kmh, -1.0)
		t_rev += DT
	await _drive(0.8, 0.0, 0.0, -1.0)
	var y0: float = car.yaw_rate
	var t_out := 0.0
	while car.yaw_rate > y0 * 0.1 and t_out < 3.0:
		await _hold(kmh, 0.0)
		t_out += DT
	print("turn-in @%.0f: full yaw=%.2f 63%%=%.2fs 90%%=%.2fs sharpest=%.1f rad/s2 | reverse=%.2fs release=%.2fs | 3.5 m across=%.2fs rear slide=%.2f m/s" % [kmh, full, t63, t90, jump, t_rev, t_out, t_side, slide])
