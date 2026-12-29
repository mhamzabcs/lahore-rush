extends SceneTree
## Windowed high-speed capture harness: accelerates to ~200 km/h and saves three consecutive
## rendered frames as fast_1.png, fast_2.png and fast_3.png in the output directory.
##   godot --path godot --script res://tools/capture_fast.gd -- [out_dir] [start_s] [map]

var _main: Node3D


func _init() -> void:
	call_deferred("_run")


func _save_frame(path: String) -> void:
	var img := root.get_texture().get_image()
	var abs_path := ProjectSettings.globalize_path(path) if path.begins_with("res://") else path
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var err := img.save_png(abs_path)
	print("capture_fast: %s (%dx%d) -> %s" % [abs_path, img.get_width(), img.get_height(), error_string(err)])


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir := args[0] if args.size() > 0 else "res://captures/v3p6-after"
	var start_s := float(args[1]) if args.size() > 1 else 300.0
	var map_id := args[2] if args.size() > 2 else "rahbar"
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)

	var packed := load("res://scenes/main.tscn") as PackedScene
	_main = packed.instantiate()
	_main.set("start_s_override", start_s)
	if map_id != "rahbar":
		_main.set("selected_map", map_id)
	root.add_child(_main)
	if _main.get("race_state") == "title":
		_main.call("start_race")
		_main.call("skip_countdown")

	# Capture harness only: clear same-lane traffic well ahead so the 200 km/h run is not
	# interrupted by a collision; traffic in other lanes stays visible.
	var traffic = _main.get("traffic")
	if traffic != null:
		var pd: float = float(_main.car.road_d)
		var route = _main.route
		for e in traffic.vehicles:
			if absf(float(e.d) - pd) < 3.0 and float(e.s) > start_s - 40.0 and float(e.s) < start_s + 1600.0:
				e.s = fposmod(float(e.s) + 3600.0, float(route.L))

	Input.action_press("accelerate")
	Input.action_press("nitro")
	var frames := 0
	var kmh := 0.0
	while frames < 1600:
		await process_frame
		frames += 1
		kmh = float(_main.car.v_f) * 3.6
		if kmh >= 198.0 and frames > 10:
			break
	print("capture_fast: reached %.1f km/h after %d frames at s=%.1f" % [kmh, frames, float(_main.car.road_s)])
	var imgs: Array[Image] = []
	var speeds: Array[float] = []
	for i in 3:
		await RenderingServer.frame_post_draw
		imgs.append(root.get_texture().get_image())
		speeds.append(float(_main.car.v_f) * 3.6)
		await process_frame
	Input.action_release("accelerate")
	Input.action_release("nitro")
	for i in imgs.size():
		var path := "%s/fast_%d.png" % [out_dir.trim_suffix("/"), i + 1]
		var abs_path := ProjectSettings.globalize_path(path) if path.begins_with("res://") else path
		DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
		var err := imgs[i].save_png(abs_path)
		print("capture_fast: %s frame %d speed=%.1f km/h (%dx%d) -> %s" % [abs_path, i + 1, speeds[i], imgs[i].get_width(), imgs[i].get_height(), error_string(err)])
	quit(0)
