extends SceneTree
## Open Plains: 3 + 3 lanes, the car can use the oncoming side and the grass, the fence stops it, the
## grass is slower, and nothing from the city maps is there.
##   godot --headless --path godot --fixed-fps 120 --script res://tests/plains_test.gd

var _failed := false


func _init() -> void:
	call_deferred("_run")


func _check(ok: bool, what: String) -> void:
	print("  ok   " + what if ok else "  FAIL " + what)
	_failed = _failed or not ok


func _run() -> void:
	var main = load("res://scenes/main.tscn").instantiate()
	main.selected_map = "plains"
	root.add_child(main)
	for i in 10:
		await physics_frame
	var r: Route = main.route
	_check(r.id == "plains" and r.race_lanes.size() == 3 and r.onc_lanes.size() == 3 and not r.divided, "three lanes each way, no divider")
	main.start_race()
	main.skip_countdown()
	var kinds := {}
	var onc := 0
	for e in main.traffic.vehicles:
		kinds[e.kind] = true
		onc += 1 if e.dir < 0 else 0
	_check(onc > 30 and not kinds.has("rickshaw"), "oncoming traffic (%d), kinds %s" % [onc, kinds.keys()])
	_check(main.peds.peds.is_empty() and main.world.clearance_buildings.is_empty(), "no people or buildings")
	var worst := 1e9
	for p in main.world.clearance_props:
		worst = minf(worst, absf(r.world_to_road(p.x, p.z, 0).d))
	_check(main.world.clearance_props.size() > 200 and worst > r.road_half + r.verge, "trees and rocks stay behind the fence (nearest %.1f m)" % worst)

	main.traffic.active = false
	main.traffic.clear()
	main.rivals.active = false
	main.rivals.visible = false
	var car = main.car
	var lim := r.road_half + r.verge
	for side in [-1.0, 1.0]:
		main.reset_world(100.0, side * 5.0)
		main.traffic.clear()
		main.traffic.active = false
		main.race_state = "race"
		Input.action_press("accelerate")
		var steer := "steer_left" if side > 0.0 else "steer_right"
		Input.action_press(steer)
		var far := 0.0
		var low := 99.0
		for i in 720:
			if i == 60:
				Input.action_release(steer)
			await physics_frame
			far = maxf(far, car.road_d * side)
			low = minf(low, car.global_position.y)
		Input.action_release("accelerate")
		_check(far > r.road_half + 8.0 and far < lim, "side %+.0f: drives onto the grass, fence holds (%.1f of %.1f m)" % [side, far, lim])
		_check(low > 0.2, "side %+.0f: ground holds the car up (%.2f)" % [side, low])
	# rails on the outside of bends: solid from the road and from the grass, the inside stays open
	for rail in [r.rails[0], r.rails[2]]:
		var side: float = rail[2]
		var rd := r.road_half + Route.RAIL_D
		for c in [["from the road", 5.0, 80.0, side], ["from the grass", rd + 14.0, 80.0, -side], ["past its end", rd + 0.3, -25.0, 0.0], ["inside of the bend", -5.0, 80.0, -side]]:
			main.reset_world(rail[0] + c[2], side * c[1])
			main.traffic.clear()
			main.traffic.active = false
			main.race_state = "race"
			var press := "" if c[3] == 0.0 else ("steer_left" if c[3] > 0.0 else "steer_right")
			Input.action_press("accelerate")
			if press != "":
				Input.action_press(press)
			var lo := 99.0
			var hi := -99.0
			var jump := 0.0
			var last: float = car.road_d
			for i in 400:
				if press != "" and i == 90:
					Input.action_release(press) # a bend of its own would carry it round and away
				await physics_frame
				lo = minf(lo, car.road_d * side)
				hi = maxf(hi, car.road_d * side)
				jump = maxf(jump, absf(car.road_d - last))
				last = car.road_d
			Input.action_release("accelerate")
			if press != "":
				Input.action_release(press)
			var held: bool = {"from the road": hi < rd and hi > rd - 3.0, "from the grass": lo > rd and lo < rd + 4.0, "past its end": lo > 0.0, "inside of the bend": lo < -r.road_half - 4.0}[c[0]]
			_check(held and jump < 0.35, "rail at %.0f, %s: d %.1f to %.1f (rail %.1f), largest step %.2f m" % [rail[0], c[0], lo, hi, rd, jump])
	var v := []
	for d in [-5.0, 20.0]:
		main.reset_world(20.0, d)
		main.traffic.clear()
		main.traffic.active = false
		main.race_state = "race"
		Input.action_press("accelerate")
		for i in 600:
			await physics_frame
		Input.action_release("accelerate")
		v.append(car.v_f * 3.6)
	_check(v[1] > 40.0 and v[1] < v[0] * 0.85, "grass is slower than the oncoming lane (%.0f against %.0f km/h)" % [v[1], v[0]])
	# a bump must not throw a car across the road: a rival in the oncoming lanes, a friend on the grass
	for c in [[-5.0, false], [-24.0, true], [24.0, true]]:
		main.reset_world(300.0, c[0])
		main.traffic.clear()
		main.traffic.active = false
		var a = main.rivals.ai_racers[0]
		a.is_net = c[1]
		a.s = car.road_s + 3.6
		a.d = c[0] + 0.2
		main.rivals._collide_player_racer(a, car)
		_check(absf(a.d - c[0]) < 1.0, "bump at d %.0f leaves the other car there (%.1f)" % [c[0], a.d])
		a.is_net = false
	# backwards off the start line
	main.reset_world(18.0, 15.0)
	main.traffic.clear()
	main.traffic.active = false
	main.race_state = "race"
	Input.action_press("brake")
	var lowest := 99.0
	for i in 720:
		await physics_frame
		lowest = minf(lowest, car.global_position.y)
	Input.action_release("brake")
	_check(lowest > 0.2, "reversing past the start keeps the ground (s %.1f, height %.2f)" % [car.road_s, lowest])
	# a rival nose to nose with an oncoming truck gets past it
	main.reset_world(18.0, 5.0)
	var a = main.rivals.ai_racers[0]
	var truck = null
	for e in main.traffic.vehicles:
		if e.kind == "truck" and e.dir < 0 and e.s > 1200.0:
			truck = e
			break
	a.s = truck.s - 6.0
	a.d = truck.d + 0.5
	a.speed = 0.0
	truck.speed = 0.0
	main.rivals.active = true
	main.race_state = "race"
	var s0: float = truck.s
	for i in 960:
		await physics_frame
	_check(a.s > s0 + 40.0, "rival gets past an oncoming truck (%.0f m in 8 s)" % (a.s - s0))
	print("PLAINS TEST FAILED" if _failed else "PLAINS TEST PASSED")
	quit(1 if _failed else 0)
