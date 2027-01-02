extends RefCounted
## The race car shared by the player (car.gd) and the rivals (rivals.gd): shell mesh with real normals,
## wheel, and all materials. Models come from tools/build_race_car.py.

const BODY := "res://assets/models/race_car.glb"
const WHEEL := "res://assets/models/race_wheel.glb"
const TEX := "res://assets/textures/car/"
const WIDE_REAR := 1.25 # rear tyres against the front ones
const WHEEL_INSET := 0.072 # wheels are drawn this far inside their physics position, flush with the body
const DARK := Color(0.072, 0.072, 0.080)

const JET_POOL := Color(0.16, 0.34, 0.62) # blue light on the road under the jump thrusters
const FLAME_POOL := Color(0.26, 0.04, 0.14) # pink light on the road under the nitro flames

static var clean := false # daylight maps: flat, glossy paint, marked only by crashes. Set by main before any car is built
static var _meshes := {}
static var _wheel_mats := {}
static var _glass: StandardMaterial3D
static var _fog: StandardMaterial3D
static var _cover: StandardMaterial3D
static var _leather: StandardMaterial3D
static var _glow: ArrayMesh


static func mesh(path: String) -> ArrayMesh:
	if not _meshes.has(path):
		var inst := (load(path) as PackedScene).instantiate()
		var mi: MeshInstance3D = inst if inst is MeshInstance3D else inst.find_children("*", "MeshInstance3D", true, false)[0]
		_meshes[path] = mi.mesh
		inst.free()
	return _meshes[path]


## Sets materials by surface name on `mi`; names without an entry keep the imported material.
static func dress(mi: MeshInstance3D, mats: Dictionary) -> void:
	for s in mi.mesh.get_surface_count():
		var m := mi.mesh.surface_get_material(s)
		if m != null and mats.has(m.resource_name):
			mi.set_surface_override_material(s, mats[m.resource_name])


