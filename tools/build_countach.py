"""Lamborghini Countach concept, v2 (classic, no Pakistan livery) — standalone Blender model, NOT in the game.

usage: blender -b --factory-startup -P tools/build_countach.py [-- --draft] [view ...]
Outputs to visuals/countach/: countach_classic.glb / .blend and classic_<view>.png

Changes vs v1: smoother lofted body (more stations, 6 sub-slices, 4-point rounded creases, edge-split smooth
shading), more realistic Countach proportions, front end rebuilt (pop-up covers on the fenders, trunk-lid shut
lines, slim hood vents, full-width front spoiler + indicators, tapered mirrors), finer glass with black window
trim, smooth wheel arches with rolled lips, richer rear details (layered round lamps, fuel caps, side markers,
antenna, airfoil wing) and extra front / front-side preview views.
Frame: +x forward, +y left, +z up, metres, ground z = 0. Axles x = 1.28 / -1.22, preview wheel r = 0.326.
"""
import bpy, bmesh, math, os, sys
from mathutils import Vector

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'visuals', 'countach')
os.makedirs(OUT, exist_ok=True)
ARGV = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
DRAFT = '--draft' in ARGV
GAME = '--game' in ARGV          # game asset build: tighter arches for the 0.31 m game wheels, no baked plate/text, export to assets/car.glb
ARCH_R = 0.350 if GAME else 0.365
PI = math.pi

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene

# ---------------------------------------------------------------- materials (classic Rosso Countach)
MAT_ORDER = ['paint', 'glass', 'dark', 'ledF', 'ledR', 'chrome', 'amber', 'white', 'red']
IDX = {k: i for i, k in enumerate(MAT_ORDER)}
MAT_DEF = {
    'paint':  dict(base=(0.52, 0.012, 0.016), rough=0.23, metal=0.12, coat=0.65),
    'glass':  dict(base=(0.008, 0.012, 0.018), rough=0.07, metal=0.32, coat=0.5),
    'dark':   dict(base=(0.012, 0.013, 0.016), rough=0.42, metal=0.25),
    'ledF':   dict(base=(1.0, 1.0, 1.0), rough=0.2, metal=0.0, emit=(1.0, 0.94, 0.84), emit_str=2.6),
    'ledR':   dict(base=(0.30, 0.002, 0.001), rough=0.25, metal=0.0, emit=(1.0, 0.002, 0.001), emit_str=0.9),
    'chrome': dict(base=(0.74, 0.76, 0.80), rough=0.15, metal=1.0),
    'amber':  dict(base=(0.55, 0.12, 0.01), rough=0.25, metal=0.0, emit=(1.0, 0.15, 0.008), emit_str=0.85),
    'white':  dict(base=(0.78, 0.79, 0.80), rough=0.3, metal=0.05, coat=0.35),
    'red':    dict(base=(0.42, 0.008, 0.012), rough=0.3, metal=0.1, coat=0.4),
}

def make_mat(name, base, rough=0.4, metal=0.0, coat=0.0, emit=None, emit_str=0.0):
    m = bpy.data.materials.new(name)
    m.diffuse_color = (*base, 1.0)
    m.use_nodes = True
    bsdf = m.node_tree.nodes.get('Principled BSDF')
    def setin(key, val):
        if bsdf and key in bsdf.inputs:
            bsdf.inputs[key].default_value = val
    setin('Base Color', (*base, 1.0)); setin('Roughness', rough); setin('Metallic', metal)
    if coat:
        setin('Coat Weight', coat); setin('Coat Roughness', 0.06)
    if emit is not None:
        setin('Emission Color', (*emit, 1.0)); setin('Emission Strength', emit_str)
    return m

for name in MAT_ORDER:
    make_mat(name, **MAT_DEF[name])
MAT = {n: bpy.data.materials[n] for n in MAT_ORDER}

# ---------------------------------------------------------------- shell section machinery
# station: x, bottom z, floor edge, sill, waist, shoulder, deck edge, deck centre z
ST = [
    (-2.08, 0.21, (0.82, 0.21), (0.92, 0.27), (0.970, 0.46), (0.975, 0.70), (0.86, 0.790), 0.825),
    (-1.94, 0.185, (0.86, 0.185), (0.97, 0.24), (1.000, 0.47), (1.005, 0.745), (0.875, 0.835), 0.860),
    (-1.74, 0.17, (0.88, 0.17), (1.00, 0.23), (1.018, 0.49), (1.015, 0.775), (0.865, 0.850), 0.870),
    (-1.50, 0.165, (0.885, 0.165), (1.008, 0.225), (1.024, 0.50), (1.018, 0.79), (0.855, 0.850), 0.870),
    (-1.22, 0.165, (0.885, 0.165), (1.005, 0.22), (1.020, 0.50), (1.008, 0.795), (0.84, 0.845), 0.860),
    (-0.96, 0.165, (0.87, 0.165), (0.975, 0.22), (0.985, 0.475), (0.955, 0.77), (0.80, 0.820), 0.835),
    (-0.70, 0.165, (0.85, 0.165), (0.94, 0.22), (0.955, 0.46), (0.92, 0.75), (0.78, 0.800), 0.820),
    (-0.44, 0.165, (0.84, 0.165), (0.93, 0.22), (0.945, 0.45), (0.91, 0.74), (0.765, 0.790), 0.810),
    (-0.16, 0.165, (0.84, 0.165), (0.93, 0.22), (0.945, 0.45), (0.91, 0.735), (0.755, 0.785), 0.800),
    (0.14, 0.165, (0.84, 0.165), (0.935, 0.22), (0.950, 0.445), (0.915, 0.73), (0.735, 0.775), 0.790),
    (0.42, 0.165, (0.84, 0.165), (0.945, 0.22), (0.965, 0.435), (0.925, 0.725), (0.70, 0.745), 0.760),
    (0.68, 0.17, (0.84, 0.17), (0.955, 0.225), (0.985, 0.43), (0.94, 0.72), (0.665, 0.695), 0.710),
    (0.94, 0.17, (0.845, 0.17), (0.97, 0.23), (1.00, 0.43), (0.955, 0.715), (0.64, 0.665), 0.675),
    (1.28, 0.175, (0.845, 0.175), (0.985, 0.235), (1.012, 0.44), (0.975, 0.715), (0.60, 0.585), 0.595),
    (1.62, 0.185, (0.825, 0.185), (0.95, 0.25), (0.975, 0.39), (0.90, 0.60), (0.565, 0.525), 0.530),
    (1.90, 0.20, (0.76, 0.20), (0.88, 0.26), (0.89, 0.345), (0.80, 0.47), (0.505, 0.445), 0.450),
    (2.08, 0.22, (0.64, 0.22), (0.74, 0.27), (0.76, 0.33), (0.67, 0.40), (0.42, 0.385), 0.390),
    (2.14, 0.24, (0.52, 0.24), (0.60, 0.27), (0.61, 0.315), (0.55, 0.355), (0.33, 0.35), 0.355),
]
SUB = 6
ROUND = {1: 0.22, 3: 0.24, 4: 0.34}

