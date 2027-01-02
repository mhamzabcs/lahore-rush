extends Node3D
## Lahore Rush v2 — main scene: real Gulberg -> DHA Rahbar route, procedural night city, rush-hour
## traffic, AI rivals, pedestrians, effects/dents, audio and the full race flow ported from the web
## build: title screen -> countdown -> race (checkpoints, scoring, combo, callouts) -> FINISHED ->
## result card; pause (P), restart (R), mute (M).

static var selected_map := "rahbar" # title map picker (persists across scene reloads)
static var start_pending := false # set when the title selection differs from the loaded map: reload + start
static var _kept_net: Node = null # the room's connection, carried over the reload that loads its map

const START_S := 18.0 # gridSlot(0): P8, back of the grid
const START_D := 2.3
const JUMP_V := 8.2
const JUMP_COOL := 0.32
const COUNTDOWN_TIME := 3.0

var route: Route
var car # RigidBody3D with scripts/car.gd
var world # Node3D with scripts/city_world.gd
var camera # Camera3D with scripts/chase_camera.gd
var hud # Control with scripts/hud_panels.gd
var overlays # Control with scripts/hud_overlays.gd
var traffic # Node3D with scripts/traffic.gd
var rivals # Node3D with scripts/rivals.gd
var effects # Node3D with scripts/effects.gd
var splash # Node3D with scripts/splash.gd (puddles)
var peds # Node3D with scripts/peds.gd
var audio # Node with scripts/audio.gd
var net # Node with scripts/net.gd (online rooms over ../server.js)
var wind_fx # MeshInstance3D with scripts/wind_fx.gd (slipstream ribbons on the car)
var skids # Node3D with scripts/skids.gd (tyre marks)
var speed_fx # Control with scripts/hud_fx.gd (screen-space speed streaks / nitro burst)
const SKY_ZENITH := Vector3(0.034, 0.030, 0.046) # linear colours shared by sky, fog and facade haze
const SKY_HORIZON := Vector3(0.105, 0.066, 0.058)
const SKY_GLOW := Vector3(0.36, 0.205, 0.130)
const SKY_GLOW_HEIGHT := 0.30
const MOON_ANGLES := Vector3(-46.0, 35.0, 0.0)
var _sky_time := 0.0
var _flash_at := 20.0
var _reduce_motion := false # set in _ready
var screen_fx: ColorRect # vignette + film grain, drawn below every HUD layer
var fuel := 100.0
var start_s_override := -1.0 # capture/debug: spawn further down the route (underpass 1063, flyover 5460)
var seed_override := -1

# race flow / state
var race_state := "title" # title | countdown | race | finished | result
var paused := false
var count_t := 0.0
var race_time := 0.0
var go_at := -1.0 # online: when the race began or begins (seconds, Time.get_ticks), the same moment for everyone
var finish_time := 0.0
var finish_t := 0.0
var place_next := 0
var rank := 8
var last_rank := 8
var ahead: Variant = null
var behind: Variant = null
var finish_rank := 1
var overtaken_call_t := -9.0
var hint_t := 11.0
var msg_lock := false
var wrong_way_t := 0.0
var wrong_way_shown := false

# scoring (web P.* stats)
var score := 0
var combo := 0
var comboT := 0.0
var near_misses := 0
var hops := 0
var peds_count := 0
var overtakes := 0
var drifts_banked := 0
var crashes := 0
var top_speed := 0.0
var drift_active := false
var drift_pts := 0.0
var drift_time := 0.0
var hit_cool := 0.0
var hit_pow := 0.0
var best_time := 0.0
var bests := {} # map id -> best time, for the map picker
var new_best := false

# overlay message (web #overlay-msg / showMsg)
var msg_active := false
var msg_text := ""
var msg_kind := "normal" # normal | go | warn | small
var msg_dur := 0.0
var msg_age := 0.0

# callouts (web #callouts)
var callouts: Array = [] # {text, sub, kind, big, age}
var _callout_last: Dictionary = {}
var _now := 0.0

var _long := 1.0 # web LONG = min(1, 3400 / L): fuel burn/refuel scale on long routes
const RENDER_PIXELS: Array[float] = [1920.0 * 1200.0, 1600.0 * 1000.0, 1440.0 * 900.0, 1280.0 * 720.0]
# the browser renderer is lighter on the GPU: an M1 Pro drives as fast at full Retina size as at
# 1440 x 900 (the CPU is the limit there), so start sharp and step down only if frames come late
const WEB_RENDER_PIXELS: Array[float] = [2880.0 * 1620.0, 1920.0 * 1200.0, 1440.0 * 900.0, 1280.0 * 720.0]
var _web := OS.has_feature("web")
var _render_pixels := WEB_RENDER_PIXELS if _web else RENDER_PIXELS
var _render_step := 0 if _web else 2 # step 2 holds 60 fps full screen on an M1 Pro
var _gpu_ms := 0.0
var _gpu_wait := 4.0 # let shaders and buffers settle before judging
var _jump_cool := 0.0
var _air_hops := 0 # vehicles cleared in this jump
var _was_boosting := false
var _last_count := -1
# slipstream / speed FX state (web P.draft / slipBurst / lineBurst / rush)
var draft := 0.0
const WARN_TIME := 1.9 # a car this many seconds from meeting us hoots
var draft_cool := 0.0
var in_tow := false
var slip_burst := 0.0
var line_burst := 0.0
var rush := 0.0


func _ready() -> void:
	# Godot answers -1 (unknown) in browsers, so ask the browser. Not in the variable's initializer: with
	# the JavaScript call there, web exports skipped the title screen and started racing
	_reduce_motion = DisplayServer.accessibility_should_reduce_animation() == 1
	if _web:
		_reduce_motion = bool(JavaScriptBridge.eval("matchMedia('(prefers-reduced-motion: reduce)').matches", true))
	var root_vp := get_tree().root
	if not root_vp.size_changed.is_connected(_on_viewport_size_changed):
		root_vp.size_changed.connect(_on_viewport_size_changed)
	_apply_render_scale()
	route = Route.load_map(selected_map)
	load("res://scripts/race_car.gd").clean = route.plains
	_build_environment()
	_build_moon()
	_build_city()
	_build_audio()
	_build_net()
	_build_car()
	_build_camera()
	_build_hud()
	_build_screen_fx()
	_build_traffic()
	_build_rivals()
	_build_effects()
	_build_peds()
	_build_gantry_labels()
	_long = minf(1.0, 3400.0 / route.L)
	_load_best()
	var auto_start := start_pending
	start_pending = false
	if start_s_override >= 0.0:
		reset_world(start_s_override)
		place_next = 0
		for pl in route.places:
			if start_s_override >= float(pl[0]):
				place_next += 1
		race_state = "race"
		count_t = 0.0
		_clear_msg()
	else:
		reset_world(START_S)
		race_state = "title"
		camera.title_mode = true
		if auto_start:
			start_race()
		elif net.loading:
			net.map_loaded()
	if RenderingServer.get_current_rendering_method() == "gl_compatibility":
		_steady_lights()
		_warm_shaders()
	print("Lahore Rush v2 ready — ", route.name, " (", MAP_NAME(), ") — Godot ", Engine.get_version_info().string)


