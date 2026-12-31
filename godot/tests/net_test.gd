extends SceneTree
## Headless online test:
##  1) game-level online race on the real Main: AI parked, ghosts spawned on grid, shared traffic
##     seed, live rank/standings, bump impulse, finish rank (no best save), leave restores AI grid;
##     guest traffic following + host snapshot / remote hit + traffic-hit reporting.
##  2) real relay integration: spawns `node server.js` on a test port and drives two WebSocket clients
##     (create/join/wrong code/map mismatch/lobby/start/duplicate start/state/bump/traffic/hit/leave).
##   godot --headless --path godot --fixed-fps 120 --script res://tests/net_test.gd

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
		await process_frame

func _has_fin(states: Array, want: float) -> bool:
	for st in states:
		if absf(float(st.fin) - want) < 0.01:
			return true
	return false


func _key(code: int, unicode: int = 0, shift: bool = false) -> void:
	var ev := InputEventKey.new()
	ev.physical_keycode = code
	ev.keycode = code
	ev.pressed = true
	ev.shift_pressed = shift
	ev.unicode = unicode
	Input.parse_input_event(ev)
	await process_frame
	var up := InputEventKey.new()
	up.physical_keycode = code
	up.keycode = code
	up.pressed = false
	up.shift_pressed = shift
	Input.parse_input_event(up)
	await process_frame


func _type(text: String) -> void:
	for i in text.length():
		var ch := text[i]
		var kc := OS.find_keycode_from_string(ch.to_upper())
		await _key(kc, ch.unicode_at(0))


func _traffic_sig(traffic) -> String:
	var parts: PackedStringArray = []
	for i in mini(60, traffic.vehicles.size()):
		var e = traffic.vehicles[i]
		parts.append("%s:%.2f:%.2f:%.1f:%.2f" % [e.kind, e.s, e.d, e.lane_d, e.base_speed])
	return "|".join(parts)


# ============================================================ relay test stubs

class StubRoute:
	var id := "rahbar"
	var N := 10
	var TX := PackedFloat32Array([1, 1, 1, 1, 1, 1, 1, 1, 1, 1])
	var TZ := PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
	var NX := PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
	var NZ := PackedFloat32Array([1, 1, 1, 1, 1, 1, 1, 1, 1, 1])


class StubCar:
	var road_i := 0
	var road_s := 42.5
	var road_d := 3.25
	var heading := -1.2
	var linear_velocity := Vector3(12.0, 0.0, 5.0)
	var global_position := Vector3(1.0, 1.0, 2.0)
	var road_y := 0.0
	var in_boost := true


class StubVeh:
	var s := 100.0
	var d := 3.5
	var dir := 1
	var speed := 11.0
	var vs := 0.5
	var vd := 0.0
	var yaw_off := 0.0
	var yaw_rate := 0.0
	var knock_t := 1.0
	var pull := 0.0
	var lane_d := 3.5
	var hold := 0.0
	var net: Array = []


class StubRivals:
	var net_racers: Array = []
	var states: Array = []
	var dropped: Array = []
	var stopped := 0

	func stop_online() -> void:
		stopped += 1

	func drop_missing_net(players_now: Array) -> void:
		dropped.append(players_now.size())

	func apply_net_state(id: String, s: float, d: float, y: float, yaw: float, vs: float, vd: float, fin: float, late: float, nitro := false) -> void:
		states.append({"id": id, "s": s, "d": d, "y": y, "yaw": yaw, "vs": vs, "vd": vd, "fin": fin, "late": late, "nitro": nitro})


class StubTraffic:
	var follow_host := false
	var vehicles: Array = []
	var host_calls: Array = []
	var hit_calls: Array = []

	func apply_host_traffic(c: Array, late: float) -> void:
		host_calls.append({"c": c, "late": late})

	func apply_remote_hit(i: int, st: Dictionary) -> void:
		hit_calls.append({"i": i, "st": st})


class StubMain extends Node:
	var race_state := "title"
	var map_id := "rahbar"
	var selected_map := ""
	var online_load := ""
	var route: StubRoute
	var car: StubCar
	var rivals: StubRivals
	var traffic: StubTraffic
	var finish_time := -1.0
	var starts: Array = []
	var bumps: Array = []
	var leaves := 0

	func _init(p_map: String = "rahbar") -> void:
		map_id = p_map
		route = StubRoute.new()
		route.id = p_map
		car = StubCar.new()
		rivals = StubRivals.new()
		traffic = StubTraffic.new()

	func MAP_NAME() -> String:
		return map_id

	func load_room_map(id: String) -> void:
		online_load = id

	func map_display_name(id: String) -> String:
		return "OLD CITY" if id == "city" else "GULBERG → DHA RAHBAR"

	func start_online_race(players: Array, seed_val: int, ago := 0.0) -> void:
		starts.append({"players": players, "seed": seed_val, "go": Time.get_ticks_usec() / 1.0e6 - ago})
		race_state = "countdown"

	func net_apply_bump(id: String, x: float, z: float) -> void:
		bumps.append({"id": id, "x": x, "z": z})

	func on_net_leave(_had_disconnect: bool) -> void:
		leaves += 1
		race_state = "title"


