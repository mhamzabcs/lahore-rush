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
	# bright near the car (v=0 -> bottom? PlaneMesh UV: v=0 at +Z side), fading ahead
	var w := 64
	var h := 128
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		var v := float(y) / float(h - 1)
		for x in w:
			var u := float(x) / float(w - 1) * 2.0 - 1.0
			var body := pow(clampf(1.0 - u * u, 0.0, 1.0), 1.6)
			var taper := pow(1.0 - v, 1.4) * smoothstep(0.0, 0.12, v)
			img.set_pixel(x, y, Color(1, 1, 1, clampf(body * taper, 0.0, 1.0)))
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
