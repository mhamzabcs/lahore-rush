class_name Route
extends RefCounted
## Road model: a sampled centreline built from MAPS[map_id] (exported from the web build's
## src/05_maps.js by tools/export_map.mjs) plus the road-coordinate helpers ported from
## src/10_world.js (heightAt, roadAt, worldToRoad, bend speeds, roundabout oncoming paths).
## Coordinates match the web build: x/z world metres, +d = left of travel direction, heading A
## with tangent (sin A, cos A). Godot yaw for the player car is A + PI (its forward is -Z).

const STEP := 1.0
const ROAD_HALF := 11.0
const SIDEWALK := 4.6
const CURB_H := 0.2
const RACE_LANES := [2.0, 5.6, 9.2]
const NCP := 8
const IDS := ["rahbar", "city", "plains"] # every map, in title-screen order

var id := ""
var name := ""
var info := ""
var north := 0.0
var divided := false
var med := 0.0
var right := 0.0
var road_half := ROAD_HALF
var sidewalk := SIDEWALK
var race_lanes: Array = RACE_LANES.duplicate()
var onc_lanes: Array = []
var one_way: Array = []
var turns: Array = []
var under: Array = []
var bridges: Array = []
var rings: Array = []
var deck: Array = []
var places: Array = []
var signs: Array = []
var lights: Array = []
var zebra: Array = []
var arms: Array = []
var bulbs: Array = []
var halts: Array = []
var flyovers: Array = []
var gate: Variant = null
var minar := 0.0
var ads: Dictionary = {}
var suburb := 0.0
var plains := false # open country by day: plains_world.gd instead of city_world.gd
var verge := 0.0 # drivable grass beyond each road edge
const RAIL_D := 1.6 # guardrail, metres beyond the road edge
const RAIL_BACK := 0.8 # room behind it for sign posts, kept clear of cars on the grass
var rails: Array = [] # [from s, to s, side (+1 left)]: solid, on the outside of bends and at sign posts
var overheads: Array = [] # s of the signs above the race lanes
var slopes: Array = []
var checkpoints: Array = []
var finish_s := 0.0
var L := 0.0
var N := 0

var X: PackedFloat32Array
var Z: PackedFloat32Array
var A: PackedFloat32Array
var TX: PackedFloat32Array
var TZ: PackedFloat32Array
var NX: PackedFloat32Array
var NZ: PackedFloat32Array
var BEND_V: PackedFloat32Array
var _rings_path: Array = [] # per ring: Array of [x, z, a]
var _rings_len: Array = []


static func load_map(map_id: String = "rahbar") -> Route:
	var f := FileAccess.open("res://assets/data/maps.json", FileAccess.READ)
	if f == null:
		push_error("maps.json missing — run: node godot/tools/export_map.mjs")
		return null
	var data: Dictionary = JSON.parse_string(f.get_as_text())
	var maps: Dictionary = data.get("maps", {})
	if not maps.has(map_id):
		push_error("unknown map id: " + map_id)
		return null
	return Route.new(maps[map_id])


func _init(m: Dictionary) -> void:
	id = m.get("id", "rahbar")
	name = m.get("name", "")
	info = m.get("info", "")
	north = float(m.get("north", 0.0))
	divided = bool(m.get("divided", false))
	med = 3.0 if divided else 0.0
	right = ROAD_HALF + med
	race_lanes = RACE_LANES.duplicate()
	onc_lanes = [-5.0, -8.6, -12.2] if divided else [-2.2, -6.0, -9.4]
	one_way = m.get("oneWay", [])
	turns = m.get("turns", [])
	under = m.get("under", [])
	bridges = m.get("bridges", [])
	rings = m.get("rings", [])
	deck = m.get("deck", [])
	places = m.get("places", [])
	signs = m.get("signs", [])
	lights = m.get("lights", [])
	zebra = m.get("zebra", [])
	arms = m.get("arms", [])
	bulbs = m.get("bulbs", [])
	halts = m.get("halts", [])
	flyovers = m.get("flyovers", [])
	gate = m.get("gate", null)
	minar = float(m.get("minar", 0.0))
	ads = m.get("ads", {})
	suburb = float(m.get("suburb", 0.0))
	plains = bool(m.get("plains", false))
	verge = float(m.get("verge", 0.0))
	slopes = []
	for b in bridges:
		slopes.append(b)
	for u in under:
		slopes.append(u)
	checkpoints = []
	for c in m.get("checkpoints", []):
		checkpoints.append(float(c))
	finish_s = float(m.get("finishS", 0.0))
	_build_route(m.get("curves", []))
	_build_rails(m.get("curves", []))
	_build_bends()
	_build_rings_paths()


