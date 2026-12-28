extends Node3D
## Phase 2 — real route (Gulberg -> DHA Rahbar), procedural night city, rush-hour traffic,
## checkpoints and race flow (countdown, timer, finish, restart).
## Scene assembly order matters for the 120 Hz physics tick: Main (inputs) -> Car (forces) ->
## Traffic (road-coordinate sim + player collisions) -> physics step.

const MAP_ID := "rahbar"
const START_S := 18.0 # gridSlot(0): pole position
const START_D := 2.3
const JUMP_V := 8.2
const JUMP_COOL := 0.32
const COUNTDOWN_TIME := 3.0
const HUD_CP_COLOR := Color(0.86, 0.95, 1.0)
const HUD_GOLD := Color(1.0, 0.85, 0.36)

var route: Route
var car # RigidBody3D with scripts/car.gd
var world # Node3D with scripts/city_world.gd
var camera # Camera3D with scripts/chase_camera.gd
var hud # Control with scripts/hud_speedo.gd
var minimap # Control with scripts/hud_minimap.gd
var traffic # Node3D with scripts/traffic.gd
var rivals # Node3D with scripts/rivals.gd
var effects # Node3D with scripts/effects.gd
var peds # Node3D with scripts/peds.gd
var audio # Node with scripts/audio.gd
var fuel := 100.0
var start_s_override := -1.0 # capture/debug: spawn further down the route (underpass 1063, flyover 5460)

# race state
var race_state := "countdown" # countdown | race | finished
var count_t := COUNTDOWN_TIME
var race_time := 0.0
var finish_time := 0.0
var cp := 0
var seed_override := -1

var _steer := 0.0
var _jump_cool := 0.0
var _last_count := -1
var _place_next := 0
var _rank := 1
var _was_boosting := false
var _last_rank_shown := 1
var _final_rank := 1
var _hint: Label
var _hint_t := 12.0
var _cp_label: Label
var _time_label: Label
var _pos_label: Label
var _msg_label: Label
var _msg_t := 0.0
var _msg_fade := false


func _ready() -> void:
	_build_environment()
	_build_moon()
	_build_city()
	_build_audio()
	_build_car()
	_build_camera()
	_build_hud()
	_build_traffic()
	_build_rivals()
	_build_effects()
	_build_peds()
	_build_gantry_labels()
	if start_s_override >= 0.0:
		reset_race_at(start_s_override, true)
		_clear_msg()
	else:
		reset_race()
	print("phase 2 ready — Godot ", Engine.get_version_info().string)


func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.012, 0.022, 0.05)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.28, 0.36, 0.52)
	env.ambient_light_energy = 0.78
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.1
	env.glow_enabled = true
	env.glow_intensity = 0.9
	env.glow_bloom = 0.14
	env.glow_hdr_threshold = 0.9
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	env.fog_enabled = true
	env.fog_light_color = Color(0.065, 0.085, 0.14)
	env.fog_light_energy = 0.65
	env.fog_density = 0.0022
	env.fog_sky_affect = 1.0
	# depth fog + glow carry the night haze; volumetric froxel fog was ~2.5 ms/frame for little gain here
	env.volumetric_fog_enabled = false
	env.ssr_enabled = true
	env.ssr_max_steps = 24
	env.ssr_fade_in = 0.15
	env.ssr_fade_out = 2.0
	env.ssr_depth_tolerance = 0.3
	# painted night-street panorama: reflections on glossy paint/glass/chrome (web makeEnvTex equivalent)
	var sky := Sky.new()
	var sky_mat := PanoramaSkyMaterial.new()
	sky_mat.panorama = JRUtil.make_night_env_tex()
	sky_mat.filter = true
	if "energy_multiplier" in sky_mat:
		sky_mat.set("energy_multiplier", 2.4)
	sky.sky_material = sky_mat
	env.sky = sky
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	add_child(world_env)


func _build_moon() -> void:
	var moon := DirectionalLight3D.new()
	moon.name = "Moon"
	moon.light_color = Color(0.5, 0.66, 1.0)
	moon.light_energy = 0.55
	moon.rotation_degrees = Vector3(-46.0, 35.0, 0.0)
	moon.shadow_enabled = true
	moon.directional_shadow_max_distance = 70.0
	add_child(moon)


