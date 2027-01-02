"""Race car and wheel for the Godot build (player and rivals), built in Blender.
usage: blender -b --factory-startup -P tools/build_race_car.py -> godot/assets/models/race_car.glb, race_wheel.glb

Frame here: +x forward, +y left, +z up, metres, ground at 0; the GLB is +x forward, +y up. Axles at x = 1.28 / -1.22,
wheels (radius 0.31) are their own model with the axle along +x, outward. Openings are cut out of a solid painted
shell, so paint runs all the way round them. Normals are smooth over curved panels and sharp where faces meet at
more than CREASE degrees. The vertex colour of the body is ambient shade: 1 in the open, lower in gaps.
The web version keeps its own older car, assets/car.glb (its script: git show f3be1d6:tools/build_countach.py).
"""
import bpy, bmesh, json, math, os, struct
import numpy as np
from mathutils import Vector

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'godot', 'assets', 'models')
CREASE = 38.0
ARCH_R = 0.350
PI = math.pi

bpy.ops.wm.read_factory_settings(use_empty=True)
MAT_ORDER = ['paint', 'glass', 'dark', 'ledF', 'ledR', 'chrome', 'amber']
IDX = {k: i for i, k in enumerate(MAT_ORDER)}
MAT = {n: bpy.data.materials.new(n) for n in MAT_ORDER}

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
    (1.28, 0.175, (0.845, 0.175), (0.985, 0.235), (1.012, 0.44), (0.975, 0.735), (0.64, 0.632), 0.605),
    (1.62, 0.185, (0.825, 0.185), (0.95, 0.25), (0.975, 0.39), (0.90, 0.60), (0.565, 0.525), 0.530),
    (1.90, 0.18, (0.79, 0.18), (0.90, 0.24), (0.915, 0.350), (0.82, 0.478), (0.505, 0.452), 0.457),
    (2.08, 0.17, (0.73, 0.17), (0.84, 0.225), (0.855, 0.325), (0.745, 0.415), (0.43, 0.402), 0.407),
    (2.17, 0.165, (0.66, 0.165), (0.765, 0.215), (0.780, 0.310), (0.675, 0.374), (0.37, 0.372), 0.376),
    (2.215, 0.175, (0.60, 0.175), (0.69, 0.22), (0.700, 0.295), (0.610, 0.340), (0.32, 0.345), 0.348),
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

def carve(cb):
    """cut a closed shape out of the shell; the walls of the opening are dark"""
    for f in cb.faces:
        f.material_index = IDX['dark']
    tool = new_obj('cut', cb, MAT_ORDER)
    mod = shell.modifiers.new('cut', 'BOOLEAN'); mod.operation = 'DIFFERENCE'; mod.solver = 'EXACT'; mod.object = tool
    bpy.context.view_layer.objects.active = shell
    bpy.ops.object.modifier_apply(modifier=mod.name)
    bpy.data.objects.remove(tool)

def loft(*rings):
    cb = bmesh.new()
    vs = [[cb.verts.new(p) for p in r] for r in rings]
    cb.faces.new(vs[0]); cb.faces.new(vs[-1][::-1])
    for a, b in zip(vs, vs[1:]):
        for k in range(len(a)):
            cb.faces.new((a[k], a[(k + 1) % len(a)], b[(k + 1) % len(a)], b[k]))
    return cb

def slot(x, y0, y1, z0, z1, r):
    """rounded rectangle across the car at x"""
    out = []
    for cy, cz, a0 in ((y1 - r, z1 - r, 0), (y0 + r, z1 - r, 90), (y0 + r, z0 + r, 180), (y1 - r, z0 + r, 270)):
        for k in range(5):
            a = math.radians(a0 + 22.5 * k); out.append((x, cy + r * math.cos(a), cz + r * math.sin(a)))
    return out

