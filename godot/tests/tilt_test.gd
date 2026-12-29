extends SceneTree
## A knocked car must come level again, and must follow a ramp:
##   godot --headless --path godot --fixed-fps 120 --script res://tests/tilt_test.gd


func _init() -> void:
	call_deferred("_run")


func _roll(car) -> float:
	return rad_to_deg(asin(clampf(car.global_basis.x.y, -1.0, 1.0)))


func _run() -> void:
	var bad := 0
	for knock in [Vector3(0, 0, 3.0), Vector3(2.0, 0, -2.5)]:
		var main = load("res://scenes/main.tscn").instantiate()
		main.start_s_override = 300.0
		root.add_child(main)
		for i in 30:
			await physics_frame
		main.start_race()
		main.skip_countdown()
		main.car.global_basis = Basis.from_euler(Vector3(0.05, main.car.global_rotation.y, 0.12))
		main.car.angular_velocity = knock
		var worst := 0.0
		for i in 180:
			await physics_frame
			worst = maxf(worst, absf(_roll(main.car)))
		var end := absf(_roll(main.car))
		print("  leaned %.1f deg, %.2f deg after 1.5 s" % [worst, end])
		if worst < 3.0 or end > 0.4:
			bad += 1
		main.free()
		await process_frame
	# Khayaban-e-Jinnah flyover: the car should pitch with the ramp
	var m2 = load("res://scenes/main.tscn").instantiate()
	m2.start_s_override = 5300.0
	root.add_child(m2)
	for i in 30:
		await physics_frame
	m2.start_race()
	m2.skip_countdown()
	Input.action_press("accelerate")
	var err := 0.0
	var steepest := 0.0
	for i in 720:
		await physics_frame
		var pitch: float = asin(clampf(-m2.car.global_basis.z.y, -1.0, 1.0))
		var slope: float = atan(m2.route.grade_at(m2.car.road_s))
		steepest = maxf(steepest, absf(rad_to_deg(slope)))
		if i > 120:
			err = maxf(err, absf(rad_to_deg(pitch - slope)))
	print("  ramp up to %.1f deg, car pitch within %.1f deg of it (s=%.0f)" % [steepest, err, m2.car.road_s])
	if steepest < 2.0 or err > 3.0:
		bad += 1
	print("TILT TEST: ", "PASSED" if bad == 0 else "FAILED")
	quit(bad)
