class_name JRUtil
## Small shared math helpers (web build's damp/dampAngle).


## Fallback for fonts without symbol glyphs (e.g. the Web export's system fonts): replaces missing
## arrows / stars / dashes with ASCII stand-ins; leaves everything untouched when the glyph exists.
static var _glyph_cache: Dictionary = {}

static func glyph(font: Font, text: String) -> String:
	if font == null or text == "":
		return text
	var out := ""
	var changed := false
	for i in text.length():
		var ch := text[i]
		var code := ch.unicode_at(0)
		if code < 128 or code == 0x00B7 and font.has_char(code) and false:
			out += ch
			continue
		var key := int(font.get_instance_id()) * 131071 + code
		if _glyph_cache.has(key):
			var rep: String = _glyph_cache[key]
			if rep != "":
				changed = true
				out += rep
			else:
				out += ch
			continue
		if font.has_char(code):
			_glyph_cache[key] = ""
			out += ch
		else:
			changed = true
			var repl: String = {
				0x2192: "›", 0x2190: "<", 0x2191: "^", 0x2193: "v", 0x25B2: "^", 0x25BC: "v",
				0x2605: "*", 0x25C6: "*", 0x21B0: "<", 0x21B7: ">", 0x21BB: "R", 0x2014: "-",
				0x2013: "-", 0x2026: "...", 0x00B7: ".", 0x25C9: "o",
			}.get(code, ch)
			_glyph_cache[key] = repl
			out += repl
	return out if changed else text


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
		var axial := smoothstep(0.0, 0.16, d) * pow(maxf(0.0, 1.0 - d), 1.8)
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


static func make_wind_tex() -> ImageTexture:
	# Slipstream wind streamer: bright core fading to zero at the ribbon edges (web makeWindTex)
	var w := 64
	var h := 256
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for x in w:
		var u := (float(x) + 0.5) / float(w) * 2.0 - 1.0
		var core := pow(maxf(0.0, 1.0 - u * u), 1.85)
		for y in h:
			var v := float(y) / float(h - 1)
			var wisp := 0.84 + 0.16 * sin(u * 8.0 + v * 9.0) * sin(v * 15.0 + 1.7)
			img.set_pixel(x, y, Color(1, 1, 1, clampf(core * wisp, 0.0, 1.0)))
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



static func make_night_env_tex() -> ImageTexture:
	# Painted night-street environment (equirect panorama) for glossy paint/glass/chrome reflections —
	# the Godot equivalent of the web build's makeEnvTex(): navy sky, neon city band on the horizon,
	# wet street below with coloured light streaks.
	var w := 512
	var h := 256
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	for y in h:
		var v := float(y) / float(h - 1)
		var elev := (0.5 - v) * PI
		var c := Color(0.05, 0.035, 0.075)
		if elev >= 0.0:
			var t := clampf(1.0 - elev / (PI * 0.5), 0.0, 1.0)
			c = Color(0.05, 0.035, 0.075).lerp(Color(0.14, 0.085, 0.105), t * t)
		else:
			var t := clampf(-elev / (PI * 0.5), 0.0, 1.0)
			c = Color(0.085, 0.058, 0.085).lerp(Color(0.032, 0.026, 0.04), t)
		for x in w:
			img.set_pixel(x, y, c)

	var palette: Array[Color] = [
		Color(0.06, 0.86, 0.84), Color(0.16, 0.36, 1.0), Color(1.0, 0.12, 0.56),
		Color(1.0, 0.56, 0.10), Color(0.58, 0.24, 1.0), Color(0.92, 0.14, 0.62),
	]
	var add_rect := func(x0: int, y0: int, x1: int, y1: int, col: Color, intensity: float) -> void:
		x0 = clampi(x0, 0, w - 1); x1 = clampi(x1, 0, w - 1)
		y0 = clampi(y0, 0, h - 1); y1 = clampi(y1, 0, h - 1)
		for yy in range(y0, y1 + 1):
			for xx in range(x0, x1 + 1):
				var base := img.get_pixel(xx, yy)
				base.r = minf(1.0, base.r + col.r * intensity)
				base.g = minf(1.0, base.g + col.g * intensity)
				base.b = minf(1.0, base.b + col.b * intensity)
				img.set_pixel(xx, yy, base)
	for i in 110:
		var cx := rng.randi_range(0, w - 1)
		var cy := int(h * 0.5) + rng.randi_range(-20, 10)
		var rw := rng.randi_range(3, 16)
		var rh := rng.randi_range(2, 9)
		var col: Color = palette[rng.randi() % palette.size()]
		add_rect.call(cx - rw, cy - rh, cx + rw, cy + rh, col, rng.randf_range(0.25, 0.85))
	for y in range(int(h * 0.5) - 26, int(h * 0.5) + 8):
		for x in w:
			var base := img.get_pixel(x, y)
			base.r = minf(1.0, base.r + 0.075)
			base.g = minf(1.0, base.g + 0.045)
			base.b = minf(1.0, base.b + 0.045)
			img.set_pixel(x, y, base)
	for i in 60:
		var cx := rng.randi_range(0, w - 1)
		var cy := int(h * 0.5) + rng.randi_range(8, 70)
		var rw := rng.randi_range(4, 22)
		var rh := rng.randi_range(1, 3)
		var col: Color = palette[rng.randi() % palette.size()]
		add_rect.call(cx - rw, cy - rh, cx + rw, cy + rh, col, rng.randf_range(0.12, 0.4))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)
