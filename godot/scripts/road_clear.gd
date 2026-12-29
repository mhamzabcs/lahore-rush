extends RefCounted
## Footprint-vs-road clearance helper for the procedural city (Prompt 10B).
## Builds the road corridor as ground triangles from the same road strips city_world draws
## (full width including pavements for buildings, carriageway only for props) and answers
## oriented-footprint overlap queries with a vertical separation check so an underpass below or
## a flyover above does not count as a collision when the heights really are separate.

const CLEARANCE_H := 4.5 # vertical envelope of traffic / road structure above the road surface
const EPS := 0.04 # metres of penetration ignored (touching edges are not an overlap)
const CELL := 4.0
const DECK_SRC := 9000
const STRIDE := 8 # x0,z0,x1,z1,x2,z2,ymin,ymax

var _v := PackedFloat32Array()
var _flags := PackedInt32Array() # bit 0: full corridor (road+pavements), bit 1: carriageway
var _src := PackedInt32Array() # 0 route/rings, >0 arm index + 1
var _cells: Dictionary = {} # spatial hash cell -> Array[int] triangle indices
var _seen := PackedInt32Array()
var _qid := 0
var tri_count := 0


static func build(route: Route, arms: Array):
	var rc = load("res://scripts/road_clear.gd").new()
	rc._build_route(route)
	for i in arms.size():
		rc._build_arm(arms[i], i + 1)
	rc._build_deck(route)
	rc._seen.resize(rc.tri_count)
	return rc


func _cell_key(ix: int, iz: int) -> int:
	return ix * 100000 + iz


func _add_tri(p0: Vector2, p1: Vector2, p2: Vector2, y0: float, y1: float, y2: float,
		flags: int, src: int) -> void:
	var ymin := minf(y0, minf(y1, y2))
	var ymax := maxf(y0, maxf(y1, y2))
	var base := _v.size()
	_v.resize(base + STRIDE)
	_v[base + 0] = p0.x
	_v[base + 1] = p0.y
	_v[base + 2] = p1.x
	_v[base + 3] = p1.y
	_v[base + 4] = p2.x
	_v[base + 5] = p2.y
	_v[base + 6] = ymin
	_v[base + 7] = ymax
	_flags.append(flags)
	_src.append(src)
	var idx := tri_count
	tri_count += 1
	var minx := minf(p0.x, minf(p1.x, p2.x))
	var maxx := maxf(p0.x, maxf(p1.x, p2.x))
	var minz := minf(p0.y, minf(p1.y, p2.y))
	var maxz := maxf(p0.y, maxf(p1.y, p2.y))
	var ix0 := int(floor(minx / CELL))
	var ix1 := int(floor(maxx / CELL))
	var iz0 := int(floor(minz / CELL))
	var iz1 := int(floor(maxz / CELL))
	for ix in range(ix0, ix1 + 1):
		for iz in range(iz0, iz1 + 1):
			var k := _cell_key(ix, iz)
			if _cells.has(k):
				var arr: Array = _cells[k]
				arr.append(idx)
			else:
				_cells[k] = [idx]


func _add_quad(a: Dictionary, b: Dictionary, c: Dictionary, d: Dictionary, flags: int, src: int) -> void:
	var pa := Vector2(a.x, a.z)
	var pb := Vector2(b.x, b.z)
	var pc := Vector2(c.x, c.z)
	var pd := Vector2(d.x, d.z)
	_add_tri(pa, pb, pc, float(a.y), float(b.y), float(c.y), flags, src)
	_add_tri(pa, pc, pd, float(a.y), float(c.y), float(d.y), flags, src)


func _build_route(route: Route) -> void:
	var rh := route.road_half
	var rt := route.right
	var sw := route.sidewalk
	var strips: Array = [] # [d0, d1, flags]
	if route.divided:
		strips = [
			[-rt - sw, -rt, 1], [-rt, -route.med, 3], [-route.med, 0.0, 1],
			[0.0, rh, 3], [rh, rh + sw, 1],
		]
	else:
		strips = [[-rt - sw, -rt, 1], [-rt, rh, 3], [rh, rh + sw, 1]]
	# unique d boundary values
	var dvals: Array = []
	for st in strips:
		for dv in [float(st[0]), float(st[1])]:
			if not dvals.has(dv):
				dvals.append(dv)
	dvals.sort()
	var nd := dvals.size()
	var step := 1.0
	var s := 0.0
	var prev: Array = []
	for k in nd:
		var fr := route.frame_at(0.0, float(dvals[k]))
		prev.append({"x": fr.x, "y": fr.y, "z": fr.z})
	while s < route.L - 0.0001:
		var s2 := minf(route.L, s + step)
		var curr: Array = []
		for k in nd:
			var fr2 := route.frame_at(s2, float(dvals[k]))
			curr.append({"x": fr2.x, "y": fr2.y, "z": fr2.z})
		for st in strips:
			var i0 := dvals.find(float(st[0]))
			var i1 := dvals.find(float(st[1]))
			_add_quad(prev[i0], prev[i1], curr[i1], curr[i0], int(st[2]), 0)
		prev = curr
		s = s2


