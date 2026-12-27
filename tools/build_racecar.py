"""Race car v2 concept (widebody white/pink race coupe, inspired by the reference photo).
NOT wired into the game: outputs visuals/racecar/racecar.glb, racecar.blend and preview renders.

usage: blender -b --factory-startup -P tools/build_racecar.py [-- --draft]
Frame matches tools/build_car.py: +x forward, +y left, +z up, metres, ground z = 0.
Wheels are preview-only; the exported GLB is a single mesh named 'racecar' without wheels
(keeps the same axle positions x = 1.42 / -1.40, radius 0.31, track +-0.91).
"""
import bpy, bmesh, math, os, sys
from mathutils import Vector, Matrix, Euler

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'visuals', 'racecar')
os.makedirs(OUT, exist_ok=True)
DRAFT = '--draft' in sys.argv
PI = math.pi

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene

# ---------------------------------------------------------------- materials
# first six names match assets/car.glb so the game's glbGeos() mapping still finds them; accent is the pink livery
MAT_ORDER = ['paint', 'glass', 'dark', 'ledF', 'ledR', 'chrome', 'accent']
IDX = {k: i for i, k in enumerate(MAT_ORDER)}
MAT_DEF = {
    'paint':  dict(base=(0.78, 0.79, 0.82), rough=0.28, metal=0.08, coat=0.45),
    'glass':  dict(base=(0.008, 0.012, 0.018), rough=0.07, metal=0.32, coat=0.5),
    'dark':   dict(base=(0.012, 0.013, 0.016), rough=0.42, metal=0.25),
    'ledF':   dict(base=(1.0, 1.0, 1.0), rough=0.2, metal=0.0, emit=(1.0, 0.94, 0.84), emit_str=2.6),
    'ledR':   dict(base=(0.30, 0.002, 0.001), rough=0.25, metal=0.0, emit=(1.0, 0.002, 0.001), emit_str=0.85),
    'chrome': dict(base=(0.72, 0.74, 0.78), rough=0.16, metal=1.0),
    'accent': dict(base=(0.86, 0.012, 0.16), rough=0.3, metal=0.12, coat=0.35),
}
PREVIEW_MATS = {
    'rubber': dict(base=(0.011, 0.011, 0.013), rough=0.86, metal=0.0),
    'rim':    dict(base=(0.68, 0.69, 0.72), rough=0.24, metal=0.9),
    'rimD':   dict(base=(0.035, 0.036, 0.042), rough=0.42, metal=0.6),
}

def make_mat(name, base, rough=0.4, metal=0.0, coat=0.0, emit=None, emit_str=0.0):
    m = bpy.data.materials.new(name)
    m.diffuse_color = (*base, 1.0)
    m.use_nodes = True
    bsdf = m.node_tree.nodes.get('Principled BSDF')
    def setin(key, val):
        if bsdf and key in bsdf.inputs:
            bsdf.inputs[key].default_value = val
    setin('Base Color', (*base, 1.0))
    setin('Roughness', rough)
    setin('Metallic', metal)
    if coat:
        setin('Coat Weight', coat)
        setin('Coat Roughness', 0.06)
    if emit is not None:
        setin('Emission Color', (*emit, 1.0))
        setin('Emission Strength', emit_str)
    return m

for name in MAT_ORDER:
    make_mat(name, **MAT_DEF[name])
for name in PREVIEW_MATS:
    make_mat(name, **PREVIEW_MATS[name])
MAT = {n: bpy.data.materials[n] for n in MAT_ORDER}
PREVIEW_MAT = {n: bpy.data.materials[n] for n in PREVIEW_MATS}

# ---------------------------------------------------------------- shell section machinery (same idea as tools/build_car.py)
# station: x, bottom z, floor edge, sill, waist, shoulder, deck edge, deck centre z
ST = [
    (-2.30, 0.20, (0.82, 0.20), (0.96, 0.26), (1.015, 0.50), (0.995, 0.75), (0.86, 0.82), 0.84),
    (-2.14, 0.17, (0.86, 0.17), (1.00, 0.24), (1.028, 0.50), (1.005, 0.78), (0.84, 0.85), 0.86),
    (-1.85, 0.16, (0.88, 0.16), (1.02, 0.23), (1.030, 0.52), (0.995, 0.83), (0.77, 0.88), 0.89),
    (-1.40, 0.16, (0.88, 0.16), (1.01, 0.23), (1.024, 0.53), (0.985, 0.84), (0.75, 0.885), 0.90),
    (-0.95, 0.16, (0.86, 0.16), (0.97, 0.23), (0.995, 0.52), (0.95, 0.81), (0.76, 0.86), 0.88),
    (-0.45, 0.16, (0.84, 0.16), (0.93, 0.23), (0.96, 0.50), (0.91, 0.78), (0.72, 0.82), 0.84),
    (0.20, 0.16, (0.84, 0.16), (0.92, 0.23), (0.95, 0.50), (0.90, 0.77), (0.70, 0.81), 0.82),
    (0.78, 0.16, (0.84, 0.16), (0.93, 0.23), (0.97, 0.50), (0.93, 0.77), (0.66, 0.79), 0.80),
    (1.10, 0.16, (0.86, 0.16), (0.97, 0.23), (1.00, 0.50), (0.965, 0.78), (0.66, 0.76), 0.77),
    (1.42, 0.17, (0.86, 0.17), (1.00, 0.24), (1.03, 0.52), (0.995, 0.81), (0.64, 0.73), 0.735),
    (1.85, 0.18, (0.82, 0.18), (0.95, 0.26), (0.975, 0.47), (0.90, 0.69), (0.57, 0.60), 0.61),
    (2.16, 0.20, (0.72, 0.20), (0.85, 0.28), (0.86, 0.39), (0.77, 0.51), (0.49, 0.465), 0.49),
    (2.32, 0.23, (0.58, 0.23), (0.68, 0.30), (0.70, 0.37), (0.62, 0.425), (0.40, 0.405), 0.415),
]
SUB = 4
ROUND = {1: 0.22, 3: 0.24, 4: 0.30}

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
            for t in (0, 1 / 3, 2 / 3):
                pts.append(tuple((1 - t) ** 2 * u + 2 * t * (1 - t) * c + t * t * w)); strip.append('r')
            pts.append(tuple(w)); strip.append(k)
        else:
            pts.append(tuple(c)); strip.append(k)
    pts.append(P[6])
    return pts, strip

