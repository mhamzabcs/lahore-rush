extends Node3D
## Phase 0 boot room — proves the project, Forward+ renderer, glow, input map and CLI loop work.
## Everything visible here is placeholder: the real road, car and city arrive in Phase 1+.

const GROUND_SIZE := 80.0
const CAR_BASE_Y := 0.45
const DRIVE_SPEED := 14.0
const BOOST_SPEED := 26.0
const REVERSE_SPEED := 7.0
const ACCEL := 14.0
const BRAKE_DECEL := 26.0
const COAST_DECEL := 7.0
const STEER_RATE := 1.9
const HANDBRAKE_STEER_RATE := 3.4
const JUMP_V := 8.5
const GRAVITY := 17.0
const BOUNDS := 26.0

var _car: Node3D
var _label: Label
var _speed := 0.0
var _vy := 0.0


func _ready() -> void:
	_build_environment()
	_build_camera()
	_build_lights()
	_build_ground()
	_build_neon_city_block()
	_build_car()
	_build_hud()
	print("boot room ready — Godot ", Engine.get_version_info().string)


func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.02, 0.025, 0.045)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.25, 0.3, 0.45)
	env.ambient_light_energy = 0.9
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.glow_enabled = true
	env.glow_intensity = 0.9
	env.glow_bloom = 0.15
	env.glow_hdr_threshold = 0.9
	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	add_child(world_env)


func _build_camera() -> void:
	var cam := Camera3D.new()
	cam.name = "Camera3D"
	cam.fov = 65.0
	cam.position = Vector3(0.0, 3.2, 8.5)
	add_child(cam)
	cam.look_at(Vector3(0.0, 0.6, -2.0), Vector3.UP)
	cam.current = true


func _build_lights() -> void:
	var moon := DirectionalLight3D.new()
	moon.name = "Moon"
	moon.light_color = Color(0.62, 0.7, 1.0)
	moon.light_energy = 1.3
	moon.rotation_degrees = Vector3(-42.0, -35.0, 0.0)
	add_child(moon)


func _build_ground() -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.09, 0.1, 0.13)
	mat.roughness = 0.32
	mat.metallic = 0.15
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(GROUND_SIZE, GROUND_SIZE)
	mesh.material = mat
	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	ground.mesh = mesh
	add_child(ground)


func _build_neon_city_block() -> void:
	# Neon pillars down both sides of a "road" plus lane dashes: makes glow and perspective obvious.
	var colors: Array[Color] = [Color(0.1, 0.9, 1.0), Color(1.0, 0.2, 0.55), Color(1.0, 0.6, 0.15)]
	var pillar_mats: Array[StandardMaterial3D] = []
	var pillar_meshes: Array[BoxMesh] = []
	for c: Color in colors:
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.02, 0.02, 0.03)
		mat.emission_enabled = true
		mat.emission = c
		mat.emission_energy_multiplier = 5.0
		pillar_mats.append(mat)
		var mesh := BoxMesh.new()
		mesh.size = Vector3(0.35, 4.5, 0.35)
		mesh.material = mat
		pillar_meshes.append(mesh)
	var count := 0
	for i in 7:
		var z := 6.0 - float(i) * 8.0
		for side in [-1, 1]:
			var pillar := MeshInstance3D.new()
			pillar.mesh = pillar_meshes[count % 3]
			pillar.position = Vector3(8.5 * float(side), 2.25, z)
			add_child(pillar)
			count += 1

	var dash_mat := StandardMaterial3D.new()
	dash_mat.albedo_color = Color(1.0, 0.95, 0.8)
	dash_mat.emission_enabled = true
	dash_mat.emission = Color(1.0, 0.92, 0.75)
	dash_mat.emission_energy_multiplier = 2.5
	var dash_mesh := BoxMesh.new()
	dash_mesh.size = Vector3(0.18, 0.03, 2.4)
	dash_mesh.material = dash_mat
	for i in 16:
		var dash := MeshInstance3D.new()
		dash.mesh = dash_mesh
		dash.position = Vector3(0.0, 0.015, 14.0 - float(i) * 4.0)
		add_child(dash)