# ============================================================ browser renderer: no shader compiles mid-race

## The Compatibility renderer compiles a material again for each mix of light types touching an object
## (none / omni / spot / both), a 30-300 ms freeze each time. One black light of each type over the
## whole map keeps the mix constant.
func _steady_lights() -> void:
	var omni := OmniLight3D.new()
	omni.omni_range = 20000.0
	var spot := SpotLight3D.new()
	spot.spot_range = 40000.0
	spot.spot_angle = 80.0
	spot.position.y = 15000.0
	spot.rotation_degrees.x = -90.0
	for l: Light3D in [omni, spot]:
		l.name = "Steady" + l.get_class()
		l.light_color = Color.BLACK
		l.light_specular = 0.0
		add_child(l)


## Draws every object in the city once, hidden ones too, so all shaders compile while loading.
func _warm_shaders() -> void:
	await RenderingServer.frame_pre_draw
	var shown: Array[Node3D] = []
	var margins := {}
	var idle: Array[GPUParticles3D] = []
	for n: Node3D in find_children("*", "Node3D", true, false):
		if n is Light3D:
			continue
		if not n.visible:
			n.visible = true
			shown.append(n)
		if n is GeometryInstance3D:
			margins[n] = n.extra_cull_margin
			n.extra_cull_margin = 16384.0
		if n is GPUParticles3D and not n.emitting:
			idle.append(n)
	# splashes, sparks, smoke: these compile only once they emit, and start a frame after they are first seen
	for i in 4:
		for n in idle:
			n.emitting = true # again each frame, as splash.gd turns its own off
		await RenderingServer.frame_post_draw
		if i < 3:
			await RenderingServer.frame_pre_draw
	for n in idle:
		n.emitting = false
	for n in shown:
		n.visible = false
	for n in margins:
		n.extra_cull_margin = margins[n]


func MAP_NAME() -> String:
	return selected_map


# ============================================================ render scale (full-res HUD, 3D budget)

func _on_viewport_size_changed() -> void:
	_apply_render_scale()


## The 3D view renders a fixed number of pixels at any window size; HUD and text stay at full
## resolution. RENDER_PIXELS is the quality ladder: if the GPU cannot keep up (battery, heat, slower
## Mac) the view drops one step, and it climbs back only outside a race, where a hitch is harmless.
func _apply_render_scale() -> void:
	var vp := get_viewport()
	var sz := vp.get_visible_rect().size
	if sz.x <= 0.0 or sz.y <= 0.0:
		return
	# FSR 1 keeps edges clean at this scale for about 0.5 ms; no temporal mode, so no added delay
	var fsr := RenderingServer.get_current_rendering_method() == "forward_plus"
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if fsr else Viewport.SCALING_3D_MODE_BILINEAR
	vp.fsr_sharpness = 0.6
	vp.msaa_3d = Viewport.MSAA_2X if _web or _render_step == _render_pixels.size() - 1 else Viewport.MSAA_4X
	vp.scaling_3d_scale = clampf(sqrt(_render_pixels[_render_step] / (sz.x * sz.y)), 0.25, 1.0)
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)


func _watch_gpu(delta: float) -> void:
	var ms := RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid())
	if world != null and world._refl_vp != null:
		ms += RenderingServer.viewport_get_measured_render_time_gpu(world._refl_vp.get_viewport_rid())
	if _web:
		# browsers report no GPU time: go by the share of late frames (under about 36 fps). Every frame
		# counts the same, so one long hitch cannot lower the quality. 13 is in the "leave it" range,
		# so the view never climbs back and forth.
		_gpu_ms = lerpf(_gpu_ms, 20.0 if delta > 0.028 else 13.0, 0.02)
	else:
		_gpu_ms = lerpf(_gpu_ms, ms, 1.0 - exp(-delta * 1.5))
	_gpu_wait -= delta
	if _gpu_wait > 0.0 or not _web and get_viewport().scaling_3d_scale >= 1.0 and _render_step == 0:
		return
	var step := _render_step
	# the packed starting grid is the heaviest view of a race and lasts seconds: do not judge by it
	if _gpu_ms > 15.2 and (race_time > 8.0 if race_state == "race" else _web):
		step = mini(step + 1, _render_pixels.size() - 1)
	elif _gpu_ms < 11.0 and race_state != "race":
		step = maxi(step - 1, 0)
	if step != _render_step:
		_render_step = step
		_gpu_wait = 3.0
		_apply_render_scale()


# ============================================================ scene assembly

