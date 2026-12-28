extends SceneTree
## Bakes the neon-sign text atlas (white glyph mask on transparent, read as alpha).
## Windowed tool: needs a real renderer to draw and read back the SubViewport.
##   godot --path godot --script res://tools/bake_signs.gd
## Output: res://assets/textures/signs/signs_atlas.png (2048x1280)
## Layout (must match scripts/city_world.gd + shaders/sign.gdshader):
##   24 horizontal cells, 512x128 at 4 cols x 6 rows, y 0..768
##   10 vertical cells,   128x512 at 10 cols x 1 row, y 768..1280
## Vertical cells hold stacked upright Latin letters (one letter per slot, top to bottom)
## for double-sided blade signs. Urdu shop names stay horizontal in the horizontal cells.
## Each entry is measured at a trial size and then fitted tight to its cell, so the
## Nastaliq line box does not shrink the Urdu words.

const OUT_PATH := "res://assets/textures/signs/signs_atlas.png"
const ATLAS_SIZE := Vector2i(2048, 1280)
const H_CELL := Vector2i(512, 128)
const V_CELL := Vector2i(128, 512)
const H_COLS := 4
const V_ROW_Y := 768
const TRIAL_SIZE := 96
const MEASURE_ORIGIN := Vector2(70.0, 420.0)
const MEASURE_SIZE := Vector2i(1024, 768)
const MAX_INK := Vector2(460.0, 100.0)
const MAX_INK_URDU := Vector2(488.0, 112.0) # larger fit, still clear of cell edges
const URDU_EMBOLDEN := 0.8 # slightly bolder Nastaliq strokes
const URDU_STRETCH := 1.7 # widen the narrow Urdu words so they fill the cell band

const FONT_LATIN := "/System/Library/Fonts/Supplemental/Impact.ttf"
const FONT_URDU := "/System/Library/Fonts/NotoNastaliq.ttc"

# [text, is_urdu] — invented shop names, not real brands
const H_ENTRIES: Array = [
	["KARAHI HOUSE", false],
	["CHAI 24/7", false],
	["DATA CLOTH", false],
	["ANARKALI SWEETS", false],
	["LAHORE LAUNDRY", false],
	["SHALIMAR BOOKS", false],
	["RAVI RADIOS", false],
	["GULBERG GRILL", false],
	["PACKET TEA", false],
	["MASTER TAILOR", false],
	["NIGAH OPTICAL", false],
	["NOOR PHARMACY", false],
	["QISSA HOTEL", false],
	["JANGLI BIRYANI", false],
	["SUNDAY BAZAAR", false],
	["TEA & TOAST", false],
	["چائے", true],
	["کباب", true],
	["ہوٹل", true],
	["نان بیکری", true],
	["شاہی کھانا", true],
	["مٹھائی", true],
	["درزی", true],
	["دواخانہ", true],
]
const V_ENTRIES: Array = [
	["BAZAAR", false],
	["HOTEL", false],
	["CINEMA", false],
	["BOOKS", false],
	["GRILL", false],
	["SHOES", false],
	["RADIO", false],
	["KARAHI", false],
	["ANAR", false],
	["CHAI", false],
]


class TextPainter extends Control:
	var font: Font
	var text := ""
	var font_size := TRIAL_SIZE
	var origin := MEASURE_ORIGIN

	func _draw() -> void:
		draw_string(font, origin, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color.WHITE)


class AtlasPainter extends Control:
	var layouts: Array = [] # [{font, text, size, pos, rotated, cell}]

	func _draw() -> void:
		for l in layouts:
			var cell: Rect2 = l.cell
			if l.rotated:
				# rotate -90 CCW: virtual (x, y) -> cell (y, H - x), text reads bottom-to-top
				draw_set_transform(Vector2(cell.position.x, cell.position.y + float(V_CELL.y)), -PI * 0.5, Vector2.ONE)
				draw_string(l.font, l.pos, l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.size, Color.WHITE)
				draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			else:
				draw_string(l.font, cell.position + l.pos, l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.size, Color.WHITE)


func _init() -> void:
	call_deferred("_run")


func _load_font(path: String) -> FontFile:
	var font := FontFile.new()
	var err := font.load_dynamic_font(path)
	if err != OK:
		printerr("bake_signs: could not load font %s (%s)" % [path, error_string(err)])
		return null
	return font


func _measure(vp: SubViewport, painter: TextPainter, font: Font, text: String) -> void:
	painter.font = font
	painter.text = text
	painter.font_size = TRIAL_SIZE
	painter.origin = MEASURE_ORIGIN
	painter.queue_redraw()
	await process_frame
	await process_frame


func _fit_entry(vp: SubViewport, painter: TextPainter, font: Font, text: String, cell: Rect2, rotated: bool,
		max_ink: Vector2) -> Dictionary:
	await _measure(vp, painter, font, text)
	await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	var bb := img.get_used_rect()
	if bb.size.x <= 0 or bb.size.y <= 0:
		printerr("bake_signs: empty render for '%s'" % text)
		return {}
	var k := minf(max_ink.x / float(bb.size.x), max_ink.y / float(bb.size.y))
	var size := maxi(10, int(floor(float(TRIAL_SIZE) * k)))
	var fs := float(size) / float(TRIAL_SIZE)
	var ink_w := float(bb.size.x) * fs
	var ink_h := float(bb.size.y) * fs
	var top_rel := float(bb.position.y) - MEASURE_ORIGIN.y
	var left_rel := float(bb.position.x) - MEASURE_ORIGIN.x
	var pos := Vector2(
		(float(H_CELL.x) - ink_w) * 0.5 - left_rel * fs,
		(float(H_CELL.y) - ink_h) * 0.5 - top_rel * fs)
	return {"font": font, "text": text, "size": size, "pos": pos, "rotated": rotated, "cell": cell}