def all_mats(mats):
    return [MAT[n] for n in mats]

def new_obj(name, bm, mats=MAT_ORDER, closed=True):
    me = bpy.data.meshes.new(name)
    for m in mats:
        me.materials.append(MAT[m] if m in MAT else PREVIEW_MAT[m])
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
        if c == 0 or (c == 1 and 2 <= i <= 7):
            f.material_index = IDX['dark']
tail = bm.faces.new(rings[0]); nose = bm.faces.new(rings[-1])
tail.material_index = IDX['paint']; nose.material_index = IDX['paint']
bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

def recess(faces, thick, depth, mat='dark'):
    for side in (1, -1):
        part = [f for f in faces if f.calc_center_median().y * side > 0] if len(faces) > 1 else faces * (side > 0)
        if not part:
            continue
        bm.normal_update()
        bmesh.ops.inset_region(bm, faces=part, thickness=thick, depth=0, use_even_offset=True)
        bm.normal_update()
        wall = bmesh.ops.inset_region(bm, faces=part, thickness=0.002, depth=-depth, use_even_offset=True)['faces']
        for f in part + wall:
            f.material_index = IDX[mat]
    return faces

recess(F[3, 2] + F[3, 3], 0.03, 0.07)     # big side intakes ahead of the rear wheels
recess(F[8, 5], 0.06, 0.025)              # hood vents
bmesh.ops.triangulate(bm, faces=bm.faces)
assert all(e.is_manifold for e in bm.edges), 'shell must be watertight before cutting'
shell = new_obj('shell', bm, closed=False)

# wheel arches
for ax in (1.42, -1.40):
    for s in (1, -1):
        cb = bmesh.new()
        bmesh.ops.create_cone(cb, cap_ends=True, segments=40, radius1=0.370, radius2=0.370, depth=0.44)
        for v in cb.verts:
            v.co = Vector((ax + v.co.x, s * 1.0 + v.co.z, 0.31 + v.co.y))
        for f in cb.faces:
            f.material_index = IDX['dark']
        cut = new_obj('cut', cb, closed=True)
        mod = shell.modifiers.new('arch', 'BOOLEAN'); mod.operation = 'DIFFERENCE'; mod.solver = 'EXACT'; mod.object = cut
        bpy.context.view_layer.objects.active = shell
        bpy.ops.object.modifier_apply(modifier=mod.name)
        bpy.data.objects.remove(cut)
from mathutils.bvhtree import BVHTree
tree = BVHTree.FromPolygons([v.co for v in shell.data.vertices], [p.vertices for p in shell.data.polygons])
for ax in (1.42, -1.40):
    for s in (1, -1):
        for a in range(10, 180, 10):
            hit = tree.ray_cast(Vector((ax + 0.36 * math.cos(math.radians(a)), s * 1.3, 0.31 + 0.36 * math.sin(math.radians(a)))), Vector((0, -s, 0)))[0]
            assert hit is None or abs(hit.y) < 0.80, f'paint covers the wheel arch at x={ax} side={s} angle={a}: {hit}'

# ---------------------------------------------------------------- canopy (closed white greenhouse) + surface queries
CAN = [
    (-1.55, 0.585, 0.832, 0.345, 0.885),
    (-1.20, 0.625, 0.820, 0.385, 0.955),
    (-0.85, 0.665, 0.810, 0.425, 1.040),
    (-0.55, 0.685, 0.804, 0.475, 1.132),
    (-0.30, 0.695, 0.800, 0.495, 1.172),
    (0.00, 0.695, 0.798, 0.505, 1.165),
    (0.29, 0.690, 0.795, 0.510, 1.115),
    (0.62, 0.680, 0.792, 0.560, 0.935),
    (0.94, 0.670, 0.792, 0.600, 0.805),
]
CXS = [c[0] for c in CAN]

def can_fields(x):
    at = lambda f: pchip(CXS, [f(c) for c in CAN], x)
    by, bz, ty, tz = at(lambda c: c[1]), at(lambda c: c[2]), at(lambda c: c[3]), at(lambda c: c[4])
    my = by + (ty - by) * 0.55 + 0.016
    mz = bz + (tz - bz) * 0.55
    return by, bz, my, mz, ty, tz - 0.012, tz

