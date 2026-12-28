extends SceneTree
## Headless AI-rivals test: grid start, rivals launch and race the route (steering round bends,
## threading traffic, nitro), player rank, rival finish + collision hooks.
##   godot --headless --path godot --fixed-fps 120 --script res://tests/ai_test.gd

var _failed := false


func _init() -> void:
	call_deferred("_run")


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ok   ", what)
	else:
		_failed = true
		printerr("  FAIL ", what)


func _run() -> void:
	var main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	for i in 5:
		await physics_frame
	main.start_race()
	main.skip_countdown()
	var rivals = main.get_node("Rivals")
	var car = main.get_node("Car")
	_check(rivals.rivals.size() == 7, "7 AI rivals")
	# the player takes gridSlot(0) = P8 at the back: one rival alongside, six ahead
	var ahead := 0
	for a in rivals.rivals:
		if a.s > car.road_s + 0.5:
			ahead += 1
	_check(ahead == 6 and rivals.player_rank(car.road_s, 0.0, false) >= 7, "player starts at the back of the grid (6 rivals ahead, 1 alongside)")
	var grid_ok := true
	for a in rivals.rivals:
		if a.s < 18.0 or a.d < 1.0 or a.d > 10.0:
			grid_ok = false
	_check(grid_ok, "rivals placed on grid slots behind the player")

	# player sits still while the rivals race for 12 s (simulated)
	for i in 12 * 120:
		await physics_frame
		if i == 0:
			pass
	var progressed := 0
	var max_s := 0.0
	var bad := 0
	for a in rivals.rivals:
		print("  %s: s=%.0f d=%.2f speed=%.1f km/h gear=%d finish=%.2f knock=%.2f" % [a.name, a.s, a.d, a.speed * 3.6, a.gear, a.finish, a.knock_t])
		if a.s > 150.0:
			progressed += 1
		max_s = maxf(max_s, a.s)
		if not (is_finite(a.s) and is_finite(a.d) and a.d >= 1.2 and a.d <= 10.8 and a.speed >= 0.0):
			bad += 1
	_check(bad == 0, "all rivals have finite, on-road state")
	_check(progressed == 7, "every rival launched and is racing (7/7 past 150 m; leader at %.0f m)" % max_s)
	_check(max_s > 300.0, "leader well down the road after 12 s (s=%.0f)" % max_s)
	_check(rivals.player_rank(car.road_s, 0.0, false) == 8, "idle player classified last (POS 8)")

	# collision with a rival transfers momentum and can knock it (empty road so traffic can't interfere)
	main.traffic.active = false
	main.traffic.clear()
	var target = rivals.rivals[0]
	target.knock_t = 0.0
	target.vs = 0.0
	target.vd = 0.0
	target.d = 5.6
	target.target_d = 5.6
	target.s = 500.0
	target.speed = 5.0
	car.reset_on_route(497.0, 5.6)
	for i in 2:
		await physics_frame
	await process_frame
	target.s = car.road_s + 3.2
	var fwd: Vector3 = -car.global_transform.basis.z
	car.linear_velocity = fwd * 40.0
	for i in 10:
		await physics_frame
		await process_frame
		if target.knock_t > 0.0:
			break
	_check(car.v_f < 38.0 and target.knock_t > 0.0, "player-rival impact exchanges momentum (player %.0f km/h, rival knock %.2f)" % [car.v_f * 3.6, target.knock_t])

	main.queue_free()
	await process_frame
	print("AI TEST: ", "FAILED" if _failed else "PASSED")
	quit(1 if _failed else 0)
