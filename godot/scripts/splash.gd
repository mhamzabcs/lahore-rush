extends Node3D
## Water thrown up by tyres. The road shader and this script read the same small random lattice, so a
## wheel splashes exactly where a puddle is drawn. The player gets a sheet and droplets per side plus a
## fine spray on wet road at speed; the nearest rivals and traffic share a few simpler emitters.

const LATTICE := 64
const OTHERS := 6
const OTHERS_RANGE := 55.0

var main
var _lattice: Image
var _sheets: Array = [] # player: left, right
var _drops: Array = []
var _spray: GPUParticles3D
var _pool: Array = []
var _wet := [0.0, 0.0]
var _hold: Array = []
var hit := 0.0 # strength of the splash that started this frame, for the sound


func _ready() -> void:
	name = "Splash"
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var soft: ImageTexture = main.effects._make_smoke_tex(64)
	var sheet_mat := _mat(_make_spray_tex(), Color(0.74, 0.78, 0.86, 0.80), BaseMaterial3D.BILLBOARD_PARTICLES)
	var drop_mat := _mat(soft, Color(0.80, 0.84, 0.92, 0.75), BaseMaterial3D.BILLBOARD_DISABLED)
	var spray_mat := _mat(soft, Color(0.46, 0.49, 0.56, 0.16), BaseMaterial3D.BILLBOARD_PARTICLES)
	for i in 2:
		_sheets.append(_emitter(150, 0.55, _quad(0.62, 0.62, sheet_mat), 0.45, 2.2))
		_drops.append(_emitter(110, 0.65, _quad(0.03, 0.15, drop_mat), 1.0, 0.7))
		_drops[i].transform_align = GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD_Y_TO_VELOCITY
	_spray = _emitter(60, 0.7, _quad(1.0, 1.0, spray_mat), 0.6, 2.2)
	for i in OTHERS:
		_pool.append(_emitter(60, 0.5, _quad(0.65, 0.65, sheet_mat), 0.5, 2.3))
		_hold.append(0.0)


## A torn patch of water: hundreds of fine droplets over a thin mist, denser in the middle.
func _make_spray_tex() -> ImageTexture:
	const N := 128
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var img := Image.create(N, N, false, Image.FORMAT_RGBA8)
	for y in N:
		for x in N:
			var r := Vector2(x - 63.5, y - 63.5).length() / 63.5
			img.set_pixel(x, y, Color(1, 1, 1, 0.17 * pow(maxf(1.0 - r, 0.0), 1.4)))
	for i in 620:
		var a := rng.randf() * TAU
		var d := pow(rng.randf(), 0.75) * 60.0
		var c := Vector2(63.5 + cos(a) * d, 63.5 + sin(a) * d)
		var size := rng.randf_range(0.5, 1.7)
		var k := (1.0 - d / 64.0) * rng.randf_range(0.35, 1.0)
		for yy in range(-2, 3):
			for xx in range(-2, 3):
				var px := Vector2i(int(c.x) + xx, int(c.y) + yy)
				if px.x < 0 or px.y < 0 or px.x >= N or px.y >= N:
					continue
				var f := clampf(size + 0.5 - Vector2(xx, yy).length(), 0.0, 1.0) * k
				var old := img.get_pixelv(px).a
				img.set_pixelv(px, Color(1, 1, 1, old + (1.0 - old) * f))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func make_lattice() -> Image:
	var rng := RandomNumberGenerator.new()
	rng.seed = 8128
	var img := Image.create(LATTICE, LATTICE, false, Image.FORMAT_R8)
	for y in LATTICE:
		for x in LATTICE:
			img.set_pixel(x, y, Color(rng.randf(), 0.0, 0.0))
	return img


func _at(ix: int, iy: int) -> float:
	return _lattice.get_pixel(posmod(ix, LATTICE), posmod(iy, LATTICE)).r


func _pn(x: float, y: float) -> float:
	var ix := floori(x)
	var iy := floori(y)
	var fx := x - ix
	var fy := y - iy
	fx = fx * fx * (3.0 - 2.0 * fx)
	fy = fy * fy * (3.0 - 2.0 * fy)
	return lerpf(lerpf(_at(ix, iy), _at(ix + 1, iy), fx), lerpf(_at(ix, iy + 1), _at(ix + 1, iy + 1), fx), fy)


## 0 dry or damp .. 1 middle of a puddle; same formula as `puddle` in wet_asphalt.gdshader
func puddle_at(x: float, z: float) -> float:
	if _lattice == null:
		_lattice = main.world.puddle_lattice
	var low := _pn(x * 0.13 + 4.0, z * 0.13 + 1.0) * 0.64 + _pn(x * 0.39 + 1.0, z * 0.39 + 7.0) * 0.30 \
		+ _pn(x * 1.70 + 9.0, z * 1.70 + 2.0) * 0.06
	return smoothstep(0.628, 0.683, low)


func _mat(tex: Texture2D, col: Color, billboard: int) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_texture = tex
	m.albedo_color = col
	m.vertex_color_use_as_albedo = true
	m.billboard_mode = billboard as BaseMaterial3D.BillboardMode
	m.billboard_keep_scale = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


