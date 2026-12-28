extends Node3D
## Phase 1 test boulevard — a straight, divided night-neon street to judge speed and feel.
## Phase 2 replaces this with the real route from src/05_maps.js and the procedural city.
##
## World frame (Godot): car drives toward -Z. X: race carriageway [0, 11] (lane centres
## 2.0 / 5.6 / 9.2), raised median [-3, 0], oncoming carriageway [-14, -3], left pavement
## [11.25, 15.85] with facade at x = 16, right pavement [-18.6, -14] with facade at x = -19.

const Z_START := 60.0
const Z_END := -1340.0
const ROAD_LEN := 1400.0
const Z_MID := -640.0
const LAMP_SPACING := 26.0
const LAMP_FIRST_Z := 20.0
const LAMP_X := -1.5
const LAMP_HEADS_X := [2.6, -5.6]
const FACADE_L := 16.0
const FACADE_R := -19.0
const NEON_COLORS: Array[Color] = [
	Color(0.1, 0.8, 1.0), Color(0.1, 0.9, 0.85), Color(0.25, 0.45, 1.0),
	Color(1.0, 0.16, 0.6), Color(1.0, 0.2, 0.35), Color(0.2, 1.0, 0.55),
	Color(1.0, 0.58, 0.12), Color(0.95, 0.92, 0.85),
]
const SPILL_COLORS: Array[Color] = [
	Color(0.1, 0.78, 1.0), Color(0.1, 0.85, 0.8), Color(0.25, 0.45, 1.0),
	Color(1.0, 0.18, 0.55), Color(0.4, 0.85, 1.0), Color(0.85, 0.25, 1.0),
]

var target: Node3D # set by Main; the nearest lamp lights follow it
var _lamp_lights: Array[OmniLight3D] = []
var _lamp_count := 0
var _lamp_center := -99999
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_rng.seed = 786
	_build_ground_and_bounds()
	_build_road_surfaces()
	_build_markings()
	_build_buildings_and_signs()
	_build_lamps()
	_build_glow_pools()


func _process(_delta: float) -> void:
	if target == null or _lamp_count == 0:
		return
	var idx := clampi(roundi((LAMP_FIRST_Z - target.global_position.z) / LAMP_SPACING), 0, _lamp_count - 1)
	if idx == _lamp_center:
		return
	_lamp_center = idx
	var li := 0
	for span in range(-2, 3):
		var i := idx + span
		var z := LAMP_FIRST_Z - float(i) * LAMP_SPACING
		for side in 2:
			var light := _lamp_lights[li]
			li += 1
			if i < 0 or i >= _lamp_count:
				light.visible = false
				continue
			light.visible = true
			light.position = Vector3(LAMP_HEADS_X[side], 8.2, z)


# ---------------------------------------------------------------- materials / textures

