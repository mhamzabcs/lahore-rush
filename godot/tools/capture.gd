extends SceneTree
## Windowed screenshot harness — lets the CLI/AI see what the game looks like.
## NOT headless: it needs a real renderer.
##   godot --path godot --script res://tools/capture.gd -- [out.png] [frames] [actions] [switch_frame] [actions2] [start_s] [mode] [map] [tonemap]
## `actions` is a comma-separated list held during the first stage ("drive" = accelerate + nitro).
## The optional 8th argument selects the map id before the scene is built ("city" = Old City).
## The optional 9th argument overrides the environment tonemapper for comparison ("agx" or "aces");
## the optional 10th argument overrides tonemap exposure for that capture.
## With `switch_frame` and `actions2`, stage 1 is released at that frame and stage 2 is held instead:
##   ... -- drift.png 150 "accelerate,nitro" 100 "handbrake,steer_right"

func _parse_actions(arg: String) -> Array[String]:
	var out: Array[String] = []
	if arg == "":
		return out
	if arg == "drive":
		return ["accelerate", "nitro"]
	for a in arg.split(","):
		out.append(a.strip_edges())
	return out


func _press(actions: Array[String], down: bool) -> void:
	for a in actions:
		if not InputMap.has_action(a):
			printerr("capture: unknown input action '%s'" % a)
			continue
		if down:
			Input.action_press(a)
		else:
			Input.action_release(a)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out := args[0] if args.size() > 0 else "res://captures/boot.png"
	var frames := int(args[1]) if args.size() > 1 else 24
	var stage1 := _parse_actions(args[2] if args.size() > 2 else "drive")
	var switch_frame := int(args[3]) if args.size() > 3 else -1
	var stage2 := _parse_actions(args[4] if args.size() > 4 else "")

	var want_size := Vector2i.ZERO
	if args.size() > 10:
		var sz_s := String(args[10]).to_lower()
		if sz_s.contains("x"):
			var parts := sz_s.split("x")
			if parts.size() == 2 and parts[0].is_valid_int() and parts[1].is_valid_int():
				want_size = Vector2i(int(parts[0]), int(parts[1]))
	if want_size != Vector2i.ZERO:
		DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
		root.size = want_size
		DisplayServer.window_set_size(want_size)
		await process_frame
		await process_frame

	var packed := load("res://scenes/main.tscn") as PackedScene
	if packed == null:
		printerr("capture: could not load res://scenes/main.tscn")
		quit(1)
		return
	var main := packed.instantiate()
	if args.size() > 5:
		main.set("start_s_override", float(args[5]))
	if args.size() > 7:
		main.set("selected_map", args[7])
	root.add_child(main)
	if args.size() > 8:
		var we := main.get_node_or_null("WorldEnvironment") as WorldEnvironment
		if we != null and we.environment != null:
			var tm := String(args[8]).to_lower()
			if tm == "agx":
				we.environment.tonemap_mode = Environment.TONE_MAPPER_AGX
			elif tm == "aces":
				we.environment.tonemap_mode = Environment.TONE_MAPPER_ACES
			if args.size() > 9 and String(args[9]).strip_edges() != "":
				we.environment.tonemap_exposure = float(args[9])
	var mode := args[6] if args.size() > 6 else ""
	if mode == "title":
		pass
	elif mode == "countdown":
		if main.race_state == "title":
			main.start_race()
	elif main.race_state == "title":
		main.start_race()
		main.skip_countdown()

	_press(stage1, true)
	for i in frames:
		if i == switch_frame:
			_press(stage1, false)
			_press(stage2, true)
		await process_frame
	_press(stage1, false)
	_press(stage2, false)

	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var abs_path := ProjectSettings.globalize_path(out) if out.begins_with("res://") else out
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var err := img.save_png(abs_path)
	print("capture: %s (%dx%d) -> %s" % [abs_path, img.get_width(), img.get_height(), error_string(err)])
	quit(0 if err == OK else 1)