func _build_environment() -> void:
	if route.plains:
		add_child(load("res://scripts/plains_world.gd").make_environment(_make_cloud_tex()))
		return
	var env := Environment.new()
	var forward_plus := RenderingServer.get_current_rendering_method() == "forward_plus"
	# Monsoon sky; its static cubemap pass is also the ambient light: cool from the cloud above,
	# warm from the city around, darker from the road below, so shapes read away from the neon.
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.0
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.03
	env.glow_enabled = true
	env.glow_intensity = 0.92
	env.glow_bloom = 0.0
	env.glow_hdr_threshold = 1.0
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	env.fog_enabled = true
	if forward_plus:
		# Depth fog: clear foreground to ~70 m, soft peach-grey cover by ~420 m, matched to
		# the sky horizon glow so far skyline blends into the sky instead of orange cut-outs.
		env.fog_mode = Environment.FOG_MODE_DEPTH
		env.fog_depth_begin = 68.0
		env.fog_depth_end = 350.0
		env.fog_depth_curve = 1.05
		env.fog_density = 1.0
		env.fog_light_color = Color(SKY_GLOW.x, SKY_GLOW.y, SKY_GLOW.z).linear_to_srgb()
		env.fog_light_energy = 1.0
		env.fog_sky_affect = 0.0 # sky shader carries the matching horizon glow
		env.volumetric_fog_enabled = true
		env.volumetric_fog_density = 0.0085
		env.volumetric_fog_length = 120.0
		env.volumetric_fog_anisotropy = 0.45
		env.volumetric_fog_ambient_inject = 0.0
		env.volumetric_fog_sky_affect = 0.05
		env.volumetric_fog_albedo = Color(0.88, 0.84, 0.86)
		env.volumetric_fog_emission = Color(0.05, 0.045, 0.08)
		env.volumetric_fog_emission_energy = 0.12
	else:
		# Compatibility (Web): no volumetric fog, keep the original depth haze as fallback.
		env.fog_light_color = Color(0.42, 0.31, 0.27) # same family as the cloud glow
		env.fog_light_energy = 0.6
		env.fog_density = 0.0022
		env.fog_sky_affect = 0.0 # keep the fog from tinting the sky
		env.volumetric_fog_enabled = false
	# subtle finishing grade: contrast and a little saturation, applied inside the tonemap pass
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.05
	env.adjustment_saturation = 1.08
	env.adjustment_brightness = 1.0
	# SSR duplicates the planar wet-road mirror and costs ~0.7 ms; the sky panorama still lights paint/glass
	env.ssr_enabled = false
	var sky := Sky.new()
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = load("res://shaders/night_sky.gdshader")
	sky_mat.set_shader_parameter("panorama", JRUtil.make_night_env_tex())
	sky_mat.set_shader_parameter("cloud_tex", _make_cloud_tex())
	sky_mat.set_shader_parameter("zenith_color", SKY_ZENITH)
	sky_mat.set_shader_parameter("horizon_color", SKY_HORIZON)
	sky_mat.set_shader_parameter("glow_color", SKY_GLOW)
	sky_mat.set_shader_parameter("glow_height", SKY_GLOW_HEIGHT)
	sky_mat.set_shader_parameter("moon_dir", Basis.from_euler(MOON_ANGLES * (PI / 180.0)).z)
	sky.sky_material = sky_mat
	# QUALITY rebuilds the whole reflection map every frame here (moving clouds), about 10 ms
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	env.sky = sky
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	add_child(world_env)


func _make_cloud_tex() -> ImageTexture:
	var n := FastNoiseLite.new()
	n.seed = 1947
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = 0.012
	n.fractal_octaves = 5
	n.fractal_gain = 0.55
	var img := n.get_seamless_image(256, 256)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## Clouds drift slowly; every 25 to 60 s a storm far away flickers inside them for half a second.
func _update_sky(delta: float) -> void:
	if _reduce_motion:
		return
	_sky_time += delta
	RenderingServer.global_shader_parameter_set("cloud_time", _sky_time)
	world.lamp_time = _sky_time
	var since := _sky_time - _flash_at
	if since > 0.7:
		_flash_at = _sky_time + randf_range(25.0, 60.0)
	if since > 0.0:
		var k := maxf(exp(-since * 9.0), 0.7 * exp(-absf(since - 0.28) * 14.0))
		RenderingServer.global_shader_parameter_set("cloud_flash", k if since <= 0.7 else 0.0)


func _build_moon() -> void:
	if route.plains:
		add_child(load("res://scripts/plains_world.gd").make_sun())
		return
	var moon := DirectionalLight3D.new()
	moon.name = "Moon"
	# soft cool key through the cloud; an overcast sky casts no sharp shadows (saves about 1.5 ms)
	moon.light_color = Color(0.62, 0.70, 0.95)
	moon.light_energy = 0.42
	moon.rotation_degrees = MOON_ANGLES
	moon.light_angular_distance = 8.0
	moon.shadow_enabled = false
	moon.light_volumetric_fog_energy = 0.0 # keeps the street from flooding blue in fog
	add_child(moon)


func _build_audio() -> void:
	var an = Node.new()
	an.set_script(load("res://scripts/audio.gd"))
	add_child(an)
	audio = an
	audio.dry = route.plains


func _build_city() -> void:
	var world_node = Node3D.new()
	world_node.name = "CityWorld"
	world_node.set_script(load("res://scripts/plains_world.gd" if route.plains else "res://scripts/city_world.gd"))
	world_node.route = route
	var we := get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we != null:
		world_node.set("env_source", we.environment)
	add_child(world_node)
	world = world_node


func _build_net() -> void:
	net = _kept_net
	_kept_net = null
	if net == null:
		net = Node.new()
		net.set_script(load("res://scripts/net.gd"))
	net.main = self
	add_child(net)


static func grid_slot(i: int) -> Dictionary:
	var row := int(floor(float(i) / 2.0))
	return {"s": START_S + float(row) * 7.0, "d": START_D if (i % 2 == 0) else 5.7}


func total_racers() -> int:
	if online_active() and net.players.size() > 0:
		return maxi(2, rivals.net_racers.size() + 1)
	return 8


func online_active() -> bool:
	return net != null and net.racing


func map_display_name(map_id: String) -> String:
	if map_id == route.id:
		return route.name
	var rt := Route.load_map(map_id)
	return rt.name if rt != null else map_id


func _build_car() -> void:
	var car_node = RigidBody3D.new()
	car_node.name = "Car"
	car_node.set_script(load("res://scripts/car.gd"))
	add_child(car_node)
	car = car_node
	car.route = route
	car.reset_on_route(START_S, START_D)
	world.target = car
	if route.plains: # daylight: no headlight throw or tail-lamp wash on the road
		for n in ["Headlight", "HeadlightBeam", "TailPool", "BodyFill", "GroundBounce"]:
			car.get_node("Visual/" + n).visible = false
	car.shift_engaged.connect(func(up: bool, gear: int) -> void: audio.shift_engage(up, gear))
	car.landed.connect(func(impact: float) -> void: audio.land(impact))
	car.scraped.connect(func(speed: float) -> void: audio.scrape(speed))
	# slipstream wind ribbons ride on the car body (car-local space, forward = -Z)
	var wf := MeshInstance3D.new()
	wf.set_script(load("res://scripts/wind_fx.gd"))
	car.get_node("Visual").add_child(wf)
	wind_fx = wf
	# tyre-mark ring buffer (world space, behind the rear wheels)
	var sk = Node3D.new()
	sk.set_script(load("res://scripts/skids.gd"))
	add_child(sk)
	skids = sk
	if world != null:
		world.exclude_from_mirror(sk)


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