func _build_audio() -> void:
	var an = Node.new()
	an.set_script(load("res://scripts/audio.gd"))
	add_child(an)
	audio = an


func _build_city() -> void:
	route = Route.load_map(MAP_ID)
	var world_node = Node3D.new()
	world_node.name = "CityWorld"
	world_node.set_script(load("res://scripts/city_world.gd"))
	world_node.route = route
	add_child(world_node)
	world = world_node


func _build_car() -> void:
	var car_node = RigidBody3D.new()
	car_node.name = "Car"
	car_node.set_script(load("res://scripts/car.gd"))
	add_child(car_node)
	car = car_node
	car.route = route
	car.reset_on_route(START_S, START_D)
	world.target = car
	car.shift_cut.connect(func(up: bool) -> void: audio.shift_cut(up))
	car.shift_engaged.connect(func(up: bool, gear: int) -> void: audio.shift_engage(up, gear))
	car.landed.connect(func(impact: float) -> void: audio.land(impact))
	car.scraped.connect(func(speed: float) -> void: audio.scrape(speed))


func _build_camera() -> void:
	var cam = Camera3D.new()
	cam.set_script(load("res://scripts/chase_camera.gd"))
	add_child(cam)
	cam.target = car
	camera = cam
	camera.snap()


func _build_traffic() -> void:
	var tn = Node3D.new()
	tn.name = "Traffic"
	tn.set_script(load("res://scripts/traffic.gd"))
	tn.route = route
	add_child(tn)
	traffic = tn
	traffic.player = car


func _build_rivals() -> void:
	var rn = Node3D.new()
	rn.name = "Rivals"
	rn.set_script(load("res://scripts/rivals.gd"))
	add_child(rn)
	rivals = rn
	rivals.setup(route, traffic, car)
	if minimap != null:
		minimap.rivals = rivals


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "HUD"
	add_child(layer)

	var speedo := Control.new()
	speedo.name = "Speedo"
	speedo.set_script(load("res://scripts/hud_speedo.gd"))
	layer.add_child(speedo)
	speedo.car = car
	hud = speedo

	var mapc := Control.new()
	mapc.name = "Minimap"
	mapc.set_script(load("res://scripts/hud_minimap.gd"))
	layer.add_child(mapc)
	minimap = mapc
	minimap.route = route
	minimap.car = car

	var font := SystemFont.new()
	font.font_names = PackedStringArray(["DIN Condensed", "Arial Narrow", "Impact", "Helvetica Neue"])
	font.font_weight = 700

	_cp_label = Label.new()
	_cp_label.name = "CheckpointLabel"
	_cp_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_cp_label.offset_top = 14.0
	_cp_label.offset_bottom = 52.0
	_cp_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_cp_label.add_theme_font_override("font", font)
	_cp_label.add_theme_font_size_override("font_size", 26)
	_cp_label.add_theme_color_override("font_color", HUD_CP_COLOR)
	_cp_label.add_theme_color_override("font_outline_color", Color(0.02, 0.04, 0.07, 0.9))
	_cp_label.add_theme_constant_override("outline_size", 8)
	_cp_label.text = "CHECKPOINT 0 / 8"
	layer.add_child(_cp_label)

	_time_label = Label.new()
	_time_label.name = "TimeLabel"
	_time_label.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_time_label.offset_left = -280.0
	_time_label.offset_top = 12.0
	_time_label.offset_right = -22.0
	_time_label.offset_bottom = 56.0
	_time_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_time_label.add_theme_font_override("font", font)
	_time_label.add_theme_font_size_override("font_size", 30)
	_time_label.add_theme_color_override("font_color", HUD_CP_COLOR)
	_time_label.add_theme_color_override("font_outline_color", Color(0.02, 0.04, 0.07, 0.9))
	_time_label.add_theme_constant_override("outline_size", 8)
	_time_label.text = "00:00.00"
	layer.add_child(_time_label)

	_pos_label = Label.new()
	_pos_label.name = "PositionLabel"
	_pos_label.position = Vector2(18.0, 62.0)
	_pos_label.add_theme_font_override("font", font)
	_pos_label.add_theme_font_size_override("font_size", 26)
	_pos_label.add_theme_color_override("font_color", HUD_GOLD)
	_pos_label.add_theme_color_override("font_outline_color", Color(0.02, 0.04, 0.07, 0.92))
	_pos_label.add_theme_constant_override("outline_size", 8)
	_pos_label.text = "POS 1 / 8"
	layer.add_child(_pos_label)

	_msg_label = Label.new()
	_msg_label.name = "MessageLabel"
	_msg_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_msg_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_msg_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_msg_label.add_theme_font_override("font", font)
	_msg_label.add_theme_font_size_override("font_size", 78)
	_msg_label.add_theme_color_override("font_color", Color.WHITE)
	_msg_label.add_theme_color_override("font_outline_color", Color(0.01, 0.02, 0.05, 0.92))
	_msg_label.add_theme_constant_override("outline_size", 18)
	_msg_label.text = ""
	layer.add_child(_msg_label)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.position = Vector2(18.0, 14.0)
	_hint.add_theme_font_size_override("font_size", 16)
	_hint.add_theme_color_override("font_color", Color(0.82, 0.94, 1.0, 0.85))
	_hint.add_theme_color_override("font_outline_color", Color(0.02, 0.04, 0.07, 0.9))
	_hint.add_theme_constant_override("outline_size", 6)
	_hint.text = "LAHORE RUSH v2 — Gulberg → DHA Rahbar\nWASD / arrows drive · SHIFT nitro · C handbrake · SPACE jump · R restart"
	layer.add_child(_hint)