def canopy_pt(x, side, t):
    by, bz, my, mz, ty, tze, tz = can_fields(x)
    P = [Vector((x, side * by, bz)), Vector((x, side * my, mz)), Vector((x, side * ty, tze)), Vector((x, 0.0, tz))]
    if t <= 0.36:
        f = t / 0.36; return P[0].lerp(P[1], f)
    if t <= 0.70:
        f = (t - 0.36) / 0.34; return P[1].lerp(P[2], f)
    f = (t - 0.70) / 0.30; return P[2].lerp(P[3], f)

def canopy_normal(x, side, t):
    x0, x1 = max(-1.54, x - 0.03), min(0.93, x + 0.03)
    tx = canopy_pt(x1, side, t) - canopy_pt(x0, side, t)
    t0, t1 = max(0.02, t - 0.03), min(0.97, t + 0.03)
    tt = canopy_pt(x, side, t1) - canopy_pt(x, side, t0)
    nvec = tx.cross(tt)
    p = canopy_pt(x, side, t)
    ref = Vector((x, 0.0, 0.86))
    if nvec.dot(p - ref) < 0:
        nvec = -nvec
    return nvec.normalized()

# canopy loft mesh
cb = bmesh.new()
can_x = [0.94, 0.80, 0.62, 0.46, 0.29, 0.14, 0.0, -0.15, -0.30, -0.44, -0.55, -0.70, -0.86, -1.04, -1.22, -1.40, -1.55]
can_rings = []
for x in can_x:
    by, bz, my, mz, ty, tze, tz = can_fields(x)
    ring_pts = [(by, bz), (my, mz), (ty, tze), (0.0, tz), (-ty, tze), (-my, mz), (-by, bz)]
    can_rings.append([cb.verts.new((x, y, z)) for y, z in ring_pts])
for a, b in zip(can_rings, can_rings[1:]):
    for k in range(7):
        f = cb.faces.new((a[k], a[(k + 1) % 7], b[(k + 1) % 7], b[k]))
        f.material_index = IDX['paint']
# close the ends under the cowl/rear deck
f = cb.faces.new(can_rings[0]); f.material_index = IDX['paint']
f = cb.faces.new(can_rings[-1][::-1]); f.material_index = IDX['paint']
canopy = new_obj('canopy', cb)

# ---------------------------------------------------------------- main trim bmesh + helpers
trim = bmesh.new()

def vco(x, y, z):
    return trim.verts.new((x, y, z))

def face_mat(verts, mat):
    f = trim.faces.new(verts)
    f.material_index = IDX[mat] if mat in IDX else idx_of(mat)
    return f

_extra_idx = {}
def idx_of(mat):
    if mat not in _extra_idx:
        _extra_idx[mat] = len(MAT_ORDER) + list(PREVIEW_MATS).index(mat)
        # only preview objects add extra slots; trim must stick to MAT_ORDER
    return IDX.get(mat, 0)

def box(x0, x1, y0, y1, z0, z1, mat):
    vs = [vco(*p) for p in ((x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0), (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1))]
    for q in ((3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)):
        face_mat([vs[i] for i in q], mat)

def sbox(x0, x1, y0, y1, z0, z1, mat):
    box(x0, x1, y0, y1, z0, z1, mat)
    box(x0, x1, -y1, -y0, z0, z1, mat)

def slab(pts, offset, mat):
    """closed prism: polygon pts extruded by vector offset"""
    off = Vector(offset)
    a = [vco(*p) for p in pts]
    b = [vco(*(Vector(p) + off)) for p in pts]
    face_mat(a, mat); face_mat(b[::-1], mat)
    n = len(a)
    for i in range(n):
        face_mat((a[i], a[(i + 1) % n], b[(i + 1) % n], b[i]), mat)

def prism_y(profile, y0, y1, mat):
    """closed prism from an (x,z) profile extruded along y"""
    a = [vco(x, y0, z) for x, z in profile]
    b = [vco(x, y1, z) for x, z in profile]
    face_mat(a, mat); face_mat(b[::-1], mat)
    n = len(a)
    for i in range(n):
        face_mat((a[i], a[(i + 1) % n], b[(i + 1) % n], b[i]), mat)

def bar(p0, p1, w, h, mat):
    p0, p1 = Vector(p0), Vector(p1)
    d = (p1 - p0)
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
        dirv = u * math.cos(ang) + v * math.sin(ang)
        ra.append(vco(*(p0 + dirv * r0)))
        rb.append(vco(*(p1 + dirv * r1)))
    for k in range(seg):
        face_mat((ra[k], ra[(k + 1) % seg], rb[(k + 1) % seg], rb[k]), mat)
    if caps:
        face_mat(ra[::-1], mat); face_mat(rb, mat)

def tube_x(x0, x1, y, z, ro, ri, mat, seg=14):
    """open pipe pointing backwards (-x): polished outside and lip, dark inside"""
    c = [(math.cos(k * math.tau / seg), math.sin(k * math.tau / seg)) for k in range(seg + 1)]
    for (a, b), (d, e) in zip(c, c[1:]):
        o = (0, a + d, b + e)
        q = lambda x, r, u: Vector((x, y + u[0] * r, z + u[1] * r))
        # outer wall
        vs = [vco(*q(x0, ro, (a, b))), vco(*q(x0, ro, (d, e))), vco(*q(x1, ro, (d, e))), vco(*q(x1, ro, (a, b)))]
        face_mat(vs, mat)
        # lip at x0
        vs = [vco(*q(x0, ro, (a, b))), vco(*q(x0, ro, (d, e))), vco(*q(x0, ri, (d, e))), vco(*q(x0, ri, (a, b)))]
        face_mat(vs, mat)
        # inner wall
        vs = [vco(*q(x0, ri, (a, b))), vco(*q(x0, ri, (d, e))), vco(*q(x1, ri, (d, e))), vco(*q(x1, ri, (a, b)))]
        face_mat(vs, 'dark')
    face_mat([vco(*q(x1, ri, p)) for p in c[:-1]], 'dark')