func _build_effects() -> void:
	var en = Node3D.new()
	en.set_script(load("res://scripts/effects.gd"))
	add_child(en)
	effects = en
	if not route.plains: # dry road, nothing to splash
		var spl := Node3D.new()
		spl.set_script(load("res://scripts/splash.gd"))
		spl.main = self
		add_child(spl)
		splash = spl
	traffic.player_hit.connect(_on_player_hit)
	rivals.player_hit.connect(_on_player_hit)
	rivals.net_bump.connect(_on_net_bump)
	traffic.player_traffic_hit.connect(_on_traffic_hit)


func _build_peds() -> void:
	var pn = Node3D.new()
	pn.set_script(load("res://scripts/peds.gd"))
	pn.route = route
	add_child(pn)
	peds = pn
	traffic.peds = peds
	world.peds = peds
	peds.ped_hit.connect(_on_ped_hit)


func _build_hud() -> void:
	# HUD layer (like web #hud z-index 10): speed streaks and signs on cars, then the panels
	var layer := CanvasLayer.new()
	layer.name = "HUD"
	layer.layer = 10
	add_child(layer)

	var sfx := Control.new()
	sfx.set_script(load("res://scripts/hud_fx.gd"))
	layer.add_child(sfx)
	speed_fx = sfx
	speed_fx.main = self

	var pan := Control.new()
	pan.set_script(load("res://scripts/hud_panels.gd"))
	layer.add_child(pan)
	hud = pan
	hud.main = self

	# overlay layer on top (z-index 20/30): title / result / pause cards + global key & click handling
	var olayer := CanvasLayer.new()
	olayer.name = "Overlays"
	olayer.layer = 20
	add_child(olayer)
	var ov := Control.new()
	ov.set_script(load("res://scripts/hud_overlays.gd"))
	olayer.add_child(ov)
	overlays = ov
	overlays.main = self


func _build_screen_fx() -> void:
	# Layer 5 sits above the 3D view and below every HUD layer (10/20).
	var layer := CanvasLayer.new()
	layer.name = "ScreenFX"
	layer.layer = 5
	add_child(layer)
	screen_fx = ColorRect.new()
	screen_fx.name = "VignetteGrain"
	screen_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/screen_fx.gdshader")
	if _reduce_motion:
		mat.set_shader_parameter("grain_amount", 0.0)
	if route.plains:
		mat.set_shader_parameter("vignette", 0.25)
	screen_fx.material = mat
	layer.add_child(screen_fx)
	screen_fx.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _build_gantry_labels() -> void:
	var posts: Array = world.gantry_posts()
	for i in posts.size():
		var info: Dictionary = posts[i]
		var lbl := Label3D.new()
		lbl.name = "GantryLabel%d" % i
		lbl.text = "FINISH"
		lbl.font_size = 120
		lbl.pixel_size = 0.0125
		lbl.outline_size = 26
		lbl.modulate = Color(2.1, 1.65, 0.45)
		lbl.outline_modulate = Color(0.05, 0.04, 0.02)
		lbl.shaded = false
		lbl.double_sided = false
		lbl.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		var A: float = info.yaw
		var T := Vector3(sin(A), 0.0, cos(A))
		var N := Vector3(cos(A), 0.0, -sin(A))
		lbl.transform = Transform3D(Basis(-N, Vector3.UP, -T), info.pos + Vector3(0.0, 1.45, 0.0))
		world.add_child(lbl)


# ============================================================ flow (title / countdown / race / result / pause)

func _begin_countdown() -> void:
	go_at = -1.0
	race_state = "countdown"
	count_t = COUNTDOWN_TIME
	_last_count = -1
	paused = false
	get_tree().paused = false
	if audio != null:
		audio.set_paused(false)
	camera.title_mode = false
	camera.snap()
	_clear_msg()
	hint_t = 7.0
	msg_lock = false
	callouts.clear()
	_callout_last.clear()


func start_race() -> void:
	if race_state != "title":
		return
	if _load_picked_map():
		return
	reset_world(START_S)
	_begin_countdown()


## The map cards only select; a map that is not the loaded one is loaded now, and its race starts.
func _load_picked_map() -> bool:
	if selected_map == route.id:
		return false
	start_pending = true
	if get_tree().current_scene == self:
		get_tree().reload_current_scene()
	return true


## The room races on a map we do not have loaded: reload the scene with it, keeping the connection.
func load_room_map(map_id: String) -> void:
	selected_map = map_id
	for i in 2: # let the lobby say so before the page stands still
		await get_tree().process_frame
	if net.loading and get_tree().current_scene == self: # did not leave in the meantime
		_kept_net = net
		remove_child(net)
		get_tree().reload_current_scene()


func restart_to_countdown() -> void:
	if race_state == "title":
		return
	if online_active():
		return # online races restart through the host's {t:'start'} broadcast
	reset_world(START_S)
	_begin_countdown()


## Enter / click on the result screen: solo races the picked map at once, online it is back to the room.
func result_primary_action() -> void:
	if online_active():
		net.back_to_room()
		return
	if not _load_picked_map():
		restart_to_countdown()


func can_pause() -> bool:
	if online_active():
		return false
	return race_state == "countdown" or race_state == "race" or race_state == "finished"


func toggle_pause() -> void:
	if online_active():
		return
	if not can_pause() and not paused:
		return
	paused = not paused
	get_tree().paused = paused
	if audio != null:
		audio.set_paused(paused)


## Pause menu "BACK TO MAP SELECTION": back to the title screen (same loaded map, picker shown).
func back_to_title() -> void:
	paused = false
	get_tree().paused = false
	if audio != null:
		audio.set_paused(false)
	reset_world(START_S)
	race_state = "title"
	camera.title_mode = true
	_clear_msg()
	callouts.clear()
	_callout_last.clear()
	if hud != null:
		hud.visible = false


func select_map(delta: int) -> void:
	var opts := Route.IDS
	var i := opts.find(selected_map)
	i = (i + delta + opts.size()) % opts.size()
	select_map_id(opts[i])


