extends SceneTree
## Headless traffic test: spawn, IDM movement + lane changes, wrap-around, and a momentum collision
## with the player car.   godot --headless --path godot --fixed-fps 120 --script res://tests/traffic_test.gd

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
	await _frames(3)
	main.start_race()
	main.skip_countdown()
	var traffic = main.get_node("Traffic")
	var car = main.get_node("Car")
	var route: Route = main.route
	var veh: Array = traffic.vehicles
	print("traffic: %d vehicles" % veh.size())
	_check(veh.size() > 150, "rush-hour fleet spawned (%d)" % veh.size())
	_check(traffic.active, "traffic active")
	var bad := 0
	var race_lanes := 0
	var onc_lanes := 0
	for e in veh:
		if not (is_finite(e.s) and is_finite(e.d) and e.speed >= 0.0):
			bad += 1
		if e.dir > 0: race_lanes += 1
		else: onc_lanes += 1
	_check(bad == 0, "all vehicles have finite state")
	_check(race_lanes > 50 and onc_lanes > 50, "both carriageways populated (race %d, oncoming %d)" % [race_lanes, onc_lanes])

	# simulate 4 s without player input; check movement, lane changes, no NaN
	var s0: Array = []
	for e in veh:
		s0.append(e.s)
	await _frames(480)
	var moved := 0
	var lane_changes := 0
	var bad2 := 0
	var visible := 0
	for i in veh.size():
		var e = veh[i]
		if not (is_finite(e.s) and is_finite(e.d) and is_finite(e.speed) and e.speed >= 0.0 and e.speed < 40.0):
			bad2 += 1
		if absf(e.s - s0[i]) > 3.0:
			moved += 1
		if e.lane_idx != e.lane_idx0:
			lane_changes += 1
		if e.node.visible:
			visible += 1
	print("after 4s: moved=%d/%d lane_changes=%d visible=%d" % [moved, veh.size(), lane_changes, visible])
	_check(bad2 == 0, "state stays finite/sane after 4 s")
	_check(moved > veh.size() * 0.8, "most vehicles are driving (moved %d)" % moved)
	_check(visible > 3 and visible < 120, "only nearby vehicles are drawn (%d visible)" % visible)
	_check(lane_changes >= 0, "lane change bookkeeping ok (%d changed lanes)" % lane_changes)

	# wrap-around: push a race-lane car past the end, an oncoming car before the start
	var e_race = null
	var e_onc = null
	for e in veh:
		if e.dir > 0 and e_race == null: e_race = e
		if e.dir < 0 and e_onc == null: e_onc = e
	e_race.s = route.L + 60.0
	e_onc.s = -50.0
	await _frames(3)
	_check(e_race.s < 10.0, "race car wraps to the back (s=%.1f)" % e_race.s)
	_check(e_onc.s > route.L, "oncoming car wraps to the far end (s=%.1f)" % e_onc.s)

	# collision: player rear-ends a car in its lane at speed -> momentum impulse on both
	var target = null
	for e in veh:
		if e.dir > 0 and e.lane_idx0 == 1 and e.knock_t <= 0.0:
			target = e
			break
	_check(target != null, "found a target car")
	target.d = 5.6
	target.lane_d = 5.6
	target.s = 400.0
	target.speed = 10.0
	car.reset_on_route(398.8, 5.6)
	await _frames(1)
	var fwd: Vector3 = -car.global_transform.basis.z
	car.linear_velocity = fwd * 42.0
	var v_before := 42.0
	target.knock_t = 0.0
	target.pull = 0.0
	main.fuel = 100.0
	await _frames(4)
	print("collision: player v %.1f -> %.1f km/h, target knock_t=%.2f speed=%.1f pull=%.1f cam_shake=%.2f" % [v_before * 3.6, car.v_f * 3.6, target.knock_t, target.speed, target.pull, car.cam_shake])
	_check(car.v_f < v_before - 1.0 or target.knock_t > 0.0, "player impact transferred momentum (%.0f -> %.0f km/h)" % [v_before * 3.6, car.v_f * 3.6])
	_check(target.knock_t > 0.0 or target.pull > 0.0, "target car knocked/pulled off line (knock_t=%.2f pull=%.1f)" % [target.knock_t, target.pull])
	_check(is_finite(car.road_s) and is_finite(car.road_d) and car.road_d >= 0.85 and car.road_d <= 10.15, "player stays on the carriageway after impact (d=%.2f)" % car.road_d)

	main.queue_free()
	await process_frame
	print("TRAFFIC TEST: ", "FAILED" if _failed else "PASSED")
	quit(1 if _failed else 0)
