extends SceneTree
## Headless clearance test (Prompt 10B): fails if any placed building or street-prop footprint
## overlaps a road corridor / carriageway on either map (route, roundabout paths, side-street arms).
##   godot --headless --path godot --script res://tests/road_clear_test.gd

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
	for map_id in ["rahbar", "city"]:
		var main = load("res://scenes/main.tscn").instantiate()
		main.selected_map = map_id
		root.add_child(main)
		await process_frame
		await process_frame
		var world = main.world
		var rc = load("res://scripts/road_clear.gd").build(main.route, world._arm_spots)
		var buildings: Array = world.clearance_buildings
		var props: Array = world.clearance_props
		_check(buildings.size() > 100, "%s: building footprints recorded (%d)" % [map_id, buildings.size()])
		_check(props.size() > 100, "%s: street-prop footprints recorded (%d)" % [map_id, props.size()])
		var bad_buildings := 0
		for b in buildings:
			if rc.overlaps(b.x, b.z, b.ax, b.az, b.hx, b.hz, b.base, b.top, 1):
				bad_buildings += 1
				if bad_buildings <= 20:
					printerr("  building on road corridor: %s %s at (%.1f, %.1f)" % [map_id, String(b.label), b.x, b.z])
		_check(bad_buildings == 0, "%s: no building footprint overlaps road+pavement corridor (%d bad)" % [map_id, bad_buildings])
		var bad_props := 0
		for p in props:
			if rc.overlaps(p.x, p.z, p.ax, p.az, p.hx, p.hz, p.base, p.top, 2):
				bad_props += 1
				if bad_props <= 20:
					printerr("  prop on carriageway: %s %s %s at (%.1f, %.1f)" % [map_id, String(p.kind), String(p.label), p.x, p.z])
		_check(bad_props == 0, "%s: no street prop footprint overlaps a carriageway (%d bad)" % [map_id, bad_props])
		main.queue_free()
		await process_frame
		await process_frame
	print("ROAD CLEAR TEST: ", "FAILED" if _failed else "PASSED")
	quit(1 if _failed else 0)
