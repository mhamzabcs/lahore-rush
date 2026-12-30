extends RefCounted
## The race car shared by the player (car.gd) and the rivals (rivals.gd): shell mesh with real normals,
## wheel, and all materials. Models come from tools/build_race_car.py.

const BODY := "res://assets/models/race_car.glb"
const WHEEL := "res://assets/models/race_wheel.glb"
const TEX := "res://assets/textures/car/"
const DARK := Color(0.072, 0.072, 0.080)

static var _meshes := {}
static var _wheel_mats := {}
static var _glass: StandardMaterial3D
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
	var dark := paint(DARK, 0.0, 0.62, 0.25, 0.28, number, false, damage)
	dark.set_shader_parameter("flake_strength", 0.0)
	dark.set_shader_parameter("clean_scratch", 0.32)
	dark.set_shader_parameter("bead_strength", 0.30)
	dark.set_shader_parameter("neon_rim_gain", 0.0)
	var chrome := paint(Color(0.62, 0.64, 0.68), 1.0, 0.34, 0.0, 0.08, number, false, damage)
	chrome.set_shader_parameter("flake_strength", 0.0)
	chrome.set_shader_parameter("clean_scratch", 0.25)
	chrome.set_shader_parameter("neon_rim_gain", 0.0)
	if _glass == null:
		_glass = std(Color(0.010, 0.013, 0.018), 0.55, 0.04)
		_glass.metallic_specular = 0.9
	var body := paint(color, 0.42, 0.30, 1.0, 0.08, number, true, damage)
	if color.get_luminance() > 0.45: # white stripe and number would vanish on light paint
		body.set_shader_parameter("livery_color", Color(0.05, 0.05, 0.06))
	return {
		"paint": body, "dark": dark, "chrome": chrome, "glass": _glass,
		"ledF": emit(Color(0.76, 0.9, 1.0), 4.6),
		"ledR": lamp(Color(1.0, 0.07, 0.035), 2.4),
		"amber": lamp(Color(1.0, 0.5, 0.06), 1.9),
	}


## Headlight glow of a rival: two forward-facing quads in one mesh, one draw.
static func add_headlight_glow(parent: Node3D) -> void:
	if _glow == null:
		var q := QuadMesh.new()
		q.size = Vector2(0.60, 0.46)
		var st := SurfaceTool.new()
		for sx in [-0.72, 0.72]:
			st.append_from(q, 0, Transform3D(Basis(Vector3.UP, PI), Vector3(sx, 0.63, -1.98)))
		_glow = st.commit()
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.albedo_texture = JRUtil.make_radial_tex(64, 2.2)
		m.albedo_color = Color(1.5, 1.8, 2.2)
		_glow.surface_set_material(0, m)
	var mi := MeshInstance3D.new()
	mi.mesh = _glow
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)


## One wheel for a pivot at the axle; side +1 right, -1 left. Returns the node to spin about X.
static func add_wheel(pivot: Node3D, side: float) -> Node3D:
	if _wheel_mats.is_empty():
		var rim := std(Color(0.70, 0.72, 0.76), 0.9, 0.26)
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
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	spin.add_child(mi)
	return spin
