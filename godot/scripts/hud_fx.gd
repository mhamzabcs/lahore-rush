extends Control
## Screen-space speed FX layer (under the HUD text, above the 3D view): approximates the web build's
## PostFX composite shader streaks — radial cyan-white dash bursts on nitro engage / slipstream
## pull-out (`lineBurst`) and faint edge speed lines at raw speed / tow (`rush`).

var main # scripts/main.gd
var _t := 0.0
var _drawn := false # streaks are on screen, so one more redraw clears them


func _ready() -> void:
	name = "SpeedFx"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(delta: float) -> void:
	_t += delta
	if main == null:
		return
	var on: bool = main.race_state != "title" and (main.line_burst > 0.01 or main.rush > 0.01)
	if on or _drawn:
		_drawn = on
		queue_redraw()


func _hash(x: float) -> float:
	return fposmod(sin(x * 12.9898) * 43758.5453, 1.0)


## radial cell quad between br0..br1 (aspect-corrected radius) and angles a0..a1 (radians)
func _wedge(c: Vector2, r0: float, r1: float, a0: float, a1: float, aspect: float, vp: Vector2, col: Color) -> void:
	if vp.x <= 0.0 or vp.y <= 0.0:
		return
	if r1 <= r0 or a1 <= a0:
		return
	var pts := PackedVector2Array()
	for k in 3:
		var a := lerpf(a0, a1, float(k) * 0.5)
		pts.append(c + Vector2(cos(a) / aspect * vp.x, sin(a) * vp.y) * r0)
	for k in 3:
		var a := lerpf(a1, a0, float(k) * 0.5)
		pts.append(c + Vector2(cos(a) / aspect * vp.x, sin(a) * vp.y) * r1)
	draw_colored_polygon(pts, col)


static func _sstep(a: float, b: float, x: float) -> float:
	var t := clampf((x - a) / (b - a), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


func _draw() -> void:
	if main == null or main.race_state == "title":
		return
	var burst: float = main.line_burst
	var rush: float = main.rush
	if burst <= 0.01 and rush <= 0.01:
		return
	var vp := get_viewport_rect().size
	var aspect := vp.x / maxf(vp.y, 1.0)
	var c := Vector2(vp.x * 0.5, vp.y * 0.52)
	if rush > 0.01:
		# faint edge speed streaks (outer region only, the centre stays sharp)
		var cells := 44
		for ci in cells:
			var h1 := fposmod(sin(float(ci) * 127.1 + 3.17) * 43758.5453, 1.0)
			if h1 < 0.42:
				continue
			var h2 := fposmod(sin(float(ci) * 311.7 + 71.3) * 24634.6345, 1.0)
			var ang_c := (float(ci) + 0.5) / float(cells) * TAU
			var half := TAU / float(cells) * 0.16
			var kf := 0.9 + h2 * 1.1
			var ph := -_t * (0.9 + h1 * 1.2) + h2 * 6.0
			var n_lo := int(floor(0.46 * kf + ph))
			var n_hi := int(ceil(1.5 * kf + ph))
			for n in range(n_lo, n_hi + 1):
				var r0: float = (float(n) + 0.2 - ph) / kf
				var r1: float = (float(n) + 0.8 - ph) / kf
				r0 = maxf(r0, 0.46)
				r1 = minf(r1, 1.5)
				if r1 - r0 < 0.08:
					continue
				var rm := (r0 + r1) * 0.5
				var win := _sstep(0.42, 0.72, rm)
				if win <= 0.01:
					continue
				var a := 0.085 * rush * win * (0.45 + 0.55 * h2)
				_wedge(c, r0, r1, ang_c - half, ang_c + half, aspect, vp, Color(0.72, 0.86, 1.0, a))
	if burst > 0.01:
		# crisp radial dash burst (web PostFX burst formula: 58 cells, hash-gated dashes flowing outward)
		var cells_b := 58
		var col := Color(0.62, 0.88, 1.0)
		for ci in cells_b:
			var h1 := fposmod(sin(float(ci) * 127.1 + 3.17) * 43758.5453, 1.0)
			if h1 < 0.6:
				continue
			var h2 := fposmod(sin(float(ci) * 311.7 + 71.3) * 24634.6345, 1.0)
			var ang_c := (float(ci) + 0.5) / float(cells_b) * TAU
			var cell_w := TAU / float(cells_b)
			var kf := 1.1 + h2 * 1.8
			var ph := -_t * (2.6 + h1 * 2.4) + h2 * 8.0
			var n_lo := int(floor(0.30 * kf + ph))
			var n_hi := int(ceil(1.32 * kf + ph))
			for n in range(n_lo, n_hi + 1):
				var r0: float = (float(n) + 0.14 - ph) / kf
				var r1: float = (float(n) + 0.52 - ph) / kf
				# fade edges of the dash (flow .02-.14 in, .52-.86 out)
				if r1 <= 0.3 or r0 >= 1.32:
					continue
				var r0f := maxf(r0, 0.32)
				var r1f := minf(r1, 1.30)
				if r1f - r0f < 0.02:
					continue
				var rm := (r0f + r1f) * 0.5
				var win := _sstep(0.32, 0.56, rm) * (1.0 - _sstep(1.02, 1.30, rm))
				if win <= 0.01:
					continue
				var a: float = burst * (0.5 + 0.5 * h2) * 0.85 * win
				# outer soft halo + inner bright core
				_wedge(c, r0f, r1f, ang_c - cell_w * 0.10, ang_c + cell_w * 0.10, aspect, vp, Color(col.r, col.g, col.b, a * 0.30))
				_wedge(c, r0f, r1f, ang_c - cell_w * 0.03, ang_c + cell_w * 0.03, aspect, vp, Color(col.r, col.g, col.b, a))