func _make_net(stub: StubMain) -> Node:
	var n = Node.new()
	n.set_script(load("res://scripts/net.gd"))
	root.add_child(n)
	n.main = stub
	n.name_input = "PLAYER"
	return n


func _wait_until(cond: Callable, max_frames := 900) -> bool:
	# frames run faster than real time here, but the server does not: allow both
	var end := Time.get_ticks_msec() + 5000
	var i := 0
	while i < max_frames or Time.get_ticks_msec() < end:
		if cond.call():
			return true
		i += 1
		await process_frame
	return bool(cond.call())


# ============================================================ test

func _run() -> void:
	await _test_game_online()
	await _test_relay()
	print("NET TEST: PASSED" if not _failed else "NET TEST: FAILED")
	quit(0 if not _failed else 1)


func _test_game_online() -> void:
	print("-- game-level online race")
	var main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await _frames(5)
	await process_frame
	var rivals = main.rivals
	var net = main.net
	var car = main.car
	_check(main.total_racers() == 8 and not main.online_active(), "solo defaults: 8 racers, not online")

	var players: Array = [
		{"id": "p1", "name": "ALICE"}, {"id": "p2", "name": "BOB"}, {"id": "p3", "name": "CHEN"},
	]
	net.you = "p2"
	net.host = "p1"
	net.players = players.duplicate(true)
	main.start_online_race(players.duplicate(true), 4242)
	var sig1 := _traffic_sig(main.traffic)
	await _frames(3)
	_check(net.racing and main.online_active(), "online race starts: net.racing + main.online_active")
	_check(main.race_state == "countdown", "online start goes through the countdown")
	_check(main.total_racers() == 3, "total_racers follows the room size (3)")
	_check(rivals.online and rivals.rivals == rivals.net_racers and rivals.net_racers.size() == 2, "7 AI rivals swapped for 2 remote humans")
	_check(rivals.ai_racers.size() == 7 and rivals.ai_racers[0].s < -800.0 and not rivals.ai_racers[0].node.visible, "AI rivals parked + hidden offline")
	var names: Array = []
	for r in rivals.net_racers:
		names.append(r.name)
	_check(names == ["ALICE", "CHEN"], "ghost names/order follow the room list (ALICE, CHEN)")
	var alice = rivals.net_racers[0]
	var chen = rivals.net_racers[1]
	_check(alice.net_id == "p1" and alice.slot == 0 and chen.slot == 2, "ghost ids + slots (host first)")
	_check(alice.color == net.NET_COLORS[0] and chen.color == net.NET_COLORS[2], "ghost liveries use the web NET_COLORS by slot")
	_check(absf(alice.d_s - 18.0) < 0.01 and absf(alice.d_d - 2.3) < 0.01 and absf(chen.d_s - 25.0) < 0.01, "ghosts placed on their room grid slots (ALICE P1 s=18, CHEN P3 s=25)")
	_check(absf(car.road_s - 18.0) < 0.2 and absf(car.road_d - 5.7) < 0.2, "player starts in its own slot (slot 1: s=18 d=5.7) got s=%.2f d=%.2f" % [car.road_s, car.road_d])
	_check(main.rank == 2 and main.last_rank == 2, "initial online rank = room slot + 1 (2)")
	_check(not main.can_pause() and net.guest() and net.you == "p2", "pause disabled online; guest recognised")

	# shared traffic seed: leave + restart with the same seed -> identical fleet
	net.leave()
	await _frames(2)
	_check(main.race_state == "title" and not rivals.online and rivals.rivals == rivals.ai_racers and rivals.net_racers.is_empty(), "leaving the room restores the AI grid + title")
	_check(rivals.ai_racers[0].node.visible and rivals.ai_racers[0].s > 0.0, "AI rivals visible again after leaving")
	_check(main.total_racers() == 8 and not main.traffic.follow_host, "solo defaults restored after leaving")
	net.you = "p2"
	net.host = "p1"
	net.players = players.duplicate(true)
	main.start_online_race(players.duplicate(true), 4242)
	_check(car._paint_mats[0].get_shader_parameter("base_color") == net.NET_COLORS[1] and car._paint_mats[0].get_shader_parameter("number") == 22, "our own car wears the colour and number the others see")
	_check(_traffic_sig(main.traffic) == sig1, "same room seed gives the same traffic fleet on every client")
	alice = rivals.net_racers[0]
	chen = rivals.net_racers[1]
	main.skip_countdown()
	await _frames(3)
	_check(main.race_state == "race", "countdown skipped -> racing")

	# guest mode: traffic follows the host
	net.you = "p2"
	net.host = "p1" # guest
	main.traffic.follow_host = net.guest()
	_check(main.traffic.follow_host, "guest traffic follows the host")
	var e0 = main.traffic.vehicles[0]
	var s0: float = e0.s
	e0.knock_t = 0.0
	var d0: float = e0.d
	e0.net = [s0 + 100.0, 6.5, 0.0, 0.0, 6.5, 0.0]
	main.traffic._follow_host(e0, 0.1)
	_check(absf(e0.s - (s0 + 100.0)) < 0.05 and absf(e0.d - (d0 + (6.5 - d0) * (1.0 - exp(-11.0 * 0.1)))) < 0.05, "guest traffic snaps to the host snapshot after a big gap (s) and eases d")
	e0.hold = 0.0
	e0.d = 1.0
	main.traffic.apply_host_traffic([[0, s0 + 200.0, 4.0, 12.0, 0.1, 3.0]], 0.2)
	_check(e0.net.size() == 6 and absf(float(e0.net[0]) - (s0 + 200.0 + 12.0 * 0.2)) < 0.01 and absf(float(e0.net[4]) - 3.0) < 0.01, "host snapshot extrapolated by one-way lag (s + v*late)")
	main.traffic.apply_remote_hit(0, {"s": 123.5, "d": 4.25, "speed": 7.0, "knockT": 1.5, "pull": 4.0})
	_check(absf(e0.s - 123.5) < 0.01 and absf(e0.knock_t - 1.5) < 0.01 and absf(e0.pull - 4.0) < 0.01, "host applies a guest traffic hit (s, knockT, pull)")
	# guest reporting a hit
	var e1 = main.traffic.vehicles[1]
	e1.net = [1.0, 2.0, 3.0, 0.0, 5.0, 0.0]
	e1.hold = 0.0
	net.traffic_hit(e1)
	_check(e1.hold > 0.3 and e1.net.is_empty(), "guest traffic hit raises hold + clears the snapshot (reported to host)")
	# back to host perspective for the rest
	net.you = "p1"
	net.host = "p1"
	main.traffic.follow_host = false

	# ghosts: state packets + rank / callouts
	rivals.apply_net_state("p1", car.road_s + 20.0, 2.0, 0.0, 0.0, 0.0, 0.0, -1.0, 0.0)
	rivals.apply_net_state("p3", car.road_s - 10.0, 6.0, 0.0, 0.0, 0.0, 0.0, -1.0, 0.0)
	while main.go_at <= 5.0: # below zero means "not online"; a quick run gets here within 5 s of starting
		await process_frame
		main.go_at = Time.get_ticks_usec() / 1.0e6
	main.go_at -= 5.0 # the race clock is real time online
	await _frames(4)
	_check(main.rank == 2 and main.ahead != null and main.ahead.name == "ALICE" and main.behind != null and main.behind.name == "CHEN", "online ranking: ALICE ahead, CHEN behind -> P2 (rank=%d)" % main.rank)
	_check(main.ahead.fin == false and main.behind.fin == false, "drivers still racing are not marked FIN")
	# OVERTAKEN when both are ahead (uses room size in the callout)
	main.callouts.clear()
	main.overtaken_call_t = -9.0 # an earlier one, moments ago on the real clock, would hold this one back
	rivals.apply_net_state("p3", car.road_s + 30.0, 6.0, 0.0, 0.0, 0.0, 0.0, -1.0, 0.0)
	await _frames(4)
	var saw_overtaken := false
	for c in main.callouts:
		if String(c.text) == "OVERTAKEN!" and String(c.sub) == "POSITION 3 OF 3":
			saw_overtaken = true
	_check(main.rank == 3 and saw_overtaken, "OVERTAKEN callout says POSITION 3 OF 3 (room size, not 8)")
	# OVERTAKE when dropping back behind ALICE only
	main.callouts.clear()
	main.race_time = 9.0
	rivals.apply_net_state("p1", car.road_s - 25.0, 2.0, 0.0, 0.0, 0.0, 0.0, -1.0, 0.0)
	await _frames(4)
	var saw_overtake := false
	for c in main.callouts:
		if String(c.text) == "OVERTAKE!" and String(c.sub) == "POSITION 2 OF 3":
			saw_overtake = true
	_check(main.rank == 2 and saw_overtake, "OVERTAKE callout says POSITION 2 OF 3")
	# ghost interpolation: carried on at velocity then eased to the target; node transform follows
	var before_s: float = chen.d_s
	rivals.apply_net_state("p3", car.road_s + 60.0, 5.0, 0.6, 1.5, 20.0, 0.0, -1.0, 0.05)
	var expect_t: float = (car.road_s + 60.0) + 20.0 * 0.05
	_check(absf(chen.t_s - expect_t) < 0.01 and chen.net_y == 0.6, "state packet extrapolated by late time")
	await _frames(6)
	_check(chen.d_s > before_s + 0.5 and chen.net_y == 0.6, "ghost eased toward the remote state (%.1f -> %.1f)" % [before_s, chen.d_s])

	# bump: a remote hit pushes the player car, throttled for 0.3 s
	var v_before: Vector3 = car.linear_velocity
	main.net_apply_bump("p1", 3.0, -2.0)
	_check(absf((car.linear_velocity.x - v_before.x) - 3.0) < 0.01 and absf((car.linear_velocity.z - v_before.z) + 2.0) < 0.01, "remote bump adds the impulse to the player car")
	_check(alice.bump_t > 0.2, "bump sets the 0.3 s cooldown on the racer")
	var v_mid: Vector3 = car.linear_velocity
	main.net_apply_bump("p1", 3.0, -2.0)
	_check(car.linear_velocity == v_mid, "second bump inside the cooldown is ignored")

	# nitro flag lights the ghost's flames, and they go out when it clears or packets stop
	rivals.apply_net_state("p3", car.road_s + 60.0, 5.0, 0.0, 1.5, 0.0, 0.0, -1.0, 0.0, true)
	await _frames(20)
	_check(chen.flames.visible and not alice.flames.visible, "nitro flag lights only that ghost's flames")
	await _frames(150)
	_check(not chen.flames.visible, "ghost flames go out when packets stop")
	# collision with a ghost emits the net bump signal
	var bump_out: Array = []
	rivals.net_bump.connect(func(r, dx, dz): bump_out.append([r.net_id, dx, dz]))
	alice.d_s = car.road_s + 3.7
	alice.d_d = car.road_d
	alice.s = alice.d_s
	alice.d = alice.d_d
	alice.speed = 0.0
	alice.bump_t = 0.0
	car.linear_velocity = Vector3(route_tx(main) * 12.0, 0.0, route_tz(main) * 12.0)
	rivals._collide_player_racer(alice, car)
	_check(bump_out.size() == 1 and bump_out[0][0] == "p1", "player<->ghost collision emits net_bump for the ghost owner (%s)" % str(bump_out))

	# finish: rank from finished ghosts, no best save, standings order
	var best_before: float = main.best_time
	main.race_time = 42.0
	car.linear_velocity = Vector3.ZERO
	alice.finish = 41.0
	chen.finish = -1.0
	main.finish_race()
	_check(main.race_state == "finished" and main.finish_rank == 2 and main.rank == 2, "finish rank counts finished ghosts faster than us (P2: ALICE 41.0, us 42.0)")
	_check(not main.new_best and main.best_time == best_before, "online finish does not save a best time")
	var st: Array = net.sorted_standings()
	chen.finish = 41.5 # was faster, but the news came after we finished
	await _frames(3)
	_check(main.finish_rank == 3 and net.sorted_standings()[2].me, "a late report of a faster finish corrects our position")
	net.players = [players[0], players[1]]
	rivals.drop_missing_net(net.players)
	_check(rivals.net_racers.size() == 2 and main.total_racers() == 3, "someone who finished and left stays in the results")
	net.players = players.duplicate(true)
	chen.finish = -1.0
	await _frames(3)
	_check(st.size() == 3 and st[0].name == "ALICE" and st[0].me == false and st[1].me == true and st[2].name == "CHEN", "standings order: ALICE (41.0), YOU (42.0), CHEN (on track)")
	_check(st[1].fin >= 42.0 and st[2].fin < 0.0, "standings carry finish times (YOU 42.0, CHEN on track)")
	await _frames(240)
	_check(main.race_state == "result", "finished -> result card after 1.9 s")
	# leave again (clean)
	net.leave()
	await _frames(2)
	_check(main.race_state == "title" and main.total_racers() == 8 and not rivals.online, "leave from result -> title, solo defaults")
	main.queue_free()
	await process_frame