func select_map_id(map_id: String) -> void:
	# selection only (no reload / no lag): the overlay previews the selected route immediately;
	# start_race() loads it when the player actually starts
	selected_map = map_id


func reset_world(s: float, start_d: float = START_D, online_seed: int = -1, online: bool = false) -> void:
	car.route = route
	car.reset_on_route(s, start_d)
	fuel = 100.0
	_jump_cool = 0.0
	_was_boosting = false
	camera.title_mode = false
	camera.snap()
	var sd := online_seed if online else (seed_override if seed_override >= 0 else -1)
	traffic.spawn(sd)
	traffic.follow_host = online and net != null and net.guest()
	rivals.reset_grid()
	if peds != null:
		peds.reset()
	race_time = 0.0
	finish_time = 0.0
	finish_t = 0.0
	place_next = 0
	rank = 8
	last_rank = 8
	ahead = null
	behind = null
	finish_rank = 1
	overtaken_call_t = -9.0
	hint_t = 7.0
	msg_lock = false
	wrong_way_t = 0.0
	wrong_way_shown = false
	score = 0
	combo = 0
	comboT = 0.0
	near_misses = 0
	hops = 0
	peds_count = 0
	overtakes = 0
	drifts_banked = 0
	crashes = 0
	top_speed = 0.0
	drift_active = false
	drift_pts = 0.0
	drift_time = 0.0
	hit_cool = 0.0
	hit_pow = 0.0
	new_best = false
	draft = 0.0
	draft_cool = 0.0
	in_tow = false
	slip_burst = 0.0
	line_burst = 0.0
	rush = 0.0
	car.push = 0.0
	if wind_fx != null:
		wind_fx.reset()
	if skids != null:
		skids.clear()
	callouts.clear()
	_callout_last.clear()
	_clear_msg()
	paused = false
	get_tree().paused = false
	if audio != null:
		audio.set_paused(false)


# ============================================================ online race lifecycle (web net.startOnlineRace / leave)

## The relay said the room started (web startOnlineRace): humans are the grid, AI rivals parked,
## shared traffic seed so every client gets the same fleet.
func start_online_race(players: Array, seed_val: int, ago := 0.0) -> void:
	if net == null:
		return
	var go := Time.get_ticks_usec() / 1.0e6 + COUNTDOWN_TIME - ago
	net.racing = true
	net.in_lobby = false
	net.ui_open = false
	net.send_t = 0.0
	net.traffic_t = 0.0
	net.traffic_n = 0
	var my_slot := 0
	for i in players.size():
		if String(players[i].get("id", "")) == net.you:
			my_slot = i
			break
	rivals.start_online(players, net.you)
	var g := grid_slot(mini(my_slot, 7))
	reset_world(float(g.s), float(g.d), seed_val, true)
	# grid slot = order in the room's player list (host first)
	rank = my_slot + 1
	last_rank = my_slot + 1
	ahead = null
	behind = null
	var paint: int = net.racer_slot(net.you)
	car.set_livery(net.net_color(paint), 11 * (paint + 1))
	_begin_countdown()
	go_at = go


## Left the room / relay closed: back to the title diorama with the AI grid restored.
func on_net_leave(had_disconnect: bool) -> void:
	car.set_livery()
	traffic.follow_host = false
	reset_world(START_S)
	race_state = "title"
	camera.title_mode = true
	_clear_msg()
	callouts.clear()
	_callout_last.clear()
	if hud != null:
		hud.visible = false


func _on_net_bump(racer, dvx: float, dvz: float) -> void:
	if net != null and racer != null:
		net.send_bump(String(racer.net_id), dvx, dvz)


## Remote driver hit us (web net.onMsg 'bump'): take the impulse + shake + crash sound.
func net_apply_bump(id: String, x: float, z: float) -> void:
	if rivals == null:
		return
	var r = null
	for a in rivals.net_racers:
		if a.net_id == id:
			r = a
			break
	if r == null or r.bump_t > 0.0:
		return
	if car.touched(r, 0.5):
		return # our own game saw this contact and dealt with it
	r.bump_t = 0.3
	car.linear_velocity = Vector3(car.linear_velocity.x + x, car.linear_velocity.y, car.linear_velocity.z + z)
	if not car.touch(r, 2.0 * sqrt(x * x + z * z), true): # equal cars: each takes half the closing speed
		return
	car.cam_shake = maxf(car.cam_shake, 0.3)
	if audio != null:
		audio.crash(clampf(sqrt(x * x + z * z) / 12.0, 0.3, 1.0))


func _on_traffic_hit(e) -> void:
	if net != null:
		net.traffic_hit(e)


## Raw-speed wind strength: starts curling off the car at ~137 km/h, strong at ~216 km/h,
## and still growing up to 300.
static func speed_wind(v: float) -> float:
	return smoothstep(38.0, 60.0, absf(v)) + 0.6 * smoothstep(60.0, 83.0, absf(v))


## Used by tests / the capture tool: jump straight into racing (skips countdown).
func skip_countdown() -> void:
	if race_state == "title":
		start_race()
	if race_state == "countdown":
		race_state = "race"
		count_t = 0.0
		if go_at >= 0.0:
			go_at = Time.get_ticks_usec() / 1.0e6
		_clear_msg()


# ============================================================ formatting / storage / callouts / messages

func fmt_time(t: float) -> String:
	if t == null or not is_finite(t):
		return "--:--.--"
	var m := int(floor(t / 60.0))
	var s := int(floor(fposmod(t, 60.0)))
	var c := int(floor(fposmod(t * 100.0, 100.0)))
	return "%02d:%02d.%02d" % [m, s, c]


func ordinal(n: int) -> String:
	var v: int = n % 100
	if v >= 11 and v <= 13:
		return "%dTH" % n
	var suf := "TH"
	match n % 10:
		1: suf = "ST"
		2: suf = "ND"
		3: suf = "RD"
	return "%d%s" % [n, suf]


func _load_best() -> void:
	var cfg := ConfigFile.new()
	cfg.load("user://best.cfg")
	for map_id in Route.IDS:
		bests[map_id] = float(cfg.get_value("best", map_id, 0.0))
	best_time = bests[route.id]