func _build_effects() -> void:
	var en = Node3D.new()
	en.set_script(load("res://scripts/effects.gd"))
	add_child(en)
	effects = en
	traffic.player_hit.connect(_on_player_hit)
	rivals.player_hit.connect(_on_player_hit)


func _build_peds() -> void:
	var pn = Node3D.new()
	pn.set_script(load("res://scripts/peds.gd"))
	pn.route = route
	add_child(pn)
	peds = pn
	traffic.peds = peds
	peds.ped_hit.connect(_on_ped_hit)


func _on_ped_hit(world_pos: Vector3, by_player: bool) -> void:
	if effects != null:
		effects.smoke_puff(world_pos, 6)
	if audio != null:
		var dist: float = world_pos.distance_to(car.global_position)
		if by_player:
			audio.ped_hit(1.0, absf(car.v_f))
		elif dist < 44.0:
			audio.ped_hit(pow(1.0 - dist / 44.0, 1.4), 20.0)
	if by_player:
		car.cam_shake = maxf(car.cam_shake, 0.15)
		if race_state == "race" and _msg_t <= 0.6:
			_show_msg("OOPS!  PEDESTRIAN", 1.3, Color(0.95, 0.95, 1.0))


func _on_player_hit(world_pos: Vector3, power: float, dir: Vector3) -> void:
	if effects == null:
		return
	effects.spark_burst(world_pos, clampi(int(round(power * 1.6)), 4, 40), dir)
	if power > 4.5:
		effects.debris_burst(world_pos, dir * power, clampi(int(round(power * 1.0)), 6, 28), randi() % 4)
	if power > 2.5:
		effects.smoke_puff(world_pos, clampi(int(round(power * 0.6)), 4, 16))
	if audio != null:
		audio.crash(clampf(power / 18.0, 0.3, 1.3))


func _build_gantry_labels() -> void:
	var posts: Array = world.gantry_posts()
	for i in posts.size():
		var info: Dictionary = posts[i]
		var lbl := Label3D.new()
		lbl.name = "GantryLabel%d" % i
		lbl.text = "FINISH" if i == Route.NCP - 1 else "CHECKPOINT %d / %d" % [i + 1, Route.NCP]
		lbl.font_size = 120
		lbl.pixel_size = 0.0125
		lbl.outline_size = 26
		lbl.modulate = Color(1.9, 1.45, 0.36) if i < Route.NCP - 1 else Color(2.1, 1.65, 0.45)
		lbl.outline_modulate = Color(0.05, 0.04, 0.02)
		lbl.shaded = false
		lbl.double_sided = false
		lbl.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		var A: float = info.yaw
		var T := Vector3(sin(A), 0.0, cos(A))
		var N := Vector3(cos(A), 0.0, -sin(A))
		# Label3D faces +Z: point +Z back along the road (-T) so approaching cars read it
		lbl.transform = Transform3D(Basis(-N, Vector3.UP, -T), info.pos + Vector3(0.0, 0.15, 0.0))
		world.add_child(lbl)


