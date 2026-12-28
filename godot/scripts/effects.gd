extends Node3D
## Crash / scrape / drift effects: pooled one-shot GPU particle bursts (sparks, debris, smoke puffs)
## and a continuous rear-tyre smoke emitter for drifts. Purely visual; driven by events in Main.

var _sparks: GPUParticles3D
var _debris: GPUParticles3D
var _smoke: GPUParticles3D
var _smoke_puff: GPUParticles3D
var _drift_smoke: GPUParticles3D
var _spark_mat: StandardMaterial3D
var _debris_mat: StandardMaterial3D
var _smoke_mat: StandardMaterial3D
var _debris_colors: Array[Color] = [Color(0.7, 0.72, 0.76), Color(0.55, 0.06, 0.06), Color(0.1, 0.11, 0.13), Color(0.45, 0.48, 0.52)]


func _ready() -> void:
	name = "Effects"
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF

	# sparks: bright additive HDR spheres flying out with gravity
	_spark_mat = StandardMaterial3D.new()
	_spark_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_spark_mat.albedo_color = Color(2.8, 1.75, 0.55)
	_spark_mat.emission_enabled = true
	var sm := SphereMesh.new()
	sm.radius = 0.035
	sm.height = 0.07
	sm.radial_segments = 6
	sm.rings = 3
	sm.material = _spark_mat
	_sparks = _make_burst(64, 0.55, sm, 1.0)
	var sp := _sparks.process_material as ParticleProcessMaterial
	sp.direction = Vector3(0, 1, 0)
	sp.spread = 180.0
	sp.initial_velocity_min = 2.5
	sp.initial_velocity_max = 9.0
	sp.gravity = Vector3(0, -15.0, 0)
	sp.scale_min = 0.6
	sp.scale_max = 1.5
	sp.damping_min = 1.0
	sp.damping_max = 3.0
	add_child(_sparks)

	# debris: small tumbling chunks with gravity
	_debris_mat = StandardMaterial3D.new()
	_debris_mat.albedo_color = Color(0.6, 0.62, 0.66)
	_debris_mat.roughness = 0.5
	var bm := BoxMesh.new()
	bm.size = Vector3(0.08, 0.06, 0.11)
	bm.material = _debris_mat
	_debris = _make_burst(40, 1.1, bm, 1.0)
	var dp := _debris.process_material as ParticleProcessMaterial
	dp.spread = 55.0
	dp.initial_velocity_min = 2.5
	dp.initial_velocity_max = 7.0
	dp.gravity = Vector3(0, -14.0, 0)
	dp.angular_velocity_min = -540.0
	dp.angular_velocity_max = 540.0
	dp.scale_min = 0.6
	dp.scale_max = 1.6
	add_child(_debris)

	# smoke puffs (landings, big hits)
	var puff_tex := JRUtil.make_radial_tex(48, 1.5)
	_smoke_mat = StandardMaterial3D.new()
	_smoke_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_smoke_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_smoke_mat.albedo_texture = puff_tex
	_smoke_mat.albedo_color = Color(0.55, 0.6, 0.72, 0.32)
	_smoke_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	_smoke_mat.vertex_color_use_as_albedo = true
	var qm := QuadMesh.new()
	qm.size = Vector2(1.0, 1.0)
	qm.material = _smoke_mat
	_smoke_puff = _make_burst(24, 0.9, qm, 1.0)
	var pp := _smoke_puff.process_material as ParticleProcessMaterial
	pp.direction = Vector3(0, 1, 0)
	pp.spread = 70.0
	pp.initial_velocity_min = 0.6
	pp.initial_velocity_max = 2.4
	pp.gravity = Vector3(0, 0.6, 0)
	pp.scale_min = 0.8
	pp.scale_max = 1.9
	pp.damping_min = 1.5
	pp.damping_max = 3.0
	add_child(_smoke_puff)

	# continuous rear-tyre drift smoke
	_drift_smoke = GPUParticles3D.new()
	_drift_smoke.amount = 26
	_drift_smoke.lifetime = 0.8
	_drift_smoke.emitting = false
	_drift_smoke.local_coords = false
	_drift_smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var dpm := ParticleProcessMaterial.new()
	dpm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	dpm.emission_sphere_radius = 0.35
	dpm.direction = Vector3(0, 1, 0)
	dpm.spread = 60.0
	dpm.initial_velocity_min = 0.5
	dpm.initial_velocity_max = 1.8
	dpm.gravity = Vector3(0, 0.8, 0)
	dpm.scale_min = 0.6
	dpm.scale_max = 1.6
	dpm.damping_min = 1.2
	dpm.damping_max = 2.5
	dpm.color = Color(0.65, 0.72, 0.85, 0.24)
	_drift_smoke.process_material = dpm
	_drift_smoke.draw_pass_1 = qm
	add_child(_drift_smoke)


func _make_burst(amount: int, lifetime: float, mesh: Mesh, explosiveness: float) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = amount
	p.lifetime = lifetime
	p.one_shot = true
	p.emitting = false
	p.explosiveness = explosiveness
	p.randomness = 0.4
	p.local_coords = false
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.18
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 180.0
	p.process_material = pm
	p.draw_pass_1 = mesh
	# small fade-out over life
	var ramp := Gradient.new()
	ramp.set_color(0, Color(1, 1, 1, 1))
	ramp.set_color(1, Color(1, 1, 1, 0))
	var gt := GradientTexture1D.new()
	gt.gradient = ramp
	p.draw_pass_1 = mesh
	pm.color_ramp = gt
	return p


func spark_burst(pos: Vector3, count: int = 18, dir: Vector3 = Vector3.ZERO) -> void:
	if _sparks == null:
		return
	_sparks.amount = clampi(count, 6, 64)
	_sparks.global_position = pos
	var pm := _sparks.process_material as ParticleProcessMaterial
	if dir.length_squared() > 0.01:
		pm.direction = dir.normalized()
		pm.spread = 60.0
	else:
		pm.direction = Vector3(0, 1, 0)
		pm.spread = 180.0
	_sparks.restart()
	_sparks.emitting = true


func debris_burst(pos: Vector3, vel: Vector3 = Vector3.ZERO, count: int = 12, color_idx: int = 0) -> void:
	if _debris == null:
		return
	_debris.amount = clampi(count, 4, 40)
	_debris.global_position = pos
	_debris_mat.albedo_color = _debris_colors[color_idx % _debris_colors.size()]
	var pm := _debris.process_material as ParticleProcessMaterial
	if vel.length_squared() > 1.0:
		pm.direction = (vel * 0.35 + Vector3(0, 3.0, 0)).normalized()
		pm.spread = 55.0
	else:
		pm.direction = Vector3(0, 1, 0)
		pm.spread = 120.0
	_debris.restart()
	_debris.emitting = true


func smoke_puff(pos: Vector3, count: int = 12) -> void:
	if _smoke_puff == null:
		return
	_smoke_puff.amount = clampi(count, 4, 24)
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