for ax, deep in ((FRONT_AX, 0.44), (REAR_AX, 0.60)):  # the rear tyres are wider
    for s in (1, -1):
        cb = bmesh.new()
        bmesh.ops.create_cone(cb, cap_ends=True, segments=48, radius1=ARCH_R, radius2=ARCH_R, depth=deep)
        for v in cb.verts:
            v.co = Vector((ax + v.co.x, s * (1.22 - deep / 2) + v.co.z, 0.31 + v.co.y))
        carve(cb)
# front: one wide mouth and a brake duct on each side, with the painted nose all around and between them
MOUTH = [(-0.33, 0.33), (0.40, 0.585), (-0.585, -0.40)]
for y0, y1 in MOUTH:
    carve(loft(slot(2.07, y0 + 0.02, y1 - 0.02, 0.212, 0.282, 0.02), slot(2.30, y0 - 0.008, y1 + 0.008, 0.198, 0.302, 0.028)))
# rear: lamp panel, number plate, diffuser tunnel and a scallop round every exhaust
carve(loft(slot(-2.20, -0.885, 0.885, 0.540, 0.757, 0.05), slot(-2.03, -0.875, 0.875, 0.550, 0.747, 0.05)))
carve(loft(slot(-2.20, -0.27, 0.27, 0.326, 0.467, 0.012), slot(-2.064, -0.27, 0.27, 0.326, 0.467, 0.012)))
carve(loft(slot(-2.30, -0.77, 0.77, 0.05, 0.298, 0.03), slot(-1.62, -0.77, 0.77, 0.05, 0.298, 0.03)))
for s in (1, -1):
    carve(loft(slot(-2.30, s * 0.42 - 0.125, s * 0.42 + 0.125, 0.202, 0.342, 0.069), slot(-1.90, s * 0.42 - 0.125, s * 0.42 + 0.125, 0.202, 0.342, 0.069)))
# intake ahead of each rear wheel, deeper towards the back
INTAKE = [(-0.46, 0.520), (-0.83, 0.462), (-0.835, 0.655), (-0.74, 0.672), (-0.56, 0.632)]
for s in (1, -1):
    carve(loft([(x, s * (0.925 if x > -0.5 else 0.865), z) for x, z in INTAKE], [(x, s * 1.2, z) for x, z in INTAKE]))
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
    return tree.ray_cast(Vector((x, y, 2.0)), Vector((0, 0, -1)))[0].z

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

# ---------------------------------------------------------------- side intakes
for s in (1, -1):
    for k in range(3):  # blades inside the intake
        x = -0.58 - 0.085 * k
        y0, y1 = sorted((s * 0.88, s * (side_y(x, 0.57) - 0.014)))
        frustum(x - 0.03, x - 0.02, y0, y1, 0.50, 0.66, y0, y1, 0.50, 0.66, 'dark')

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
def seam_rect(x0, x1, y0, y1, w=0.011, h=0.005, mat='dark', n=12):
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
    seam_rect(1.43, 1.88, side * 0.555, side * 0.775, 0.010, 0.005, 'dark')
    # hood vent slats near the cowl
    for k in range(3):
        xk = 0.94 + k * 0.055
        pts = [Vector((xk, side * (0.25 + 0.24 * j / 3), body_top_z(xk, 0.25 + 0.24 * j / 3) + 0.007)) for j in range(4)]
        for a, b in zip(pts, pts[1:]):
            bar(a, b, 0.020, 0.007, 'dark')
# centre hood / trunk lid shut lines
for side in (1, -1):
    pts = [Vector((0.90 + 1.08 * k / 18, side * 0.33, body_top_z(0.90 + 1.08 * k / 18, 0.33) + 0.005)) for k in range(19)]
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

