extends Node3D
## Phase 1 — feel first: night boulevard, player roadster (ray-cast wheel physics on Jolt),
## chase camera and the speed cluster. Game flow (countdown, traffic, AI rivals, checkpoints,
## audio) arrives in later phases; see godot/README.md for the roadmap.

const START_POS := Vector3(5.6, 0.0, 0.0) # race lane centre (x = 5.6)
const START_YAW := 0.0
const JUMP_V := 8.2
const JUMP_COOL := 0.32

var car # RigidBody3D with scripts/car.gd
var road # Node3D with scripts/night_road.gd
var camera # Camera3D with scripts/chase_camera.gd
var hud # Control with scripts/hud_speedo.gd
var fuel := 100.0

var _steer := 0.0
var _jump_cool := 0.0
var _hint: Label
var _hint_t := 12.0


func _ready() -> void:
	_build_environment()
	_build_moon()

	var road_node := Node3D.new()
	road_node.name = "NightRoad"
	road_node.set_script(load("res://scripts/night_road.gd"))
	add_child(road_node)
	road = road_node

	var car_node := RigidBody3D.new()
	car_node.name = "Car"
	car_node.set_script(load("res://scripts/car.gd"))
	add_child(car_node)
	car = car_node
	car.road_min_x = car.ROAD_INSET
	car.road_max_x = car.ROAD_HALF - car.ROAD_INSET
	car.reset_at(START_POS, START_YAW)
	road.target = car

	var cam := Camera3D.new()
	cam.set_script(load("res://scripts/chase_camera.gd"))
	add_child(cam)
	cam.target = car
	camera = cam
	camera.snap()

	_build_hud()
	print("phase 1 ready — Godot ", Engine.get_version_info().string)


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
	env.fog_light_energy = 0.6
	env.fog_density = 0.0018
	env.fog_sky_affect = 1.0
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.011
	env.volumetric_fog_albedo = Color(0.58, 0.66, 0.82)
	env.volumetric_fog_emission = Color(0.03, 0.055, 0.11)
	env.volumetric_fog_emission_energy = 1.0
	env.volumetric_fog_length = 70.0
	env.volumetric_fog_ambient_inject = 0.5
	env.ssr_enabled = true
	env.ssr_max_steps = 56
	env.ssr_fade_in = 0.15
	env.ssr_fade_out = 2.0
	env.ssr_depth_tolerance = 0.25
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
	moon.directional_shadow_max_distance = 90.0
	add_child(moon)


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

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.position = Vector2(18.0, 14.0)
	_hint.add_theme_font_size_override("font_size", 17)
	_hint.add_theme_color_override("font_color", Color(0.82, 0.94, 1.0, 0.88))
	_hint.text = "LAHORE RUSH v2 — phase 1 feel test\nWASD / arrows drive · SHIFT nitro · C handbrake · SPACE jump · R reset"
	layer.add_child(_hint)


func _physics_process(delta: float) -> void:
	if Input.is_action_just_pressed("restart"):
		reset_run()

	var thr := 1.0 if Input.is_action_pressed("accelerate") else 0.0
	var brk := 1.0 if Input.is_action_pressed("brake") else 0.0
	var steer_in := (1.0 if Input.is_action_pressed("steer_right") else 0.0) - (1.0 if Input.is_action_pressed("steer_left") else 0.0)
	var hb := Input.is_action_pressed("handbrake")
	var want_nitro := Input.is_action_pressed("nitro")

	_steer = JRUtil.damp(_steer, steer_in, 12.0, delta)
	_jump_cool = maxf(0.0, _jump_cool - delta)

	var boosting: bool = want_nitro and fuel > 0.6 and car.v_f > 4.0 and thr > 0.0 and brk <= 0.0

	if Input.is_action_just_pressed("jump") and car.grounded and _jump_cool <= 0.0:
		car.jump(JUMP_V)
		_jump_cool = JUMP_COOL

	# fuel: drains slowly while driving, very fast while boosting (web updatePlayer)
	if thr > 0.0:
		fuel = maxf(0.0, fuel - (0.12 + thr * 0.26 + (5.2 if boosting else 0.0)) * delta)

	car.in_throttle = thr
	car.in_brake = brk
	car.in_steer = _steer
	car.in_handbrake = hb
	car.in_boost = boosting

	hud.fuel = fuel
	hud.boosting = boosting


func _process(delta: float) -> void:
	# fade the controls hint after a few seconds
	if _hint_t > 0.0:
		_hint_t -= delta
		if _hint_t < 2.0:
			_hint.modulate.a = clampf(_hint_t / 2.0, 0.0, 1.0)
			if _hint_t <= 0.0:
				_hint.visible = false


func reset_run() -> void:
	car.reset_at(START_POS, START_YAW)
	fuel = 100.0
	_steer = 0.0
	_jump_cool = 0.0
	camera.snap()
	hud.fuel = fuel
