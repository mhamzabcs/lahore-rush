extends SceneTree
## Headless smoke test: checks the input map and that the main scene boots and builds its core nodes.
##   godot --headless --path godot --script res://tests/smoke_test.gd

const EXPECTED_ACTIONS: Array[String] = [
	"accelerate", "brake", "steer_left", "steer_right", "jump", "handbrake",
	"nitro", "start", "pause", "restart", "mute", "online",
]
const REQUIRED_NODES: Array[String] = ["WorldEnvironment", "CityWorld", "Car", "Camera3D", "HUD", "Traffic", "Rivals", "Peds", "Effects", "Audio"]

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
	print("smoke test — Godot ", Engine.get_version_info().string)

	for action: String in EXPECTED_ACTIONS:
		var bound := InputMap.has_action(action) and InputMap.action_get_events(action).size() > 0
		_check(bound, "input action '%s'" % action)

	var packed := load("res://scenes/main.tscn") as PackedScene
	_check(packed != null, "main scene loads")
	if packed != null:
		var main := packed.instantiate()
		root.add_child(main)
		for i in 4:
			await process_frame
		for node_name: String in REQUIRED_NODES:
			_check(main.get_node_or_null(node_name) != null, "node '%s' built" % node_name)
		_check(Engine.physics_ticks_per_second == 120, "physics ticks = 120 Hz (got %d)" % Engine.physics_ticks_per_second)
		_check(main.route != null and main.route.L > 8000.0, "Rahbar route loaded (L=%.0f m)" % (main.route.L if main.route != null else 0.0))
		_check(main.traffic != null and main.traffic.vehicles.size() > 150, "traffic fleet spawned (%d vehicles)" % (main.traffic.vehicles.size() if main.traffic != null else 0))
		_check(main.world.gantry_posts().size() == 8, "8 checkpoint gantries built")
		_check(main.race_state == "title", "boots to the title screen")
		_check(main.panels != null and main.overlays != null, "HUD panels + overlays built")
		_check(main.rivals != null and main.rivals.rivals.size() == 7, "7 AI rivals on the grid")
		_check(main.peds != null and main.peds.peds.size() > 100, "pedestrians spawned (%d)" % (main.peds.peds.size() if main.peds != null else 0))
		_check(main.minimap != null, "minimap built")
		_check(main.wind_fx != null and main.skids != null and main.speed_fx != null, "slipstream wind ribbons + skid marks + screen speed FX built")
		_check(main.world._arm_spots.size() > 20 and main.world.get_node_or_null("SideStreetAsphalt") != null, "side-street arms built (%d)" % main.world._arm_spots.size())
		_check(main.world.get_node_or_null("UnderpassLamps") != null and main.world.get_node_or_null("UnderpassGlow") != null, "underpass wall lamps + glow built")
		_check(main.world.get_node_or_null("ZebraCrossings") != null and main.world.get_node_or_null("FinishCheckerLight") != null, "zebra crossings + checkered finish line built")
		_check(main.world.get_node_or_null("BazaarBulbs") != null and main.world.get_node_or_null("BazaarBulbs").multimesh.instance_count > 100, "bazaar bulb strings built")
		_check(main.world.get_node_or_null("BusShelter_440") != null and main.world.get_node_or_null("TrafficLight0") != null, "bus shelter + traffic lights built")
		_check(not main.world.find_children("TreeTrunks_*", "MultiMeshInstance3D", true, false).is_empty() and not main.world.find_children("TreeCanopies_*", "MultiMeshInstance3D", true, false).is_empty(), "street trees built")
		_check(main.world.get_node_or_null("RoadSign0") != null and main.world.get_node_or_null("RoadSign0").get_child_count() >= 6, "green direction signs built")
		var cart_count := 0
		for cart_chunk in main.world.find_children("CartBodies_*", "MultiMeshInstance3D", true, false):
			cart_count += cart_chunk.multimesh.instance_count
		_check(cart_count > 40, "fruit carts built (%d)" % cart_count)
		_check(main.world.get_node_or_null("LampShaft0") != null, "volumetric lamp shafts built")
		var wet_vp = main.world.get_node_or_null("WetReflectionViewport")
		var mirror = main.world.get_node_or_null("WetReflectionViewport/MirrorCamera")
		var road_mi: MeshInstance3D = main.world.get_node_or_null("RoadAsphalt_0")
		_check(wet_vp is SubViewport and mirror is Camera3D and road_mi != null and road_mi.layers == 2 and road_mi.material_override is ShaderMaterial and (int(mirror.cull_mask) & 2) == 0, "wet-road planar reflection rig + shader built")
		_check(main.car.get_node_or_null("Visual/HeadlightBeam") != null and main.car.get_node("Visual/HeadlightBeam").layers == 2, "road decals excluded from the mirror pass")
		_check(main.audio != null, "audio manager built")
		main.queue_free()
		await process_frame

	print("SMOKE TEST: ", "FAILED" if _failed else "PASSED")
	quit(1 if _failed else 0)
