extends SceneTree
## Headless road-bounds test: steer hard into the kerb at speed, steer away, and check the car stays
## on the carriageway (road-edge clamp in car.gd) and keeps driving. Fixed 120 Hz:
##   godot --headless --path godot --fixed-fps 120 --script res://tests/bounds_test.gd

const MIN_D := 0.85
const MAX_D := 10.15

var _failed := false
var _car
var _min_d := 999.0
var _max_d := -999.0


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
		_min_d = minf(_min_d, _car.road_d)
		_max_d = maxf(_max_d, _car.road_d)


func _run() -> void:
	var main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	for i in 10:
		await physics_frame
	main.start_race()
	main.skip_countdown()
	main.traffic.active = false
	main.traffic.clear()
	main.rivals.active = false
	main.rivals.visible = false
	_car = main.get_node("Car")

	# 1) hard right into the kerb, then release and let the clamp straighten the car
	Input.action_press("accelerate")
	Input.action_press("steer_right")
	await _frames(150)
	Input.action_release("steer_right")
	await _frames(180)
	var road_yaw: float = _car.road_angle + PI
	var yaw_err := wrapf(_car.heading - road_yaw, -PI, PI)
	print("after kerb scrape: s=%.1f d=%.2f speed=%.0f km/h yaw_err=%.2f" % [_car.road_s, _car.road_d, absf(_car.v_f) * 3.6, yaw_err])
	_check(_min_d >= MIN_D and _max_d <= MAX_D, "stayed on carriageway during first scrape (d in [%.2f, %.2f])" % [_min_d, _max_d])
	_check(absf(yaw_err) < 0.2, "nose straightened along the road after scrape (yaw_err %.2f)" % yaw_err)

	# 2) after straightening, the car accelerates normally on the open lane (steer a touch left off the kerb)
	Input.action_press("steer_left")
	await _frames(18)
	Input.action_release("steer_left")
	await _frames(240) # measured before the bend at s~100, which nobody steers through here
	print("after pulling off the kerb: s=%.1f d=%.2f speed=%.0f km/h" % [_car.road_s, _car.road_d, absf(_car.v_f) * 3.6])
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
	print("after median side: s=%.1f d=%.2f speed=%.0f km/h" % [_car.road_s, _car.road_d, absf(_car.v_f) * 3.6])
	_check(_min_d >= MIN_D and _max_d <= MAX_D, "stayed on carriageway the whole run (d in [%.2f, %.2f])" % [_min_d, _max_d])
	_check(is_finite(_car.global_position.x) and is_finite(_car.heading), "state is finite")
	# after the bend at s~100 the car is scraping a kerb; it just needs to still be rolling on its own
	_check(_car.v_f > 8.0, "still driving after all kerb contacts (%.0f km/h)" % (_car.v_f * 3.6))
	_check(_car.road_s > 100.0, "made forward progress down the road (s=%.1f)" % _car.road_s)
	main.queue_free()
	await process_frame

	print("BOUNDS TEST: ", "FAILED" if _failed else "PASSED")
	quit(1 if _failed else 0)
