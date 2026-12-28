extends Node3D
## Crash / scrape / drift effects: pooled one-shot GPU particle bursts with soft textured sprites
## (spark streaks aligned to velocity, smoke/dust puffs that billboard & grow, tumbling glass/paint
## shards and a short impact flash) plus a continuous rear-tyre drift smoke emitter.
## All textures are procedural bitmaps generated at startup (soft noise clouds, streaks, shards,
## flash); a real VFX sprite pack can be dropped in later by swapping the _make_*_tex() functions.

var _sparks: GPUParticles3D
var _flash: GPUParticles3D
var _debris: GPUParticles3D
var _smoke_puff: GPUParticles3D
var _drift_smoke: GPUParticles3D
var _spark_mesh: QuadMesh
var _flash_mesh: QuadMesh
var _debris_mesh: QuadMesh
var _debris_mat: StandardMaterial3D
var _smoke_mesh: QuadMesh
var _smoke_mat: StandardMaterial3D
var _debris_colors: Array[Color] = [Color(0.72, 0.82, 0.95), Color(0.8, 0.12, 0.1), Color(0.16, 0.17, 0.2), Color(0.86, 0.88, 0.9)]


func _ready() -> void:
	name = "Effects"
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	# ---- textures
	var smoke_tex := _make_smoke_tex(96)
	var spark_tex := _make_spark_tex()
	var shard_tex := _make_shard_tex()
	var flash_tex := _make_flash_tex()

	# ---- materials
	var spark_mat := StandardMaterial3D.new()
	spark_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	spark_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	spark_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	spark_mat.albedo_texture = spark_tex
	spark_mat.albedo_color = Color(1.7, 1.05, 0.38)
	spark_mat.vertex_color_use_as_albedo = true
	spark_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	spark_mat.billboard_keep_scale = true
	spark_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	spark_mat.no_depth_test = false

	var flash_mat := StandardMaterial3D.new()
	flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	flash_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	flash_mat.albedo_texture = flash_tex
	flash_mat.albedo_color = Color(1.9, 1.5, 0.95)
	flash_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	flash_mat.billboard_keep_scale = true
	flash_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	_debris_mat = StandardMaterial3D.new()
	_debris_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_debris_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_debris_mat.albedo_texture = shard_tex
	_debris_mat.albedo_color = Color(0.8, 0.85, 0.95, 0.95)
	_debris_mat.vertex_color_use_as_albedo = true
	_debris_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	_debris_mat.billboard_keep_scale = true
	_debris_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	_smoke_mat = StandardMaterial3D.new()
	_smoke_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_smoke_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_smoke_mat.albedo_texture = smoke_tex
	_smoke_mat.albedo_color = Color(0.68, 0.74, 0.86, 1.0)
	_smoke_mat.vertex_color_use_as_albedo = true
	_smoke_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	_smoke_mat.billboard_keep_scale = true
	_smoke_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_smoke_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED

	# ---- meshes
	_spark_mesh = QuadMesh.new()
	_spark_mesh.size = Vector2(0.07, 0.62)
	_spark_mesh.material = spark_mat

	_flash_mesh = QuadMesh.new()
	_flash_mesh.size = Vector2(1.0, 1.0)
	_flash_mesh.material = flash_mat

	_debris_mesh = QuadMesh.new()
	_debris_mesh.size = Vector2(0.2, 0.2)
	_debris_mesh.material = _debris_mat

	_smoke_mesh = QuadMesh.new()
	_smoke_mesh.size = Vector2(1.0, 1.0)
	_smoke_mesh.material = _smoke_mat

	# ---- spark streaks
	_sparks = _make_burst(56, 0.42, _spark_mesh)
	var sp := _sparks.process_material as ParticleProcessMaterial
	sp.emission_sphere_radius = 0.1
	sp.direction = Vector3(0, 1, 0)
	sp.spread = 48.0
	sp.initial_velocity_min = 6.0
	sp.initial_velocity_max = 17.0
	sp.gravity = Vector3(0, -16.0, 0)
	sp.damping_min = 1.5
	sp.damping_max = 4.0
	sp.scale_min = 0.55
	sp.scale_max = 1.15
	sp.particle_flag_align_y = true
	sp.color_ramp = _ramp([Color(1, 1, 1, 1), Color(1.0, 0.82, 0.5, 1), Color(1.0, 0.35, 0.08, 0)], [0.0, 0.55, 1.0])
	add_child(_sparks)

	# ---- impact flash
	_flash = _make_burst(4, 0.1, _flash_mesh)
	_flash.explosiveness = 0.9
	_flash.amount = 1
	var fp := _flash.process_material as ParticleProcessMaterial
	fp.spread = 180.0
	fp.initial_velocity_min = 0.0
	fp.initial_velocity_max = 0.6
	fp.gravity = Vector3.ZERO
	fp.scale_min = 1.4
	fp.scale_max = 2.6
	fp.color_ramp = _ramp([Color(1, 1, 1, 1), Color(1, 1, 1, 0)], [0.0, 1.0])
	add_child(_flash)

	# ---- tumbling shards
	_debris = _make_burst(32, 0.95, _debris_mesh)
	var dp := _debris.process_material as ParticleProcessMaterial
	dp.emission_sphere_radius = 0.15
	dp.direction = Vector3(0, 1, 0)
	dp.spread = 55.0
	dp.initial_velocity_min = 3.0
	dp.initial_velocity_max = 8.5
	dp.gravity = Vector3(0, -15.0, 0)
	dp.angular_velocity_min = -720.0
	dp.angular_velocity_max = 720.0
	dp.angle_min = -180.0
	dp.angle_max = 180.0
	dp.scale_min = 0.5
	dp.scale_max = 1.5
	dp.color_ramp = _ramp([Color(1, 1, 1, 1), Color(1, 1, 1, 0.9), Color(1, 1, 1, 0)], [0.0, 0.7, 1.0])
	add_child(_debris)

	# ---- soft smoke / dust puffs
	_smoke_puff = _make_burst(20, 1.0, _smoke_mesh)
	var pp := _smoke_puff.process_material as ParticleProcessMaterial
	pp.emission_sphere_radius = 0.25
	pp.direction = Vector3(0, 1, 0)
	pp.spread = 75.0
	pp.initial_velocity_min = 0.8
	pp.initial_velocity_max = 2.4
	pp.gravity = Vector3(0, 0.9, 0)
	pp.damping_min = 1.5
	pp.damping_max = 3.2
	pp.scale_min = 0.55
	pp.scale_max = 1.0
	pp.scale_curve = _curve_tex([0.5, 1.25, 1.9])
	pp.angle_min = -180.0
	pp.angle_max = 180.0
	pp.angular_velocity_min = -24.0
	pp.angular_velocity_max = 24.0
	pp.color_ramp = _ramp([Color(1, 1, 1, 0), Color(1, 1, 1, 0.55), Color(1, 1, 1, 0.28), Color(1, 1, 1, 0)], [0.0, 0.18, 0.6, 1.0])
	add_child(_smoke_puff)

	# ---- continuous rear-tyre drift smoke (soft expanding wisps)
	_drift_smoke = GPUParticles3D.new()
	_drift_smoke.amount = 26
	_drift_smoke.lifetime = 1.05
	_drift_smoke.emitting = false
	_drift_smoke.local_coords = false
	_drift_smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var dpm := ParticleProcessMaterial.new()
	dpm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	dpm.emission_sphere_radius = 0.38
	dpm.direction = Vector3(0, 1, 0)
	dpm.spread = 55.0
	dpm.initial_velocity_min = 0.4
	dpm.initial_velocity_max = 1.6
	dpm.gravity = Vector3(0, 0.7, 0)
	dpm.damping_min = 1.2
	dpm.damping_max = 2.6
	dpm.scale_min = 0.5
	dpm.scale_max = 0.95
	dpm.scale_curve = _curve_tex([0.45, 1.3, 2.1])
	dpm.angle_min = -180.0
	dpm.angle_max = 180.0
	dpm.angular_velocity_min = -28.0
	dpm.angular_velocity_max = 28.0
	dpm.color_ramp = _ramp([Color(1, 1, 1, 0), Color(1, 1, 1, 0.5), Color(1, 1, 1, 0.26), Color(1, 1, 1, 0)], [0.0, 0.2, 0.6, 1.0])
	_drift_smoke.process_material = dpm
	_drift_smoke.draw_pass_1 = _smoke_mesh
	add_child(_drift_smoke)