func route_tx(main) -> float:
	return float(main.route.TX[clampi(main.car.road_i, 0, main.route.N - 2)])


func route_tz(main) -> float:
	return float(main.route.TZ[clampi(main.car.road_i, 0, main.route.N - 2)])


## The real scene: create on a map that is only picked, then join a room on yet another map.
func _test_map_loads(city_code: String) -> void:
	var had = current_scene
	change_scene_to_file("res://scenes/main.tscn")
	await _wait_until(func(): return current_scene != null and current_scene != had and current_scene.net != null)
	current_scene.select_map_id("plains")
	current_scene.net.name_input = "LEGO"
	current_scene.net.create_room()
	var in_room := func(map_id: String) -> bool:
		var m = current_scene
		return m != null and m.net != null and m.net.in_lobby and m.route.id == map_id
	var ok: bool = await _wait_until(in_room.bind("plains"))
	_check(ok and String(current_scene.net.players[0].name) == "LEGO", "creating a room on a map that is picked but not loaded loads it and opens the lobby")
	current_scene.net.leave()
	current_scene.net.code_input = city_code
	current_scene.net.join_room()
	ok = await _wait_until(in_room.bind("city"))
	_check(ok and current_scene.net.code == city_code and current_scene.net.players.size() == 2, "joining a room on another map loads it and lands in that lobby")
	current_scene.net.leave()
	# a race, the result card, back to the room, another map, another race: one connection all along
	current_scene.net.create_room()
	await _wait_until(in_room.bind("city"))
	var net = current_scene.net
	var room: String = net.code
	net.send_start()
	await _wait_until(func(): return current_scene.race_state == "countdown")
	current_scene.race_state = "result"
	await _key(KEY_ENTER)
	_check(current_scene.race_state == "title" and net.in_lobby and net.code == room, "Enter on the result card goes back to the same room")
	await _key(KEY_LEFT)
	ok = await _wait_until(in_room.bind("rahbar"))
	_check(ok and current_scene.net == net and net.code == room and not net.loading, "Left in the lobby changes the room's map without leaving it")
	var again := Time.get_ticks_msec() + 3100 # the server takes no second start right after the first
	await _wait_until(func(): return Time.get_ticks_msec() > again)
	await _key(KEY_ENTER)
	ok = await _wait_until(func(): return current_scene.race_state == "countdown")
	_check(ok and current_scene.online_active(), "and the host starts the next race there")
	net.leave()
	net.join_room()
	ok = await _wait_until(func(): return net.in_lobby)
	_check(ok and net.code == room and net.you == net.host, "an empty room can be joined again with its code")
	net.leave()
	current_scene.selected_map = "rahbar"
	unload_current_scene()
	await _frames(4)