# rear wing: a cambered blade between slim end plates
CHORD = [(0.0, 0.0), (0.02, 0.016), (0.08, 0.030), (0.18, 0.038), (0.28, 0.034), (0.36, 0.022), (0.40, 0.010), (0.40, 0.004), (0.30, 0.008), (0.16, 0.004), (0.05, -0.006)]
prism_y([(-1.70 - x, 1.070 + z + 0.10 * x) for x, z in CHORD], -0.93, 0.93, 'paint')
box(-2.104, -2.090, -0.925, 0.925, 1.108, 1.150, 'dark')  # gurney flap
for side in (1, -1):
    prism_y([(-1.80, 1.082), (-1.95, 1.095), (-1.93, 0.97), (-1.90, 0.84), (-1.74, 0.84), (-1.78, 0.97)], side * 0.37 - 0.014, side * 0.37 + 0.014, 'dark')
    y0, y1 = (0.93, 0.948) if side > 0 else (-0.948, -0.93)
    prism_y([(-1.66, 1.040), (-1.68, 1.095), (-1.76, 1.130), (-2.06, 1.172), (-2.112, 1.165), (-2.112, 1.030), (-2.08, 0.985), (-1.98, 0.970), (-1.76, 0.995)], y0, y1, 'paint')

# ---------------------------------------------------------------- rear (lamps and exhaust tips: round_parts below)
for k in range(17):  # mesh between the lamps
    y = -0.32 + 0.04 * k
    box(-2.060, -2.028, y - 0.004, y + 0.004, 0.560, 0.690, 'dark')
for k in range(4):
    box(-2.064, -2.028, -0.335, 0.335, 0.575 + 0.032 * k, 0.583 + 0.032 * k, 'dark')
# painted ledge under the lamps
LEDGE = [(-2.05, 0.478), (-2.100, 0.482), (-2.116, 0.497), (-2.112, 0.514), (-2.05, 0.526)]
prism_y(LEDGE, -0.94, 0.94, 'paint')
# diffuser: rising floor with fins
prism_y([(-1.63, 0.168), (-2.06, 0.236), (-2.06, 0.30), (-1.63, 0.30)], -0.765, 0.765, 'dark')
for y in (-0.66, -0.22, 0.0, 0.22, 0.66):
    prism_y([(-1.70, 0.155), (-2.07, 0.155), (-2.105, 0.180), (-2.110, 0.240), (-2.085, 0.285), (-1.70, 0.20)], y - 0.007, y + 0.007, 'dark')

# ---------------------------------------------------------------- front
for y0, y1 in MOUTH:  # two blades deep inside every opening
    for z in (0.232, 0.260):
        box(2.085, 2.15, y0 + 0.004, y1 - 0.004, z, z + 0.007, 'dark')
# splitter: a thin lip that follows the outline of the nose
edge = [(x, pchip(XS, [s[2][0] for s in ST], x) + 0.055) for x in (1.66, 1.78, 1.90, 2.00, 2.08, 2.14, 2.18, 2.215)] + [(2.243, 0.56), (2.252, 0.36)]
slab([(x, y, 0.142) for x, y in edge] + [(x, -y, 0.142) for x, y in edge[::-1]], (0, 0, 0.018), 'dark')
# lamps wrapped round the corners of the nose, on the crease between side and bonnet
def corner(x, f, side):
    p, c = half(x); k = c.index(3)
    y, z = Vector(p[k]).lerp(Vector(p[k + 1]), f)
    return Vector((x, side * y, z))
def lamp_strip(x0, x1, f0, f1, mat, out, side, n=8):
    sheet_solid([[corner(x0 + (x1 - x0) * i / n, f0 + (f1 - f0) * j / 3, side) for j in range(4)] for i in range(n + 1)], 0.012, mat, out)
for side in (1, -1):
    lamp_strip(1.80, 2.165, 0.16, 0.98, 'dark', 0.003, side)
    lamp_strip(1.90, 2.150, 0.42, 0.80, 'ledF', 0.008, side)
    lamp_strip(1.825, 1.875, 0.42, 0.80, 'amber', 0.008, side, 2)