def sheet_solid(rows, thick, mat, offset=0.009):
    """closed thin shell that follows a grid of surface points; rows = list of x-slices, each a list of Vectors"""
    R, C = len(rows), len(rows[0])
    N = [[None] * C for _ in range(R)]
    for i in range(R):
        for j in range(C):
            p = rows[i][j]
            tx = rows[min(i + 1, R - 1)][j] - rows[max(i - 1, 0)][j]
            tt = rows[i][min(j + 1, C - 1)] - rows[i][max(j - 1, 0)]
            nvec = tx.cross(tt)
            ref = Vector((p.x, 0.0, 0.86))
            if nvec.length < 1e-9:
                nvec = p - ref
            if nvec.dot(p - ref) < 0:
                nvec = -nvec
            N[i][j] = nvec.normalized()
    outer = [[None] * C for _ in range(R)]
    inner = [[None] * C for _ in range(R)]
    for i in range(R):
        for j in range(C):
            p = rows[i][j]; nv = N[i][j]
            outer[i][j] = vco(*(p + nv * offset))
            inner[i][j] = vco(*(p + nv * (offset - thick)))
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

def side_y(x, z):
    p, c = half(x)
    top = next(i for i, s in enumerate(c) if s == 4) + 1
    p = p[:top + 1]
    for (y0, z0), (y1, z1) in zip(p[1:], p[2:]):
        if min(z0, z1) <= z <= max(z0, z1) and z0 != z1:
            return y0 + (y1 - y0) * (z - z0) / (z1 - z0)
    return p[-1][0]

def deck_z(x, y):
    p, _ = half(x)
    (dy, dz), cz = p[-2], p[-1][1]
    ay = abs(y)
    if ay <= dy:
        return cz + (dz - cz) * ay / max(dy, 1e-6)
    # between shoulder (approx) and deck edge: fall back to deck edge
    return dz

# ---------------------------------------------------------------- glass overlays on the canopy
def grid_from_spec(xs, cols):
    rows = []
    for x in xs:
        row = []
        for side, t in cols:
            row.append(canopy_pt(x, side if side else 1, t))
        rows.append(row)
    return rows

# windshield
cols_ws = [(-1, 0.55), (-1, 0.72), (-1, 0.89), (1, 1.0), (1, 0.89), (1, 0.72), (1, 0.55)]
sheet_solid(grid_from_spec([0.88, 0.77, 0.66, 0.55, 0.44, 0.33], cols_ws), 0.006, 'glass', 0.009)
# side windows
for side in (1, -1):
    xs_s = [0.74, 0.60, 0.46, 0.32, 0.16, 0.0, -0.16, -0.32, -0.46, -0.58]
    ts = [0.07, 0.19, 0.31, 0.43, 0.55, 0.64]
    sheet_solid([[canopy_pt(x, side, t) for t in ts] for x in xs_s], 0.005, 'glass', 0.009)
# rear window / engine cover glass
cols_rw = [(-1, 0.10), (-1, 0.31), (-1, 0.54), (-1, 0.77), (1, 1.0), (1, 0.77), (1, 0.54), (1, 0.31), (1, 0.10)]
sheet_solid(grid_from_spec([-0.50, -0.66, -0.84, -1.02, -1.20, -1.36], cols_rw), 0.006, 'glass', 0.010)

# wipers on the windscreen base (dark)
for dy in (-0.36, 0.16):
    p0 = canopy_pt(0.86, 1, 0.62) + Vector((0, dy, 0.012))
    p1 = canopy_pt(0.70, 1, 0.45) + Vector((0, dy + 0.22, 0.016))
    bar(p0, p1, 0.018, 0.012, 'dark')

# rear window roll cage bars (pink) + velocity stacks (chrome/dark)
def cn(x, side, t, out=0.024):
    return canopy_pt(x, side, t) + canopy_normal(x, side, t) * out

# X-brace (inside the window frame)
for sa, sb in ((1, -1), (-1, 1)):
    a = cn(-0.66, sa, 0.50, 0.022)
    b = cn(-1.25, sb, 0.50, 0.024)
    bar(a, b, 0.026, 0.016, 'accent')
# side hoop bars
for side in (1, -1):
    pts = [cn(x, side, 0.54, 0.022) for x in (-0.58, -0.78, -0.98, -1.18, -1.31)]
    for a, b in zip(pts, pts[1:]):
        bar(a, b, 0.028, 0.018, 'accent')
# six intake stacks, two columns of three, short trumpets sitting on the engine cover glass
for rowi, sx in enumerate((-0.78, -0.96, -1.14)):
    for side in (1, -1):
        p = canopy_pt(sx, side, 0.90)
        nrm = canopy_normal(sx, side, 0.90)
        base = p + nrm * 0.010
        top = base + nrm * 0.046
        cylinder(base, top, 0.036, 0.034, 'chrome', 14)
        cylinder(top - nrm * 0.003, top + nrm * 0.005, 0.025, 0.025, 'dark', 12)