func _build_car() -> void:
	_car = Node3D.new()
	_car.name = "PlaceholderCar"
	_car.position = Vector3(0.0, CAR_BASE_Y, 0.0)
	add_child(_car)

	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.85, 0.08, 0.1)
	body_mat.metallic = 0.75
	body_mat.roughness = 0.28
	var body_mesh := BoxMesh.new()
	body_mesh.size = Vector3(2.0, 0.65, 4.0)
	body_mesh.material = body_mat
	var body := MeshInstance3D.new()
	body.name = "Body"
	body.mesh = body_mesh
	_car.add_child(body)

	var cabin_mat := StandardMaterial3D.new()
	cabin_mat.albedo_color = Color(0.03, 0.04, 0.06)
	cabin_mat.metallic = 0.4
	cabin_mat.roughness = 0.1
	var cabin_mesh := BoxMesh.new()
	cabin_mesh.size = Vector3(1.7, 0.5, 2.0)
	cabin_mesh.material = cabin_mat
	var cabin := MeshInstance3D.new()
	cabin.name = "Cabin"
	cabin.mesh = cabin_mesh
	cabin.position = Vector3(0.0, 0.55, 0.15)
	_car.add_child(cabin)

	var tail_mat := StandardMaterial3D.new()
	tail_mat.albedo_color = Color(0.05, 0.0, 0.0)
	tail_mat.emission_enabled = true
	tail_mat.emission = Color(1.0, 0.1, 0.08)
	tail_mat.emission_energy_multiplier = 6.0
	var tail_mesh := BoxMesh.new()
	tail_mesh.size = Vector3(1.7, 0.12, 0.06)
	tail_mesh.material = tail_mat
	var tail := MeshInstance3D.new()
	tail.name = "TailBar"
	tail.mesh = tail_mesh
	tail.position = Vector3(0.0, 0.08, 2.02)
	_car.add_child(tail)


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "HUD"
	add_child(layer)
	_label = Label.new()
	_label.name = "Info"
	_label.position = Vector2(18.0, 14.0)
	_label.add_theme_font_size_override("font_size", 18)
	_label.add_theme_color_override("font_color", Color(0.82, 0.94, 1.0))
	layer.add_child(_label)


func _process(delta: float) -> void:
	# Placeholder driving so every mapped action can be felt in the boot room.
	var steer := Input.get_axis("steer_right", "steer_left")
	var boosting := Input.is_action_pressed("nitro") and Input.is_action_pressed("accelerate")
	var handbrake := Input.is_action_pressed("handbrake")

	var target_speed := 0.0
	if Input.is_action_pressed("accelerate"):
		target_speed = BOOST_SPEED if boosting else DRIVE_SPEED
	elif Input.is_action_pressed("brake"):
		target_speed = -REVERSE_SPEED

	var decel := COAST_DECEL
	if target_speed == 0.0:
		decel = BRAKE_DECEL if handbrake else COAST_DECEL
	elif signf(target_speed) != signf(_speed) and not is_zero_approx(_speed):
		decel = BRAKE_DECEL
	_speed = move_toward(_speed, target_speed, decel * delta)

	var rate := HANDBRAKE_STEER_RATE if handbrake else STEER_RATE
	_car.rotate_y(steer * rate * delta * clampf(absf(_speed) / 6.0, 0.0, 1.0) * signf(_speed))

	var forward := -_car.global_transform.basis.z
	var pos := _car.global_position + forward * _speed * delta
	pos.x = clampf(pos.x, -BOUNDS, BOUNDS)
	pos.z = clampf(pos.z, -BOUNDS, BOUNDS)

	if Input.is_action_just_pressed("jump") and pos.y <= CAR_BASE_Y + 0.01:
		_vy = JUMP_V
	_vy -= GRAVITY * delta
	pos.y += _vy * delta
	if pos.y <= CAR_BASE_Y:
		pos.y = CAR_BASE_Y
		_vy = 0.0
	_car.global_position = pos

	var pressed: Array[String] = []
	for action in ["accelerate", "brake", "steer_left", "steer_right", "jump", "handbrake", "nitro"]:
		if Input.is_action_pressed(action):
			pressed.append(action)
	_label.text = "LAHORE RUSH v2 — boot room (placeholder)\nGodot %s · Forward+ · %d fps\nspeed %3d km/h\nkeys: %s" % [
		Engine.get_version_info().string,
		Engine.get_frames_per_second(),
		roundi(_speed * 3.6),
		", ".join(pressed) if not pressed.is_empty() else "WASD drive · Shift nitro · C handbrake · Space jump",
	]