func _save_best(v: float) -> void:
	bests[route.id] = v
	if get_tree().get_script() != null:
		return # run by a test or a capture tool (--script): not a time the player drove
	var cfg := ConfigFile.new()
	cfg.load("user://best.cfg")
	cfg.set_value("best", route.id, v)
	cfg.save("user://best.cfg")


func _show_msg(text: String, kind: String = "normal", dur: float = 1.0) -> void:
	msg_text = text
	msg_kind = kind
	msg_dur = dur
	msg_age = 0.0
	msg_active = true


func _clear_msg() -> void:
	msg_active = false
	msg_text = ""
	msg_dur = 0.0
	msg_age = 0.0


## `kind` "tag": just earned, shown by the speedometer, with 1-3 `stars` for a close call. "place": a
## street reached. "rank": no sign of its own, the shield turns over.
func add_callout(text: String, sub: String = "", kind: String = "", stars := 0) -> void:
	if kind != "tag" and _callout_last.has(text) and _now - float(_callout_last[text]) < 1.1:
		return
	_callout_last[text] = _now
	callouts.append({"text": text, "sub": sub, "kind": kind, "stars": stars, "age": 0.0})
	while callouts.size() > 3:
		callouts.pop_front()


# ============================================================ events (collisions, ped hits)

func _on_player_hit(world_pos: Vector3, power: float, dir: Vector3) -> void:
	if effects != null:
		effects.spark_burst(world_pos, clampi(int(round(power * 1.6)), 4, 40), dir)
		if power > 4.5:
			effects.debris_burst(world_pos, dir * power, clampi(int(round(power * 1.0)), 6, 28), randi() % 4)
		if power > 2.5:
			effects.smoke_puff(world_pos, clampi(int(round(power * 0.6)), 4, 16))
	if audio != null:
		audio.crash(clampf(power / 18.0, 0.3, 1.3))
	if race_state == "race" and power > 1.8 and (hit_cool <= 0.0 or power > hit_pow + 4.0):
		hit_cool = 0.45
		hit_pow = power
		combo = 0
		comboT = 0.0
		if power > 4.5:
			crashes += 1
			if drift_active:
				drift_active = false
				drift_pts = 0.0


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
		if race_state == "race":
			peds_count += 1
			score += 50
			add_callout("PEDESTRIAN", "+50", "tag")


# ============================================================ race logic (web updateRaceLogic / checkNearMiss / finishRace)

func _check_near_miss(ent, es: float, ed: float, edir: int, ehalf_wid: float, eclear: float) -> void:
	var rel: float = es - car.road_s
	var was: float = ent.rel_prev
	ent.rel_prev = rel
	if was > 0.0 and rel <= 0.0 and race_time - float(ent.nm_cool) > 1.5 and car.v_f > 12.0:
		var gap: float = absf(car.road_d - ed) - (1.04 + ehalf_wid + 0.25)
		var jump_h: float = maxf(0.0, car.global_position.y - 0.5115 - car.road_y)
		if gap <= 0.25 and jump_h > eclear:
			ent.nm_cool = race_time
			combo = mini(20, combo + 1)
			comboT = 6.0
			_air_hops += 1
			# riskier than a close call, so it pays more turbo; oncoming and several in one jump pay more still
			var mul: float = _air_hops * (1.5 if edir < 0 else 1.0)
			var pts := roundi((150 + 25 * (combo - 1)) * mul)
			fuel = minf(100.0, fuel + 4.0 * mul * _long)
			score += pts
			hops += 1
			add_callout("HOP" if _air_hops == 1 else "HOP x%d" % _air_hops, "+%d" % pts, "tag")
			car.cam_shake = maxf(car.cam_shake, 0.06)
		elif gap > -0.05 and gap < 1.15:
			ent.nm_cool = race_time
			var cm := maxi(0, roundi(gap * 100.0))
			var stars := near_stars(gap)
			var oncoming: bool = edir < 0
			combo = mini(20, combo + 1)
			comboT = 6.0
			var pts: int = int(round((80.0 + 20.0 * float(combo - 1)) * (1.5 if oncoming else 1.0)))
			score += pts
			near_misses += 1
			fuel = minf(100.0, fuel + stars * _long) # the closer, the more turbo
			add_callout("ONCOMING" if oncoming else "CLOSE", "%d cm" % cm, "tag", stars)
			car.cam_shake = maxf(car.cam_shake, 0.1)


static func near_stars(gap: float) -> int:
	return 3 if gap < 0.25 else (2 if gap < 0.6 else 1)


## The nearest two cars about to meet a car at (s, d) doing `v` and drifting sideways at `vd`, in the lane
## it is in or the one it is moving into: [[car, seconds], ...].
static func meeting(cars: Array, s: float, d: float, v: float, vd: float) -> Array:
	var out := []
	for e in cars:
		var ds: float = e.s - s
		if e.dir > 0 or ds <= 0.0 or ds > 260.0 or not e.visible:
			continue
		var t: float = ds / maxf(1.0, v + e.speed)
		var reach: float = e.half_wid + 1.3
		if t < WARN_TIME and (absf(e.d - d) < reach or absf(e.d - d - vd * 0.7) < reach):
			out.append([e, t])
	out.sort_custom(func(a, b): return a[1] < b[1])
	return out.slice(0, 2)


## Undivided roads: whoever is about to meet us hoots and flashes its headlights, once.
func _warn_oncoming() -> void:
	var near := []
	if race_state == "race" and not route.divided and car.v_f > 8.0:
		var i: int = clampi(car.road_i, 0, route.N - 2)
		var vd: float = car.linear_velocity.x * route.NX[i] + car.linear_velocity.z * route.NZ[i]
		near = meeting(traffic.vehicles, car.road_s, car.road_d, car.v_f, vd)
	for o in near:
		if _now - o[0].hoot_t > 8.0:
			o[0].hoot_t = _now
			if audio != null:
				audio.horn(o[0].node, o[0].kind != "car")
	traffic.flash_lamps(_now)