## Vertical blade cells: each letter is drawn upright and centred in its own slot, top to bottom,
## all letters of one word at the same fitted font size. Returns one layout dict per letter.
func _fit_stacked(vp: SubViewport, painter: TextPainter, font: Font, word: String, cell: Rect2) -> Array:
	var chars: Array = []
	for ci in word.length():
		chars.append(word.substr(ci, 1))
	var bbs: Array = []
	var max_w := float(V_CELL.x) - 26.0
	var slot_h := float(V_CELL.y) / float(chars.size())
	var max_h := slot_h * 0.82
	var k := 1e9
	for ch in chars:
		await _measure(vp, painter, font, String(ch))
		await RenderingServer.frame_post_draw
		var img := vp.get_texture().get_image()
		var bb := img.get_used_rect()
		if bb.size.x <= 0 or bb.size.y <= 0:
			printerr("bake_signs: empty render for stacked '%s' in '%s'" % [ch, word])
			return []
		bbs.append(bb)
		k = minf(k, minf(max_w / float(bb.size.x), max_h / float(bb.size.y)))
	var size := maxi(10, int(floor(float(TRIAL_SIZE) * k)))
	var fs := float(size) / float(TRIAL_SIZE)
	var out: Array = []
	for i in chars.size():
		var bb: Rect2 = bbs[i]
		var ink_w := float(bb.size.x) * fs
		var ink_h := float(bb.size.y) * fs
		var pos := Vector2(
			(float(V_CELL.x) - ink_w) * 0.5 - (float(bb.position.x) - MEASURE_ORIGIN.x) * fs,
			float(i) * slot_h + (slot_h - ink_h) * 0.5 - (float(bb.position.y) - MEASURE_ORIGIN.y) * fs)
		out.append({"font": font, "text": String(chars[i]), "size": size, "pos": pos, "rotated": false,
			"cell": cell})
	return out


func _run() -> void:
	var latin := _load_font(FONT_LATIN)
	var urdu_base := _load_font(FONT_URDU)
	if latin == null or urdu_base == null:
		quit(1)
		return
	var urdu := FontVariation.new()
	urdu.base_font = urdu_base
	urdu.variation_embolden = URDU_EMBOLDEN
	urdu.variation_transform = Transform2D(Vector2(URDU_STRETCH, 0.0), Vector2(0.0, 1.0), Vector2.ZERO)
	print("bake_signs: latin=%s  urdu=%s  urdu has چ=%s ک=%s  stretch=%.2f embolden=%.2f" % [
		FONT_LATIN.get_file(), urdu_base.font_name,
		str(urdu_base.has_char(0x0686)), str(urdu_base.has_char(0x06A9)),
		URDU_STRETCH, URDU_EMBOLDEN])

	# pass 1: measure each entry tight to fit its cell
	var measure_vp := SubViewport.new()
	measure_vp.size = MEASURE_SIZE
	measure_vp.transparent_bg = true
	measure_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	measure_vp.disable_3d = true
	root.add_child(measure_vp)
	var mp := TextPainter.new()
	mp.size = Vector2(MEASURE_SIZE)
	measure_vp.add_child(mp)

	var layouts: Array = []
	for i in H_ENTRIES.size():
		var e: Array = H_ENTRIES[i]
		var is_urdu := bool(e[1])
		var font: Font = urdu if is_urdu else latin
		var col := i % H_COLS
		var row := i / H_COLS
		var cell := Rect2(col * H_CELL.x, row * H_CELL.y, H_CELL.x, H_CELL.y)
		var l: Dictionary = await _fit_entry(measure_vp, mp, font, String(e[0]), cell, false,
			MAX_INK_URDU if is_urdu else MAX_INK)
		if l.is_empty():
			quit(1)
			return
		layouts.append(l)
	var fitted_sizes: Array = []
	for l in layouts:
		fitted_sizes.append(int(l.size))
	for i in V_ENTRIES.size():
		var e: Array = V_ENTRIES[i]
		var cell := Rect2(i * V_CELL.x, V_ROW_Y, V_CELL.x, V_CELL.y)
		var stacked: Array = await _fit_stacked(measure_vp, mp, latin, String(e[0]), cell)
		if stacked.is_empty():
			quit(1)
			return
		fitted_sizes.append(int(stacked[0].size))
		for l in stacked:
			layouts.append(l)
	print("bake_signs: fitted sizes: %s" % [", ".join(fitted_sizes.map(func(v): return "%d" % v))])
	measure_vp.queue_free()

	# pass 2: draw the final atlas
	var vp := SubViewport.new()
	vp.size = ATLAS_SIZE
	vp.transparent_bg = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.disable_3d = true
	root.add_child(vp)
	var painter := AtlasPainter.new()
	painter.layouts = layouts
	painter.size = Vector2(ATLAS_SIZE)
	vp.add_child(painter)

	for i in 3:
		await process_frame
	await RenderingServer.frame_post_draw
	var img: Image = vp.get_texture().get_image()
	if img == null:
		printerr("bake_signs: viewport image unavailable")
		quit(1)
		return
	img.convert(Image.FORMAT_RGBA8)
	# Straight white RGB + alpha coverage, so mipmaps only carry glyph coverage.
	for y in img.get_height():
		for x in img.get_width():
			var a := img.get_pixel(x, y).a
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	var abs_path := ProjectSettings.globalize_path(OUT_PATH)
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var err := img.save_png(abs_path)
	print("bake_signs: %s (%dx%d) entries=%d -> %s" % [abs_path, img.get_width(), img.get_height(),
		H_ENTRIES.size() + V_ENTRIES.size(), error_string(err)])
	quit(0 if err == OK else 1)