# ---------------------------------------------------------------- roof scoop, antenna, mirrors
# roof scoop (dark wedge) with red slit and pink lip
bx = [(-0.44, 0.165, 1.155), (-0.10, 0.165, 1.155), (-0.10, -0.165, 1.155), (-0.44, -0.165, 1.155)]
tx = [(-0.475, 0.135, 1.25), (-0.155, 0.135, 1.24), (-0.155, -0.135, 1.24), (-0.475, -0.135, 1.25)]
bv = [vco(*p) for p in bx]; tv = [vco(*p) for p in tx]
for q in ((3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)):
    face_mat([(bv + tv)[i] for i in q], 'dark')
box(-0.484, -0.468, -0.095, 0.095, 1.195, 1.232, 'ledR')
box(-0.488, -0.470, -0.135, 0.135, 1.168, 1.182, 'accent')
# antenna
cylinder((-0.36, 0.33, 1.15), (-0.41, 0.33, 1.55), 0.006, 0.004, 'dark', 8)
cylinder((-0.36, 0.33, 1.14), (-0.36, 0.33, 1.175), 0.02, 0.014, 'dark', 10)
# mirrors
for side in (1, -1):
    # stalk
    sbox(0.60, 0.68, 0.80, 0.91, 0.805, 0.845, 'dark')
    # housing
    box(0.52, 0.70, side * 0.90, side * 1.01, 0.83, 0.90, 'paint')
    # pink cap stripe on outer face
    box(0.535, 0.685, side * 1.01, side * 1.018, 0.84, 0.89, 'accent')
    # mirror glass facing back
    box(0.515, 0.525, side * 0.915, side * 0.995, 0.842, 0.888, 'glass')

# ---------------------------------------------------------------- rear wing
# main plane
prism_y([(-2.335, 1.085), (-2.06, 1.098), (-2.03, 1.082), (-2.30, 1.055)], -0.935, 0.935, 'paint')
# dark underside + gurney flap
prism_y([(-2.32, 1.052), (-2.04, 1.078), (-2.03, 1.070), (-2.31, 1.043)], -0.93, 0.93, 'dark')
box(-2.365, -2.335, -0.92, 0.92, 1.068, 1.128, 'dark')
# uprights + swan-neck brackets
for side in (1, -1):
    box(-2.22, -2.07, side * 0.44, side * 0.50, 0.845, 1.068, 'dark')
    box(-2.26, -2.08, side * 0.42, side * 0.51, 1.045, 1.092, 'dark')
# endplates + accent trailing stripes
for side in (1, -1):
    y0, y1 = (0.935, 0.962) if side > 0 else (-0.962, -0.935)
    prism_y([(-2.37, 0.93), (-2.37, 1.155), (-2.07, 1.15), (-2.03, 1.04), (-2.11, 0.93)], y0, y1, 'paint')
    box(-2.355, -2.27, side * 0.962, side * 0.968, 0.99, 1.145, 'accent')

# ---------------------------------------------------------------- rear deck louvres, stripes, number
# engine cover louvre panel
box(-1.95, -1.53, -0.30, 0.30, 0.892, 0.907, 'dark')
for k in range(6):
    xk = -1.92 + k * 0.072
    box(xk, xk + 0.03, -0.285, 0.285, 0.905, 0.93, 'dark')
# pink accent pin line around louvre panel
for side in (1, -1):
    box(-1.95, -1.53, side * 0.30, side * 0.318, 0.895, 0.912, 'accent')
# three pink stripes on the left rear deck (+y), like the reference
for i in range(4):
    xk = -2.10 + i * 0.105
    z = deck_z(xk, 0.62) + 0.010
    box(xk - 0.022, xk + 0.022, 0.44, 0.80, z - 0.008, z + 0.004, 'accent')

# ---------------------------------------------------------------- rear fascia, matrix LEDs, plate, diffuser, exhausts
# dark full-width tail panel
box(-2.318, -2.298, -0.87, 0.87, 0.555, 0.735, 'dark')
# LED matrices: 8 x 3 cells per side
cw, ch, gap = 0.052, 0.036, 0.015
for cy in (-0.50, 0.50):
    x0c = cy - (8 * cw + 7 * gap) / 2
    z0c = 0.655 - (3 * ch + 2 * gap) / 2
    for r in range(3):
        for c in range(8):
            ya = x0c + c * (cw + gap); za = z0c + r * (ch + gap)
            box(-2.323, -2.316, ya, ya + cw, za, za + ch, 'ledR')
# centre bar + grille slats
box(-2.323, -2.316, -0.185, 0.185, 0.700, 0.716, 'ledR')
for k in range(4):
    zk = 0.592 + k * 0.026
    box(-2.323, -2.318, -0.17, 0.17, zk, zk + 0.009, 'chrome')
# pink trim under lamps
box(-2.323, -2.316, -0.85, 0.85, 0.532, 0.545, 'accent')
# rear plate + frame
box(-2.335, -2.326, -0.255, 0.255, 0.398, 0.562, 'dark')
box(-2.343, -2.334, -0.235, 0.235, 0.415, 0.548, 'paint')
# lower diffuser block + fins
box(-2.335, -2.22, -0.90, 0.90, 0.16, 0.398, 'dark')
for yf in (-0.72, -0.48, -0.24, 0.0, 0.24, 0.48, 0.72):
    box(-2.36, -2.05, yf - 0.014, yf + 0.014, 0.135, 0.36, 'dark')
