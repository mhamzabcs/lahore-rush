extends SceneTree
## Holding look_back shows the car's nose and the road behind at speed, never from inside the vehicle
## ahead; letting go is the normal chase view at once:
##   godot --headless --path godot --fixed-fps 120 --script res://tests/look_back_test.gd


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var main = load("res://scenes/main.tscn").instantiate()
	main.start_s_override = 300.0
	root.add_child(main)
	for i in 30:
		await physics_frame
	main.start_race()
	main.skip_countdown()
	# one vehicle, parked far away: random traffic must not wreck the run
	main.traffic.vehicles.resize(1)
	main.traffic._sorted = main.traffic.vehicles.duplicate()
	var e = main.traffic.vehicles[0]
	e.s = main.route.L - 200.0
	Input.action_press("accelerate")
	for i in 480:
		await process_frame
	var bad := 0
	for held in [false, true, false]:
		if held:
			Input.action_press("look_back")
		else:
			Input.action_release("look_back")
		for i in (60 if held else 2):
			await process_frame
		var fwd: Vector3 = -main.car.global_basis.z
		var along: float = (main.camera.global_position - main.car.global_position).dot(fwd)
		var facing: float = -main.camera.global_basis.z.dot(fwd)
		print("  held=%s at %.0f km/h: camera %.1f m along the car, facing %.2f" % [held, main.car.v_f * 3.6, along, facing])
		var ok: bool = (facing < -0.9 and along > 2.4 and along < 7.5) if held else (facing > 0.9 and along < -5.0 and along > -11.0)
		if not ok:
			bad += 1
	# tuck in behind a vehicle: the camera has to fit in the gap
	Input.action_press("look_back")
	for i in 20:
		e.dir = 1
		e.speed = main.car.v_f
		e.s = main.car.road_s + 2.14 + e.half_len + 2.0
		e.d = main.car.road_d
		await process_frame
	var f: Vector3 = -main.car.global_basis.z
	var cam_at: float = (main.camera.global_position - main.car.global_position).dot(f)
	var tail_at: float = (e.node.global_position - main.car.global_position).dot(f) - e.half_len
	print("  tucked in: camera %.1f m ahead, tail of the vehicle ahead at %.1f m" % [cam_at, tail_at])
	if not e.node.visible or tail_at > 6.0 or cam_at > tail_at or cam_at < 2.3:
		bad += 1
	if main.car.v_f < 25.0:
		bad += 1
	print("LOOK BACK TEST: ", "PASSED" if bad == 0 else "FAILED")
	quit(bad)