def pchip(xs, ys, x):
    h = [q - p for p, q in zip(xs, xs[1:])]
    d = [(q - p) / k for p, q, k in zip(ys, ys[1:], h)]
    m = [d[0]] + [0 if p * q <= 0 else 2 * p * q / (p + q) for p, q in zip(d, d[1:])] + [d[-1]]
    i = max(k for k in range(len(h)) if xs[k] <= x or k == 0)
    t = (x - xs[i]) / h[i]
    return (1 + 2 * t) * (1 - t) ** 2 * ys[i] + t * (1 - t) ** 2 * h[i] * m[i] + t * t * (3 - 2 * t) * ys[i + 1] + t * t * (t - 1) * h[i] * m[i + 1]

XS = [s[0] for s in ST]

def half(x):
    at = lambda f: pchip(XS, [f(s) for s in ST], x)
    P = [(0, at(lambda s: s[1]))] + [(at(lambda s: s[k][0]), at(lambda s: s[k][1])) for k in range(2, 7)] + [(0, at(lambda s: s[7]))]
    pts, strip = [P[0]], [0]
    for k in range(1, 6):
        r = ROUND.get(k - 1)
        c = Vector(P[k])
        if r:
            u, w = c.lerp(Vector(P[k - 1]), r), c.lerp(Vector(P[k + 1]), r)
            for t in (0, 0.25, 0.5, 0.75):
                pts.append(tuple((1 - t) ** 2 * u + 2 * t * (1 - t) * c + t * t * w)); strip.append('r')
            pts.append(tuple(w)); strip.append(k)
        else:
            pts.append(tuple(c)); strip.append(k)
    pts.append(P[6])
    return pts, strip

def new_obj(name, bm, slots, closed=True):
    me = bpy.data.meshes.new(name)
    for m in slots:
        me.materials.append(MAT[m] if isinstance(m, str) and m in MAT else (bpy.data.materials[m] if isinstance(m, str) else m))
    if closed and bm.faces:
        bm.normal_update()
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me); bm.free()
    ob = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(ob)
    return ob

def smooth_obj(ob, angle=32.0):
    bpy.ops.object.select_all(action='DESELECT')
    ob.select_set(True); bpy.context.view_layer.objects.active = ob
    mod = ob.modifiers.new('es', 'EDGE_SPLIT')
    mod.use_edge_angle = True; mod.use_edge_sharp = True; mod.split_angle = math.radians(angle)
    bpy.ops.object.modifier_apply(modifier=mod.name)
    ob.data.polygons.foreach_set('use_smooth', [True] * len(ob.data.polygons))
    ob.data.update()

# ---------------------------------------------------------------- shell
bm = bmesh.new()
rings_x, spans = [], []
for i in range(len(ST) - 1):
    for j in range(SUB):
        rings_x.append(XS[i] + (XS[i + 1] - XS[i]) * j / SUB); spans.append(i)
rings_x.append(XS[-1])
strip = half(0)[1]
rings = []
for x in rings_x:
    pts = half(x)[0]
    rings.append([bm.verts.new((x, y, z)) for y, z in pts] + [bm.verts.new((x, -y, z)) for y, z in pts[-2:0:-1]])
F = {}
n = len(rings[0])
for j, i in enumerate(spans):
    for k in range(n):
        f = bm.faces.new((rings[j][k], rings[j][(k + 1) % n], rings[j + 1][(k + 1) % n], rings[j + 1][k]))
        c = strip[k] if k < len(strip) else strip[n - 1 - k]
        F.setdefault((i, c), []).append(f)
        if c == 0 or (c == 1 and 2 <= i <= 11):
            f.material_index = IDX['dark']
tail = bm.faces.new(rings[0]); nose = bm.faces.new(rings[-1])
tail.material_index = IDX['paint']; nose.material_index = IDX['paint']
bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
bmesh.ops.triangulate(bm, faces=bm.faces)
assert all(e.is_manifold for e in bm.edges), 'shell must be watertight before cutting'
shell = new_obj('shell', bm, MAT_ORDER, closed=False)

FRONT_AX, REAR_AX = 1.28, -1.22
for ax in (FRONT_AX, REAR_AX):
    for s in (1, -1):
        cb = bmesh.new()
        bmesh.ops.create_cone(cb, cap_ends=True, segments=48, radius1=ARCH_R, radius2=ARCH_R, depth=0.44)
        for v in cb.verts:
            v.co = Vector((ax + v.co.x, s * 1.0 + v.co.z, 0.31 + v.co.y))
        for f in cb.faces:
            f.material_index = IDX['dark']
        cut = new_obj('cut', cb, MAT_ORDER, closed=True)
        mod = shell.modifiers.new('arch', 'BOOLEAN'); mod.operation = 'DIFFERENCE'; mod.solver = 'EXACT'; mod.object = cut
        bpy.context.view_layer.objects.active = shell
        bpy.ops.object.modifier_apply(modifier=mod.name)
        bpy.data.objects.remove(cut)
from mathutils.bvhtree import BVHTree
tree = BVHTree.FromPolygons([v.co for v in shell.data.vertices], [p.vertices for p in shell.data.polygons])
for ax in (FRONT_AX, REAR_AX):
    for s in (1, -1):
        for a in range(10, 180, 10):
            hit = tree.ray_cast(Vector((ax + (ARCH_R - 0.015) * math.cos(math.radians(a)), s * 1.3, 0.31 + (ARCH_R - 0.015) * math.sin(math.radians(a)))), Vector((0, -s, 0)))[0]
            assert hit is None or abs(hit.y) < 0.80, f'paint covers the wheel arch at x={ax} side={s} angle={a}: {hit}'

def side_y(x, z):
    p, c = half(x)
    top = next(i for i, s in enumerate(c) if s == 4) + 1
    p = p[:top + 1]
    for (y0, z0), (y1, z1) in zip(p[1:], p[2:]):
        if min(z0, z1) <= z <= max(z0, z1) and z0 != z1:
            return y0 + (y1 - y0) * (z - z0) / (z1 - z0)
    return p[-1][0]