# pink diffuser lip
box(-2.347, -2.334, -0.885, 0.885, 0.398, 0.416, 'accent')
# quad exhaust tips around the game's flame anchor height
for s in (1, -1):
    for dy in (-0.055, 0.055):
        tube_x(-2.365, -2.07, s * 0.42 + dy, 0.305, 0.048, 0.039, 'chrome', 14)

# ---------------------------------------------------------------- side skirts, stripes, side markers, wheel arch lips
for side in (1, -1):
    ysk = side_y(0.0, 0.18)
    box(-0.98, 0.98, side * (ysk - 0.02), side * (ysk + 0.035), 0.14, 0.20, 'dark')
    box(-0.88, 0.88, side * (ysk + 0.03), side * (ysk + 0.042), 0.196, 0.212, 'accent')
# door handles
for side in (1, -1):
    box(-0.50, -0.34, side * (side_y(-0.42, 0.70) - 0.005), side * (side_y(-0.42, 0.70) + 0.012), 0.695, 0.72, 'dark')
# door shut-line seams (thin dark strips hugging the body side)
for xs in (0.80, -0.44):
    for side in (1, -1):
        for k in range(9):
            z0 = 0.22 + k * 0.065
            ym = side_y(xs, z0 + 0.028)
            box(xs - 0.004, xs + 0.004, side * ym, side * (ym + 0.006), z0, z0 + 0.065, 'dark')
# side number 86 (both rear quarters) placed just proud of the body at waist height
for side in (1, -1):
    yq = side_y(-1.72, 0.64) + 0.008
    # handled later by add_text

# wheel arch lips (rolled paint lips following the booleans)
for ax in (1.42, -1.40):
    for side in (1, -1):
        arc = []
        for k in range(25):
            a = math.radians(4 + 172 * k / 24)
            c, sn = math.cos(a), math.sin(a)
            hit = tree.ray_cast(Vector((ax + 0.39 * c, side * 1.3, 0.31 + 0.39 * sn)), Vector((0, -side, 0)))[0]
            yb = hit.y if hit else side * 1.0
            arc.append([(ax + rr * c, yb + side * dd, 0.31 + rr * sn) for rr, dd in ((0.360, -0.055), (0.360, 0.010), (0.382, 0.013), (0.404, -0.002))])
        for p, q in zip(arc, arc[1:]):
            # closed thin strips around the arch
            slab([p[0], p[1], q[1], q[0]], (0, side * -0.004, 0), 'dark')
            slab([p[1], p[2], q[2], q[1]], (0, side * 0.004, 0), 'paint')
            slab([p[2], p[3], q[3], q[2]], (0, side * -0.004, 0), 'paint')

# ---------------------------------------------------------------- front end: splitter, intakes, canards, headlights
# splitter + end fences
box(1.98, 2.35, -0.86, 0.86, 0.150, 0.185, 'dark')
box(2.35, 2.366, -0.86, 0.86, 0.158, 0.18, 'accent')
for side in (1, -1):
    box(2.02, 2.35, side * 0.845, side * 0.875, 0.165, 0.255, 'dark')
    # canards
    box(2.02, 2.24, side * 0.885, side * 0.975, 0.27, 0.288, 'dark')
    box(2.00, 2.22, side * 0.885, side * 0.965, 0.345, 0.362, 'dark')
# nose intakes
box(2.305, 2.345, -0.40, 0.40, 0.235, 0.345, 'dark')
for zk in (0.258, 0.285, 0.312):
    box(2.34, 2.352, -0.38, 0.38, zk, zk + 0.012, 'chrome')
# small pink tow hook on the left front
box(2.33, 2.36, 0.48, 0.54, 0.30, 0.33, 'accent')
# round LED headlights on the fender tops
for side in (1, -1):
    hx, hy = 1.93, side * 0.72
    hz = 0.648
    nrm = Vector((0.54, -side * 0.23, 0.81)).normalized()
    c = Vector((hx, hy, hz))
    cylinder(c - nrm * 0.030, c + nrm * 0.002, 0.132, 0.126, 'paint', 20)
    cylinder(c + nrm * 0.002, c + nrm * 0.007, 0.108, 0.104, 'dark', 20)
    cylinder(c + nrm * 0.007, c + nrm * 0.010, 0.080, 0.076, 'ledF', 18)
    cylinder(c + nrm * 0.010, c + nrm * 0.013, 0.060, 0.056, 'dark', 16)
    cylinder(c + nrm * 0.013, c + nrm * 0.015, 0.022, 0.020, 'ledF', 12)

# ---------------------------------------------------------------- combine trim + canopy + shell
trim_ob = new_obj('trim', trim)

car_parts = [shell, canopy, trim_ob]