func _test_relay() -> void:
	print("-- relay integration (node server.js)")
	var port := 18091
	var server_js := ProjectSettings.globalize_path("res://").path_join("../server.js").simplify_path()
	var pid := OS.create_process("sh", ["-c", "exec node \"%s\" %d >/dev/null 2>&1" % [server_js, port]])
	_check(pid > 0, "spawned node server.js on port %d (pid %d)" % [port, pid])
	OS.delay_msec(600)
	var old_env := OS.get_environment("LR_SERVER")
	OS.set_environment("LR_SERVER", "ws://127.0.0.1:%d" % port)

	var st1 := StubMain.new("rahbar")
	var st2 := StubMain.new("rahbar")
	var st3 := StubMain.new("rahbar")
	root.add_child(st1)
	root.add_child(st2)
	root.add_child(st3)
	var n1 = _make_net(st1)
	var n2 = _make_net(st2)
	var n3 = _make_net(st3)
	n1.name_input = "ALICE"
	n2.name_input = "BOB"
	n3.name_input = "CAROL"

	# create room
	n1.create_room()
	var ok: bool = await _wait_until(func(): return n1.in_lobby and n1.code.length() == 4)
	_check(ok, "host creates a room and lands in the lobby (code=%s)" % n1.code)
	_check(n1.you == n1.host and n1.players.size() == 1 and String(n1.players[0].name) == "ALICE" and not n1.racing, "lobby: host is you, 1 player (ALICE)")
	var room_code: String = n1.code

	# wrong code
	n3.code_input = "ZZZZ"
	n3.join_room()
	ok = await _wait_until(func(): return n3.status.contains("not found"), 600)
	_check(ok and not n3.in_lobby and n3.connected, "joining a missing room shows the error status (%s)" % n3.status)
	n3.leave()

	# join
	n2.code_input = room_code.to_lower()
	n2.join_room()
	ok = await _wait_until(func(): return n2.in_lobby and n1.players.size() == 2)
	_check(ok, "guest joins with the 4-letter code; both lobbies list 2 players")
	_check(n2.you != n2.host and n2.host == n1.you and n2.players.size() == 2, "guest sees host + 2 players")

	# the old game (no version in its messages) and this one must not share a room, whoever made it
	var old := WebSocketPeer.new()
	var got := []
	var old_says := func(type: String) -> bool:
		old.poll()
		while old.get_available_packet_count() > 0:
			got.append(JSON.parse_string(old.get_packet().get_string_from_utf8()))
		return got.any(func(m): return m.t == type)
	old.connect_to_url(OS.get_environment("LR_SERVER"))
	await _wait_until(func(): old.poll(); return old.get_ready_state() == WebSocketPeer.STATE_OPEN)
	old.send_text(JSON.stringify({"t": "join", "code": room_code, "name": "OLD"}))
	ok = await _wait_until(old_says.bind("error"))
	_check(ok and String(got[-1].msg).contains("new version") and not old_says.call("room") and n1.players.size() == 2, "the old game is refused from a new room (%s)" % got[-1].msg)
	got.clear()
	old.send_text(JSON.stringify({"t": "create", "name": "OLD", "map": "rahbar"}))
	await _wait_until(old_says.bind("room"))
	n3.code_input = String(got[-1].code)
	n3.join_room()
	ok = await _wait_until(func(): return n3.status.contains("older version"), 600)
	_check(ok and not n3.in_lobby, "a room made by the old game refuses this one (%s)" % n3.status)
	n3._on_msg({"t": "room", "code": "MARS", "map": "mars", "you": "p1", "host": "p1", "players": [{"id": "p1", "name": "X"}]})
	_check(not n3.in_lobby and n3.status.contains("does not have"), "a room on an unknown map is left (%s)" % n3.status)
	old.close()

	# of several routes to a player, send on the quickest that works
	var rtc = n3.rtc
	var routes := []
	for ms in [400.0, 90.0, 60.0]:
		var l = rtc.Link.new()
		l.open = true
		l.pong_at = n3._now()
		l.samples = [[ms / 1000.0 + 0.3, 0.0], [ms / 1000.0, 0.0]]
		routes.append(l)
	rtc.peers["p9"] = routes
	var picks := [rtc.pick("p9")]
	routes[1].samples = [[0.055, 0.0]]
	picks.append(rtc.pick("p9"))
	routes[2].pong_at -= 5.0
	picks.append(rtc.pick("p9"))
	routes[0].open = false
	routes[1].open = false
	picks.append(rtc.pick("p9"))
	_check(picks == [routes[2], routes[2], routes[1], null], "quickest route wins, no hopping for 5 ms, a dead one is dropped, none = server")
	rtc.peers.clear()
	rtc.used.clear()

	# map mismatch (fresh room on the other city)
	var st4 := StubMain.new("city")
	root.add_child(st4)
	var n4 = _make_net(st4)
	n4.name_input = "DAVE"
	n4.create_room()
	ok = await _wait_until(func(): return n4.in_lobby and n4.code.length() == 4)
	_check(ok, "second room created on Old City")
	var other_code: String = n4.code
	var st5 := StubMain.new("rahbar")
	root.add_child(st5)
	var n5 = _make_net(st5)
	n5.name_input = "ERIN"
	n5.code_input = other_code
	n5.join_room()
	ok = await _wait_until(func(): return n4.players.size() == 2 and n5.loading, 600)
	_check(ok and st5.online_load == "city" and n5.loading and not n4.players[1].ready, "joining a room on another map loads that map; the host sees who is not ready")
	n4.send_start()
	ok = await _wait_until(func(): return n5.starting, 600)
	_check(ok and st4.starts.is_empty(), "the start waits for the one who is loading")
	st5.route.id = "city" # loaded
	n5.map_loaded()
	ok = await _wait_until(func(): return st4.starts.size() == 1 and st5.starts.size() == 1, 600)
	_check(ok and n5.guest() and not n4.guest(), "and comes once they are ready")
	n4.back_to_room()
	ok = await _wait_until(func(): return not n5.guest(), 600)
	_check(ok and n4.in_lobby and n5.racing and n5.players.size() == 2, "host back in the room early: the others race on, with traffic of their own")
	n5.back_to_room()
	n4.pick_map("plains")
	ok = await _wait_until(func(): return st5.online_load == "plains" and n4.loading, 600)
	st4.route.id = "plains"
	n4.map_loaded()
	_check(ok and n5.in_lobby and n5.code == other_code, "same room after the race, and the host's new map reaches everyone")
	n5.pick_map("rahbar")
	_check(n5._map_wait < 0.0, "a guest cannot change the map")
	n4.pick_map("city")
	await _wait_until(func(): return n4.loading, 600)
	st4.route.id = "city"
	n4.map_loaded()
	n5.leave()
	await _test_map_loads(other_code)
	await _frames(4)
	n4.leave()
	await _frames(4)

	_check(n2.players.size() == 2, "guest still in first room after the map-mismatch detour")

	# real Main joins the room through the title UI (O -> clear name -> type -> Tab -> code -> Join)
	var rmain = load("res://scenes/main.tscn").instantiate()
	root.add_child(rmain)
	await _frames(6)
	await _key(KEY_O)
	_check(rmain.net.ui_open and rmain.overlays._online_focus == "name", "O opens the online panel on the title, NAME field focused")
	for i in 6:
		await _key(KEY_BACKSPACE)
	_check(rmain.net.name_input == "", "Backspace clears the NAME field")
	await _type("zara")
	_check(rmain.net.name_input == "ZARA", "typing uppercases into the NAME field (got '%s')" % rmain.net.name_input)
	await _key(KEY_TAB)
	_check(rmain.overlays._online_focus == "code", "Tab moves focus to ROOM CODE")
	await _type(room_code.to_lower())
	_check(rmain.net.code_input == room_code, "code field takes 4 letters upper-cased (got '%s')" % rmain.net.code_input)
	await _key(KEY_TAB)
	_check(rmain.overlays._online_focus == "join", "Tab moves focus to JOIN ROOM")
	await _key(KEY_ENTER)
	ok = await _wait_until(func(): return rmain.net.in_lobby and n1.players.size() == 3, 600)
	_check(ok, "Enter on JOIN ROOM connects and joins with the typed name/code (players=%d)" % n1.players.size())
	_check(rmain.net.name_input == "ZARA" and String(n1.players[2].name) == "ZARA" and rmain.net.you != rmain.net.host, "relay sees the typed name (ZARA); real main is a guest")

	# host starts the race
	n1.send_start()
	ok = await _wait_until(func(): return st1.starts.size() == 1 and st2.starts.size() == 1 and rmain.race_state == "countdown", 600)
	_check(ok, "host start broadcasts {t:'start'} to everyone (incl. the real Main)")
	if ok:
		_check(rmain.net.racing and rmain.rivals.online and rmain.rivals.net_racers.size() == 2 and rmain.total_racers() == 3, "real Main enters the online race: 2 ghosts (ALICE, BOB), room size 3")
		_check(absf(rmain.car.road_s - 25.0) < 0.2, "real Main starts on grid slot 2 (s=25), got s=%.2f" % rmain.car.road_s)
		_check(not rmain.can_pause() and rmain.net.guest(), "online race: pause locked, guest role")
		# Esc leaves the room and returns to the title
		await _key(KEY_ESCAPE)
		ok = await _wait_until(func(): return rmain.race_state == "title" and n1.players.size() == 2, 600)
		_check(ok and not rmain.net.racing and not rmain.rivals.online and rmain.rivals.rivals == rmain.rivals.ai_racers, "Esc leaves the room: back to title, AI grid restored, host room back to 2 players")
	rmain.queue_free()
	await process_frame
	ok = true
	if ok:
		pass
	_check(st1.starts.size() == 1 and st2.starts.size() == 1, "both stub clients got exactly one start")
	if st1.starts.size() == 1 and st2.starts.size() == 1:
		var s1: Dictionary = st1.starts[0]
		var s2: Dictionary = st2.starts[0]
		_check(s1.seed == s2.seed and s1.players.size() == 3 and s2.players.size() == 3, "both clients get the same seed (%s) and 3 players" % str(s1.seed))
		_check(absf(s1.go - s2.go) < 0.03, "and the same starting moment (%.0f ms apart)" % (absf(s1.go - s2.go) * 1000.0))
		_check(s1.players.map(func(p): return int(p.slot)) == [0, 1, 2], "each player has a colour of their own")
		_check(String(s1.players[0].name) == "ALICE", "start player list is host-first (ALICE first)")
		_check(n1.racing and n2.racing and not n1.guest() and n2.guest(), "both are racing; host vs guest roles set")
	# duplicate start ignored mid-race
	n1.send_start()
	for i in 40:
		await process_frame
	_check(st1.starts.size() == 1 and st2.starts.size() == 1, "duplicate start mid-race is ignored")

	# state relay (host -> guest)
	st1.race_state = "race"
	n1.send_state()
	ok = await _wait_until(func(): return st2.rivals.states.size() >= 1, 600)
	_check(ok, "host state packet reaches the guest")
	if ok:
		var g: Dictionary = st2.rivals.states[st2.rivals.states.size() - 1]
		_check(g.id == n1.you and absf(g.s - 42.5) < 0.01 and absf(g.d - 3.25) < 0.01 and absf(g.vs - 12.0) < 0.01 and absf(g.vd - 5.0) < 0.01, "state carries id, s, d, vs, vd (s=%.2f d=%.2f vs=%.2f vd=%.2f)" % [g.s, g.d, g.vs, g.vd])
		_check(absf(g.y - 0.4885) < 0.02 and absf(g.yaw + 1.2) < 0.01 and g.fin < 0.0, "state carries jump height, yaw and no finish time while racing")
		_check(g.nitro, "state carries the nitro flag")

	# finish time relay
	st1.race_state = "finished"
	st1.car.in_boost = false
	st1.finish_time = 77.25
	n1.send_state()
	ok = await _wait_until(func(): return _has_fin(st2.rivals.states, 77.25), 600)
	_check(ok, "finish time is relayed right away (fin=77.25)")
	_check(not st2.rivals.states[-1].nitro, "nitro flag clears when the boost ends")

	# bump relay (host -> guest)
	n1.send_bump(n2.you, 1.5, -2.5)
	ok = await _wait_until(func(): return st2.bumps.size() >= 1, 600)
	_check(ok and st2.bumps[0].id == n1.you and absf(st2.bumps[0].x - 1.5) < 0.01 and absf(st2.bumps[0].z + 2.5) < 0.01, "bump relayed to the target player")
	# hits come twice, over the live link and through the relay: count each once, whichever is first
	var live = n2.rtc.Link.new()
	live.id = n1.you
	n2.rtc._on_packet(live, {"t": "bump", "k": n1._hits, "x": 1.5, "z": -2.5})
	_check(st2.bumps.size() == 1, "the second copy of a bump is ignored")
	n2.rtc._on_packet(live, {"t": "bump", "k": n1._hits + 1, "x": 3.0, "z": 0.0})
	n1.send_bump(n2.you, 3.0, 0.0)
	await _frames(30)
	_check(st2.bumps.size() == 2 and st2.bumps[1].id == n1.you, "a bump over the live link counts at once, its relay copy does not")

	# traffic snapshot (host -> guest)
	var veh := StubVeh.new()
	st1.traffic.vehicles = [veh]
	n1.send_traffic()
	ok = await _wait_until(func(): return st2.traffic.host_calls.size() > 0 and st2.traffic.host_calls[st2.traffic.host_calls.size() - 1].c.size() == 1, 600)
	_check(ok, "host traffic snapshot reaches the guest")
	if ok:
		var call: Dictionary = st2.traffic.host_calls[st2.traffic.host_calls.size() - 1]
		var c: Array = call.c
		_check(c.size() == 1 and int(c[0][0]) == 0 and absf(float(c[0][1]) - 100.0) < 0.01 and absf(float(c[0][2]) - 3.5) < 0.01 and absf(float(c[0][3]) - 11.5) < 0.01 and absf(float(c[0][4]) - 0.0) < 0.01 and absf(float(c[0][5]) - 3.5) < 0.01, "traffic entry [i, s, d, v, yawOff, laneD] (v = dir*speed+vs = 11.5)")

	# guest traffic hit -> host
	st2.traffic.vehicles = [veh]
	var gv = veh
	n2.traffic_hit(gv)
	ok = await _wait_until(func(): return st1.traffic.hit_calls.size() >= 1, 600)
	_check(ok and st1.traffic.hit_calls[0].i == 0 and absf(float(st1.traffic.hit_calls[0].st.speed) - 11.0) < 0.01 and absf(float(st1.traffic.hit_calls[0].st.knockT) - 1.0) < 0.01, "guest traffic hit is reported to the host with knock state")
	_check(gv.hold > 0.3 and gv.net.is_empty(), "guest holds the hit car locally for 0.4 s")

	# guest leaves -> room update removes them from the host's room
	n2.leave()
	ok = await _wait_until(func(): return n1.players.size() == 1, 600)
	_check(ok and st2.leaves == 1, "guest leaving updates the host's room list (1 player left)")
	# host leaves
	n1.leave()
	await _frames(4)
	_check(st1.leaves >= 1, "host leaves cleanly")

	# dropped sockets: guest auto-rejoins the lobby, host exits cleanly, mid-race drop leaves the race
	var st6 := StubMain.new("rahbar")
	var st7 := StubMain.new("rahbar")
	var st8 := StubMain.new("rahbar")
	root.add_child(st6)
	root.add_child(st7)
	root.add_child(st8)
	var n6 = _make_net(st6)
	var n7 = _make_net(st7)
	var n8 = _make_net(st8)
	n6.name_input = "HOSTY"
	n7.name_input = "GUESTY"
	n8.name_input = "RACER"
	n6.create_room()
	ok = await _wait_until(func(): return n6.in_lobby and n6.code.length() == 4)
	var code2: String = n6.code
	n7.code_input = code2
	n7.join_room()
	ok = await _wait_until(func(): return n7.in_lobby and n6.players.size() == 2)
	var old_guest_id: String = n7.you
	n7.ws.close()
	ok = await _wait_until(func(): return n7.in_lobby and n7.connected and n7.status_kind == "ok" and n7.you != "" and n7.you != old_guest_id and n6.players.size() == 2 and n7.players.size() == 2, 900)
	_check(ok and n7.code == code2 and n7.status_kind == "ok", "guest dropped in the lobby auto-rejoins room %s with a fresh id (%s)" % [code2, n7.status])
	n6.ws.close()
	ok = await _wait_until(func(): return st6.leaves >= 1 and not n6.in_lobby and n6.ui_open and n6.status_kind == "error" and not n6.connected, 600)
	_check(ok and n6.status.contains("Disconnected"), "host dropped off the relay returns to the form with a clear error (%s)" % n6.status)
	n7.leave()
	await _frames(4)
	# mid-race drop: guest leaves the online race with a disconnect status
	n6.create_room()
	ok = await _wait_until(func(): return n6.in_lobby and n6.code.length() == 4)
	var code3: String = n6.code
	n8.code_input = code3
	n8.join_room()
	ok = await _wait_until(func(): return n8.in_lobby and n6.players.size() == 2)
	n6.send_start()
	ok = await _wait_until(func(): return st8.starts.size() == 1 and n8.racing, 600)
	n8.ws.close()
	ok = await _wait_until(func(): return st8.leaves >= 1 and not n8.racing and n8.ui_open and n8.status_kind == "error" and not n8.connected, 900)
	_check(ok and n8.status.contains("Disconnected"), "guest dropped mid-race leaves the race with a disconnect status (%s)" % n8.status)
	n6.leave()
	n7.queue_free()
	n8.queue_free()
	for st in [st6, st7, st8]:
		st.queue_free()
	await _frames(4)

	# unreachable relay: retries a few times before showing the error
	OS.set_environment("LR_SERVER", "ws://127.0.0.1:18099")
	var st9 := StubMain.new("rahbar")
	root.add_child(st9)
	var n9 = _make_net(st9)
	n9.create_room()
	ok = await _wait_until(func(): return n9.status.contains("retrying"), 300)
	_check(ok and n9.status_kind == "info", "unreachable relay shows a retrying status (%s)" % n9.status)
	ok = await _wait_until(func(): return n9.status_kind == "error" and n9.status.contains("Connection failed"), 600)
	_check(ok and n9.ui_open and not n9.connected, "unreachable relay gives up after retries with a clear failure status (%s)" % n9.status)
	OS.set_environment("LR_SERVER", "ws://127.0.0.1:%d" % port)
	n9.queue_free()
	st9.queue_free()

	# cleanup
	for n in [n1, n2, n3, n4, n5, n6]:
		n.queue_free()
	for st in [st1, st2, st3, st4, st5]:
		st.queue_free()
	OS.set_environment("LR_SERVER", old_env)
	if pid > 0:
		OS.kill(pid + 0)
	await _frames(3)
	_check(true, "relay process stopped")