def body_top_z(x, y):
    p, _ = half(x)
    ay = abs(y)
    q = p[-1]
    for k in range(len(p) - 2, -1, -1):
        r = p[k]
        if r[0] >= ay or k == 0:
            if abs(r[0] - q[0]) < 1e-6:
                return max(q[1], r[1])
            t = max(0.0, min(1.0, (ay - q[0]) / (r[0] - q[0])))
            return q[1] + (r[1] - q[1]) * t
        q = r
    return q[1]

# ---------------------------------------------------------------- canopy (curved Countach greenhouse)
CAN = [
    (-1.02, 0.600, 0.805, 0.380, 0.852),
    (-0.86, 0.625, 0.796, 0.405, 0.915),
    (-0.66, 0.655, 0.785, 0.430, 0.985),
    (-0.46, 0.675, 0.775, 0.460, 1.045),
    (-0.30, 0.685, 0.770, 0.475, 1.062),
    (-0.10, 0.690, 0.765, 0.480, 1.068),
    (0.08, 0.690, 0.762, 0.480, 1.062),
    (0.24, 0.685, 0.760, 0.475, 1.035),
    (0.42, 0.675, 0.752, 0.490, 0.955),
    (0.58, 0.660, 0.735, 0.520, 0.855),
    (0.72, 0.640, 0.715, 0.550, 0.775),
    (0.80, 0.625, 0.705, 0.565, 0.735),
]
CXS = [c[0] for c in CAN]

def can_fields(x):
    at = lambda f: pchip(CXS, [f(c) for c in CAN], x)
    by, bz, ty, tz = at(lambda c: c[1]), at(lambda c: c[2]), at(lambda c: c[3]), at(lambda c: c[4])
    my = by + (ty - by) * 0.55 + 0.016
    mz = bz + (tz - bz) * 0.55
    return by, bz, my, mz, ty, tz - 0.010, tz

def canopy_pt(x, side, t):
    by, bz, my, mz, ty, tze, tz = can_fields(x)
    P = [Vector((x, side * by, bz)), Vector((x, side * my, mz)), Vector((x, side * ty, tze)), Vector((x, 0.0, tz))]
    if t <= 0.36:
        return P[0].lerp(P[1], t / 0.36)
    if t <= 0.70:
        return P[1].lerp(P[2], (t - 0.36) / 0.34)
    return P[2].lerp(P[3], (t - 0.70) / 0.30)

def canopy_normal(x, side, t):
    x0, x1 = max(-1.01, x - 0.03), min(0.79, x + 0.03)
    tx = canopy_pt(x1, side, t) - canopy_pt(x0, side, t)
    t0, t1 = max(0.02, t - 0.03), min(0.97, t + 0.03)
    tt = canopy_pt(x, side, t1) - canopy_pt(x, side, t0)
    nv = tx.cross(tt)
    p = canopy_pt(x, side, t); ref = Vector((x, 0.0, 0.78))
    if nv.dot(p - ref) < 0:
        nv = -nv
    return nv.normalized()

def cols_sym(ts):
    return [(-1, t) for t in ts] + [(1, 1.0)] + [(1, t) for t in reversed(ts)]

def cn(x, side, t, out=0.012):
    return canopy_pt(x, side, t) + canopy_normal(x, side, t) * out

cb = bmesh.new()
can_x = [0.80, 0.72, 0.64, 0.56, 0.48, 0.40, 0.32, 0.24, 0.14, 0.04, -0.06, -0.18, -0.30, -0.42, -0.54, -0.66, -0.78, -0.90, -1.02]
TS_RING = [0.0, 0.12, 0.24, 0.36, 0.48, 0.60, 0.70, 0.80, 0.90, 1.0]
can_rings = []
for x in can_x:
    pts = [canopy_pt(x, 1, t) for t in TS_RING] + [canopy_pt(x, -1, t) for t in TS_RING[-2::-1]]
    can_rings.append([cb.verts.new((p.x, p.y, p.z)) for p in pts])
nr = len(can_rings[0])
for a, b in zip(can_rings, can_rings[1:]):
    for k in range(nr):
        f = cb.faces.new((a[k], a[(k + 1) % nr], b[(k + 1) % nr], b[k])); f.material_index = IDX['paint']
f = cb.faces.new(can_rings[0]); f.material_index = IDX['paint']
f = cb.faces.new(can_rings[-1][::-1]); f.material_index = IDX['paint']
canopy = new_obj('canopy', cb, MAT_ORDER)

# ---------------------------------------------------------------- trim helpers
trim = bmesh.new()

def vco(x, y, z):
    return trim.verts.new((x, y, z))

def face_mat(verts, mat):
    f = trim.faces.new(verts); f.material_index = IDX[mat]; return f

def box(x0, x1, y0, y1, z0, z1, mat):
    vs = [vco(*p) for p in ((x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0), (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1))]
    for q in ((3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)):
        face_mat([vs[i] for i in q], mat)

def sbox(x0, x1, y0, y1, z0, z1, mat):
    box(x0, x1, y0, y1, z0, z1, mat)
    box(x0, x1, -y1, -y0, z0, z1, mat)

def slab(pts, offset, mat):
    off = Vector(offset)
    a = [vco(*p) for p in pts]
    b = [vco(*(Vector(p) + off)) for p in pts]
    face_mat(a, mat); face_mat(b[::-1], mat)
    n = len(a)
    for i in range(n):
        face_mat((a[i], a[(i + 1) % n], b[(i + 1) % n], b[i]), mat)

def prism_y(profile, y0, y1, mat):
    a = [vco(x, y0, z) for x, z in profile]
    b = [vco(x, y1, z) for x, z in profile]
    face_mat(a, mat); face_mat(b[::-1], mat)
    n = len(a)
    for i in range(n):
        face_mat((a[i], a[(i + 1) % n], b[(i + 1) % n], b[i]), mat)

def frustum(x0, x1, yr0, yr1, zr0, zr1, yf0, yf1, zf0, zf1, mat):
    """tapered box: rear (x0) rectangle and front (x1) rectangle"""
    a = [vco(x0, yr0, zr0), vco(x0, yr1, zr0), vco(x0, yr1, zr1), vco(x0, yr0, zr1)]
    b = [vco(x1, yf0, zf0), vco(x1, yf1, zf0), vco(x1, yf1, zf1), vco(x1, yf0, zf1)]
    face_mat(a, mat); face_mat(b[::-1], mat)
    for i in range(4):
        face_mat((a[i], a[(i + 1) % 4], b[(i + 1) % 4], b[i]), mat)

