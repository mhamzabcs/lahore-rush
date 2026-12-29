extends SceneTree
## Renders the eight Urdu shop-sign words (same words, font, Nastaliq embolden/stretch and fitting
## as tools/bake_signs.gd) into a white glyph-mask sheet for the traffic art atlas.
##   godot --path godot --script res://tools/bake_truck_urdu.gd
## Output: res://assets/textures/traffic/urdu_words.png (1024x512, 4x2 cells of 256x256)

const OUT_PATH := "res://assets/textures/traffic/urdu_words.png"
const WORDS: Array[String] = ["چائے", "کباب", "ہوٹل", "نان بیکری", "شاہی کھانا", "مٹھائی", "درزی", "دواخانہ"]
const FONT_URDU := "/System/Library/Fonts/NotoNastaliq.ttc"
const URDU_EMBOLDEN := 0.8
const URDU_STRETCH := 1.7
const TRIAL_SIZE := 96
const MEASURE_ORIGIN := Vector2(70.0, 420.0)
const MEASURE_SIZE := Vector2i(1024, 768)
const CELL := 256
const COLS := 4
const MAX_INK := Vector2(230.0, 132.0)


class TextPainter extends Control:
	var font: Font
	var text := ""
	var font_size := TRIAL_SIZE
	var origin := MEASURE_ORIGIN

	func _draw() -> void:
		draw_string(font, origin, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color.WHITE)


class SheetPainter extends Control:
	var layouts: Array = []

	func _draw() -> void:
		for l in layouts:
			draw_string(l.font, l.pos, l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.size, Color.WHITE)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var base := FontFile.new()
	if base.load_dynamic_font(FONT_URDU) != OK:
		printerr("bake_truck_urdu: cannot load ", FONT_URDU)
		quit(1)
		return
	var font := FontVariation.new()
	font.base_font = base
	font.variation_embolden = URDU_EMBOLDEN
	font.variation_transform = Transform2D(Vector2(URDU_STRETCH, 0.0), Vector2(0.0, 1.0), Vector2.ZERO)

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
	for i in WORDS.size():
		var text := WORDS[i]
		mp.font = font
		mp.text = text
		mp.font_size = TRIAL_SIZE
		mp.origin = MEASURE_ORIGIN
		mp.queue_redraw()
		await process_frame
		await process_frame
		await RenderingServer.frame_post_draw
		var img := measure_vp.get_texture().get_image()
		var bb := img.get_used_rect()
		if bb.size.x <= 0 or bb.size.y <= 0:
			printerr("bake_truck_urdu: empty render for ", text)
			quit(1)
			return
		var k := minf(MAX_INK.x / float(bb.size.x), MAX_INK.y / float(bb.size.y))
		var size := maxi(10, int(floor(float(TRIAL_SIZE) * k)))
		var fs := float(size) / float(TRIAL_SIZE)
		var ink_w := float(bb.size.x) * fs
		var ink_h := float(bb.size.y) * fs
		var top_rel := float(bb.position.y) - MEASURE_ORIGIN.y
		var left_rel := float(bb.position.x) - MEASURE_ORIGIN.x
		var col := i % COLS
		var row := i / COLS
		var pos := Vector2(
			col * CELL + (float(CELL) - ink_w) * 0.5 - left_rel * fs,
			row * CELL + (float(CELL) - ink_h) * 0.5 - top_rel * fs)
		layouts.append({"font": font, "text": text, "size": size, "pos": pos})
	measure_vp.queue_free()

	var vp := SubViewport.new()
	vp.size = Vector2i(1024, 512)
	vp.transparent_bg = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.disable_3d = true
	root.add_child(vp)
	var sheet := SheetPainter.new()
	sheet.layouts = layouts
	sheet.size = Vector2(1024, 512)
	vp.add_child(sheet)
	for i in 3:
		await process_frame
	await RenderingServer.frame_post_draw
	var img2: Image = vp.get_texture().get_image()
	if img2 == null:
		printerr("bake_truck_urdu: viewport image unavailable")
		quit(1)
		return
	img2.convert(Image.FORMAT_RGBA8)
	for y in img2.get_height():
		for x in img2.get_width():
			img2.set_pixel(x, y, Color(1.0, 1.0, 1.0, img2.get_pixel(x, y).a))
	var abs_path := ProjectSettings.globalize_path(OUT_PATH)
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var err := img2.save_png(abs_path)
	print("bake_truck_urdu: %s (%dx%d) words=%d -> %s" % [abs_path, img2.get_width(), img2.get_height(), WORDS.size(), error_string(err)])
	quit(0 if err == OK else 1)
