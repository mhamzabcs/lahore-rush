class_name JRUtil
## Small shared math helpers (web build's damp/dampAngle).


static func damp(from: float, to: float, rate: float, delta: float) -> float:
	return lerpf(from, to, 1.0 - exp(-rate * delta))


static func damp_angle(from: float, to: float, rate: float, delta: float) -> float:
	return lerp_angle(from, to, 1.0 - exp(-rate * delta))


static func make_radial_tex(size: int, falloff: float) -> ImageTexture:
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var c := float(size - 1) * 0.5
	for y in size:
		for x in size:
			var d := Vector2(x - c, y - c).length() / c
			var a := clampf(1.0 - d, 0.0, 1.0)
			a = pow(a, falloff)
			img.set_pixel(x, y, Color(1, 1, 1, a))
	return ImageTexture.create_from_image(img)


static func make_beam_tex() -> ImageTexture:
	# Headlight wash on the wet road (PlaneMesh: v = 1 at the car's nose, v = 0 at the far edge).
	# Cool-white twin hot cores merging into a wide soft fan, bright near the bumper and fading
	# smoothly to zero at the far edge (reference: Asphalt-style cool blue night wash).
	var w := 128
	var h := 256
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		# PlaneMesh UV: texture row y = 0 (v = 0) is the FAR edge, row h - 1 (v = 1) is the car's nose.
		var d := clampf(1.0 - float(y) / float(h - 1), 0.0, 1.0) # 0 at the nose -> 1 at the far edge
		var axial := smoothstep(0.0, 0.04, d) * pow(maxf(0.0, 1.0 - d), 1.8)
		axial *= 1.0 + 0.5 * pow(maxf(0.0, 1.0 - d * 2.6), 2.0) # extra bloom close to the car
		var half_w := lerpf(0.44, 1.0, pow(d, 0.5)) # widens quickly to fill the lane ahead
		var core_w := lerpf(0.22, 0.42, d)
		for x in w:
			var u := float(x) / float(w - 1) * 2.0 - 1.0
			var q := absf(u) / half_w
			var body := pow(maxf(0.0, 1.0 - q * q), 1.35) if q < 1.0 else 0.0
			var c1 := (u + 0.27) / core_w
			var c2 := (u - 0.27) / core_w
			var core := 0.6 * (exp(-c1 * c1 * 2.2) + exp(-c2 * c2 * 2.2)) * pow(maxf(0.0, 1.0 - d), 1.25)
			var a := clampf(axial * (body * 0.82 + core), 0.0, 1.0)
			var streak := 0.9 + 0.1 * sin(u * 23.0 + 1.3) * sin(u * 7.0 + d * 9.0) # wet streaks
			img.set_pixel(x, y, Color(1, 1, 1, clampf(a * streak, 0.0, 1.0)))
	return ImageTexture.create_from_image(img)


static func make_flame_tex() -> ImageTexture:
	var w := 32
	var h := 128
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		var t := 1.0 - float(y) / float(h - 1) # 0 nozzle (bottom row, v=1) -> 1 tail
		var taper := pow(1.0 - t, 1.3)
		for x in w:
			var u := float(x) / float(w - 1) * 2.0 - 1.0
			var body := pow(clampf(1.0 - u * u, 0.0, 1.0), 1.5)
			var wisp := 0.86 + 0.14 * sin(u * 9.0 + t * 14.0)
			var a := clampf(body * taper * wisp, 0.0, 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, a))
	return ImageTexture.create_from_image(img)