def bar(p0, p1, w, h, mat):
    p0, p1 = Vector(p0), Vector(p1)
    d = p1 - p0
    if d.length < 1e-6:
        return
    d.normalize()
    ref = Vector((0, 0, 1)) if abs(d.z) < 0.9 else Vector((1, 0, 0))
    s = d.cross(ref).normalized()
    u = s.cross(d).normalized()
    vs = []
    for p in (p0, p1):
        for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
            vs.append(vco(*(p + s * a * w * 0.5 + u * b * h * 0.5)))
    for q in ((3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)):
        face_mat([vs[i] for i in q], mat)

def cylinder(p0, p1, r0, r1, mat, seg=14, caps=True):
    p0, p1 = Vector(p0), Vector(p1)
    d = p1 - p0
    if d.length < 1e-6:
        return
    n = d.normalized()
    ref = Vector((0, 0, 1)) if abs(n.z) < 0.9 else Vector((1, 0, 0))
    u = n.cross(ref).normalized(); v = n.cross(u).normalized()
    ra, rb = [], []
    for k in range(seg):
        ang = math.tau * k / seg
        dv = u * math.cos(ang) + v * math.sin(ang)
        ra.append(vco(*(p0 + dv * r0))); rb.append(vco(*(p1 + dv * r1)))
    for k in range(seg):
        face_mat((ra[k], ra[(k + 1) % seg], rb[(k + 1) % seg], rb[k]), mat)
    if caps:
        face_mat(ra[::-1], mat); face_mat(rb, mat)

def tube_x(x0, x1, y, z, ro, ri, mat, seg=16):
    c = [(math.cos(k * math.tau / seg), math.sin(k * math.tau / seg)) for k in range(seg + 1)]
    for (a, b), (d, e) in zip(c, c[1:]):
        o = (0, a + d, b + e)
        q = lambda x, r, u: Vector((x, y + u[0] * r, z + u[1] * r))
        face_mat([vco(*q(x0, ro, (a, b))), vco(*q(x0, ro, (d, e))), vco(*q(x1, ro, (d, e))), vco(*q(x1, ro, (a, b)))], mat)
        face_mat([vco(*q(x0, ro, (a, b))), vco(*q(x0, ro, (d, e))), vco(*q(x0, ri, (d, e))), vco(*q(x0, ri, (a, b)))], mat)
        face_mat([vco(*q(x0, ri, (a, b))), vco(*q(x0, ri, (d, e))), vco(*q(x1, ri, (d, e))), vco(*q(x1, ri, (a, b)))], 'dark')
    face_mat([vco(*q(x1, ri, p)) for p in c[:-1]], 'dark')

def sheet_solid(rows, thick, mat, offset=0.009):
    R, C = len(rows), len(rows[0])
    N = [[None] * C for _ in range(R)]
    for i in range(R):
        for j in range(C):
            p = rows[i][j]
            tx = rows[min(i + 1, R - 1)][j] - rows[max(i - 1, 0)][j]
            tt = rows[i][min(j + 1, C - 1)] - rows[i][max(j - 1, 0)]
            nv = tx.cross(tt)
            ref = Vector((p.x, 0.0, 0.78))
            if nv.length < 1e-9:
                nv = p - ref
            if nv.dot(p - ref) < 0:
                nv = -nv
            N[i][j] = nv.normalized()
    outer = [[None] * C for _ in range(R)]; inner = [[None] * C for _ in range(R)]
    for i in range(R):
        for j in range(C):
            p = rows[i][j]; nv = N[i][j]
            outer[i][j] = vco(*(p + nv * offset)); inner[i][j] = vco(*(p + nv * (offset - thick)))
    for i in range(R - 1):
        for j in range(C - 1):
            face_mat((outer[i][j], outer[i + 1][j], outer[i + 1][j + 1], outer[i][j + 1]), mat)
            face_mat((inner[i][j], inner[i][j + 1], inner[i + 1][j + 1], inner[i + 1][j]), mat)
    for j in range(C - 1):
        face_mat((outer[0][j], outer[0][j + 1], inner[0][j + 1], inner[0][j]), mat)
        face_mat((outer[R - 1][j], inner[R - 1][j], inner[R - 1][j + 1], outer[R - 1][j + 1]), mat)
    for i in range(R - 1):
        face_mat((outer[i][0], inner[i][0], inner[i + 1][0], outer[i + 1][0]), mat)
        face_mat((outer[i][C - 1], outer[i + 1][C - 1], inner[i + 1][C - 1], inner[i][C - 1]), mat)

# ---------------------------------------------------------------- glass (denser grids following the canopy)
WS_X = [0.77, 0.71, 0.64, 0.57, 0.50, 0.43, 0.36, 0.30, 0.24]
WS_T = [0.55, 0.66, 0.77, 0.88, 0.96]
sheet_solid([[canopy_pt(x, s if s else 1, t) for s, t in cols_sym(WS_T)] for x in WS_X], 0.005, 'glass', 0.010)
SIDE_X = [0.66, 0.58, 0.49, 0.39, 0.29, 0.18, 0.07, -0.05, -0.17, -0.29, -0.40, -0.50]
SIDE_T = [0.065, 0.15, 0.24, 0.33, 0.42, 0.51, 0.60, 0.67]
for side in (1, -1):
    sheet_solid([[canopy_pt(x, side, t) for t in SIDE_T] for x in SIDE_X], 0.005, 'glass', 0.010)
RW_X = [-0.36, -0.46, -0.56, -0.66, -0.76, -0.86, -0.95, -1.02]
RW_T = [0.10, 0.24, 0.39, 0.54, 0.68, 0.81, 0.92]
sheet_solid([[canopy_pt(x, s if s else 1, t) for s, t in cols_sym(RW_T)] for x in RW_X], 0.005, 'glass', 0.010)

# black rubber trim around the windshield and side windows
def trim_poly(pts, w=0.016, h=0.008, mat='dark'):
    for a, b in zip(pts, pts[1:]):
        bar(a, b, w, h, mat)
trim_poly([cn(x, -1, 0.55, 0.014) for x in WS_X])
trim_poly([cn(x, 1, 0.55, 0.014) for x in WS_X])
trim_poly([cn(0.77, s if s else 1, t, 0.014) for s, t in cols_sym(WS_T)])
trim_poly([cn(0.24, s if s else 1, t, 0.014) for s, t in cols_sym(WS_T)])
for side in (1, -1):
    trim_poly([cn(x, side, 0.67, 0.014) for x in SIDE_X])
    trim_poly([cn(x, side, 0.065, 0.014) for x in reversed(SIDE_X)])
    trim_poly([cn(0.66, side, t, 0.014) for t in SIDE_T])
    trim_poly([cn(-0.50, side, t, 0.014) for t in reversed(SIDE_T)])