func _ramp(colors: Array, offsets: Array) -> GradientTexture1D:
	var g := Gradient.new()
	var cs := PackedColorArray()
	var os := PackedFloat32Array()
	cs.resize(colors.size())
	os.resize(colors.size())
	for i in colors.size():
		cs[i] = colors[i]
		os[i] = offsets[i]
	g.colors = cs
	g.offsets = os
	var gt := GradientTexture1D.new()
	gt.gradient = g
	return gt


func _curve_tex(values: Array) -> CurveTexture:
	var c := Curve.new()
	for v in values:
		c.add_point(Vector2(0.0, 0.0)) if false else null
	var n := values.size()
	c.clear_points()
	for i in n:
		c.add_point(Vector2(float(i) / float(n - 1), float(values[i])))
	var ct := CurveTexture.new()
	ct.curve = c
	return ct


func _make_burst(amount: int, lifetime: float, mesh: Mesh) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = amount
	p.lifetime = lifetime
	p.one_shot = true
	p.emitting = false
	p.explosiveness = 0.94
	p.randomness = 0.35
	p.local_coords = false
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.18
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 180.0
	p.process_material = pm
	p.draw_pass_1 = mesh
	return p


# ============================================================ procedural sprite textures

func _make_smoke_tex(size: int) -> ImageTexture:
	# soft billowing puff: radial falloff eroded by two octaves of noise, fully transparent at the rim
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var noise := FastNoiseLite.new()
	noise.seed = 77
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.055
	noise.fractal_octaves = 3
	var c := float(size - 1) * 0.5
	for y in size:
		for x in size:
			var dx := (x - c) / c
			var dy := (y - c) / c
			var r := sqrt(dx * dx + dy * dy)
			var n := noise.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
			var n2 := noise.get_noise_2d(float(x) * 2.3 + 50.0, float(y) * 2.3 + 20.0) * 0.5 + 0.5
			var fall := clampf(1.0 - r, 0.0, 1.0)
			var a := pow(fall, 1.35) * clampf(0.25 + 0.95 * n + 0.35 * n2, 0.0, 1.0)
			a *= smoothstep(1.0, 0.82, r)
			img.set_pixel(x, y, Color(1, 1, 1, clampf(a, 0.0, 1.0)))
	return ImageTexture.create_from_image(img)