func _build_route(curves: Array) -> void:
	var xs: Array = []
	var zs: Array = []
	var angles: Array = []
	var x := 0.0
	var z := 0.0
	var a := 0.0
	for c in curves:
		var length := float(c[0])
		var deg := float(c[1])
		var k := (deg * PI / 180.0) / length
		var n := int(round(length / STEP))
		for t in n:
			xs.append(x)
			zs.append(z)
			angles.append(a)
			var ah := a + k * 0.5 * STEP
			x += sin(ah) * STEP
			z += cos(ah) * STEP
			a += k * STEP
	xs.append(x)
	zs.append(z)
	angles.append(a)
	N = xs.size()
	# long maps: keep the middle at the origin
	if N > 5000:
		var minx: float = xs.min()
		var maxx: float = xs.max()
		var minz: float = zs.min()
		var maxz: float = zs.max()
		var mx := (minx + maxx) * 0.5
		var mz := (minz + maxz) * 0.5
		for i in N:
			xs[i] -= mx
			zs[i] -= mz
	L = float(N - 1) * STEP
	X = PackedFloat32Array(xs)
	Z = PackedFloat32Array(zs)
	A = PackedFloat32Array(angles)
	TX = PackedFloat32Array()
	TZ = PackedFloat32Array()
	NX = PackedFloat32Array()
	NZ = PackedFloat32Array()
	TX.resize(N)
	TZ.resize(N)
	NX.resize(N)
	NZ.resize(N)
	for i in N:
		var s := sin(A[i])
		var c2 := cos(A[i])
		TX[i] = s
		TZ[i] = c2
		NX[i] = c2
		NZ[i] = -s


func _build_rails(curves: Array) -> void:
	rails = []
	overheads = []
	if not plains:
		return
	var s := 0.0
	for c in curves:
		var length := float(c[0])
		var deg := float(c[1])
		var mid := s + length * 0.5
		if deg != 0.0 and length / absf(deg_to_rad(deg)) < 650.0:
			rails.append([s, s + length, -signf(deg)]) # a positive bend turns left
		elif deg == 0.0 and s > 0.0 and checkpoints.all(func(cp): return absf(cp - mid) > 90.0):
			overheads.append(mid)
			rails.append([mid - 16.0, mid + 12.0, 1.0])
		s += length


## Side limits for a car at (s, d): `lo` and `hi` narrowed by a rail beside it. A rail holds from both
## sides, and takes hold gradually at its ends so that clipping one does not throw the car sideways.
func rail_limits(s: float, d: float, lo: float, hi: float, inset: float) -> Vector2:
	for r in rails:
		if s <= r[0] or s >= r[1]:
			continue
		var side: float = r[2]
		var rd := road_half + RAIL_D
		var grip := smoothstep(0.0, 12.0, minf(s - r[0], r[1] - s))
		if d * side < rd:
			var lim := side * (rd - inset * grip)
			if side > 0.0:
				hi = minf(hi, lim)
			else:
				lo = maxf(lo, lim)
		else:
			var lim := side * (rd + (inset + RAIL_BACK) * grip)
			if side > 0.0:
				lo = maxf(lo, lim)
			else:
				hi = minf(hi, lim)
	return Vector2(lo, hi)


