extends SceneTree
## One crash = one crash: plays whole collisions through the real game with the throttle held, and counts
## crash sounds, hits and speed jolts. Later touches of the same car only count if they hit about as hard.
##   godot --headless --path godot --fixed-fps 60 --script res://tests/collision_test.gd

var _failed := false
var _main
var _dents := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_main = load("res://scenes/main.tscn").instantiate()
	root.add_child(_main)
	for i in 5:
		await physics_frame
	_main.start_race()
	_main.count_t = 0.01
	await process_frame
	await process_frame
	for a in _main.rivals.rivals:
		a.node.visible = false
	_main.rivals.active = false
	_main.peds.active = false
	_main.traffic.player_hit.connect(func(_p, _w, _d): _dents += 1)
	# what, vehicle, metres ahead, metres to the side, my speed, its speed, steer into it, sounds allowed
	await _case("rear-end a slower car, foot down", "car", 14.0, 0.0, 40.0, 14.0, 0.0, 1)
	await _case("clip its corner", "car", 14.0, 1.2, 40.0, 14.0, 0.0, 1)
	await _case("rear-end a bus, foot down", "bus", 20.0, 0.0, 35.0, 10.0, 0.0, 1)
	await _case("lean on a bus side", "bus", -2.0, 2.4, 16.0, 12.0, 1.0, 1)
	await _case("scrape past a bus", "bus", 14.0, 1.9, 38.0, 10.0, 0.4, 1, 3) # crash, a soft silent rub along the bus, then the road edge
	print("COLLISION TEST: ", "FAILED" if _failed else "PASSED")
	quit(1 if _failed else 0)


func _case(what: String, kind: String, ahead: float, side: float, v_me: float, v_it: float, steer: float, allowed: int, jolts := 2) -> void:
	var tr = _main.traffic
	var car = _main.car
	var s0 := _straight()
	var d0 := 5.0
	_main.reset_world(s0, d0)
	_main.race_state = "race"
	_main.rivals.active = false
	var e
	for v in tr.vehicles: # a fresh fleet after every reset
		if e == null and v.dir > 0 and v.kind == kind:
			e = v
		else:
			v.s = 6000.0 + absf(v.s) * 0.1
	tr._reset_vehicle_flags(e)
	e.s = s0 + ahead
	e.d = d0 - side
	e.lane_d = e.d
	e.speed = v_it
	e.base_speed = v_it
	var i := int(s0)
	car.linear_velocity = Vector3(_main.route.TX[i], 0, _main.route.TZ[i]) * v_me
	Input.action_press("accelerate")
	var sounds := 0
	var kicks := 0
	_dents = 0
	var last_snd: float = _main.audio._crash_last_t
	var worst := 0.0
	var prev_v: Vector3 = car.linear_velocity
	var when: Array = []
	for f in 60 * 4:
		if steer != 0.0 and f < 60:
			Input.action_press("steer_right" if car.road_d > e.d else "steer_left", steer)
		else:
			Input.action_release("steer_right")
			Input.action_release("steer_left")
		await process_frame
		if _main.audio._crash_last_t != last_snd:
			last_snd = _main.audio._crash_last_t
			sounds += 1
			when.append(snappedf(f / 60.0, 0.01))
		var dv: float = (car.linear_velocity - prev_v).length()
		if dv > 1.0:
			kicks += 1
		worst = maxf(worst, dv)
		prev_v = car.linear_velocity
	Input.action_release("accelerate")
	var ok := sounds >= 1 and sounds <= allowed and _dents <= allowed and kicks <= jolts # by default the crash, and the road edge the shove may end in
	_failed = _failed or not ok
	print("  ok   " if ok else "  FAIL ", what, ": %d crash sounds at %s, %d hits, %d speed jolts (worst %.1f m/s), gap now %.1f m, side %.1f" % [sounds, when, _dents, kicks, worst, e.s - car.road_s, e.d - car.road_d])


## Start of the straightest 300 m, away from ramps.
func _straight() -> float:
	var best := 100.0
	var least := 1e9
	for s in range(100, 5000, 20):
		var turn := 0.0
		for k in range(0, 300, 10):
			turn = maxf(turn, absf(wrapf(_main.route.road_angle(s + k) - _main.route.road_angle(s), -PI, PI)) + absf(_main.route.height_at(s + k)))
		if turn < least:
			least = turn
			best = s
	return best