# text helpers (converted to meshes and joined into the car)
def add_text(body, size, mat, loc, rot, extrude=0.004, spacing=1.0):
    cu = bpy.data.curves.new(type='FONT', name='txt_' + body)
    cu.body = body; cu.size = size; cu.extrude = extrude
    cu.align_x = 'CENTER'; cu.align_y = 'CENTER'
    cu.space_character = spacing
    ob = bpy.data.objects.new('txt_' + body, cu)
    bpy.context.collection.objects.link(ob)
    ob.location = loc; ob.rotation_euler = rot
    bpy.ops.object.select_all(action='DESELECT')
    ob.select_set(True); bpy.context.view_layer.objects.active = ob
    bpy.ops.object.convert(target='MESH')
    ob = bpy.context.view_layer.objects.active
    ob.data.materials.clear(); ob.data.materials.append(MAT[mat])
    return ob

# plate text
car_parts.append(add_text('305 WDG', 0.085, 'dark', (-2.343, 0.0, 0.482), (PI / 2, 0, -PI / 2), 0.003, 1.04))
# deck number 86 (right side, readable from behind)
z86 = deck_z(-2.03, -0.60) + 0.012
car_parts.append(add_text('86', 0.27, 'dark', (-2.03, -0.60, z86), (0, 0, -PI / 2), 0.004, 0.95))
# side numbers
for side in (1, -1):
    yq = side_y(-1.72, 0.64) + 0.007
    rot = (PI / 2, 0, PI) if side > 0 else (PI / 2, 0, 0)
    car_parts.append(add_text('86', 0.21, 'dark', (-1.72, yq, 0.66), rot, 0.003, 0.95))

# join everything into one mesh named 'racecar'
bpy.ops.object.select_all(action='DESELECT')
for o in car_parts:
    o.select_set(True)
bpy.context.view_layer.objects.active = shell
bpy.ops.object.join()
car = bpy.context.view_layer.objects.active
car.name = 'racecar'; car.data.name = 'racecar'
# sanity: bounds and triangle count
co = [v.co for v in car.data.vertices]
size = [(min(c[i] for c in co), max(c[i] for c in co)) for i in range(3)]
car.data.calc_loop_triangles()
print('RACECAR tris', len(car.data.loop_triangles), 'verts', len(co), 'bounds', [tuple(round(v, 3) for v in s) for s in size])
assert max(abs(v) for v in size[0]) <= 2.40, 'car is too long'
assert size[1][1] <= 1.05 and size[1][0] >= -1.05, 'car is wider than the collision half-width'

# export the car only (no wheels, no studio)
bpy.ops.object.select_all(action='DESELECT')
car.select_set(True); bpy.context.view_layer.objects.active = car
glb_path = os.path.join(OUT, 'racecar.glb')
bpy.ops.export_scene.gltf(filepath=glb_path, export_format='GLB', use_selection=True, export_normals=True, export_texcoords=False)
print('exported', glb_path)

# ---------------------------------------------------------------- preview-only wheels
def make_wheel(x, y, side, width, radius=0.328):
    wb = bmesh.new()
    mats = ['rubber', 'rim', 'rimD', 'chrome', 'accent', 'dark']
    def widx(n):
        return mats.index(n) if n in mats else 0
    def fv(verts, mat):
        f = wb.faces.new(verts); f.material_index = widx(mat); return f
    seg = 28
    # tyre profile loop (axial, radius)
    hw = width / 2
    prof = [(-hw, 0.225), (-hw * 0.98, 0.29), (-hw * 0.8, 0.31), (-hw * 0.55, radius), (hw * 0.55, radius), (hw * 0.8, 0.31), (hw * 0.98, 0.29), (hw, 0.225)]
    rings = []
    for k in range(seg):
        a = math.tau * k / seg
        ca, sa = math.cos(a), math.sin(a)
        rings.append([wb.verts.new((x + r * ca, y + side * ax, 0.31 + r * sa)) for ax, r in prof])
    for k in range(seg):
        a, b = rings[k], rings[(k + 1) % seg]
        for i in range(len(prof)):
            fv((a[i], b[i], b[(i + 1) % len(prof)], a[(i + 1) % len(prof)]), 'rubber')
    # inner wall closing the tyre loop
    for k in range(seg):
        a, b = rings[k][0], rings[(k + 1) % seg][0]
        # already closed by profile wrap (prof[0] to prof[-1] face)
    # helper for cylinders along Y
    def ycyl(rad, ax0, ax1, mat, cseg=24):
        r0, r1 = [], []
        for k in range(cseg):
            a = math.tau * k / cseg; ca, sa = math.cos(a), math.sin(a)
            r0.append(wb.verts.new((x + rad * ca, y + side * ax0, 0.31 + rad * sa)))
            r1.append(wb.verts.new((x + rad * ca, y + side * ax1, 0.31 + rad * sa)))
        for k in range(cseg):
            fv((r0[k], r0[(k + 1) % cseg], r1[(k + 1) % cseg], r1[k]), mat)
        fv(r0[::-1], mat); fv(r1, mat)
    # barrel and lip
    ycyl(0.214, -hw * 0.55, hw * 0.42, 'rimD', 24)
    # outer lip ring (hollow look via overlapping cylinders)
    ycyl(0.228, hw * 0.32, hw * 0.46, 'rim', 24)
    ycyl(0.206, hw * 0.44, hw * 0.468, 'rimD', 24)
    # brake disc + caliper
    ycyl(0.168, -hw * 0.08, -hw * 0.02, 'chrome', 20)
    box_c = 0.0  # placeholder
    # spokes: five twin spokes from hub to rim, slightly dished
    for k in range(5):
        for da in (-0.135, 0.135):
            a = math.tau * k / 5 + 0.16 + da
            ca, sa = math.cos(a), math.sin(a)
            r_in, r_out = 0.048, 0.205
            ax_out = hw * 0.36
            p_in = Vector((x + r_in * ca, y + side * (ax_out + 0.015), 0.31 + r_in * sa))
            p_out = Vector((x + r_out * ca, y + side * (ax_out - 0.01), 0.31 + r_out * sa))
            d = p_out - p_in; d.normalize()
            sv = Vector((-sa, 0, ca)); uv = Vector((0, 1, 0))
            wds = 0.017
            vs = []
            for p in (p_in, p_out):
                for aa, bb in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                    vs.append(wb.verts.new(tuple(p + sv * aa * wds + uv * bb * 0.012)))
            for q in ((3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)):
                fv([vs[i] for i in q], 'rim')
    # hub + pink centre lock
    ycyl(0.062, hw * 0.26, hw * 0.40, 'chrome', 16)
    ycyl(0.038, hw * 0.40, hw * 0.47, 'accent', 14)
    # caliper (pink) near the top rear
    cal_p0 = Vector((x - 0.06, y + side * (-hw * 0.12), 0.31 + 0.13))
    # small box via coordinates
    cverts = []
    for dz in (-0.055, 0.055):
        for dx in (-0.085, 0.02):
            for dy in (-0.035, 0.035):
                cverts.append(wb.verts.new((x - 0.02 + dx, y + side * (-hw * 0.05 + dy), 0.31 + 0.115 + dz)))
    # use simple caliper box coordinates: x offset -0.05, z .41, etc
    cvs = [wb.verts.new((x + dx, y + side * (dy - hw * 0.1), 0.31 + dz)) for dz in (0.10, 0.16) for dx in (-0.095, -0.03) for dy in (-0.05, 0.05)]
    for q in ((3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)):
        fv([cvs[i] for i in q], 'accent')
    ob = new_obj(f'wheel_{x}_{y}', wb, mats=mats)
    return ob