# wipers
for dy in (-0.30, 0.12):
    p0 = cn(0.745, 1, 0.62, 0.022) + Vector((0, dy, 0))
    p1 = cn(0.60, 1, 0.42, 0.022) + Vector((0, dy + 0.22, 0))
    bar(p0, p1, 0.016, 0.010, 'dark')

# ---------------------------------------------------------------- louvred engine cover (12 black slats)
SLAT_COLS = cols_sym([0.70, 0.80, 0.90, 0.97])
for k in range(12):
    xs = -0.40 - k * 0.056
    pts = [canopy_pt(xs, s if s else 1, t) + canopy_normal(xs, s if s else 1, t) * 0.017 for s, t in SLAT_COLS]
    for a, b in zip(pts, pts[1:]):
        bar(a, b, 0.030, 0.013, 'dark')

# ---------------------------------------------------------------- scissor-door shut lines, roof cut line
for xs in (-0.42, 0.64):
    for side in (1, -1):
        for k in range(12):
            z0 = 0.21 + k * 0.049
            ym = side_y(xs, z0 + 0.024)
            box(xs - 0.0035, xs + 0.0035, side * (ym - 0.001), side * (ym + 0.006), z0, z0 + 0.049, 'dark')
rpts = [canopy_pt(0.20, s if s else 1, t) + canopy_normal(0.20, s if s else 1, t) * 0.009 for s, t in cols_sym([0.70, 0.80, 0.90, 0.97])]
for a, b in zip(rpts, rpts[1:]):
    bar(a, b, 0.012, 0.006, 'dark')

# ---------------------------------------------------------------- NACA ducts on the doors and rear quarters
def side_panel(xz_pts, off, thick, mat):
    for s in (1, -1):
        outer = [Vector((x, s * (side_y(x, z) + off), z)) for x, z in xz_pts]
        slab(outer, (0, -s * thick, 0), mat)

naca1 = [(-0.04, 0.468), (-0.35, 0.452), (-0.34, 0.585), (-0.23, 0.612), (-0.09, 0.598)]
naca2 = [(-0.58, 0.485), (-0.90, 0.465), (-0.89, 0.605), (-0.78, 0.630), (-0.64, 0.615)]
for pts in (naca1, naca2):
    # body-colour raised lip then the dark duct
    cx = sum(p[0] for p in pts) / len(pts); cz = sum(p[1] for p in pts) / len(pts)
    lip = [(cx + (x - cx) * 1.10, cz + (z - cz) * 1.16) for x, z in pts]
    side_panel(lip, 0.004, 0.006, 'paint')
    side_panel(pts, 0.009, 0.008, 'dark')

# door handles, side markers, fuel cap
for side in (1, -1):
    ym = side_y(-0.58, 0.71)
    frustum(-0.66, -0.50, side * (ym - 0.004), side * (ym + 0.010), 0.692, 0.712, side * (ym - 0.004), side * (ym + 0.004), 0.696, 0.708, 'dark') if side > 0 else frustum(-0.66, -0.50, side * (ym - 0.010), side * (ym + 0.004), 0.692, 0.712, side * (ym - 0.004), side * (ym + 0.004), 0.696, 0.708, 'dark')
    # amber front side marker
    xs, zs = 1.58, 0.455
    ysm = side_y(xs, zs)
    box(xs - 0.045, xs + 0.045, side * (ysm - 0.002), side * (ysm + 0.012), zs - 0.018, zs + 0.018, 'amber')
    box(xs - 0.055, xs + 0.055, side * (ysm - 0.002), side * (ysm + 0.009), zs - 0.027, zs + 0.027, 'chrome')
    # red rear side marker
    xs, zs = -1.92, 0.53
    ysm = side_y(xs, zs)
    box(xs - 0.055, xs + 0.055, side * (ysm - 0.002), side * (ysm + 0.012), zs - 0.016, zs + 0.016, 'ledR')

# fuel filler cap on the left rear quarter (and a small one on the right)
cx, cz = -1.66, 0.655
cylp0 = Vector((cx, side_y(cx, cz) + 0.002, cz))
cylinder(cylp0, cylp0 + Vector((0, 0.012, 0)), 0.055, 0.053, 'chrome', 18)
cylinder(cylp0 + Vector((0, 0.012, 0)), cylp0 + Vector((0, 0.016, 0)), 0.038, 0.036, 'dark', 16)

# ---------------------------------------------------------------- sills, wheel-arch lips
for side in (1, -1):
    for k in range(10):
        xa, xb = -0.96 + k * 0.192, -0.768 + k * 0.192
        xm = (xa + xb) / 2; ys = side_y(xm, 0.175)
        box(xa, xb, side * (ys - 0.015), side * (ys + 0.032), 0.135, 0.20, 'dark')

for ax in (FRONT_AX, REAR_AX):
    for side in (1, -1):
        arc = []
        for k in range(33):
            a = math.radians(3 + 174 * k / 32); c, sn = math.cos(a), math.sin(a)
            hit = tree.ray_cast(Vector((ax + (ARCH_R + 0.025) * c, side * 1.3, 0.31 + (ARCH_R + 0.025) * sn)), Vector((0, -side, 0)))[0]
            yb = hit.y if hit else side * 1.0
            arc.append([(ax + rr * c, yb + side * dd, 0.31 + rr * sn) for rr, dd in ((ARCH_R - 0.013, -0.055), (ARCH_R - 0.013, 0.010), (ARCH_R + 0.009, 0.013), (ARCH_R + 0.031, -0.002))])
        for p, q in zip(arc, arc[1:]):
            slab([p[0], p[1], q[1], q[0]], (0, side * -0.004, 0), 'dark')
            slab([p[1], p[2], q[2], q[1]], (0, side * 0.004, 0), 'paint')
            slab([p[2], p[3], q[3], q[2]], (0, side * -0.004, 0), 'paint')

# ---------------------------------------------------------------- hood: pop-up covers on the fenders, trunk-lid seams, slim vents
def seam_rect(x0, x1, y0, y1, w=0.011, h=0.005, mat='dark', n=4):
    for ya in (y0, y1):
        pts = [Vector((x0 + (x1 - x0) * k / n, ya, body_top_z(x0 + (x1 - x0) * k / n, ya) + 0.006)) for k in range(n + 1)]
        for a, b in zip(pts, pts[1:]):
            bar(a, b, w, h, mat)
    for xa in (x0, x1):
        pts = [Vector((xa, y0 + (y1 - y0) * k / n, body_top_z(xa, y0 + (y1 - y0) * k / n) + 0.006)) for k in range(n + 1)]
        for a, b in zip(pts, pts[1:]):
            bar(a, b, w, h, mat)