# ============================================================ race flow

func reset_race() -> void:
	reset_race_at(START_S, false)


func reset_race_at(s: float, racing_now: bool) -> void:
	car.route = route
	car.reset_on_route(s, START_D)
	fuel = 100.0
	_steer = 0.0
	_jump_cool = 0.0
	camera.snap()
	hud.fuel = fuel
	var sd := seed_override if seed_override >= 0 else -1
	traffic.spawn(sd)
	rivals.reset_grid()
	if peds != null:
		peds.reset()
	_rank = 1
	_final_rank = 1
	_last_rank_shown = 1
	race_time = 0.0
	finish_time = 0.0
	_place_next = 0
	# starting further down the route (debug/capture): sync checkpoint counter
	cp = 0
	for c in route.checkpoints:
		if s >= float(c):
			cp += 1
	_last_count = -1
	if racing_now:
		race_state = "race"
		count_t = 0.0
		_clear_msg()
	else:
		race_state = "countdown"
		count_t = COUNTDOWN_TIME


## Used by tests / the capture tool: skip the 3-2-1 countdown and race immediately.
func skip_countdown() -> void:
	if race_state == "countdown":
		race_state = "race"
		count_t = 0.0
		_clear_msg()


func _fmt_time(t: float) -> String:
	var m := int(t) / 60
	var s := t - float(m * 60)
	return "%02d:%05.2f" % [m, s]


func _clear_msg() -> void:
	_msg_t = 0.0
	_msg_label.text = ""
	_msg_label.modulate = Color(1, 1, 1, 1)


func _show_msg(text: String, dur: float, color: Color) -> void:
	_msg_label.text = text
	_msg_label.add_theme_color_override("font_color", color)
	_msg_label.modulate = Color(1, 1, 1, 1)
	_msg_t = dur
	_msg_fade = dur > 0.0


func _physics_process(delta: float) -> void:
	if Input.is_action_just_pressed("restart"):
		reset_race()
	elif race_state == "finished" and Input.is_action_just_pressed("start"):
		reset_race()

	# ---- state machine
	if race_state == "countdown":
		count_t -= delta
		var num := ceili(count_t)
		if num != _last_count and num >= 1 and num <= 3:
			_last_count = num
			_show_msg(str(num), 0.9, Color(1, 1, 1))
			if audio != null:
				audio.countdown(num)
		if count_t <= 0.0:
			race_state = "race"
			race_time = 0.0
			_last_count = -1
			_show_msg("GO!", 0.9, Color(0.55, 0.95, 1.0))
			if audio != null:
				audio.go()
	elif race_state == "race":
		race_time += delta
		while cp < Route.NCP and car.road_s >= float(route.checkpoints[cp]):
			cp += 1
			if cp < Route.NCP:
				_show_msg("CHECKPOINT %d / %d\n%s" % [cp, Route.NCP, _fmt_time(race_time)], 1.5, HUD_GOLD)
				if audio != null:
					audio.chime()
		if _place_next < route.places.size() and car.road_s >= float(route.places[_place_next][0]):
			if _msg_t <= 0.0:
				var pl: Array = route.places[_place_next]
				_show_msg("%s — %s" % [pl[1], pl[2]], 2.2, Color(0.72, 0.9, 1.0))
			_place_next += 1
		if cp >= Route.NCP:
			_final_rank = rivals.player_rank(car.road_s, 0.0, false)
			race_state = "finished"
			finish_time = race_time
			_show_msg("FINISH!\n%s   ·   POS %d / 8\nENTER / R — RACE AGAIN" % [_fmt_time(finish_time), _final_rank], -1.0, HUD_GOLD)
			if audio != null:
				audio.finish()

	# ---- inputs (locked during countdown; auto-brake after the finish)
	var live := race_state == "race"
	var thr := 1.0 if (live and Input.is_action_pressed("accelerate") and not Input.is_action_just_pressed("restart")) else 0.0
	var brk := 0.0
	if race_state == "finished":
		brk = 0.8 if car.v_f > 0.6 else 0.0
	elif live and Input.is_action_pressed("brake"):
		brk = 1.0
	var steer_in := 0.0
	if live:
		steer_in = (1.0 if Input.is_action_pressed("steer_right") else 0.0) - (1.0 if Input.is_action_pressed("steer_left") else 0.0)
	var hb := race_state == "countdown" or (live and Input.is_action_pressed("handbrake"))
	var want_nitro := live and Input.is_action_pressed("nitro")

	_steer = JRUtil.damp(_steer, steer_in, 12.0, delta)
	_jump_cool = maxf(0.0, _jump_cool - delta)
	var boosting: bool = want_nitro and fuel > 0.6 and car.v_f > 4.0 and thr > 0.0 and brk <= 0.0

	if live and Input.is_action_just_pressed("jump") and car.grounded and _jump_cool <= 0.0:
		car.jump(JUMP_V)
		_jump_cool = JUMP_COOL
		if audio != null:
			audio.jump()
	if Input.is_action_just_pressed("mute") and audio != null:
		audio.toggle_mute()
	if boosting and not _was_boosting and audio != null:
		audio.nitro_on()
	_was_boosting = boosting

	if thr > 0.0:
		fuel = maxf(0.0, fuel - (0.12 + thr * 0.26 + (5.2 if boosting else 0.0)) * delta)

	# car one-tick events -> dust / sparks
	if car.land_event > 0.0:
		if effects != null:
			effects.smoke_puff(Vector3(car.global_position.x, car.road_y + 0.25, car.global_position.z), clampi(6 + int(car.land_event), 6, 16))
		car.land_event = 0.0
	if car.scrape_event > 0.0:
		if effects != null:
			effects.spark_burst(Vector3(car.global_position.x, car.road_y + 0.4, car.global_position.z), clampi(int(car.scrape_event * 1.2), 4, 18), Vector3(0, 0.6, 0))
		car.scrape_event = 0.0

	car.in_throttle = thr
	car.in_brake = brk
	car.in_steer = _steer
	car.in_handbrake = hb
	car.in_boost = boosting

	hud.fuel = fuel
	hud.boosting = boosting