wheels = [
    make_wheel(1.42, 0.895, 1, 0.25), make_wheel(1.42, -0.895, -1, 0.25),
    make_wheel(-1.40, 0.885, 1, 0.29), make_wheel(-1.40, -0.885, -1, 0.29),
]

# ---------------------------------------------------------------- studio for the previews
# floor
fb = bmesh.new()
bmesh.ops.create_grid(fb, x_segments=1, y_segments=1, size=40.0)
floor = new_obj('studio_floor', fb, mats=[], closed=False)
# custom floor material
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

add_area('key', (4.6, 4.4, 5.0), (0.1, 0.0, 0.7), 4.5, 430, (1.0, 0.96, 0.9))
add_area('fill', (3.0, -5.2, 3.0), (0.0, 0.0, 0.6), 4.2, 180, (0.78, 0.87, 1.0))
add_area('rim', (-5.4, -1.4, 3.8), (-1.0, 0.0, 0.85), 4.0, 700, (0.9, 0.95, 1.0))
add_area('pink', (-3.0, 3.8, 1.8), (-0.7, 0.0, 0.7), 2.0, 28, (1.0, 0.12, 0.36))
add_area('top', (0.0, 0.0, 6.0), (0.0, 0.0, 0.8), 7.0, 170, (0.95, 0.97, 1.0))

scene.render.engine = 'CYCLES'
scene.cycles.device = 'CPU'
scene.cycles.samples = 20 if DRAFT else 64
scene.cycles.use_denoising = True
scene.render.resolution_x = 880 if DRAFT else 1280
scene.render.resolution_y = 560 if DRAFT else 800
scene.render.resolution_percentage = 100
scene.render.image_settings.file_format = 'PNG'
scene.render.film_transparent = False
try:
    scene.view_settings.view_transform = 'Standard'
    scene.view_settings.look = 'None'
except Exception as e:
    print('view transform:', e)
scene.view_settings.exposure = -0.35

cam_data = bpy.data.cameras.new('cam')
cam = bpy.data.objects.new('cam', cam_data)
bpy.context.collection.objects.link(cam)
scene.camera = cam

VIEWS = {
    'rear_close': ((-6.2, 0.85, 2.15), (-0.30, 0.0, 0.62), 52),
    'rear_34':    ((-6.4, 3.1, 2.45), (-0.15, 0.0, 0.66), 50),
    'chase':      ((-8.0, 0.0, 3.1), (0.0, 0.0, 0.52), 46),
    'front_34':   ((6.2, 3.8, 2.35), (0.0, 0.0, 0.60), 50),
    'side':       ((0.0, 9.4, 1.30), (0.0, 0.0, 0.66), 58),
    'rear_direct':((-7.0, 0.0, 2.35), (0.0, 0.0, 0.64), 55),
}
only = []
if '--' in sys.argv:
    args = sys.argv[sys.argv.index('--') + 1:]
    for a in args:
        if a in VIEWS:
            only.append(a)

# save the blend with studio + wheels so it can be opened in Blender
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, 'racecar.blend'))

for name, (loc, target, lens) in VIEWS.items():
    if only and name not in only:
        continue
    cam_data.lens = lens
    cam.location = loc
    cam.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat('-Z', 'Y').to_euler()
    scene.render.filepath = os.path.join(OUT, name + '.png')
    bpy.ops.render.render(write_still=True)
    print('rendered', name)