func _build_bends() -> void:
	BEND_V = PackedFloat32Array()
	BEND_V.resize(N)
	BEND_V.fill(99.0)
	if divided:
		for i in range(5, N - 5):
			var k: float = absf(A[i + 5] - A[i - 5]) / 10.0
			if k > 1.0 / 70.0:
				BEND_V[i] = sqrt(9.4 / k)
		for i in range(N - 2, -1, -1):
			BEND_V[i] = minf(BEND_V[i], sqrt(BEND_V[i + 1] * BEND_V[i + 1] + 18.0))


func _build_rings_paths() -> void:
	_rings_path.clear()
	_rings_len.clear()
	for r in rings:
		var s0 := float(r[0])
		var l1 := float(r[1])
		var l2 := float(r[2])
		var i1 := int(s0 + l1)
		var s1 := int(s0 + 2.0 * l1 + l2)
		var phi := A[i1] - A[int(s0)]
		var rlen := l2 / (A[i1] - A[int(s1)])
		var rot := 2.0 * phi + A[s1] - A[int(s0)]
		var arc := rlen * rot
		var x := X[s1] - NX[s1] * med
		var z := Z[s1] - NZ[s1] * med
		var a := A[s1] + PI
		var length := 2.0 * l1 + arc
		var h := 0.05
		var path: Array = []
		var next := 0.0
		var u := 0.0
		while u <= length + 1.0:
			if u >= next:
				path.append([x, z, a])
				next += 1.0
			var k := (phi / l1) if (u < l1 or u > l1 + arc) else (-1.0 / rlen)
			x += sin(a + k * h * 0.5) * h
			z += cos(a + k * h * 0.5) * h
			a += k * h
			u += h
		_rings_path.append(path)
		_rings_len.append(length)


# ------------------------------------------------------------------ helpers

func within(list: Array, s: float, pad: float = 0.0) -> bool:
	for r in list:
		if s > float(r[0]) - pad and s < float(r[1]) + pad:
			return true
	return false


func in_ring(s: float, pad: float = 0.0) -> bool:
	for r in rings:
		var s0 := float(r[0])
		var s1 := s0 + 2.0 * float(r[1]) + float(r[2])
		if s > s0 - pad and s < s1 + pad:
			return true
	return false


func in_one_way(s: float, pad: float = 0.0) -> bool:
	return within(one_way, s, pad)


## Elevated road beside the route (MAP.deck, web deckPath): [x, z, yaw, deck height] every 12 m. It
## climbs from the kerb over 120 m, then runs straight on above the U-turn.
func deck_path() -> Array:
	var out: Array = []
	if deck.size() < 2:
		return out
	var s := float(deck[0])
	while s <= float(deck[1]):
		var fr := frame_at(s, -19.7)
		out.append([float(fr.x), float(fr.z), float(fr.a), 0.4 + 7.8 * smoothstep(0.0, 120.0, s - float(deck[0]))])
		s += 12.0
	var e: Array = out[-1]
	for k in range(12, 265, 12):
		out.append([e[0] + sin(e[2]) * k, e[1] + cos(e[2]) * k, e[2], 8.2])
	return out


func road_angle(s: float) -> float:
	var i := clampi(int(floor(s)), 0, N - 2)
	var f := clampf(s - float(i), 0.0, 1.0)
	return A[i] + (A[i + 1] - A[i]) * f


## heightAt: flat except bridges/underpasses and their ramps (smoothstep over the ramp length)
func height_at(s: float) -> float:
	var y := 0.0
	for sl in slopes:
		var a := float(sl[0])
		var b := float(sl[1])
		var up := float(sl[2])
		var h := float(sl[3])
		if s > a and s < b:
			y = h * smoothstep(0.0, up, minf(s - a - 10.0, b - 10.0 - s))
	return y