# ---------------------------------------------------------------- triangles, normals, files
def crease_normals(tris, weld_all=None):
    """tris (n,3,3) -> corner normals (n,3,3), area weighted over neighbours within the crease angle"""
    fn = np.cross(tris[:, 1] - tris[:, 0], tris[:, 2] - tris[:, 0])
    area = np.linalg.norm(fn, axis=1, keepdims=True)
    unit = fn / np.maximum(area, 1e-12)
    keys = np.round(tris.reshape(-1, 3) * 20000).astype(np.int64)
    _, inv = np.unique(keys, axis=0, return_inverse=True)
    inv = inv.ravel()
    order = np.argsort(inv, kind='stable')
    starts = np.flatnonzero(np.r_[True, np.diff(inv[order]) > 0, True])
    out = np.zeros((len(inv), 3))
    lim = np.cos(np.radians(CREASE))
    for a, b in zip(starts[:-1], starts[1:]):
        c = order[a:b]
        f = c // 3
        near = (unit[f] @ unit[f].T) >= lim
        out[c] = near @ fn[f]
    ln = np.linalg.norm(out, axis=1, keepdims=True)
    return np.where(ln > 1e-12, out / np.maximum(ln, 1e-12), np.repeat(unit, 3, axis=0)).reshape(-1, 3, 3)


def write_glb(path, name, parts, shade=None):
    blob, views, accs, prims, mats = b'', [], [], [], []

    def put(arr, target, kind):
        nonlocal blob
        blob += b'\0' * (-len(blob) % 4)
        views.append({'buffer': 0, 'byteOffset': len(blob), 'byteLength': arr.nbytes, 'target': target})
        blob += arr.tobytes()
        a = {'bufferView': len(views) - 1, 'componentType': 5125 if kind == 'SCALAR' else 5126, 'count': len(arr), 'type': kind}
        if kind == 'VEC3':
            a['min'], a['max'] = arr.min(0).tolist(), arr.max(0).tolist()
        accs.append(a)
        return len(accs) - 1
    total = 0
    for mat, tris in parts:
        area = np.linalg.norm(np.cross(tris[:, 1] - tris[:, 0], tris[:, 2] - tris[:, 0]), axis=1)
        tris = tris[area > 1e-10]
        v = np.concatenate([tris, crease_normals(tris)], axis=2).reshape(-1, 6)
        u, idx = np.unique(np.round(v, 5), axis=0, return_inverse=True)
        u = u.astype(np.float32)
        attr = {'POSITION': put(u[:, :3].copy(), 34962, 'VEC3'), 'NORMAL': put(u[:, 3:].copy(), 34962, 'VEC3')}
        if shade:
            g = shade(u[:, :3], u[:, 3:]).astype(np.float32)
            attr['COLOR_0'] = put(np.stack([g, g, g, np.ones_like(g)], 1).astype(np.float32).copy(), 34962, 'VEC4')
        prims.append({'attributes': attr,
                      'indices': put(idx.ravel().astype(np.uint32), 34963, 'SCALAR'), 'material': len(mats)})
        mats.append({'name': mat})
        total += len(tris)
    blob += b'\0' * (-len(blob) % 4)
    js = {'asset': {'version': '2.0'}, 'scene': 0, 'scenes': [{'nodes': [0]}], 'nodes': [{'name': name, 'mesh': 0}],
          'meshes': [{'name': name, 'primitives': prims}], 'materials': mats, 'accessors': accs, 'bufferViews': views,
          'buffers': [{'byteLength': len(blob)}]}
    t = json.dumps(js).encode()
    t += b' ' * (-len(t) % 4)
    with open(path, 'wb') as f:
        f.write(struct.pack('<4sII', b'glTF', 2, 28 + len(t) + len(blob)) + struct.pack('<I4s', len(t), b'JSON') + t
                + struct.pack('<I4s', len(blob), b'BIN\0') + blob)
    print(os.path.relpath(path, ROOT), total, 'triangles', [(m, len(t)) for m, t in parts])