func _update_race_logic(dt: float) -> void:
	if hit_cool > 0.0:
		hit_cool -= dt
	var s: float = car.road_s
	# near misses / hops against traffic and rivals
	for e in traffic.vehicles:
		if absf(e.s - s) < 40.0:
			_check_near_miss(e, e.s, e.d, e.dir, e.half_wid, e.height - 0.04)
		elif absf(e.s - s) > 12.0 and e.rel_prev != 0.0:
			e.rel_prev = e.s - s
	for a in rivals.rivals:
		if absf(a.s - s) < 30.0:
			_check_near_miss(a, a.s, a.d, 0, a.half_wid, 1.18)
		elif absf(a.s - s) > 12.0 and a.rel_prev != 0.0:
			a.rel_prev = a.s - s

	# announce each road as the player reaches it
	if place_next < route.places.size() and s >= float(route.places[place_next][0]):
		var pl: Array = route.places[place_next]
		place_next += 1
		add_callout(pl[1], pl[2], "place")

	if s >= float(route.checkpoints[-1]): # the finish arch
		finish_race()
		return

	# ranking (solo: against the 7 AI rivals · online: against the humans in the room)
	var rank_n := 1
	var ah = null
	var bh = null
	if online_active():
		for r in rivals.net_racers:
			if r.finish >= 0.0:
				rank_n += 1
				if ah == null or float(ah["fin"]) < 0.0 or r.finish < float(ah["fin"]):
					ah = {"name": r.name, "s": 0.0, "fin": r.finish}
			elif r.d_s > s:
				rank_n += 1
				if ah == null or (float(ah["fin"]) < 0.0 and r.d_s < float(ah["s"])):
					ah = {"name": r.name, "s": r.d_s, "fin": -1.0}
			elif bh == null or (float(bh["fin"]) < 0.0 and r.d_s > float(bh["s"])):
				bh = {"name": r.name, "s": r.d_s, "fin": -1.0}
		for o in [ah, bh]: # finish time -> finished yes/no, as in solo
			if o != null:
				o.fin = float(o.fin) >= 0.0
	else:
		for a in rivals.rivals:
			if a.s > s:
				rank_n += 1
				if ah == null or a.s < ah.s:
					ah = a
			else:
				if bh == null or a.s > bh.s:
					bh = a
		ah = {"name": ah.name, "s": ah.s, "fin": ah.finish >= 0.0} if ah != null else null
		bh = {"name": bh.name, "s": bh.s, "fin": bh.finish >= 0.0} if bh != null else null
	rank = rank_n
	ahead = ah
	behind = bh
	if rank_n != last_rank:
		if rank_n < last_rank:
			add_callout("OVERTAKE!", "POSITION %d OF %d" % [rank_n, total_racers()], "rank")
			overtakes += 1
		elif race_time - overtaken_call_t > 3.0 and race_time > 3.0:
			add_callout("OVERTAKEN!", "POSITION %d OF %d" % [rank_n, total_racers()], "rank")
			overtaken_call_t = race_time
		last_rank = rank_n

	# combo decay
	if comboT > 0.0:
		comboT -= dt
		if comboT <= 0.0:
			combo = 0

	# drift
	var slip: float = absf(car.v_lat_left)
	var spd: float = absf(car.v_f)
	var hb: bool = car.in_handbrake
	var drifting: bool = spd > 12.0 and slip > 3.0 and (hb or slip > 4.6)
	if drifting:
		if not drift_active:
			drift_active = true
			drift_pts = 0.0
			drift_time = 0.0
		drift_pts += slip * 9.0 * dt * (1.2 if hb else 1.0)
		drift_time += dt
	elif drift_active:
		drift_active = false
		if drift_pts > 30.0:
			var pts := int(round(drift_pts))
			score += pts
			drifts_banked += 1
			combo = mini(20, combo + 1)
			comboT = 6.0
			var refuel: float = minf(8.0, ceilf(float(pts) / 60.0))
			fuel = minf(100.0, fuel + refuel * _long)
			add_callout("DRIFT", "%.1f s" % drift_time, "tag")
		drift_pts = 0.0

	# wrong way
	var i: int = clampi(car.road_i, 0, route.N - 2)
	var hw: float = car.heading + PI
	var dot: float = sin(hw) * route.TX[i] + cos(hw) * route.TZ[i]
	var wrong: bool = dot < -0.3 and car.v_f > 5.0
	wrong_way_t = (wrong_way_t + dt) if wrong else maxf(0.0, wrong_way_t - dt * 2.0)
	var show_wrong: bool = wrong_way_t > 0.6
	if show_wrong != wrong_way_shown:
		wrong_way_shown = show_wrong

	top_speed = maxf(top_speed, spd * 3.6)


func finish_race() -> void:
	finish_time = race_time
	finish_t = 0.0
	race_state = "finished"
	if online_active():
		finish_rank = net.finish_rank(race_time)
		rank = finish_rank
		new_best = false
		net.send_state() # push our finish time right away so rivals see it immediately
	else:
		var rank_n := 1
		for a in rivals.rivals:
			if a.s > car.road_s:
				rank_n += 1
		finish_rank = rank_n
		rank = rank_n
		# estimate finish times for AI still on course (web finishRace)
		for a in rivals.rivals:
			if a.finish < 0.0:
				a.finish = race_time + maxf(0.0, route.finish_s - a.s) / maxf(a.speed, 9.0)
		new_best = best_time <= 0.0 or race_time < best_time
		if new_best:
			best_time = race_time
			_save_best(race_time)
	finish_t = 0.0
	race_state = "finished"
	combo = 0
	comboT = 0.0
	if drift_active:
		drift_active = false
		drift_pts = 0.0
	if audio != null:
		audio.finish()
	msg_lock = true
	wrong_way_shown = false
	_show_msg("%s PLACE" % ordinal(finish_rank), "go" if finish_rank <= 3 else "normal", 1.9)


# ============================================================ physics (120 Hz): inputs + race logic