func _make_spark_tex() -> ImageTexture:
	# vertical hot streak: bright head near the top (v = 1), fading tail down to the bottom
	var w := 16
	var h := 64
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		var v := 1.0 - float(y) / float(h - 1) # 1 top (head along velocity) -> 0 bottom tail
		for x in w:
			var u := float(x) / float(w - 1) * 2.0 - 1.0
			var across := exp(-u * u * 5.0)
			var along := pow(clampf(v, 0.0, 1.0), 1.4) * smoothstep(0.0, 0.25, v) * (1.0 - smoothstep(0.88, 1.0, 1.0 - v) * 0.0)
			var head := exp(-pow((v - 0.86) / 0.12, 2.0))
			var a := clampf(across * (along * 0.75 + head * 0.9), 0.0, 1.0) * smoothstep(0.0, 0.1, 1.0 - v)
			img.set_pixel(x, y, Color(1, 1, 1, a))
	return ImageTexture.create_from_image(img)


func _make_shard_tex() -> ImageTexture:
	# a few angular glass / paint shards scattered in one sprite (tumbling quads pick any rotation)
	var size := 64
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			img.set_pixel(x, y, Color(1, 1, 1, 0.0))
	var shapes: Array = [
		[Vector2(14, 20), Vector2(36, 10), Vector2(30, 34)],
		[Vector2(38, 26), Vector2(56, 22), Vector2(50, 44), Vector2(40, 40)],
		[Vector2(18, 40), Vector2(34, 44), Vector2(26, 58)],
		[Vector2(46, 8), Vector2(58, 14), Vector2(52, 22)],
	]
	for poly in shapes:
		_fill_poly(img, poly, Color(1, 1, 1, 0.92))
		# bright rim edge for a glassy catch-light
		for i in poly.size():
			_line(img, poly[i], poly[(i + 1) % poly.size()], Color(1, 1, 1, 1.0))
	return ImageTexture.create_from_image(img)