## The flyover keeps its whole column of air free: nothing may stand under or poke through it.
func _build_deck(route: Route) -> void:
	var path := route.deck_path()
	for i in range(path.size() - 1):
		var c: Array = []
		for q in [path[i], path[i + 1]]:
			for d in [8.0, -8.0]:
				c.append({"x": q[0] + cos(q[2]) * d, "z": q[1] - sin(q[2]) * d, "y": 0.0})
		_add_quad(c[0], c[1], c[3], c[2], 3, DECK_SRC)


func _build_arm(arm: Dictionary, src: int) -> void:
	var aa: float = arm.a
	var tx := sin(aa)
	var tz := cos(aa)
	var nx := cos(aa)
	var nz := -sin(aa)
	var ox: float = arm.x
	var oz: float = arm.z
	var oy: float = arm.y + 0.28
	var w: float = arm.w
	var li: float = float(arm.len_in) - 0.15
	var lt: float = arm.len
	var fw := 2.2
	# footpaths + carriageway for the full corridor, carriageway only for props
	var full_hw := w * 0.5 + fw
	var a0 := {"x": ox + tx * li + nx * full_hw, "z": oz + tz * li + nz * full_hw, "y": oy}
	var b0 := {"x": ox + tx * li - nx * full_hw, "z": oz + tz * li - nz * full_hw, "y": oy}
	var c0 := {"x": ox + tx * lt - nx * full_hw, "z": oz + tz * lt - nz * full_hw, "y": oy}
	var d0 := {"x": ox + tx * lt + nx * full_hw, "z": oz + tz * lt + nz * full_hw, "y": oy}
	_add_quad(a0, b0, c0, d0, 1, src)
	var chw := w * 0.5
	var a1 := {"x": ox + tx * li + nx * chw, "z": oz + tz * li + nz * chw, "y": oy}
	var b1 := {"x": ox + tx * li - nx * chw, "z": oz + tz * li - nz * chw, "y": oy}
	var c1 := {"x": ox + tx * lt - nx * chw, "z": oz + tz * lt - nz * chw, "y": oy}
	var d1 := {"x": ox + tx * lt + nx * chw, "z": oz + tz * lt + nz * chw, "y": oy}
	_add_quad(a1, b1, c1, d1, 2, src)


## True when an oriented 2D footprint (centre x/z, unit axes ax/az, half extents hx/hz) at vertical
## span [base, top] overlaps the corridor selected by `flags` (1 = full, 2 = carriageway).
func overlaps(x: float, z: float, ax: Vector2, az: Vector2, hx: float, hz: float,
		base: float, top: float, flags: int = 1, pad: float = 0.0, ignore_src: int = -1) -> bool:
	return _query(x, z, ax, az, hx, hz, base, top, flags, pad, ignore_src, false) != -1


## Like overlaps() but returns the source id of the first overlapping road triangle (-1 none).
func hit_source(x: float, z: float, ax: Vector2, az: Vector2, hx: float, hz: float,
		base: float, top: float, flags: int = 1, pad: float = 0.0, ignore_src: int = -1) -> int:
	return _query(x, z, ax, az, hx, hz, base, top, flags, pad, ignore_src, true)


