extends SceneTree
## Touches at speed between the player and an online car, and a traffic car hitting the player from behind.
## Being tapped from behind must not brake you, and tapping someone must not stop either car.
##   godot --headless --path godot --fixed-fps 120 --script res://tests/rear_hit_test.gd

var _failed := false
var _sent := Vector2.ZERO


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	for i in 5:
		await physics_frame
	main.net.you = "p1"
	main.net.host = "p1"
	main.net.players = [{"id": "p1", "name": "A"}, {"id": "p2", "name": "B"}]
	main.net.start_online(main.net.players, 7)
	main.set_physics_process(false)
	main.set_process(false)
	main.traffic.set_process(false)
	var car = main.car
	var riv = main.rivals
	riv.net_bump.disconnect(main._on_net_bump)
	riv.net_bump.connect(func(_a, x, z): _sent += Vector2(x, z))
	var a = riv.net_racers[0]
	var i := clampi(car.road_i, 0, main.route.N - 2)
	var fwd := Vector2(main.route.TX[i], main.route.TZ[i])
	# [what, other car's offset ahead (m), my speed, their speed]
	for c in [["tapped from behind", -4.0, 40.0, 44.0], ["tapping the car ahead", 4.0, 44.0, 40.0], ["rammed from behind at a stop", -4.0, 0.0, 20.0], ["head-on-ish: they stand still", 4.0, 40.0, 0.0]]:
		car.linear_velocity = Vector3(fwd.x, 0, fwd.y) * c[2]
		a.s = car.road_s + c[1]
		a.d = car.road_d
		a.speed = c[3]
		a.vs = 0.0
		a.vd = 0.0
		a.bump_t = 0.0
		car._touches.clear()
		_sent = Vector2.ZERO
		riv._collide_player_racer(a, car)
		var mine: float = Vector2(car.linear_velocity.x, car.linear_velocity.z).dot(fwd)
		var theirs: float = c[3] + _sent.dot(fwd)
		_report("online car, " + c[0], c[2], c[3], mine, theirs)
	var e = main.traffic.vehicles[0]
	for v in main.traffic.vehicles:
		if v.dir > 0 and v.kind == "car":
			e = v
			break
	car.linear_velocity = Vector3(fwd.x, 0, fwd.y) * 10.0
	e.s = car.road_s - (2.1 + e.half_len) * 0.9
	e.d = car.road_d
	e.speed = 14.0
	e.vs = 0.0
	e.vd = 0.0
	main.traffic._collide_with_player(e)
	_report("traffic taps you from behind", 10.0, 14.0, Vector2(car.linear_velocity.x, car.linear_velocity.z).dot(fwd), e.dir * e.speed + e.vs)
	print("REAR HIT TEST: ", "FAILED" if _failed else "PASSED")
	quit(1 if _failed else 0)


## Neither car may end up outside the two speeds they came in with (give or take a small bounce).
func _report(what: String, v1: float, v2: float, mine: float, theirs: float) -> void:
	var lo := minf(v1, v2) - 4.0
	var hi := maxf(v1, v2) + 4.0
	var ok := mine > lo and mine < hi and theirs > lo and theirs < hi
	_failed = _failed or not ok
	print("  ok   " if ok else "  FAIL ", what, ": you %.0f -> %.1f m/s, them %.0f -> %.1f m/s" % [v1, mine, v2, theirs])