func _make_asphalt_tex() -> ImageTexture:
	var s := 256
	var img := Image.create(s, s, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1337
	for y in s:
		for x in s:
			var n := rng.randf_range(0.4, 0.6)
			if rng.randf() < 0.02:
				n += 0.16
			img.set_pixel(x, y, Color(n, n, n))
	return ImageTexture.create_from_image(img)


func _make_rough_tex() -> ImageTexture:
	# Tileable-ish blotches: low values = smooth wet patches/puddles (SSR + lamp specular shine there)
	var s := 128
	var noise := FastNoiseLite.new()
	noise.seed = 42
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.035
	noise.fractal_octaves = 3
	var img := Image.create(s, s, false, Image.FORMAT_RGB8)
	for y in s:
		for x in s:
			var ang := float(x) / float(s) * TAU
			var ang2 := float(y) / float(s) * TAU
			# seamless in both axes: walk a torus in 3D noise (fast enough at 128)
			var n := noise.get_noise_3d(cos(ang) * 18.0, sin(ang) * 18.0, cos(ang2) * 18.0 + sin(ang2) * 18.0)
			var v := clampf(0.62 + 0.55 * n, 0.12, 0.95)
			if n < -0.18:
				v = lerpf(v, 0.06, smoothstep(-0.18, -0.45, n))
			img.set_pixel(x, y, Color(v, v, v))
	return ImageTexture.create_from_image(img)


func _multimesh(mesh: Mesh, count: int, use_colors := false) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = use_colors
	mm.mesh = mesh
	mm.instance_count = count
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	add_child(mmi)
	return mmi


func _box(size: Vector3, mat: Material, pos: Vector3, name := "") -> MeshInstance3D:
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = mat
	var mi := MeshInstance3D.new()
	if name != "":
		mi.name = name
	mi.mesh = bm
	mi.position = pos
	add_child(mi)
	return mi


# ---------------------------------------------------------------- world pieces

func _build_ground_and_bounds() -> void:
	# ground collider: top at y = 0
	var ground := StaticBody3D.new()
	ground.name = "Ground"
	ground.collision_layer = 1
	ground.collision_mask = 0
	var gs := CollisionShape3D.new()
	var gbox := BoxShape3D.new()
	gbox.size = Vector3(400.0, 2.0, ROAD_LEN + 200.0)
	gs.shape = gbox
	gs.position = Vector3(-1.5, -1.0, Z_MID)
	ground.add_child(gs)
	add_child(ground)

	# invisible end walls (behind the start line and at the far end of the test strip)
	var walls := StaticBody3D.new()
	walls.name = "RoadBounds"
	walls.collision_layer = 1
	walls.collision_mask = 0
	# side edges are handled by the car's road-edge clamp (car.gd, like the web build); only the
	# start and far-end walls are physical here
	var defs := [
		[Vector3(60.0, 4.0, 0.6), Vector3(5.0, 2.0, 26.0)],
		[Vector3(60.0, 4.0, 0.6), Vector3(5.0, 2.0, -1320.0)],
	]
	for d in defs:
		var cs := CollisionShape3D.new()
		var b := BoxShape3D.new()
		b.size = d[0]
		cs.shape = b
		cs.position = d[1]
		walls.add_child(cs)
	add_child(walls)


func _build_road_surfaces() -> void:
	# asphalt (race carriageway + median + oncoming in one plane)
	var road_mat := StandardMaterial3D.new()
	road_mat.albedo_color = Color(0.37, 0.43, 0.53)
	road_mat.albedo_texture = _make_asphalt_tex()
	road_mat.roughness = 1.0
	road_mat.roughness_texture = _make_rough_tex()
	road_mat.metallic = 0.32
	road_mat.metallic_specular = 0.72
	road_mat.uv1_scale = Vector3(4.0, 28.0, 1.0)
	road_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC

	var plane := PlaneMesh.new()
	plane.size = Vector2(25.0, ROAD_LEN)
	plane.material = road_mat
	var road := MeshInstance3D.new()
	road.name = "Asphalt"
	road.mesh = plane
	road.position = Vector3(-1.5, 0.0, Z_MID)
	add_child(road)

	# pavements, median, kerbs
	var concrete := StandardMaterial3D.new()
	concrete.albedo_color = Color(0.13, 0.16, 0.23)
	concrete.roughness = 0.72
	concrete.metallic = 0.05
	var kerb_mat := StandardMaterial3D.new()
	kerb_mat.albedo_color = Color(0.26, 0.31, 0.4)
	kerb_mat.roughness = 0.6

	_box(Vector3(3.0, 0.2, ROAD_LEN), concrete, Vector3(-1.5, 0.1, Z_MID), "Median")
	_box(Vector3(4.6, 0.2, ROAD_LEN), concrete, Vector3(13.55, 0.1, Z_MID), "PavementLeft")
	_box(Vector3(4.6, 0.2, ROAD_LEN), concrete, Vector3(-16.3, 0.1, Z_MID), "PavementRight")
	_box(Vector3(0.3, 0.24, ROAD_LEN), kerb_mat, Vector3(11.15, 0.12, Z_MID))
	_box(Vector3(0.3, 0.24, ROAD_LEN), kerb_mat, Vector3(-14.15, 0.12, Z_MID))
	_box(Vector3(0.26, 0.24, ROAD_LEN), kerb_mat, Vector3(-0.13, 0.12, Z_MID))
	_box(Vector3(0.26, 0.24, ROAD_LEN), kerb_mat, Vector3(-2.87, 0.12, Z_MID))


func _build_markings() -> void:
	var paint_white := StandardMaterial3D.new()
	paint_white.albedo_color = Color(0.74, 0.82, 0.92)
	paint_white.roughness = 0.45
	var dash_mesh := BoxMesh.new()
	dash_mesh.size = Vector3(0.14, 0.012, 2.8)
	dash_mesh.material = paint_white
	var dash_lines := [3.8, 7.4, -6.8, -10.4]
	var per_line := int(ROAD_LEN / 9.0)
	var mmi := _multimesh(dash_mesh, dash_lines.size() * per_line)
	var k := 0
	for lx in dash_lines:
		for i in per_line:
			var z := Z_START - 8.0 - float(i) * 9.0
			mmi.multimesh.set_instance_transform(k, Transform3D(Basis.IDENTITY, Vector3(lx, 0.01, z)))
			k += 1
	# solid edge lines
	for ex in [0.34, 10.66, -3.34, -13.66]:
		_box(Vector3(0.14, 0.012, ROAD_LEN), paint_white, Vector3(ex, 0.01, Z_MID))


func _build_buildings_and_signs() -> void:
	var facade_mat := ShaderMaterial.new()
	facade_mat.shader = load("res://shaders/facade.gdshader")

	var transforms: Array[Transform3D] = []
	var bcols: Array[Color] = []
	var sign_xforms: Array[Transform3D] = []
	var sign_cols: Array[Color] = []

	for side in 2:
		var facade_x: float = FACADE_L if side == 0 else FACADE_R
		var dirx: float = 1.0 if side == 0 else -1.0 # buildings extend away from the road
		var face_rot: float = -PI * 0.5 if side == 0 else PI * 0.5
		var z := Z_START
		while z > Z_END:
			var w := _rng.randf_range(10.0, 22.0) # along z
			var h := _rng.randf_range(7.0, 23.0)
			if _rng.randf() < 0.12:
				h = _rng.randf_range(26.0, 42.0)
			var d := _rng.randf_range(9.0, 17.0)
			var center := Vector3(facade_x + dirx * d * 0.5, 0.2 + h * 0.5, z - w * 0.5)
			transforms.append(Transform3D(Basis.from_scale(Vector3(d, h, w)), center))
			var b := _rng.randf_range(0.45, 1.05)
			var tint_pick := _rng.randf()
			bcols.append(Color(b * (0.86 if tint_pick > 0.5 else 1.0), b * (0.96 if tint_pick < 0.3 else 1.0), b * (1.12 if tint_pick > 0.4 else 1.0), 1.0))

			# shop signs on the facade facing the road
			var sign_count := 1 if _rng.randf() < 0.65 else 2
			for s in sign_count:
				var col: Color = NEON_COLORS[_rng.randi() % NEON_COLORS.size()]
				var vertical := _rng.randf() < 0.3 and h > 10.0
				var sw: float
				var sh: float
				var sy: float
				var sz: float
				if vertical:
					sw = _rng.randf_range(0.6, 0.9)
					sh = _rng.randf_range(2.6, 4.2)
					sy = _rng.randf_range(6.0, maxf(6.5, h - 2.0))
					sz = z - _rng.randf_range(1.2, maxf(1.5, w - 1.2))
				else:
					sw = _rng.randf_range(2.4, minf(6.5, w * 0.55))
					sh = _rng.randf_range(0.7, 1.35)
					sy = _rng.randf_range(3.55, 5.1)
					sz = z - w * 0.5 + _rng.randf_range(-0.22, 0.22) * maxf(0.0, w - sw)
				var origin := Vector3(facade_x - dirx * 0.09, sy, sz)
				sign_xforms.append(Transform3D(Basis(Vector3.UP, face_rot) * Basis.from_scale(Vector3(sw, sh, 1.0)), origin))
				sign_cols.append(col)
			z -= w

	var building_mesh := BoxMesh.new()
	building_mesh.size = Vector3(1.0, 1.0, 1.0)
	building_mesh.material = facade_mat
	var buildings := _multimesh(building_mesh, transforms.size(), true)
	for i in transforms.size():
		buildings.multimesh.set_instance_transform(i, transforms[i])
		buildings.multimesh.set_instance_color(i, bcols[i])
	buildings.name = "Buildings"

	# signs: unshaded HDR quads (COLOR from instance colours, boosted in the shader)
	var sign_shader := ShaderMaterial.new()
	sign_shader.shader = load("res://shaders/sign.gdshader")
	sign_shader.set_shader_parameter("boost", 3.4)
	var sign_mesh := QuadMesh.new()
	sign_mesh.size = Vector2(1.0, 1.0)
	sign_mesh.material = sign_shader
	var signs := _multimesh(sign_mesh, sign_xforms.size(), true)
	signs.name = "NeonSigns"
	for i in sign_xforms.size():
		signs.multimesh.set_instance_transform(i, sign_xforms[i])
		signs.multimesh.set_instance_color(i, sign_cols[i])


func _build_lamps() -> void:
	_lamp_count = int(floor((LAMP_FIRST_Z - Z_END) / LAMP_SPACING)) + 1
	var dark_metal := StandardMaterial3D.new()
	dark_metal.albedo_color = Color(0.07, 0.075, 0.09)
	dark_metal.metallic = 0.6
	dark_metal.roughness = 0.45
	var lamp_mat := StandardMaterial3D.new()
	lamp_mat.albedo_color = Color(0.05, 0.04, 0.03)
	lamp_mat.emission_enabled = true
	lamp_mat.emission = Color(0.72, 0.86, 1.0)
	lamp_mat.emission_energy_multiplier = 7.5

	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.07
	pole_mesh.bottom_radius = 0.12
	pole_mesh.height = 8.8
	pole_mesh.radial_segments = 8
	pole_mesh.material = dark_metal
	var poles := _multimesh(pole_mesh, _lamp_count)

	var arm_mesh := BoxMesh.new()
	arm_mesh.size = Vector3(8.6, 0.1, 0.14)
	arm_mesh.material = dark_metal
	var arms := _multimesh(arm_mesh, _lamp_count)

	var head_mesh := BoxMesh.new()
	head_mesh.size = Vector3(0.8, 0.1, 0.36)
	head_mesh.material = lamp_mat
	var heads := _multimesh(head_mesh, _lamp_count * 2)

	for i in _lamp_count:
		var z := LAMP_FIRST_Z - float(i) * LAMP_SPACING
		poles.multimesh.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(LAMP_X, 0.2 + 4.4, z)))
		arms.multimesh.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(LAMP_X, 8.93, z)))
		for s in 2:
			heads.multimesh.set_instance_transform(i * 2 + s, Transform3D(Basis.IDENTITY, Vector3(LAMP_HEADS_X[s], 8.85, z)))
	poles.name = "LampPoles"
	arms.name = "LampArms"
	heads.name = "LampHeads"

	# pool of real lights repositioned onto the 5 nearest lamps (both sides)
	for i in 10:
		var l := OmniLight3D.new()
		l.light_color = Color(0.7, 0.84, 1.0)
		l.light_energy = 3.6
		l.omni_range = 21.0
		l.omni_attenuation = 1.3
		l.shadow_enabled = false
		l.visible = false
		add_child(l)
		_lamp_lights.append(l)


