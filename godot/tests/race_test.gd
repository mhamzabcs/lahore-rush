extends SceneTree
## Headless race-flow test: title -> Enter -> countdown lock -> GO -> signs ->
## FINISHED -> result card state -> Enter restart.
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


func _key(code: int) -> void:
	var ev := InputEventKey.new()
	ev.physical_keycode = code
	ev.keycode = code
	ev.pressed = true
	Input.parse_input_event(ev)
	await process_frame
	var up := InputEventKey.new()
	up.physical_keycode = code
	up.keycode = code
	up.pressed = false
	Input.parse_input_event(up)
	await process_frame


func _run() -> void:
	var main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await _frames(5)
	await process_frame
	var car = main.get_node("Car")
	_check(main.race_state == "title", "boots to the title screen")
	_check(not main.hud.visible, "HUD hidden on the title screen")

	await _key(KEY_ENTER)
	await _frames(2)
	_check(main.race_state == "countdown", "Enter on the title starts the countdown")
	_check(main.hud.visible, "HUD shown once the race starts")
	_check(not main.overlays.visible and not main.overlays._active, "title overlay clears when the race starts (no stale card)")
	Input.action_press("accelerate")
	await _frames(60) # 0.5 s of held throttle during countdown
	_check(car.road_s < 19.0 and absf(car.v_f) < 0.5, "throttle locked during countdown (s=%.2f v=%.2f)" % [car.road_s, car.v_f])
	Input.action_release("accelerate")

	await _frames(330) # finish the 3 s countdown
	_check(main.race_state == "race", "race starts after countdown (state=%s)" % main.race_state)
	_check(main.race_time > 0.0, "timer running (t=%.2f)" % main.race_time)

	# slipstream: tucked in behind a rival at speed fills the draft and pushes the car forward
	var rr = main.rivals.ai_racers[0]
	main.rivals.active = false
	for a in main.rivals.ai_racers:
		a.s = -900.0
	rr.node.visible = true
	rr.s = car.road_s + 14.0
	rr.d = car.road_d
	var ri: int = clampi(car.road_i, 0, main.route.N - 2)
	car.linear_velocity = Vector3(main.route.TX[ri] * 26.0, car.linear_velocity.y, main.route.TZ[ri] * 26.0)
	await _frames(50)
	_check(main.draft > 0.4 and car.push > 1.0, "slipstream draft builds behind a rival and pushes the car (draft=%.2f push=%.2f)" % [main.draft, car.push])
	rr.s = car.road_s + 220.0
	await _frames(12)
	_check(not main.in_tow and main.slip_burst > 0.5, "pulling out of the tow fires the slipstream burst (slip=%.2f)" % main.slip_burst)
	_check(main.line_burst > 0.4, "slipstream pull-out triggers the radial speed burst (line=%.2f)" % main.line_burst)
	main.rivals.reset_grid()
	main.rivals.active = true
	car.linear_velocity = Vector3.ZERO

	# close calls: stars by distance, and a warning only for what is really coming at us
	_check(main.near_stars(0.1) == 3 and main.near_stars(0.42) == 2 and main.near_stars(0.9) == 1, "closer passes earn more stars")
	var cars := []
	for q in [[90.0, -2.0, -1], [60.0, -9.0, -1], [40.0, 2.0, 1], [-20.0, -2.0, -1], [80.0, -5.6, -1], [900.0, -2.0, -1]]:
		var e = main.traffic.Veh.new()
		e.s = q[0]
		e.d = q[1]
		e.dir = q[2]
		cars.append(e)
	var seen: Array = main.meeting(cars, 0.0, -2.0, 40.0, 0.0)
	_check(seen.size() == 1 and seen[0][0] == cars[0], "warned of the car in our lane only (%d)" % seen.size())
	seen = main.meeting(cars, 0.0, -2.0, 40.0, -5.0)
	_check(seen.size() == 2 and seen[0][0] == cars[4], "and of the one in the lane we are moving into, nearest first")

	car.reset_on_route(float(main.route.checkpoints[3]) + 2.0, 5.6)
	await _frames(3)
	_check(main.race_state == "race", "no checkpoints on the way")
	car.reset_on_route(float(main.route.checkpoints[-1]) + 2.0, 5.6)
	await _frames(3)
	_check(main.race_state == "finished", "finished at the arch (state=%s)" % main.race_state)
	_check(main.finish_time > 0.0 and main.finish_rank >= 1 and main.finish_rank <= 8, "finish time & rank recorded (%.2f s, P%d)" % [main.finish_time, main.finish_rank])
	_check(main.best_time > 0.0, "best time stored (%.2f s)" % main.best_time)
	_check(main.msg_active and main.msg_text.ends_with("PLACE"), "place overlay message shown (%s)" % main.msg_text)
	var frozen: float = main.finish_time
	await _frames(60)
	_check(main.race_state == "finished" and is_equal_approx(main.finish_time, frozen), "FINISHED state holds 1.9 s with frozen time")
	await _frames(200) # pass 1.9 s -> RESULT card
	_check(main.race_state == "result", "result card state after the finish pause (state=%s)" % main.race_state)

	# the map cards on the result screen pick the next race without touching the loaded map
	_check(not main.hud.visible, "HUD hidden behind the result screen")
	var loaded: String = main.route.id
	await _key(KEY_RIGHT)
	_check(main.selected_map != loaded and main.route.id == loaded and main.race_state == "result", "Right on the result screen only selects another map")
	await _key(KEY_LEFT)
	_check(main.selected_map == loaded, "Left selects the raced map again")

	# Enter on the result card restarts to the countdown at the start line
	await _key(KEY_ENTER)
	await _frames(2)
	_check(main.race_state == "countdown" and main.race_time == 0.0, "Enter on result resets to countdown")
	_check(car.road_s < 22.0, "car back at the start line (s=%.1f)" % car.road_s)
	_check(main.traffic.vehicles.size() > 100, "traffic respawned (%d vehicles)" % main.traffic.vehicles.size())

	# Esc pauses the game (and the tree); Esc again resumes
	await _key(KEY_ESCAPE)
	await process_frame
	_check(main.paused and paused, "Esc pauses the race")
	_check(main.overlays.visible, "pause menu overlay shown")
	await _key(KEY_ESCAPE)
	await process_frame
	_check(not main.paused and not paused, "Esc resumes the race")
	# Esc -> pause menu -> BACK TO MAP SELECTION (second option: Right then Enter) -> title
	await _key(KEY_ESCAPE)
	await _key(KEY_RIGHT)
	_check(main.overlays._pause_sel == 1, "pause menu selection moves to BACK TO MAP SELECTION")
	await _key(KEY_ENTER)
	await process_frame
	_check(main.race_state == "title" and not main.paused and not paused, "pause menu returns to the title / map selection")
	_check(main.camera.title_mode and not main.hud.visible and main.overlays.visible, "title screen active again (HUD hidden, map picker shown)")
	# Enter on the title starts a fresh countdown again
	await _key(KEY_ENTER)
	await _frames(2)
	_check(main.race_state == "countdown", "Enter on title restarts the countdown")

	main.queue_free()
	await process_frame
	await process_frame
	print("RACE TEST: ", "FAILED" if _failed else "PASSED")
	quit(1 if _failed else 0)