for side in (1, -1):
    # pop-up headlight cover outline on the fender top
    seam_rect(1.43, 1.88, side * 0.555, side * 0.775, 0.010, 0.005, 'dark', 4)
    # hood vent slats near the cowl
    for k in range(3):
        xk = 0.94 + k * 0.055
        pts = [Vector((xk, side * (0.25 + 0.24 * j / 3), body_top_z(xk, 0.25 + 0.24 * j / 3) + 0.007)) for j in range(4)]
        for a, b in zip(pts, pts[1:]):
            bar(a, b, 0.020, 0.007, 'dark')
# centre hood / trunk lid shut lines
for side in (1, -1):
    pts = [Vector((0.90 + 1.08 * k / 6, side * 0.33, body_top_z(0.90 + 1.08 * k / 6, 0.33) + 0.005)) for k in range(7)]
    for a, b in zip(pts, pts[1:]):
        bar(a, b, 0.009, 0.004, 'dark')
for xk, ymax in ((0.90, 0.33), (1.98, 0.33)):
    pts = [Vector((xk, -ymax + 2 * ymax * k / 4, body_top_z(xk, -ymax + 2 * ymax * k / 4) + 0.005)) for k in range(5)]
    for a, b in zip(pts, pts[1:]):
        bar(a, b, 0.009, 0.004, 'dark')

# ---------------------------------------------------------------- mirrors (tapered housings) + roof periscope
for side in (1, -1):
    box(0.47, 0.55, side * 0.70, side * 0.80, 0.795, 0.815, 'dark')
    y0, y1 = sorted((side * 0.78, side * 0.905))
    frustum(0.36, 0.53, y0, y1, 0.805, 0.875, y0 + 0.015, y1 - 0.015, 0.822, 0.862, 'paint')
    box(0.353, 0.362, side * 0.795, side * 0.890, 0.815, 0.865, 'glass')
zpod = canopy_pt(0.10, 1, 1.0).z
frustum(0.02, 0.17, -0.052, 0.052, zpod - 0.006, zpod + 0.035, -0.04, 0.04, zpod + 0.012, zpod + 0.028, 'paint')
box(0.008, 0.022, -0.036, 0.036, zpod + 0.004, zpod + 0.024, 'glass')

# ---------------------------------------------------------------- rear deck vents, antenna, wing
for side in (1, -1):
    for k in range(3):
        xk = -1.56 - k * 0.075
        pts = [Vector((xk, side * (0.54 + 0.25 * j / 2), body_top_z(xk, 0.54 + 0.25 * j / 2) + 0.008)) for j in range(3)]
        for a, b in zip(pts, pts[1:]):
            bar(a, b, 0.028, 0.012, 'dark')
# antenna on the left rear deck
ab = Vector((-1.74, 0.78, body_top_z(-1.74, 0.78) + 0.004))
cylinder(ab, ab + Vector((0, 0, 0.02)), 0.018, 0.014, 'chrome', 10)
cylinder(ab + Vector((0, 0, 0.02)), ab + Vector((-0.05, 0, 0.36)), 0.006, 0.003, 'dark', 8)

# airfoil rear wing
prism_y([(-1.72, 1.092), (-1.84, 1.110), (-1.98, 1.114), (-2.06, 1.102), (-2.06, 1.086), (-1.98, 1.080), (-1.84, 1.072), (-1.72, 1.076)], -0.93, 0.93, 'paint')
box(-2.078, -2.055, -0.915, 0.915, 1.080, 1.128, 'dark')
# dark underside accent strip (thin) to read carbon
prism_y([(-2.04, 1.074), (-1.78, 1.074), (-1.78, 1.066), (-2.03, 1.062)], -0.92, 0.92, 'dark')
for side in (1, -1):
    box(-1.93, -1.80, side * 0.345, side * 0.405, 0.84, 1.082, 'dark')
    box(-1.99, -1.82, side * 0.325, side * 0.415, 1.060, 1.100, 'dark')
    y0, y1 = (0.93, 0.955) if side > 0 else (-0.955, -0.93)
    prism_y([(-2.095, 0.93), (-2.095, 1.12), (-2.055, 1.162), (-1.80, 1.158), (-1.735, 1.10), (-1.755, 1.015), (-1.86, 0.93)], y0, y1, 'paint')

# ---------------------------------------------------------------- rear fascia
box(-2.092, -2.074, -0.90, 0.90, 0.50, 0.748, 'dark')
for side in (1, -1):
    for i, (yy, mat) in enumerate(((0.76, 'ledR'), (0.61, 'ledR'), (0.46, 'amber'))):
        yc = side * yy; zc = 0.648
        cylinder((-2.074, yc, zc), (-2.092, yc, zc), 0.078, 0.078, 'dark', 20)
        cylinder((-2.092, yc, zc), (-2.100, yc, zc), 0.067, 0.065, 'chrome', 20)
        cylinder((-2.100, yc, zc), (-2.108, yc, zc), 0.060, 0.057, mat, 20)
        cylinder((-2.108, yc, zc), (-2.112, yc, zc), 0.036, 0.034, mat, 16)
# centre grille slats
box(-2.096, -2.088, -0.335, 0.335, 0.552, 0.692, 'dark')
for k in range(5):
    zk = 0.566 + k * 0.026
    box(-2.104, -2.094, -0.31, 0.31, zk, zk + 0.011, 'chrome')
box(-2.098, -2.090, -0.88, 0.88, 0.478, 0.491, 'chrome')
# plate
box(-2.100, -2.088, -0.26, 0.26, 0.325, 0.468, 'dark')
if not GAME:
    box(-2.108, -2.099, -0.24, 0.24, 0.338, 0.455, 'white')  # the game draws its own per-racer plate over the dark frame
# lower valance, fins, exhausts
box(-2.088, -1.96, -0.90, 0.90, 0.155, 0.315, 'dark')
for yf in (-0.68, -0.40, 0.0, 0.40, 0.68):
    box(-2.108, -1.93, yf - 0.013, yf + 0.013, 0.125, 0.30, 'dark')
for s in (1, -1):
    for dy in (-0.055, 0.055):
        tube_x(-2.112, -1.88, s * 0.42 + dy, 0.272, 0.046, 0.038, 'chrome', 16)