func _physics_process(delta: float) -> void:
	var live := race_state == "race"
	if race_state == "countdown":
		count_t = go_at - Time.get_ticks_usec() / 1.0e6 if go_at >= 0.0 else count_t - delta
		var num := ceili(count_t)
		if num != _last_count and num >= 1 and num <= 3:
			_last_count = num
			_show_msg(str(num), "normal", 0.95)
			if audio != null:
				audio.countdown(num)
		if count_t <= 0.0:
			race_state = "race"
			race_time = 0.0
			_last_count = -1
			_show_msg("GO!", "go", 0.9)
			if audio != null:
				audio.go()
			live = true
	elif race_state == "race":
		# online by the clock: adding up steps falls behind on a computer that stutters
		race_time = Time.get_ticks_usec() / 1.0e6 - go_at if go_at >= 0.0 else race_time + delta
		if hint_t > 0.0:
			hint_t -= delta
		_update_race_logic(delta)
		if race_state != "race":
			live = false
	elif race_state == "finished" or race_state == "result":
		finish_t += delta
		if online_active(): # someone who beat us may only be reported now
			finish_rank = net.finish_rank(finish_time)
			rank = finish_rank
		if race_state == "finished" and finish_t > 1.9:
			race_state = "result"

	# inputs (locked on title/countdown; auto-brake after the finish)
	var thr := 1.0 if (live and Input.is_action_pressed("accelerate")) else 0.0
	var brk := 0.0
	if race_state == "finished" or race_state == "result":
		brk = 0.8 if car.v_f > 0.6 else 0.0
	elif live and Input.is_action_pressed("brake"):
		brk = 1.0
	var steer_in := 0.0
	if live:
		steer_in = (1.0 if Input.is_action_pressed("steer_right") else 0.0) - (1.0 if Input.is_action_pressed("steer_left") else 0.0)
	var hb: bool = race_state == "countdown" or race_state == "title" or (live and Input.is_action_pressed("handbrake"))
	var want_nitro := live and Input.is_action_pressed("nitro")

	_jump_cool = maxf(0.0, _jump_cool - delta)
	var boosting: bool = want_nitro and fuel > 0.6 and car.v_f > 4.0 and thr > 0.0 and brk <= 0.0

	if live and Input.is_action_just_pressed("jump") and car.grounded and _jump_cool <= 0.0:
		car.jump(JUMP_V)
		_jump_cool = JUMP_COOL
		_air_hops = 0
		if effects != null:
			effects.smoke_puff(Vector3(car.global_position.x, car.road_y + 0.2, car.global_position.z), 20)
		if audio != null:
			audio.jump()
	if boosting and not _was_boosting:
		line_burst = 1.0 # nitro engage: crisp radial speed-line burst (web P.lineBurst = 1)
	_was_boosting = boosting

	# slipstream: tucked in close behind another vehicle at speed, the air pulls you along (web 30_game.js)
	var tow := 0.0
	if live and car.v_f > 20.0:
		for e in traffic.vehicles:
			if e.dir < 0 or not e.visible:
				continue
			var ds: float = e.s - car.road_s - e.half_len - 2.14
			if ds > 0.0 and ds < 22.0 and absf(e.d - car.road_d) < e.half_wid + 0.5:
				tow = 1.0
		for a in rivals.rivals:
			if not a.node.visible:
				continue
			var ds2: float = a.s - car.road_s - a.half_len - 2.14
			if ds2 > 0.0 and ds2 < 22.0 and absf(a.d - car.road_d) < a.half_wid + 0.5:
				tow = 1.0
	draft = JRUtil.damp(draft, tow, 1.6 if tow > 0.0 else 2.5, delta)
	draft_cool = maxf(0.0, draft_cool - delta)
	line_burst = maxf(0.0, line_burst - delta * 2.3)
	slip_burst = maxf(0.0, slip_burst - delta * 2.8)
	if tow > 0.0:
		in_tow = true
	elif in_tow:
		# pulling out of the tow: one wind burst + radial speed-line flash
		in_tow = false
		if draft > 0.36:
			slip_burst = 1.0
			line_burst = maxf(line_burst, 0.72)
	if draft > 0.75 and draft_cool <= 0.0:
		draft_cool = 8.0
		line_burst = maxf(line_burst, 0.5)
	car.push = draft * 3.2

	# fuel: drains slowly while driving, very fast while boosting (web: * LONG so a tank lasts the race)
	if thr > 0.0:
		fuel = maxf(0.0, fuel - (0.12 + thr * 0.26 + (5.2 if boosting else 0.0)) * _long * delta)

	# car one-tick kerb/landing events -> particles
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
	car.smooth_steer(steer_in, delta)
	car.in_handbrake = hb
	car.in_boost = boosting
	car.in_lift = live and Input.is_action_pressed("jump")


# ============================================================ per-frame (render rate): sim ticks + audio + HUD refs

func _process(delta: float) -> void:
	_watch_gpu(delta)
	_update_sky(delta)
	_now += delta
	# HUD hidden on the full-screen menus
	var show_hud: bool = race_state != "title" and race_state != "result"
	if hud != null and hud.visible != show_hud:
		hud.visible = show_hud

	if peds != null and peds.active:
		peds.tick(delta, car, rivals, race_state)
	if rivals != null and rivals.active:
		rivals.tick(delta, race_state, race_time, car)

	_warn_oncoming()

	# audio: V8 banks, rival bank, ambience layers (silent on the title screen like the web build)
	if audio != null and car != null and race_state != "title":
		var thr_audio := 1.0 if (race_state == "race" and Input.is_action_pressed("accelerate")) else 0.0
		audio.update(delta, car, thr_audio, car.in_boost, rivals, race_state)

	# slipstream wind ribbons + screen speed streaks / nitro burst + tyre marks
	if car != null:
		rush = JRUtil.damp(rush, 0.75 * clampf((car.v_f - 40.0) / 43.0, 0.0, 1.0) + (0.25 if car.in_boost else 0.0) + draft * 0.15, 4.0, delta)
		if wind_fx != null and camera != null:
			var cam_local: Vector3 = car.get_node("Visual").to_local(camera.global_position)
			wind_fx.update(delta, draft, speed_wind(car.v_f), slip_burst, cam_local, race_state == "race")
		if skids != null:
			var skid_on: bool = race_state == "race" and car.grounded and ((car.in_handbrake and absf(car.v_f) > 5.0) or absf(car.v_lat_left) > 3.0 or (car.in_brake > 0.0 and car.v_f > 11.0))
			skids.lay(skid_on, car.get_global_transform_interpolated(), car.road_y)

	if splash != null:
		splash.tick(delta)
		if audio != null:
			audio.wet_now = maxf(splash._wet[0], splash._wet[1])
			if splash.hit > 0.0:
				audio.splash(splash.hit)

	# rear-tyre drift smoke
	if effects != null and car != null:
		var drifting: bool = car.grounded and absf(car.v_f) > 6.0 and ((car.in_handbrake and absf(car.v_f) > 5.0) or absf(car.v_lat_left) > 3.2)
		var rear_pos: Vector3 = car.get_global_transform_interpolated() * Vector3(0.0, -0.12, 1.5)
		effects.set_drift_smoke(drifting, rear_pos)