func _fill_poly(img: Image, poly: Array, col: Color) -> void:
	var miny := 1e9
	var maxy := -1e9
	for p in poly:
		miny = minf(miny, p.y)
		maxy = maxf(maxy, p.y)
	for y in range(int(miny), int(maxy) + 1):
		var xs: Array = []
		for i in poly.size():
			var a: Vector2 = poly[i]
			var b: Vector2 = poly[(i + 1) % poly.size()]
			if (a.y <= float(y) and b.y > float(y)) or (b.y <= float(y) and a.y > float(y)):
				var t: float = (float(y) - a.y) / (b.y - a.y)
				xs.append(a.x + (b.x - a.x) * t)
		xs.sort()
		var k := 0
		while k + 1 < xs.size():
			for x in range(int(ceil(xs[k])), int(floor(xs[k + 1])) + 1):
				if x >= 0 and x < img.get_width() and y >= 0 and y < img.get_height():
					img.set_pixel(x, y, col)
			k += 2


func _line(img: Image, p0: Vector2, p1: Vector2, col: Color) -> void:
	var steps := int(maxf(absf(p1.x - p0.x), absf(p1.y - p0.y))) + 1
	for i in steps + 1:
		var t := float(i) / float(steps)
		var px := int(round(lerpf(p0.x, p1.x, t)))
		var py := int(round(lerpf(p0.y, p1.y, t)))
		if px >= 0 and px < img.get_width() and py >= 0 and py < img.get_height():
			img.set_pixel(px, py, col)


func _make_flash_tex() -> ImageTexture:
	var size := 64
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var c := float(size - 1) * 0.5
	for y in size:
		for x in size:
			var dx := (x - c) / c
			var dy := (y - c) / c
			var r := sqrt(dx * dx + dy * dy)
			var core := exp(-r * r * 14.0)
			var glow := exp(-r * 3.2) * 0.45
			var rays := exp(-absf(dx) * 16.0) * exp(-absf(dy) * 2.6) + exp(-absf(dy) * 16.0) * exp(-absf(dx) * 2.6)
			var a := clampf(core + glow + rays * 0.55 * exp(-r * 2.2), 0.0, 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, a * smoothstep(1.0, 0.75, r)))
	return ImageTexture.create_from_image(img)


# ============================================================ public API (called from Main)

func spark_burst(pos: Vector3, count: int = 18, dir: Vector3 = Vector3.ZERO) -> void:
	if _sparks == null:
		return
	_sparks.amount = clampi(count, 8, 56)
	_sparks.global_position = pos
	var pm := _sparks.process_material as ParticleProcessMaterial
	if dir.length_squared() > 0.01:
		pm.direction = dir.normalized()
		pm.spread = 46.0
	else:
		pm.direction = Vector3(0, 1, 0)
		pm.spread = 180.0
	_sparks.restart()
	_sparks.emitting = true
	if _flash != null:
		_flash.global_position = pos
		_flash.restart()
		_flash.emitting = true


func debris_burst(pos: Vector3, vel: Vector3 = Vector3.ZERO, count: int = 12, color_idx: int = 0) -> void:
	if _debris == null:
		return
	_debris.amount = clampi(count, 6, 32)
	_debris.global_position = pos
	_debris_mat.albedo_color = _debris_colors[color_idx % _debris_colors.size()]
	var pm := _debris.process_material as ParticleProcessMaterial
	if vel.length_squared() > 1.0:
		pm.direction = (vel * 0.35 + Vector3(0, 3.2, 0)).normalized()
		pm.spread = 50.0
	else:
		pm.direction = Vector3(0, 1, 0)
		pm.spread = 120.0
	_debris.restart()
	_debris.emitting = true


func smoke_puff(pos: Vector3, count: int = 12) -> void:
	if _smoke_puff == null:
		return
	_smoke_puff.amount = clampi(count, 4, 20)
	_smoke_puff.global_position = pos
	_smoke_puff.restart()
	_smoke_puff.emitting = true


func set_drift_smoke(on: bool, pos: Vector3 = Vector3.ZERO) -> void:
	if _drift_smoke == null:
		return
	if on:
		_drift_smoke.global_position = pos
	if _drift_smoke.emitting != on:
		_drift_smoke.emitting = on