# ---------------------------------------------------------------- wheel
def lathe(profile, seg):
    """profile [(x, r)] turned round the X axis, listed from the inboard to the outboard side"""
    a = np.arange(seg + 1) * 2 * np.pi / seg
    p = np.array(profile, float)
    g = np.stack([np.repeat(p[:, :1], seg + 1, 1), p[:, 1:] * np.cos(a), p[:, 1:] * np.sin(a)], 2)
    A, B, C, D = g[:-1, :-1], g[1:, :-1], g[1:, 1:], g[:-1, 1:]
    return np.concatenate([np.stack([A, C, B], 2).reshape(-1, 3, 3), np.stack([A, D, C], 2).reshape(-1, 3, 3)])


def turned(profile, seg, y, z):
    """lathe() part whose +X end points to the rear of the car, centred on height y and side z"""
    t = lathe(profile, seg) * np.array([-1, 1, -1])  # half turn about Y keeps the winding
    return t + np.array([0, y, z])



def round_parts():
    """lathed parts at the tail: lamps in deep bezels, exhaust tips. Positions are known to tail_lamp.gdshader and add_flames()"""
    out = {k: [] for k in MAT_ORDER}
    for s in (1, -1):
        for z, lens in ((.46, 'amber'), (.61, 'ledR'), (.76, 'ledR')):
            out['chrome'].append(turned([(2.028, .0735), (2.082, .0725), (2.088, .070), (2.086, .066), (2.060, .0605), (2.040, .0600)], 30, .648, s * z))
            out[lens].append(turned([(2.042, .0605), (2.056, .057), (2.066, .046), (2.071, .030), (2.073, .0)], 26, .648, s * z))
        for z in (.365, .475):
            out['chrome'].append(turned([(1.92, .046), (2.150, .050), (2.176, .0535), (2.184, .0525), (2.185, .049), (2.176, .0455), (2.06, .043)], 24, .272, s * z))
            out['dark'].append(turned([(2.06, .0435), (2.06, .0)], 18, .272, s * z))
    return out


def game_tris(ob):
    """material name -> triangles in the game's frame"""
    me = ob.data
    me.calc_loop_triangles()
    co = np.array([(v.co.x, v.co.z, -v.co.y) for v in me.vertices])
    out = {}
    for t in me.loop_triangles:
        out.setdefault(me.materials[t.material_index].name, []).append(t.vertices[:])
    return {k: co[np.array(v)] for k, v in out.items()}


def ambient(parts):
    """(points, normals) -> how open each point is, 0..1, looking at the whole car and the road"""
    tris = np.concatenate([t for _, t in parts] + [np.array([[(-9, 0, -9), (-9, 0, 9), (9, 0, 9)], [(-9, 0, -9), (9, 0, 9), (9, 0, -9)]], float)])
    tree = BVHTree.FromPolygons(tris.reshape(-1, 3).tolist(), np.arange(len(tris) * 3).reshape(-1, 3).tolist())
    k = np.arange(40) + .5
    y = 1 - 2 * k / 40
    dirs = np.stack([np.cos(k * 2.39996) * np.sqrt(1 - y * y), y, np.sin(k * 2.39996) * np.sqrt(1 - y * y)], 1)

    def shade(p, n):
        out = np.ones(len(p))
        for i in range(len(p)):
            w = dirs @ n[i]
            at = Vector(p[i] + n[i] * .006)
            use = np.flatnonzero(w > .08)
            hit = [tree.ray_cast(at, Vector(dirs[j]), .45)[3] for j in use]
            out[i] = sum(w[j] * (1 if d is None or d < .02 else d / .45) for j, d in zip(use, hit)) / w[use].sum()
        return out
    return shade


