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
	# PlaneMesh UV: v = 1 at the near edge (under the car's nose), v = 0 at the far edge.
	# d = 0 at the nose -> 1 at the far end: soft ramp in, long smooth fade out, widening softly.
	var w := 96
	var h := 192
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		var v := 1.0 - float(y) / float(h - 1) # y = 0 is the far end
		var d := 1.0 - v # 0 near car -> 1 far
		var axial := smoothstep(0.0, 0.09, d) * pow(maxf(0.0, 1.0 - d), 1.75)
		var half_w := lerpf(0.34, 1.0, clampf(d * 1.2, 0.0, 1.0))
		for x in w:
			var u := float(x) / float(w - 1) * 2.0 - 1.0
			var q := u / half_w
			var body := pow(maxf(0.0, 1.0 - q * q), 1.7) if absf(q) < 1.0 else 0.0
			img.set_pixel(x, y, Color(1, 1, 1, clampf(axial * body, 0.0, 1.0)))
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