static func std(albedo: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = albedo
	m.metallic = metallic
	m.roughness = roughness
	return m


static func emit(color: Color, energy: float) -> StandardMaterial3D:
	var m := std(Color(0.02, 0.02, 0.02), 0.0, 0.25)
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = energy
	return m


static func lamp(color: Color, energy: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/tail_lamp.gdshader")
	m.set_shader_parameter("lens", color)
	m.set_shader_parameter("energy", energy)
	return m


static func paint(base: Color, metal: float, rough: float, coat: float, coat_rough: float, number: int,
		sides: bool, damage: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/car_paint.gdshader")
	m.set_shader_parameter("scratch_mask_tex", load(TEX + "Scratches004_1K-JPG_Opacity.jpg"))
	m.set_shader_parameter("scratch_normal_tex", load(TEX + "Scratches004_1K-JPG_NormalGL.jpg"))
	m.set_shader_parameter("imperf_mask_tex", load(TEX + "SurfaceImperfections013_1K-JPG_Opacity.jpg"))
	m.set_shader_parameter("imperf_normal_tex", load(TEX + "SurfaceImperfections013_1K-JPG_NormalGL.jpg"))
	m.set_shader_parameter("base_color", base)
	m.set_shader_parameter("metallic", metal)
	m.set_shader_parameter("roughness", rough)
	m.set_shader_parameter("clearcoat", coat)
	m.set_shader_parameter("clearcoat_roughness", coat_rough)
	m.set_shader_parameter("number", number)
	m.set_shader_parameter("stripe_on", 1.0 if sides else 0.0)
	m.set_shader_parameter("side_number_on", 1.0 if sides else 0.0)
	m.set_shader_parameter("damage", damage)
	return m


## Body materials by surface name. "dark" and "chrome" run the paint shader too, so the rear panel
## carries the racing number and shows wear.
static func body_mats(color: Color, number: int, damage: float) -> Dictionary:
	var dark := paint(DARK, 0.0, 0.70, 0.0, 0.5, number, false, damage)
	dark.set_shader_parameter("flake_strength", 0.0)
	dark.set_shader_parameter("livery_color", Color(1.0, 0.97, 0.88)) # digits on the plate
	dark.set_shader_parameter("clean_scratch", 0.32)
	dark.set_shader_parameter("bead_strength", 0.30)
	dark.set_shader_parameter("neon_rim_gain", 0.0)
	var chrome := paint(Color(0.62, 0.64, 0.68), 1.0, 0.34, 0.0, 0.08, number, false, damage)
	chrome.set_shader_parameter("flake_strength", 0.0)
	chrome.set_shader_parameter("clean_scratch", 0.25)
	chrome.set_shader_parameter("neon_rim_gain", 0.0)
	if _glass == null:
		_glass = std(Color(0.020, 0.030, 0.036, 0.50), 0.0, 0.05) # tinted, the seats show through
		_glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_leather = std(Color(0.62, 0.30, 0.13), 0.0, 0.7)
		_fog = emit(Color(0.86, 0.90, 0.92), 0.75)
		_cover = std(Color(0.55, 0.58, 0.64, 0.22), 0.0, 0.06) # clear lamp covers
		_cover.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var body := paint(color, 0.0, 0.62, 0.0, 0.5, number, false, damage) # matte, one colour; the number is on the plate
	body.set_shader_parameter("flake_strength", 0.0)
	body.set_shader_parameter("rear_number_on", 0.0)
	body.set_shader_parameter("gain", 1.0 if clean else 0.6)
	if clean:
		for m: ShaderMaterial in [body, dark, chrome]:
			for k in ["clean_scratch", "scratch_normal_strength", "grime_strength", "bead_strength", "flake_strength"]:
				m.set_shader_parameter(k, 0.0)
	return {
		"paint": body, "dark": dark, "chrome": chrome, "glass": _glass,
		"ledF": emit(Color(0.76, 0.9, 1.0), 4.6),
		"ledR": lamp(Color(1.0, 0.07, 0.035), 2.4),
		"amber": lamp(Color(1.0, 0.5, 0.06), 1.9),
		"fog": _fog, "cover": _cover, "leather": _leather,
	}


## Headlight glow of a rival: two forward-facing quads in one mesh, one draw.
static func add_headlight_glow(parent: Node3D) -> void:
	if clean: # by day the lamps themselves are enough
		return
	if _glow == null:
		var q := QuadMesh.new()
		q.size = Vector2(0.60, 0.36)
		var st := SurfaceTool.new()
		for sx in [-0.66, 0.66]:
			st.append_from(q, 0, Transform3D(Basis(Vector3.UP, PI), Vector3(sx, 0.47, -2.06)))
		_glow = st.commit()
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.albedo_texture = JRUtil.make_radial_tex(64, 2.2)
		m.albedo_color = Color(0.42, 0.50, 0.62)
		_glow.surface_set_material(0, m)
	var mi := MeshInstance3D.new()
	mi.mesh = _glow
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)


## One wheel for a pivot at the axle; side +1 right, -1 left; `wide` grows it inwards. Returns the node to spin about X.
static func add_wheel(pivot: Node3D, side: float, wide := 1.0) -> Node3D:
	if _wheel_mats.is_empty():
		var rim := std(Color(0.58, 0.58, 0.58), 0.25, 0.42) # satin silver
		rim.cull_mode = BaseMaterial3D.CULL_DISABLED
		_wheel_mats = {
			"tyre": std(Color(0.030, 0.031, 0.034), 0.0, 0.78), "rim": rim,
			"dark": std(Color(0.016, 0.016, 0.018), 0.2, 0.7), "disc": std(Color(0.42, 0.42, 0.43), 1.0, 0.34),
		}
	var spin := Node3D.new()
	spin.name = "Spin"
	pivot.add_child(spin)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh(WHEEL)
	dress(mi, _wheel_mats)
	mi.rotation.y = 0.0 if side > 0.0 else PI
	mi.scale.x = wide
	mi.position.x = -side * (WHEEL_INSET + 0.115 * (wide - 1.0)) # 0.115: half the width of the tyre
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	spin.add_child(mi)
	return spin


## Nitro: one flame per exhaust tip plus pink light on the road. `parent` has its origin at road level.
static func add_flames(parent: Node3D) -> Node3D:
	var root := Node3D.new()
	root.name = "Flames"
	root.visible = false
	parent.add_child(root)
	var pool_mat := StandardMaterial3D.new()
	pool_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	pool_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	pool_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	pool_mat.albedo_texture = JRUtil.make_radial_tex(64, 2.2)
	var pool_mesh := PlaneMesh.new()
	pool_mesh.size = Vector2(2.4, 3.6)
	pool_mesh.material = pool_mat
	var pool := MeshInstance3D.new() # child 0: road pool
	pool.mesh = pool_mesh
	pool.position = Vector3(0.0, 0.055, 3.65)
	pool.layers = 2
	root.add_child(pool)
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/nitro_flame.gdshader")
	var quad := QuadMesh.new()
	quad.material = mat
	for sx in [-0.475, -0.365, 0.365, 0.475]: # pipe positions from round_parts() in tools/build_race_car.py
		var mi := MeshInstance3D.new()
		mi.mesh = quad
		mi.custom_aabb = AABB(Vector3(-0.2, -0.2, -0.2), Vector3(0.4, 0.4, 1.4)) # the shader places the quad
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position = Vector3(sx, 0.272, 2.159)
		root.add_child(mi)
	return root


## `glow` 0..1 is the eased boost, `t` a running clock for the flicker.
static func update_flames(root: Node3D, glow: float, t: float) -> void:
	root.visible = glow > 0.04
	if not root.visible:
		return
	((root.get_child(0) as MeshInstance3D).mesh.surface_get_material(0) as StandardMaterial3D).albedo_color = FLAME_POOL * glow
	((root.get_child(1) as MeshInstance3D).mesh.surface_get_material(0) as ShaderMaterial).set_shader_parameter("power", glow)
	for i in range(1, root.get_child_count()):
		var flick := 0.86 + 0.14 * sin(t * 47.0 + float(i) * 2.1) * sin(t * 23.0 + 0.7)
		(root.get_child(i) as Node3D).scale.z = (0.35 + 0.75 * glow) * flick


## Jump thrusters: a blue-white jet pointing down at each corner plus light on the road.
## `parent` has its origin at road level.
static func add_jets(parent: Node3D) -> Node3D:
	var root := add_flames(parent)
	root.name = "Jets"
	var pool := root.get_child(0) as MeshInstance3D
	pool.position = Vector3(0.0, 0.055, 0.0)
	(pool.mesh as PlaneMesh).size = Vector2(5.0, 7.0)
	var mat := (root.get_child(1) as MeshInstance3D).mesh.surface_get_material(0) as ShaderMaterial
	mat.set_shader_parameter("radius", 0.10)
	mat.set_shader_parameter("core_color", Vector3(2.0, 2.5, 3.0))
	mat.set_shader_parameter("edge_color", Vector3(0.15, 0.6, 1.7))
	for i in 4:
		var jet := root.get_child(i + 1) as MeshInstance3D
		var side := -1.0 if i % 2 == 0 else 1.0
		jet.position = Vector3(side * 0.86, 0.26, 1.85 if i < 2 else -1.75)
		jet.rotation = Vector3(PI * 0.5, 0.0, side * 0.22) # flames run along +Z: turn them down, a little outwards
		jet.custom_aabb = AABB(Vector3(-0.5, -0.5, -0.5), Vector3(1.0, 1.0, 2.0))
	return root


## `h` is the car's height above the road: the light stays down there and fades as the car climbs.
static func update_jets(root: Node3D, glow: float, t: float, h: float) -> void:
	update_flames(root, glow, t)
	if not root.visible:
		return
	var pool := root.get_child(0) as MeshInstance3D
	pool.position.y = 0.055 - h
	(pool.mesh.surface_get_material(0) as StandardMaterial3D).albedo_color = JET_POOL * glow / (1.0 + h * 0.6)
	for i in range(1, root.get_child_count()):
		(root.get_child(i) as Node3D).scale.z *= 1.25