func _quad(w: float, h: float, mat: Material) -> QuadMesh:
	var q := QuadMesh.new()
	q.size = Vector2(w, h)
	q.material = mat
	return q


func _emitter(amount: int, life: float, mesh: Mesh, from_scale: float, to_scale: float) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = amount
	p.lifetime = life
	p.randomness = 0.5
	p.local_coords = false
	p.emitting = false
	p.layers = 2 # main camera only, not the road mirror
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_aabb = AABB(Vector3(-14, -3, -14), Vector3(28, 9, 28))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(0.10, 0.04, 0.8)
	pm.gravity = Vector3(0, -9.8, 0)
	pm.spread = 6.0
	pm.angle_min = 0.0
	pm.angle_max = 360.0
	pm.scale_min = 0.7
	pm.scale_max = 1.25
	var c := Curve.new()
	c.max_value = 3.0
	c.add_point(Vector2(0.0, from_scale))
	c.add_point(Vector2(1.0, to_scale))
	var ct := CurveTexture.new()
	ct.curve = c
	pm.scale_curve = ct
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 0.95))
	g.add_point(0.35, Color(1, 1, 1, 0.65))
	g.set_color(g.get_point_count() - 1, Color(1, 1, 1, 0.0))
	var gt := GradientTexture1D.new()
	gt.gradient = g
	pm.color_ramp = gt
	p.process_material = pm
	p.draw_pass_1 = mesh
	add_child(p)
	return p


## Velocity is given in the vehicle's own axes: `side` out, `up`, and `along` = the part of the forward
## speed the water keeps, so the splash stays beside the car instead of being left behind the camera.
func _throw(p: GPUParticles3D, xf: Transform3D, k: float, side: float, up: float, along: float) -> void:
	p.global_transform = xf
	p.amount_ratio = clampf(k, 0.05, 1.0)
	var vel := Vector3(side, up, -along)
	var pm := p.process_material as ParticleProcessMaterial
	pm.direction = vel.normalized()
	pm.initial_velocity_min = vel.length() * 0.80
	pm.initial_velocity_max = vel.length() * 1.04
	if not p.emitting:
		p.emitting = true


func tick(dt: float) -> void:
	hit = 0.0
	var car = main.car
	var live: bool = main.race_state != "title" and car.grounded
	var v: float = absf(car.v_f)
	var xf: Transform3D = car.get_global_transform_interpolated()
	var flat := Basis(Vector3.UP, car.heading)
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var k := 0.0
		if live and v > 3.0:
			for z in [-1.25, 1.25]:
				var w: Vector3 = xf.origin + flat * Vector3(0.86 * side, 0.0, z)
				k = maxf(k, puddle_at(w.x, w.z))
		k *= clampf(v / 24.0, 0.0, 1.0)
		if k > 0.12 and _wet[i] <= 0.12:
			hit = maxf(hit, k)
		_wet[i] = k if k > _wet[i] else move_toward(_wet[i], k, dt * 6.0)
		if _wet[i] > 0.08:
			var at := Transform3D(flat, Vector3(xf.origin.x, car.road_y + 0.08, xf.origin.z) + flat * Vector3(0.98 * side, 0.0, -0.9))
			_throw(_sheets[i], at, _wet[i], side * (1.8 + v * 0.10), 2.0 + v * 0.055, v * 0.66)
			_throw(_drops[i], at, _wet[i], side * (2.6 + v * 0.13), 2.8 + v * 0.075, v * 0.72)
		else:
			_sheets[i].emitting = false
			_drops[i].emitting = false
	if live and v > 13.0:
		_throw(_spray, Transform3D(flat, Vector3(xf.origin.x, car.road_y + 0.25, xf.origin.z) + flat * Vector3(0.0, 0.0, 2.1)), (v - 13.0) / 30.0, 0.0, 1.3, v * 0.62)
	else:
		_spray.emitting = false
	_tick_others(dt, xf.origin)


func _tick_others(dt: float, me: Vector3) -> void:
	for i in OTHERS:
		_hold[i] -= dt
		if _hold[i] <= 0.0:
			_pool[i].emitting = false
	for o in main.rivals.rivals:
		_try_other(o.node, absf(o.speed), 0.95, me)
	for e in main.traffic.vehicles:
		if e.visible:
			_try_other(e.node, absf(e.speed), e.half_wid, me)


func _try_other(node: Node3D, v: float, half_w: float, me: Vector3) -> void:
	if node == null or not node.visible or v < 6.0:
		return
	var p := node.global_position
	if p.distance_squared_to(me) > OTHERS_RANGE * OTHERS_RANGE:
		return
	var b := node.global_basis.orthonormalized()
	for side in [-1.0, 1.0]:
		var w := p + b * Vector3(half_w * 0.85 * side, 0.0, -1.0)
		var k := puddle_at(w.x, w.z) * clampf(v / 22.0, 0.0, 1.0)
		if k < 0.25:
			continue
		var free := _hold.find_custom(func(h): return h <= 0.0)
		if free < 0:
			return
		_throw(_pool[free], Transform3D(b, w + Vector3(0, 0.1, 0)), k, side * (1.7 + v * 0.09), 2.0 + v * 0.05, v * 0.66)
		_hold[free] = 0.10