# ---------------------------------------------------------------- front end: spoiler, grille, indicators, splitter
box(2.06, 2.148, -0.56, 0.56, 0.225, 0.330, 'dark')
for zk in (0.252, 0.279, 0.306):
    box(2.146, 2.158, -0.51, 0.51, zk, zk + 0.010, 'chrome')
for side in (1, -1):
    # corner returns of the bumper
    frustum(2.00, 2.10, side * 0.55, side * 0.72, 0.235, 0.315, side * 0.55, side * 0.62, 0.24, 0.305, 'dark')
    # indicator + clear corner lamp
    box(2.132, 2.152, side * 0.585, side * 0.672, 0.285, 0.322, 'amber')
    box(2.128, 2.146, side * 0.675, side * 0.715, 0.285, 0.322, 'ledF')
box(1.94, 2.165, -0.72, 0.72, 0.145, 0.172, 'dark')
# small front badge bar
box(2.093, 2.100, -0.08, 0.08, 0.352, 0.366, 'chrome')

# ---------------------------------------------------------------- combine + text + smooth
trim_ob = new_obj('trim', trim, MAT_ORDER)
car_parts = [shell, canopy, trim_ob]

def add_text(body, size, mat, loc, rot, extrude=0.004, spacing=1.0):
    cu = bpy.data.curves.new(type='FONT', name='txt_' + body)
    cu.body = body; cu.size = size; cu.extrude = extrude
    cu.align_x = 'CENTER'; cu.align_y = 'CENTER'; cu.space_character = spacing
    ob = bpy.data.objects.new('txt_' + body, cu)
    bpy.context.collection.objects.link(ob)
    ob.location = loc; ob.rotation_euler = rot
    bpy.ops.object.select_all(action='DESELECT')
    ob.select_set(True); bpy.context.view_layer.objects.active = ob
    bpy.ops.object.convert(target='MESH')
    ob = bpy.context.view_layer.objects.active
    ob.data.materials.clear(); ob.data.materials.append(MAT[mat])
    return ob

if not GAME:
    car_parts.append(add_text('LEA 786', 0.082, 'dark', (-2.109, 0.0, 0.396), (PI / 2, 0, -PI / 2), 0.003, 1.04))
car_parts.append(add_text('COUNTACH', 0.040, 'chrome', (-2.096, 0.0, 0.712), (PI / 2, 0, -PI / 2), 0.003, 1.25))

bpy.ops.object.select_all(action='DESELECT')
for o in car_parts:
    o.select_set(True)
bpy.context.view_layer.objects.active = shell
bpy.ops.object.join()
car = bpy.context.view_layer.objects.active
car.name = 'racecar'; car.data.name = 'racecar'
if not GAME:
    smooth_obj(car, 32.0)  # the game's glbGeos() rebuilds split normals itself; skipping EdgeSplit keeps the GLB small
co = [v.co for v in car.data.vertices]
size = [(min(c[i] for c in co), max(c[i] for c in co)) for i in range(3)]
car.data.calc_loop_triangles()
print('COUNTACH classic v2 tris', len(car.data.loop_triangles), 'verts', len(co), 'bounds', [tuple(round(v, 3) for v in s) for s in size])
assert max(abs(v) for v in size[0]) <= 2.35, 'car is too long'
assert size[1][1] <= 1.045 and size[1][0] >= -1.045, 'car is wider than 1.04 half-width'

prefix = 'countach_classic'
bpy.ops.object.select_all(action='DESELECT')
car.select_set(True); bpy.context.view_layer.objects.active = car
glb_path = os.path.join(ROOT, 'assets', 'car.glb') if GAME else os.path.join(OUT, prefix + '.glb')
bpy.ops.export_scene.gltf(filepath=glb_path, export_format='GLB', use_selection=True, export_normals=not GAME, export_texcoords=False)
print('exported', glb_path)
if GAME:
    print('game Countach asset exported (no preview scene built)')
    sys.exit(0)

# ---------------------------------------------------------------- preview wheels (telephone-dial Campagnolo style)
PREVIEW_MATS = {
    'rubber': dict(base=(0.011, 0.011, 0.013), rough=0.86, metal=0.0),
    'rim':    dict(base=(0.82, 0.83, 0.86), rough=0.24, metal=0.88),
    'rimD':   dict(base=(0.035, 0.036, 0.042), rough=0.42, metal=0.6),
    'cap':    dict(base=(0.45, 0.01, 0.014), rough=0.28, metal=0.2),
}
for n, d in PREVIEW_MATS.items():
    make_mat('wheel_' + n, **d)
WMATS = ['rubber', 'rim', 'rimD', 'chrome', 'cap', 'dark']
WMAP = {'rubber': 'wheel_rubber', 'rim': 'wheel_rim', 'rimD': 'wheel_rimD', 'chrome': 'chrome', 'cap': 'wheel_cap', 'dark': 'dark'}