func grade_at(s: float) -> float:
	if slopes.is_empty():
		return 0.0
	return height_at(s + 0.5) - height_at(s - 0.5)


func bend_v(s: float) -> float:
	return BEND_V[clampi(roundi(s), 0, N - 1)]


func place_at(s: float) -> Variant:
	var found: Variant = null
	for p in places:
		if float(p[0]) <= s:
			found = p
		else:
			break
	return found


## roadAt: fills/returns {x, y, z, a, nx, nz, g} for road coords (s, d) — port of src/10_world.js roadAt
func frame_at(s: float, d: float) -> Dictionary:
	s = clampf(s, 0.0, L)
	var i := int(floor(s))
	if i > N - 2:
		i = N - 2
	var f := s - float(i)
	var nx := NX[i] + (NX[i + 1] - NX[i]) * f
	var nz := NZ[i] + (NZ[i + 1] - NZ[i]) * f
	var out := {
		"x": X[i] + (X[i + 1] - X[i]) * f + nx * d,
		"z": Z[i] + (Z[i + 1] - Z[i]) * f + nz * d,
		"a": A[i] + (A[i + 1] - A[i]) * f,
		"nx": nx, "nz": nz,
		"y": height_at(s),
		"g": grade_at(s),
	}
	if out.y < 0.0 and (d > ROAD_HALF + 0.01 or d < -right - 0.01):
		out.y = 0.0
		out.g = 0.0
	if d <= -med and not rings.is_empty():
		for ri in rings.size():
			var r: Array = rings[ri]
			var s0 := float(r[0])
			var s1 := s0 + 2.0 * float(r[1]) + float(r[2])
			if s > s0 and s < s1:
				var path: Array = _rings_path[ri]
				var u := (s1 - s) / (s1 - s0) * float(_rings_len[ri])
				var k := mini(int(floor(u)), path.size() - 2)
				var w := u - float(k)
				var p: Array = path[k]
				var q: Array = path[k + 1]
				out.a = float(p[2]) + (float(q[2]) - float(p[2])) * w - PI
				out.nx = cos(out.a)
				out.nz = -sin(out.a)
				out.x = float(p[0]) + (float(q[0]) - float(p[0])) * w + out.nx * (d + med)
				out.z = float(p[1]) + (float(q[1]) - float(p[1])) * w + out.nz * (d + med)
				break
	return out


func point_at(s: float, d: float, dy: float = 0.0) -> Vector3:
	var fr := frame_at(s, d)
	return Vector3(fr.x, fr.y + dy, fr.z)


## worldToRoad: nearest route sample (windowed by hint, widening like the web version) then local
## projection onto the segment tangent/normal. Returns {i, s, d}.
func world_to_road(px: float, pz: float, hint: int = 0) -> Dictionary:
	var lo := maxi(0, hint - 55)
	var hi := mini(N - 1, hint + 55)
	var best := lo
	var bd := 1.0e18
	for i in range(lo, hi + 1):
		var dx := px - X[i]
		var dz := pz - Z[i]
		var dd := dx * dx + dz * dz
		if dd < bd:
			bd = dd
			best = i
	if (best == lo and lo > 0) or (best == hi and hi < N - 1):
		for i in range(0, N, 4):
			var dx := px - X[i]
			var dz := pz - Z[i]
			var dd := dx * dx + dz * dz
			if dd < bd:
				bd = dd
				best = i
		var l2 := maxi(0, best - 5)
		var h2 := mini(N - 1, best + 5)
		for i in range(l2, h2 + 1):
			var dx := px - X[i]
			var dz := pz - Z[i]
			var dd := dx * dx + dz * dz
			if dd < bd:
				bd = dd
				best = i
	var i := mini(best, N - 2)
	var dx := px - X[i]
	var dz := pz - Z[i]
	var along := dx * TX[i] + dz * TZ[i]
	var lat := dx * NX[i] + dz * NZ[i]
	return {"i": i, "s": float(i) * STEP + along, "d": lat}