func _query(x: float, z: float, ax: Vector2, az: Vector2, hx: float, hz: float,
		base: float, top: float, flags: int, pad: float, ignore_src: int, return_src: bool) -> int:
	_qid += 1
	var qid := _qid
	if qid >= 2000000000:
		_seen.fill(0)
		_qid = 1
		qid = 1
	var ehx := hx + pad
	var ehz := hz + pad
	var ext_x := absf(ax.x) * ehx + absf(az.x) * ehz
	var ext_z := absf(ax.y) * ehx + absf(az.y) * ehz
	var ix0 := int(floor((x - ext_x) / CELL))
	var ix1 := int(floor((x + ext_x) / CELL))
	var iz0 := int(floor((z - ext_z) / CELL))
	var iz1 := int(floor((z + ext_z) / CELL))
	for ix in range(ix0, ix1 + 1):
		for iz in range(iz0, iz1 + 1):
			var k := _cell_key(ix, iz)
			if not _cells.has(k):
				continue
			var arr: Array = _cells[k]
			for ti_v in arr:
				var ti: int = int(ti_v)
				if _seen[ti] == qid:
					continue
				_seen[ti] = qid
				if (_flags[ti] & flags) == 0:
					continue
				var src: int = _src[ti]
				if ignore_src >= 0 and src == ignore_src:
					continue
				var o: int = ti * STRIDE
				var ymin: float = _v[o + 6]
				var ymax: float = _v[o + 7]
				if base > ymax + CLEARANCE_H or top < ymin:
					continue
				if _sat_overlap(x, z, ax, az, ehx, ehz, o):
					return src if return_src else 0
	return -1 if return_src else -1


func _axis_sep(x: float, z: float, ax: Vector2, az: Vector2, hx: float, hz: float,
		nx: float, nz: float, tmin: float, tmax: float) -> float:
	# returns penetration along the given (not necessarily unit) axis, normalised by axis length
	var cproj: float = x * nx + z * nz
	var rad: float = hx * absf(ax.x * nx + ax.y * nz) + hz * absf(az.x * nx + az.y * nz)
	var bmin: float = cproj - rad
	var bmax: float = cproj + rad
	var ov: float = minf(bmax, tmax) - maxf(bmin, tmin)
	if ov <= 0.0:
		return 0.0
	var ln: float = sqrt(nx * nx + nz * nz)
	if ln < 1e-9:
		return 0.0
	return ov / ln


func _sat_overlap(x: float, z: float, ax: Vector2, az: Vector2, hx: float, hz: float, o: int) -> bool:
	var x0: float = _v[o + 0]
	var z0: float = _v[o + 1]
	var x1: float = _v[o + 2]
	var z1: float = _v[o + 3]
	var x2: float = _v[o + 4]
	var z2: float = _v[o + 5]
	# building axes: inline to avoid per-triangle allocations
	var p0: float = x0 * ax.x + z0 * ax.y
	var p1: float = x1 * ax.x + z1 * ax.y
	var p2: float = x2 * ax.x + z2 * ax.y
	var tmin: float = minf(p0, minf(p1, p2))
	var tmax: float = maxf(p0, maxf(p1, p2))
	if _axis_sep(x, z, ax, az, hx, hz, ax.x, ax.y, tmin, tmax) <= EPS:
		return false
	p0 = x0 * az.x + z0 * az.y
	p1 = x1 * az.x + z1 * az.y
	p2 = x2 * az.x + z2 * az.y
	tmin = minf(p0, minf(p1, p2))
	tmax = maxf(p0, maxf(p1, p2))
	if _axis_sep(x, z, ax, az, hx, hz, az.x, az.y, tmin, tmax) <= EPS:
		return false
	# triangle edge normals
	var ex: float = x1 - x0
	var ez: float = z1 - z0
	if _tri_axis(x, z, ax, az, hx, hz, -ez, ex, x0, z0, x1, z1, x2, z2) <= EPS:
		return false
	ex = x2 - x1
	ez = z2 - z1
	if _tri_axis(x, z, ax, az, hx, hz, -ez, ex, x0, z0, x1, z1, x2, z2) <= EPS:
		return false
	ex = x0 - x2
	ez = z0 - z2
	if _tri_axis(x, z, ax, az, hx, hz, -ez, ex, x0, z0, x1, z1, x2, z2) <= EPS:
		return false
	return true


func _tri_axis(x: float, z: float, ax: Vector2, az: Vector2, hx: float, hz: float,
		nx: float, nz: float, x0: float, z0: float, x1: float, z1: float, x2: float, z2: float) -> float:
	var p0: float = x0 * nx + z0 * nz
	var p1: float = x1 * nx + z1 * nz
	var p2: float = x2 * nx + z2 * nz
	var tmin: float = minf(p0, minf(p1, p2))
	var tmax: float = maxf(p0, maxf(p1, p2))
	return _axis_sep(x, z, ax, az, hx, hz, nx, nz, tmin, tmax)
