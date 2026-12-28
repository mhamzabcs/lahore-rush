extends Control
## Soft lens vignette over the 3D view under the HUD (web #vignette radial gradient).

var _tex: ImageTexture


func _ready() -> void:
	name = "Vignette"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var s := 96
	var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
	for y in s:
		for x in s:
			var u := (float(x) + 0.5) / float(s) * 2.0 - 1.0
			var v := (float(y) + 0.5) / float(s) * 2.0 - 1.0
			var r := sqrt(u * u + v * v * 1.15)
			var a := 0.0
			if r > 0.5:
				a = lerpf(0.0, 0.2, clampf((r - 0.5) / 0.32, 0.0, 1.0))
			if r > 0.82:
				a = lerpf(0.2, 0.48, clampf((r - 0.82) / 0.28, 0.0, 1.0))
			img.set_pixel(x, y, Color(8.0 / 255.0, 6.0 / 255.0, 10.0 / 255.0, a))
	_tex = ImageTexture.create_from_image(img)


func _draw() -> void:
	draw_texture_rect(_tex, Rect2(Vector2.ZERO, size), false)