def wheel():
    """tyre, a deep rim with five round holes, hub and brake disc"""
    R, W = 0.31, 0.115
    tyre = lathe([(-W, .205), (-W - .004, .245), (-W + .004, .285), (-W + .020, .304), (-W + .034, R), (-.052, R), (-.049, .302), (-.041, .302),
                  (-.038, R), (-.004, R), (-.001, .302), (.007, .302), (.010, R), (.038, R), (.041, .302), (.049, .302), (.052, R),
                  (W - .034, R), (W - .020, .304), (W - .004, .285), (W + .004, .245), (W, .205)], 40)
    rim = [lathe([(-W, .214), (-W + .012, .200), (.030, .194), (.062, .195), (.098, .203), (.114, .210), (.121, .218), (.120, .225), (.108, .227)], 40)]
    def drum(r, x0, x1, seg, a=0.0, at=0.0):
        bm = bmesh.new()
        bmesh.ops.create_cone(bm, cap_ends=True, segments=seg, radius1=r, radius2=r, depth=x1 - x0)
        for v in bm.verts:
            v.co = Vector(((x0 + x1) / 2 + v.co.z, at * math.cos(a) + v.co.x, at * math.sin(a) + v.co.y))
        return new_obj('drum', bm, ['paint'])
    face = drum(.197, .030, .066, 40)
    for k in range(5):
        hole = drum(.048, -.1, .2, 20, math.tau * k / 5, .126)
        mod = face.modifiers.new('hole', 'BOOLEAN'); mod.operation = 'DIFFERENCE'; mod.solver = 'EXACT'; mod.object = hole
        bpy.context.view_layer.objects.active = face
        bpy.ops.object.modifier_apply(modifier=mod.name)
        bpy.data.objects.remove(hole)
    rim += list(game_tris(face).values())
    for k in range(5):  # a raised ring round every hole
        ring = lathe([(.064, .058), (.071, .056), (.072, .050), (.060, .0475)], 20)
        a = math.tau * k / 5
        rim.append(ring + np.array([0, .126 * math.sin(a), -.126 * math.cos(a)]))
    rim.append(lathe([(.064, .052), (.088, .047), (.096, .038), (.098, .022), (.098, .0)], 20))
    dark = [lathe([(-.03, .190), (-.03, .0)], 24)]
    for k in range(5):  # nuts
        n = lathe([(.090, .007), (.103, .007), (.105, .0)], 6)
        a = math.tau * (k + .5) / 5
        dark.append(n + np.array([0, .031 * math.sin(a), -.031 * math.cos(a)]))
    return [('tyre', tyre), ('rim', np.concatenate(rim)), ('dark', np.concatenate(dark)), ('disc', lathe([(.000, .150), (.018, .150), (.018, .060)], 28))]


trim_ob = new_obj('trim', trim, MAT_ORDER)
parts = round_parts()
for ob in (shell, canopy, trim_ob):
    for m, t in game_tris(ob).items():
        parts[m].append(t)
parts = [(m, np.concatenate(t)) for m, t in parts.items()]
every = np.concatenate([t.reshape(-1, 3) for _, t in parts])
print('CAR', sum(len(t) for _, t in parts), 'triangles, from', every.min(0).round(3), 'to', every.max(0).round(3))
assert np.abs(every[:, 0]).max() <= 2.35 and np.abs(every[:, 2]).max() <= 1.045, 'larger than the collision box'
write_glb(os.path.join(OUT, 'race_car.glb'), 'race_car', parts, ambient(parts))
w = wheel()
t = w[0][1]
n, c = np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0]), t.mean(1)
assert ((n[:, 1:] * c[:, 1:]).sum(1)[np.hypot(c[:, 1], c[:, 2]) > .305] > 0).all(), 'tread faces inwards'
print('WHEEL', sum(len(t) for _, t in w), 'triangles')
write_glb(os.path.join(OUT, 'race_wheel.glb'), 'race_wheel', w)
