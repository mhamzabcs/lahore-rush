extends SceneTree
## Headless race-flow test: countdown lock, GO, checkpoint progression, finish, restart.
##   godot --headless --path godot --fixed-fps 120 --script res://tests/race_test.gd

var _failed := false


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


func _run() -> void:
	var main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await _frames(5)
	var car = main.get_node("Car")

	_check(main.race_state == "countdown", "starts in countdown")
	Input.action_press("accelerate")
	await _frames(60) # 0.5 s of held throttle during countdown
	_check(car.road_s < 19.0 and absf(car.v_f) < 0.5, "throttle locked during countdown (s=%.2f v=%.2f)" % [car.road_s, car.v_f])
	Input.action_release("accelerate")

	await _frames(330) # finish the 3 s countdown
	_check(main.race_state == "race", "race starts after countdown (state=%s)" % main.race_state)
	_check(main.cp == 0 and main.race_time > 0.0, "timer running, no checkpoints yet (t=%.2f)" % main.race_time)

	# teleport just past each checkpoint in turn; race logic should advance cp and finally finish
	var cps: Array = main.route.checkpoints
	for i in cps.size():
		car.reset_on_route(float(cps[i]) + 2.0, 5.6)
		await _frames(3)
		if i < cps.size() - 1:
			_check(main.cp == i + 1 and main.race_state == "race", "checkpoint %d/%d counted" % [main.cp, cps.size()])
	_check(main.race_state == "finished", "finished after last checkpoint (state=%s cp=%d)" % [main.race_state, main.cp])
	_check(main.finish_time > 0.0, "finish time recorded (%.2f s)" % main.finish_time)
	var frozen: float = main.finish_time
	await _frames(30)
	_check(is_equal_approx(main.finish_time, frozen), "finish time frozen")

	# R restarts: back to countdown at the start line, timer & checkpoints reset
	Input.action_press("restart")
	await _frames(2)
	Input.action_release("restart")
	_check(main.race_state == "countdown" and main.cp == 0 and main.race_time == 0.0, "R resets to countdown")
	_check(car.road_s < 22.0, "car back at the start line (s=%.1f)" % car.road_s)
	_check(main.traffic.vehicles.size() > 100, "traffic respawned (%d vehicles)" % main.traffic.vehicles.size())

	main.queue_free()
	await process_frame
	await process_frame
	print("RACE TEST: ", "FAILED" if _failed else "PASSED")
	quit(1 if _failed else 0)
