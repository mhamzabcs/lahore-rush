extends SceneTree
## Windowed screenshot harness — lets the CLI/AI see what the game looks like.
## NOT headless: it needs a real renderer.
##   godot --path godot --script res://tools/capture.gd -- [output.png] [warmup_frames]
## Defaults: res://captures/boot.png and 24 warmup frames. With a 3rd arg "drive" it holds
## accelerate+nitro for the warmup so motion-dependent visuals can be captured.

func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out := args[0] if args.size() > 0 else "res://captures/boot.png"
	var frames := int(args[1]) if args.size() > 1 else 24
	var hold_drive := args.size() > 2 and args[2] == "drive"

	var packed := load("res://scenes/main.tscn") as PackedScene
	if packed == null:
		printerr("capture: could not load res://scenes/main.tscn")
		quit(1)
		return
	var main := packed.instantiate()
	root.add_child(main)

	if hold_drive:
		Input.action_press("accelerate")
		Input.action_press("nitro")
	for i in frames:
		await process_frame
	if hold_drive:
		Input.action_release("accelerate")
		Input.action_release("nitro")

	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var abs_path := ProjectSettings.globalize_path(out) if out.begins_with("res://") else out
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var err := img.save_png(abs_path)
	print("capture: %s (%dx%d) -> %s" % [abs_path, img.get_width(), img.get_height(), error_string(err)])
	quit(0 if err == OK else 1)