func _build_glow_pools() -> void:
	var radial := JRUtil.make_radial_tex(64, 2.2)
	var glow_shader := ShaderMaterial.new()
	glow_shader.shader = load("res://shaders/glow_quad.gdshader")
	glow_shader.set_shader_parameter("tex", radial)
	glow_shader.set_shader_parameter("boost", 1.1)

	# sodium pools under each lamp head
	var quad := PlaneMesh.new()
	quad.size = Vector2(1.0, 1.0)
	quad.material = glow_shader
	var lamp_pools := _multimesh(quad, _lamp_count * 2, true)
	lamp_pools.name = "LampPools"
	for i in _lamp_count:
		var z := LAMP_FIRST_Z - float(i) * LAMP_SPACING
		for s in 2:
			var x: float = LAMP_HEADS_X[s]
			var xf := Transform3D(Basis.from_scale(Vector3(7.4, 1.0, 10.5)), Vector3(x, 0.03, z))
			lamp_pools.multimesh.set_instance_transform(i * 2 + s, xf)
			lamp_pools.multimesh.set_instance_color(i * 2 + s, Color(0.62, 0.8, 1.0, 0.3 if s == 0 else 0.2))

	# neon spill along both kerbs (coloured washes on the wet road and pavement)
	var spills: Array = []
	var z := 30.0
	while z > Z_END + 10.0:
		var col: Color = SPILL_COLORS[_rng.randi() % SPILL_COLORS.size()]
		spills.append([Vector3(10.6, 0.04, z), Vector3(_rng.randf_range(5.5, 8.0), 1.0, _rng.randf_range(5.5, 8.5)), Color(col.r, col.g, col.b, 0.34)])
		var col2: Color = SPILL_COLORS[_rng.randi() % SPILL_COLORS.size()]
		spills.append([Vector3(-14.4, 0.04, z - 7.0), Vector3(_rng.randf_range(5.5, 8.0), 1.0, _rng.randf_range(5.5, 8.5)), Color(col2.r, col2.g, col2.b, 0.22)])
		z -= 16.0
	var neon_pools := _multimesh(quad, spills.size(), true)
	neon_pools.name = "NeonSpills"
	for i in spills.size():
		var sp: Array = spills[i]
		neon_pools.multimesh.set_instance_transform(i, Transform3D(Basis.from_scale(sp[1]), sp[0]))
		neon_pools.multimesh.set_instance_color(i, sp[2])
