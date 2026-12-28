extends SceneTree
## Headless road-bounds test: steer hard into the kerb at speed, steer away, and check the car stays
## on the carriageway (road-edge clamp in car.gd) and keeps driving. Fixed 120 Hz:
##   godot --headless --path godot --fixed-fps 120 --script res://tests/bounds_test.gd

const MIN_ALLOWED := 0.85
const MAX_ALLOWED := 10.15

var _failed := false
var _car
var _min_x := 999.0
var _max_x := -999.0


func _init() -> void:
	call_deferred("_run")


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ok   ", what)
	else:
		_failed = true
		printerr("  FAIL ", what)


func _frames(n: int) -> void:
	for i in n:
		await physics_frame
		_min_x = minf(_min_x, _car.global_position.x)
		_max_x = maxf(_max_x, _car.global_position.x)


func _run() -> void:
	var main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	for i in 10:
		await physics_frame
	_car = main.get_node("Car")

	# 1) hard right into the kerb, then release and let the clamp straighten the car
	Input.action_press("accelerate")
	Input.action_press("steer_right")
	await _frames(150)
	Input.action_release("steer_right")
	await _frames(180)
	print("after right-kerb scrape: pos=(%.2f, %.1f) speed=%.0f km/h heading=%.2f" % [_car.global_position.x, _car.global_position.z, absf(_car.v_f) * 3.6, _car.heading])
	_check(_min_x >= MIN_ALLOWED and _max_x <= MAX_ALLOWED, "stayed on carriageway during right scrape (x in [%.2f, %.2f])" % [_min_x, _max_x])
	_check(_car.heading > -0.15 and _car.heading < 0.05 or absf(absf(_car.heading) - TAU) < 0.15, "nose straightened along the road after scrape (heading %.2f)" % _car.heading)

	# 2) after straightening, the car accelerates normally on the open lane (steer a touch left off the kerb)
	Input.action_press("steer_left")
	await _frames(18)
	Input.action_release("steer_left")
	await _frames(300)
	print("after pulling off the kerb: pos=(%.2f, %.1f) speed=%.0f km/h heading=%.2f" % [_car.global_position.x, _car.global_position.z, absf(_car.v_f) * 3.6, _car.heading])
	_check(_car.v_f > 18.0, "accelerates again after pulling off the kerb (%.0f km/h)" % (_car.v_f * 3.6))

	# 3) swerve left across the road into the median side, steer away, check again
	Input.action_press("steer_left")
	await _frames(60)
	Input.action_release("steer_left")
	await _frames(120)
	Input.action_press("steer_right")
	await _frames(22)
	Input.action_release("steer_right")
	await _frames(240)
	Input.action_release("accelerate")
	print("after median side: pos=(%.2f, %.1f) speed=%.0f km/h heading=%.2f" % [_car.global_position.x, _car.global_position.z, absf(_car.v_f) * 3.6, _car.heading])
	_check(_min_x >= MIN_ALLOWED and _max_x <= MAX_ALLOWED, "stayed on carriageway the whole run (x in [%.2f, %.2f])" % [_min_x, _max_x])
	_check(is_finite(_car.global_position.x) and is_finite(_car.heading), "state is finite")
	_check(_car.v_f > 18.0, "still driving after all kerb contacts (%.0f km/h)" % (_car.v_f * 3.6))
	_check(_car.global_position.z < -100.0, "made forward progress down the road (z=%.1f)" % _car.global_position.z)
	main.queue_free()
	await process_frame

	print("BOUNDS TEST: ", "FAILED" if _failed else "PASSED")
	quit(1 if _failed else 0)