def make_wheel(x, y, side, width, radius=0.326):
    wb = bmesh.new()
    def fv(verts, mat):
        f = wb.faces.new(verts); f.material_index = WMATS.index(mat); return f
    seg = 36
    hw = width / 2
    prof = [(-hw, 0.226), (-hw * 0.99, 0.262), (-hw * 0.94, 0.292), (-hw * 0.82, 0.313), (-hw * 0.58, radius), (-hw * 0.30, radius + 0.003),
            (hw * 0.30, radius + 0.003), (hw * 0.58, radius), (hw * 0.82, 0.313), (hw * 0.94, 0.292), (hw * 0.99, 0.262), (hw, 0.226)]
    rings = []
    for k in range(seg):
        a = math.tau * k / seg; ca, sa = math.cos(a), math.sin(a)
        rings.append([wb.verts.new((x + r * ca, y + side * ax, 0.31 + r * sa)) for ax, r in prof])
    for k in range(seg):
        a, b = rings[k], rings[(k + 1) % seg]
        for i in range(len(prof)):
            fv((a[i], b[i], b[(i + 1) % len(prof)], a[(i + 1) % len(prof)]), 'rubber')
    def ycyl(rad, ax0, ax1, mat, cseg=24, cx=0.0, cz=0.31):
        r0, r1 = [], []
        for k in range(cseg):
            a = math.tau * k / cseg; ca, sa = math.cos(a), math.sin(a)
            r0.append(wb.verts.new((x + cx + rad * ca, y + side * ax0, cz + rad * sa)))
            r1.append(wb.verts.new((x + cx + rad * ca, y + side * ax1, cz + rad * sa)))
        for k in range(cseg):
            fv((r0[k], r0[(k + 1) % cseg], r1[(k + 1) % cseg], r1[k]), mat)
        fv(r0[::-1], mat); fv(r1, mat)
    # barrel, face, lip
    ycyl(0.206, -hw * 0.55, hw * 0.58, 'rimD', 28)
    ycyl(0.228, hw * 0.56, hw * 0.68, 'rim', 32)
    ycyl(0.219, hw * 0.675, hw * 0.70, 'rimD', 32)
    ycyl(0.226, hw * 0.65, hw * 0.705, 'rim', 32)
    # five telephone-dial holes + small dark centre
    for k in range(5):
        a = math.tau * k / 5 + 0.25
        cxh, czh = 0.118 * math.cos(a), 0.118 * math.sin(a)
        ycyl(0.045, hw * 0.69, hw * 0.708, 'dark', 16, cxh, 0.31 + czh)
        ycyl(0.024, hw * 0.705, hw * 0.718, 'rimD', 14, cxh, 0.31 + czh)
    # hub + cap + five tiny bolts
    ycyl(0.058, hw * 0.69, hw * 0.745, 'rim', 20)
    ycyl(0.028, hw * 0.74, hw * 0.785, 'cap', 16)
    for k in range(5):
        a = math.tau * k / 5 + 0.25 + math.pi / 5
        cxh, czh = 0.075 * math.cos(a), 0.075 * math.sin(a)
        ycyl(0.009, hw * 0.74, hw * 0.755, 'chrome', 8, cxh, 0.31 + czh)
    # brake disc + red caliper
    ycyl(0.160, -hw * 0.08, -hw * 0.02, 'chrome', 22)
    cvs = [wb.verts.new((x + dx, y + side * (dy - hw * 0.1), 0.31 + dz)) for dz in (0.09, 0.15) for dx in (-0.085, -0.02) for dy in (-0.05, 0.05)]
    for q in ((3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)):
        fv([cvs[i] for i in q], 'cap')
    slots = [WMAP[m] for m in WMATS]
    ob = new_obj(f'wheel_{x}_{y}', wb, slots)
    smooth_obj(ob, 38.0)
    return ob

wheels = [
    make_wheel(FRONT_AX, 0.865, 1, 0.25), make_wheel(FRONT_AX, -0.865, -1, 0.25),
    make_wheel(REAR_AX, 0.86, 1, 0.30), make_wheel(REAR_AX, -0.86, -1, 0.30),
]

# ---------------------------------------------------------------- studio + renders
fb = bmesh.new()
bmesh.ops.create_grid(fb, x_segments=1, y_segments=1, size=40.0)
floor = new_obj('studio_floor', fb, [], closed=False)
fm = make_mat('studio_floor', base=(0.030, 0.032, 0.040), rough=0.34, metal=0.2)
floor.data.materials.append(fm)

world = bpy.data.worlds.new('World'); scene.world = world
world.use_nodes = True
bg = world.node_tree.nodes.get('Background')
if bg:
    bg.inputs[0].default_value = (0.010, 0.012, 0.020, 1.0)
    bg.inputs[1].default_value = 0.35

def add_area(name, loc, target, size, energy, color):
    ld = bpy.data.lights.new(name, type='AREA')
    ld.energy = energy; ld.color = color; ld.shape = 'DISK'; ld.size = size
    ob = bpy.data.objects.new(name, ld)
    bpy.context.collection.objects.link(ob)
    ob.location = loc
    ob.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat('-Z', 'Y').to_euler()
    return ob

add_area('key', (4.5, 4.3, 4.8), (0.1, 0.0, 0.6), 4.5, 430, (1.0, 0.96, 0.9))
add_area('fill', (3.0, -5.0, 2.9), (0.0, 0.0, 0.55), 4.2, 180, (0.78, 0.87, 1.0))
add_area('rim', (-5.2, -1.4, 3.6), (-0.9, 0.0, 0.75), 4.0, 700, (0.9, 0.95, 1.0))
add_area('accent', (-3.0, 3.7, 1.7), (-0.6, 0.0, 0.55), 2.0, 40, (1.0, 0.14, 0.36))
add_area('top', (0.0, 0.0, 5.8), (0.0, 0.0, 0.7), 7.0, 180, (0.95, 0.97, 1.0))
add_area('front', (4.8, -1.2, 1.4), (1.4, 0.0, 0.45), 2.6, 150, (1.0, 0.97, 0.94))

scene.render.engine = 'CYCLES'; scene.cycles.device = 'CPU'
scene.cycles.samples = 20 if DRAFT else 64
scene.cycles.use_denoising = True
scene.render.resolution_x = 880 if DRAFT else 1280
scene.render.resolution_y = 550 if DRAFT else 800
scene.render.resolution_percentage = 100
scene.render.image_settings.file_format = 'PNG'
scene.render.film_transparent = False
try:
    scene.view_settings.view_transform = 'Standard'; scene.view_settings.look = 'None'
except Exception as e:
    print('view transform:', e)
scene.view_settings.exposure = -0.35

cam_data = bpy.data.cameras.new('cam')
cam = bpy.data.objects.new('cam', cam_data)
bpy.context.collection.objects.link(cam)
scene.camera = cam

VIEWS = {
    'rear_close': ((-5.3, 0.65, 1.95), (-0.35, 0.0, 0.56), 52),
    'rear_34':    ((-5.9, 2.7, 2.15), (-0.10, 0.0, 0.55), 52),
    'chase':      ((-6.9, 0.0, 2.55), (0.0, 0.0, 0.46), 48),
    'front_34':   ((5.6, 3.4, 2.05), (0.0, 0.0, 0.52), 52),
    'front_close': ((4.8, 1.7, 1.55), (0.95, 0.0, 0.45), 56),
    'front_side': ((3.6, 5.4, 1.35), (0.15, 0.0, 0.50), 52),
    'side':       ((0.0, 8.4, 1.18), (0.0, 0.0, 0.55), 60),
    'rear_direct':((-6.4, 0.0, 2.05), (0.0, 0.0, 0.55), 56),
}
only = [a for a in ARGV if a in VIEWS]

bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, prefix + '.blend'))

for name, (loc, target, lens) in VIEWS.items():
    if only and name not in only:
        continue
    cam_data.lens = lens
    cam.location = loc
    cam.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat('-Z', 'Y').to_euler()
    scene.render.filepath = os.path.join(OUT, f'classic_{name}.png')
    bpy.ops.render.render(write_still=True)
    print('rendered', name)