func _process(delta: float) -> void:
	# AI rivals + pedestrians run at render rate, before HUD readouts
	if peds != null and peds.active:
		peds.tick(delta, car, rivals, race_state)
	if rivals != null and rivals.active:
		rivals.tick(delta, race_state, race_time, car)
		if race_state == "finished":
			_rank = _final_rank
		elif race_state == "race":
			_rank = rivals.player_rank(car.road_s, 0.0, false)
		elif race_state == "countdown":
			_rank = 8
	# centre message fade (dur < 0 = persistent)
	if _msg_t > 0.0:
		_msg_t -= delta
		if _msg_t <= 0.0:
			if _msg_fade:
				_msg_label.text = ""
		elif _msg_t < 0.3 and _msg_fade:
			_msg_label.modulate = Color(1, 1, 1, _msg_t / 0.3)

	# audio: V8 banks, rival bank, ambience layers
	if audio != null and car != null:
		audio.update(delta, car, Input.is_action_pressed("accelerate") if race_state == "race" else 0.0, car.in_boost, rivals, race_state)

	# rear-tyre drift smoke
	if effects != null and car != null:
		var drifting: bool = car.grounded and absf(car.v_f) > 6.0 and ((car.in_handbrake and absf(car.v_f) > 5.0) or absf(car.v_lat_left) > 3.2)
		var rear_pos: Vector3 = car.get_global_transform_interpolated() * Vector3(0.0, -0.15, 1.5)
		effects.set_drift_smoke(drifting, rear_pos)

	# HUD readouts
	_cp_label.text = "CHECKPOINT %d / %d" % [cp, Route.NCP]
	_pos_label.text = "POS %d / %d" % [_rank, Route.NCP]
	if minimap != null:
		minimap.cp = cp
		minimap.race_state = race_state
	var shown_time := finish_time if race_state == "finished" else race_time
	_time_label.text = _fmt_time(shown_time)

	# fade the controls hint after a few seconds
	if _hint_t > 0.0:
		_hint_t -= delta
		if _hint_t < 2.0:
			_hint.modulate.a = clampf(_hint_t / 2.0, 0.0, 1.0)
			if _hint_t <= 0.0:
				_hint.visible = false
