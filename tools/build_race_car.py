"""Race car and wheel for the Godot build (player and rivals), built in Blender.
usage: blender -b --factory-startup -P tools/build_race_car.py -> godot/assets/models/race_car.glb, race_wheel.glb

Frame here: +x forward, +y left, +z up, metres, ground at 0; the GLB is +x forward, +y up. Axles at x = 1.28 / -1.22,
wheels (radius 0.31) are their own model with the axle along +x, outward. Openings are cut out of a solid painted
shell, so paint runs all the way round them. Normals are smooth over curved panels and sharp where faces meet at
more than the crease angle given to write_glb(). The shape is a clean wedge after the 1974 Countach LP400. The vertex colour of the body is ambient shade: 1 in the open, lower in gaps.
The web version keeps its own older car, assets/car.glb (its script: git show f3be1d6:tools/build_countach.py).
"""
import bpy, bmesh, json, math, os, struct
import numpy as np
from mathutils import Vector

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'godot', 'assets', 'models')
ARCH_R = 0.350
PI = math.pi

bpy.ops.wm.read_factory_settings(use_empty=True)
MAT_ORDER = ['paint', 'glass', 'dark', 'ledF', 'ledR', 'chrome', 'amber', 'fog', 'cover', 'leather']
IDX = {k: i for i, k in enumerate(MAT_ORDER)}
MAT = {n: bpy.data.materials.new(n) for n in MAT_ORDER}

# ---------------------------------------------------------------- shell section machinery
# lower body, station: x, bottom z, floor edge, sill line, waist, shoulder, deck edge, deck centre z
ST = [
    (-2.10, 0.42, (0.74, 0.42), (0.80, 0.47), (0.845, 0.56), (0.855, 0.715), (0.47, 0.752), 0.755),
    (-1.95, 0.34, (0.80, 0.34), (0.875, 0.41), (0.920, 0.55), (0.910, 0.745), (0.48, 0.785), 0.788),
    (-1.62, 0.24, (0.84, 0.24), (0.925, 0.33), (0.965, 0.54), (0.935, 0.775), (0.49, 0.800), 0.800),
    (-1.22, 0.17, (0.86, 0.17), (0.935, 0.31), (0.975, 0.54), (0.935, 0.785), (0.50, 0.800), 0.800),
    (-0.80, 0.16, (0.86, 0.16), (0.930, 0.31), (0.965, 0.54), (0.920, 0.775), (0.50, 0.780), 0.780),
    (-0.30, 0.16, (0.86, 0.16), (0.930, 0.31), (0.955, 0.53), (0.900, 0.760), (0.50, 0.760), 0.760),
    (0.30, 0.16, (0.86, 0.16), (0.925, 0.31), (0.950, 0.52), (0.888, 0.754), (0.50, 0.755), 0.755),
    (0.70, 0.16, (0.86, 0.16), (0.925, 0.31), (0.952, 0.51), (0.890, 0.754), (0.50, 0.750), 0.750),
    (1.00, 0.165, (0.86, 0.165), (0.930, 0.31), (0.955, 0.50), (0.885, 0.758), (0.55, 0.735), 0.733),
    (1.28, 0.17, (0.86, 0.17), (0.930, 0.30), (0.955, 0.48), (0.868, 0.735), (0.50, 0.678), 0.676),
    (1.50, 0.175, (0.855, 0.175), (0.920, 0.29), (0.945, 0.46), (0.858, 0.668), (0.485, 0.612), 0.609),
    (1.75, 0.18, (0.84, 0.18), (0.905, 0.28), (0.925, 0.42), (0.848, 0.570), (0.470, 0.530), 0.527),
    (2.00, 0.20, (0.81, 0.20), (0.875, 0.28), (0.890, 0.37), (0.832, 0.462), (0.455, 0.440), 0.437),
    (2.13, 0.23, (0.79, 0.23), (0.850, 0.28), (0.860, 0.34), (0.815, 0.400), (0.445, 0.388), 0.386),
]
SUB = 6
ROUND = {2: 0.45, 3: 0.07}

def pchip(xs, ys, x):
    h = [q - p for p, q in zip(xs, xs[1:])]
    d = [(q - p) / k for p, q, k in zip(ys, ys[1:], h)]
    m = [d[0]] + [0 if p * q <= 0 else 2 * p * q / (p + q) for p, q in zip(d, d[1:])] + [d[-1]]
    i = max(k for k in range(len(h)) if xs[k] <= x or k == 0)
    t = (x - xs[i]) / h[i]
    return (1 + 2 * t) * (1 - t) ** 2 * ys[i] + t * (1 - t) ** 2 * h[i] * m[i] + t * t * (3 - 2 * t) * ys[i + 1] + t * t * (t - 1) * h[i] * m[i + 1]

XS = [s[0] for s in ST]

def half(x):
    """section of the lower body at x: points (y, z) from the floor to the deck, and which edge each belongs to"""
    at = lambda f: pchip(XS, [f(s) for s in ST], x)
    P = [(0, at(lambda s: s[1]))] + [(at(lambda s: s[k][0]), at(lambda s: s[k][1])) for k in range(2, 7)] + [(0, at(lambda s: s[7]))]
    pts, strip = [P[0]], [0]
    for k in range(1, 6):
        r, c = ROUND.get(k - 1), Vector(P[k])
        if r:
            u, w = c.lerp(Vector(P[k - 1]), r), c.lerp(Vector(P[k + 1]), r)
            for t in (0, 0.25, 0.5, 0.75):
                pts.append(tuple((1 - t) ** 2 * u + 2 * t * (1 - t) * c + t * t * w)); strip.append('r')
            pts.append(tuple(w)); strip.append(k)
        else:
            pts.append(tuple(c)); strip.append(k)
    pts.append(P[6])
    return pts, strip

def new_obj(name, bm, closed=True):
    me = bpy.data.meshes.new(name)
    for m in MAT_ORDER:
        me.materials.append(MAT[m])
    if closed and bm.faces:
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me); bm.free()
    ob = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(ob)
    return ob

def loft(*rings):
    cb = bmesh.new()
    vs = [[cb.verts.new(p) for p in r] for r in rings]
    cb.faces.new(vs[0]); cb.faces.new(vs[-1][::-1])
    for a, b in zip(vs, vs[1:]):
        for k in range(len(a)):
            cb.faces.new((a[k], a[(k + 1) % len(a)], b[(k + 1) % len(a)], b[k]))
    return cb

def both(half_ring):
    """ring of a symmetric section from its +y half, whose first and last points lie on y = 0"""
    return half_ring + [(x, -y, z) for x, y, z in half_ring[-2:0:-1]]

def boolean(ob, cb, kind):
    tool = new_obj('tool', cb)
    mod = ob.modifiers.new('tool', 'BOOLEAN'); mod.operation = kind; mod.solver = 'EXACT'; mod.object = tool
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.modifier_apply(modifier=mod.name)
    bpy.data.objects.remove(tool)

def carve(cb, ob=None, mat='dark'):
    """cut a closed shape out of the shell or another solid; the walls of the opening are `mat`"""
    for f in cb.faces:
        f.material_index = IDX[mat]
    bmesh.ops.triangulate(cb, faces=cb.faces)
    boolean(ob or shell, cb, 'DIFFERENCE')

# ---------------------------------------------------------------- shell: lower body + cabin with its sails, one solid
xs = [XS[i] + (XS[i + 1] - XS[i]) * j / SUB for i in range(len(ST) - 1) for j in range(SUB)] + [XS[-1]]
bm = loft(*[both([(x, y, z) for y, z in half(x)[0]]) for x in xs])
bm.normal_update()
for f in bm.faces:  # the floor is black
    if abs(f.normal.z) > 0.9 and f.calc_center_median().z < 0.45 and abs(f.normal.x) < 0.5 and f.calc_center_median().x < 2.12 and all(v.co.z < half(v.co.x)[0][1][1] + 1e-4 for v in f.verts):
        f.material_index = IDX['dark']
bmesh.ops.triangulate(bm, faces=bm.faces)
shell = new_obj('shell', bm)

# cabin, station: x, belt, top of the side glass, edge of windscreen / roof / sail, centre z. Straight in between:
# the windscreen, side glass and sails are flat panels
CAB = [
    (1.220, (0.460, 0.690), (0.455, 0.692), (0.450, 0.694), 0.698),
    (1.050, (0.800, 0.742), (0.795, 0.748), (0.785, 0.752), 0.768),
    (0.330, (0.876, 0.751), (0.560, 1.000), (0.475, 1.046), 1.062),
    (0.000, (0.880, 0.753), (0.566, 1.008), (0.485, 1.062), 1.078),
    (-0.300, (0.888, 0.757), (0.566, 1.008), (0.490, 1.064), 1.078),
    (-0.620, (0.900, 0.766), (0.562, 0.998), (0.490, 1.052), 1.062),
    (-1.100, (0.915, 0.778), (0.590, 0.882), (0.490, 0.976), 0.984),
    (-1.500, (0.922, 0.776), (0.600, 0.836), (0.485, 0.896), 0.902),
    (-2.060, (0.845, 0.715), (0.680, 0.733), (0.470, 0.757), 0.759),
]
def cab(x):
    """belt, side top, edge as (y, z) and the centre height at x"""
    i = max(k for k in range(len(CAB) - 1) if CAB[k][0] >= x or k == 0)
    a, b = CAB[i], CAB[i + 1]
    t = (x - a[0]) / (b[0] - a[0])
    return [Vector(a[k]).lerp(Vector(b[k]), t) for k in (1, 2, 3)] + [a[4] + (b[4] - a[4]) * t]

def cab_top(x, y):
    """height of the cabin and sails at (x, y)"""
    belt, side, edge, c = cab(x)
    y = abs(y)
    if y <= edge[0]:
        return c - (c - edge[1]) * (y / edge[0]) ** 2
    a, b = (edge, side) if y <= side[0] else (side, belt)
    return a[1] + (b[1] - a[1]) * (y - a[0]) / (b[0] - a[0])

def cab_side(x, t, s=1, out=0.0):
    """point on the side glass: t from the belt up to the roof rail"""
    belt, side, _, _ = cab(x)
    p = belt.lerp(side, t)
    n = Vector((0, side[1] - belt[1], belt[0] - side[0])).normalized() * out
    return Vector((x, s * (p[0] + n.y), p[1] + n.z))

def cab_ring(x, belt_in=0.0, top_in=0.0, low=0.60):
    belt, side, edge, c = cab(x)
    b, sd, e = Vector(belt) - Vector((belt_in, 0)), Vector(side) - Vector((top_in, top_in)), Vector(edge) - Vector((top_in * 0.8, top_in))
    up = [b.lerp(sd, t) for t in (0, 0.25, 0.5, 0.75, 1)]
    roof = [(e[0] * f, c - top_in - (c - top_in - e[1]) * f * f) for f in (1, 0.75, 0.5, 0.25, 0)]
    return both([(x, 0, low), (x, b[0], low)] + [(x, p[0], p[1]) for p in up] + [(x, y, z) for y, z in roof])

def cab_xs(a, b, step=0.07):
    k = [a] + [c[0] for c in CAB if min(a, b) < c[0] < max(a, b)] + [b]
    return [p + (q - p) * j / n for p, q in zip(k, k[1:]) for n in [max(1, round(abs(q - p) / step))] for j in range(n)] + [b]

boolean(shell, loft(*[cab_ring(x) for x in cab_xs(1.22, -2.06)]), 'UNION')

# ---------------------------------------------------------------- openings
FRONT_AX, REAR_AX = 1.28, -1.22

def slot(x, y0, y1, z0, z1, r):
    """rounded rectangle across the car at x"""
    out = []
    for cy, cz, a0 in ((y1 - r, z1 - r, 0), (y0 + r, z1 - r, 90), (y0 + r, z0 + r, 180), (y1 - r, z0 + r, 270)):
        for k in range(5):
            a = math.radians(a0 + 22.5 * k); out.append((x, cy + r * math.cos(a), cz + r * math.sin(a)))
    return out

def through(poly, y0, y1, s):
    """prism across the car from an outline (x, z)"""
    return loft([(x, s * y0, z) for x, z in poly], [(x, s * y1, z) for x, z in poly])

# wheel arches: round in front, at the rear cut back towards the sill like the original
FRONT_ARCH = [(FRONT_AX + ARCH_R * math.cos(a), 0.31 + ARCH_R * math.sin(a)) for a in np.linspace(-0.6, PI + 0.6, 40)]
c0 = [(-0.700, 0.05), (-0.735, 0.20), (-0.790, 0.36), (-0.870, 0.49), (-0.975, 0.590), (-1.090, 0.640), (-1.220, 0.655), (-1.350, 0.640), (-1.460, 0.585), (-1.540, 0.500), (-1.585, 0.390), (-1.600, 0.250), (-1.600, 0.05)]
REAR_ARCH = [c0[0]] + [tuple(sum(w * np.array(c0[i + j]) for j, w in zip((-1, 0, 1), ((1 - t) ** 2 / 2, 0.5 + t * (1 - t), t * t / 2)))) for i in range(1, len(c0) - 1) for t in (0, 0.33, 0.67)] + [c0[-1]]
for s in (1, -1):
    carve(through(FRONT_ARCH, 0.54, 1.3, s))
    carve(through(REAR_ARCH, 0.60, 1.3, s))

# cabin: hollow, with the windows cut through to it
carve(loft(*[cab_ring(x, 0.06, 0.034, 0.36) for x in cab_xs(0.86, -0.58)]))
def screen(x, f, out=0.0):
    """point on the windscreen, f = -1..1 of its width"""
    _, _, e, c = cab(x)
    return Vector((x + 0.38 * out, f * e[0], c - (c - e[1]) * f * f + 0.925 * out))
SCREEN = [(1.196, 0.94), (1.120, 0.945), (1.055, 0.95), (0.80, 0.945), (0.58, 0.94), (0.372, 0.93)]
ring = [(x, f) for x, f in SCREEN] + [(0.372, 0.45), (0.372, -0.45)] + [(x, -f) for x, f in SCREEN[::-1]] + [(1.196, -0.45), (1.196, 0.45)]
carve(loft([screen(x, f, -0.075) for x, f in ring], [screen(x, f, 0.05) for x, f in ring]))
DOOR = [(0.935, 0.16), (0.50, 0.10), (-0.20, 0.09), (-0.20, 0.93), (0.345, 0.93), (0.935, 0.62)]
QUARTER = [(-0.275, 0.09), (-0.585, 0.09), (-0.585, 0.55), (-0.275, 0.90)]
for s in (1, -1):
    for w in (DOOR, QUARTER):
        carve(loft([cab_side(x, t, s, -0.09) for x, t in w], [cab_side(x, t, s, 0.05) for x, t in w]))

# engine bay between the sails: their black inner faces are the walls of this cut
BAY = [(-0.660, 0.335, 0.842), (-1.30, 0.395, 0.815), (-1.72, 0.435, 0.798), (-2.045, 0.458, 0.764)]
carve(loft(*[[(x, -w, z), (x, w, z), (x, w + 0.012, 1.3), (x, -w - 0.012, 1.3)] for x, w, z in BAY]))
carve(loft(slot(-0.76, -0.275, 0.275, 0.875, 1.005, 0.012), slot(-0.50, -0.275, 0.275, 0.875, 1.005, 0.012)))
# periscope groove in the roof
GROOVE = [(0.20, 0.070, 0.001), (0.05, 0.082, 0.014), (-0.64, 0.135, 0.024)]
carve(loft(*[[(x, -w, cab(x)[3] - d), (x, w, cab(x)[3] - d), (x, w + 0.012, 1.3), (x, -w - 0.012, 1.3)] for x, w, d in GROOVE]), mat='paint')

# slatted vents on the rear shoulders
VENT = [(-1.27, 0.630), (-1.33, 0.860), (-1.70, 0.850), (-1.64, 0.600)]
for s in (1, -1):
    carve(loft([(x, s * y, cab_top(x, y) - 0.045) for x, y in VENT], [(x, s * y, cab_top(x, y) + 0.1) for x, y in VENT]))

# side intake: a long dart, deeper towards the back
INTAKE = [(0.120, 0.603), (0.115, 0.582), (-0.12, 0.556), (-0.405, 0.480), (-0.435, 0.490), (-0.435, 0.682), (-0.290, 0.678), (-0.140, 0.630)]
for s in (1, -1):
    carve(loft([(x, s * (0.925 if x > 0 else 0.900 if x > -0.2 else 0.855), z) for x, z in INTAKE], [(x, s * 1.2, z) for x, z in INTAKE]))

def top_z(x, y):
    """height of the nose"""
    p = half(x)[0][::-1]
    for (y0, z0), (y1, z1) in zip(p, p[1:]):
        if y1 >= abs(y) > y0 or y0 == abs(y):
            return z0 + (z1 - z0) * (abs(y) - y0) / max(y1 - y0, 1e-9)
    return p[-1][1]

def on_top(x, y, up=0.0):
    return Vector((x, y, top_z(x, y) + up))

# lamps lie in the front slope of the fenders, under flush clear covers
LAMP = [(1.865, 0.500), (1.865, 0.818), (2.045, 0.796), (2.045, 0.482)]
def lamp_at(u, v, side, up):
    """u: 0 back .. 1 front, v: 0 inner .. 1 outer edge of the cover"""
    (x0, a0), (_, b0), (x1, b1), (_, a1) = LAMP
    return on_top(x0 + (x1 - x0) * u, side * ((a0 + (b0 - a0) * v) * (1 - u) + (a1 + (b1 - a1) * v) * u), up)
for s in (1, -1):
    ring = lambda up: [lamp_at(u, v, s, up) for u, v in ((0, 0), (0, 1), (1, 1), (1, 0))]
    carve(loft(ring(-0.055), ring(0.08)))

# tail: a black six-sided housing for the lamps on each side, a recess for plate and exhausts
HOUSING = [(0.832, 0.692), (0.525, 0.738), (0.448, 0.712), (0.448, 0.556), (0.525, 0.508), (0.826, 0.574)]
for s in (1, -1):
    carve(loft([(-2.066, s * y, z) for y, z in HOUSING], [(-2.20, s * y, z) for y, z in HOUSING]))
carve(loft([(-2.03, y, z) for y, z in ((-0.56, 0.1), (0.56, 0.1), (0.475, 0.478), (-0.475, 0.478))], [(-2.20, y, z) for y, z in ((-0.56, 0.1), (0.56, 0.1), (0.475, 0.478), (-0.475, 0.478))]))

# slim black bumper, seen from above x(y)
BUMPER = [(1.99, 0.906), (2.09, 0.892), (2.155, 0.860), (2.192, 0.50), (2.202, 0.20)]
def ring_of(z, back=0.0):
    r = [(x - back, y, z) for x, y in BUMPER]
    return r + [(x, -y, z) for x, y, z in r[::-1]]
def front_x(y):
    return np.interp(abs(y), [b for _, b in BUMPER[:1:-1]], [a for a, _ in BUMPER[:1:-1]])
bm = loft(ring_of(0.268, 0.012), ring_of(0.276), ring_of(0.362), ring_of(0.374, 0.014))
for f in bm.faces:
    f.material_index = IDX['dark']
bumper = new_obj('bumper', bm)
RIBS, FOG = (0.525, 0.800), (0.345, 0.485)
for a, b in (RIBS, (-RIBS[1], -RIBS[0])):
    carve(loft(slot(2.138, a, b, 0.290, 0.350, 0.004), slot(2.40, a, b, 0.290, 0.350, 0.004)), bumper)
for a, b in (FOG, (-FOG[1], -FOG[0])):
    carve(loft(slot(2.155, a, b, 0.280, 0.360, 0.004), slot(2.40, a, b, 0.280, 0.360, 0.004)), bumper)

# air boxes behind the windows, open to the front
boxes = []
for s in (1, -1):
    R = [(-0.635, [(0.585, 0.78), (0.908, 0.76), (0.882, 0.975), (0.612, 1.012)]), (-0.980, [(0.62, 0.78), (0.908, 0.76), (0.890, 0.922), (0.655, 0.978)]), (-1.135, [(0.64, 0.78), (0.905, 0.76), (0.896, 0.800), (0.685, 0.880)])]
    ob = new_obj('box', loft(*[[(x + (0.045 if z < 0.9 and x > -0.7 else 0), s * y, z) for y, z in q] for x, q in R]))
    carve(loft([(-0.76, s * y, z) for y, z in ((0.630, 0.80), (0.885, 0.785), (0.862, 0.948), (0.645, 0.985))], [(-0.50, s * y, z) for y, z in ((0.605, 0.80), (0.892, 0.782), (0.870, 0.961), (0.624, 0.996))]), ob)
    boxes.append(ob)

from mathutils.bvhtree import BVHTree
tree = BVHTree.FromPolygons([v.co for v in shell.data.vertices], [p.vertices for p in shell.data.polygons])
for ax in (FRONT_AX, REAR_AX):
    for s in (1, -1):
        for a in range(10, 180, 10):
            hit = tree.ray_cast(Vector((ax + 0.325 * math.cos(math.radians(a)), s * 1.3, 0.31 + 0.325 * math.sin(math.radians(a)))), Vector((0, -s, 0)))[0]
            assert hit is None or abs(hit.y) < 0.80, f'paint covers the wheel arch at x={ax} side={s} angle={a}: {hit}'

def side_y(x, z):
    p, c = half(x)
    p = p[:c.index(4) + 1]
    for (y0, z0), (y1, z1) in zip(p[1:], p[2:]):
        if min(z0, z1) <= z <= max(z0, z1) and z0 != z1:
            return y0 + (y1 - y0) * (z - z0) / (z1 - z0)
    return p[-1][0]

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

def cylinder(p0, p1, r0, r1, mat, seg=18, caps=True):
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

# ---------------------------------------------------------------- glass, set a little into its openings
def pane(grid, inward, mat='glass'):
    """one-sided sheet facing away from `inward`: edges or a second layer would show through"""
    grid = [[vco(*p) for p in row] for row in grid]
    for a, b in zip(grid, grid[1:]):
        for k in range(len(a) - 1):
            q = [a[k], a[k + 1], b[k + 1], b[k]]
            n = (q[1].co - q[0].co).cross(q[3].co - q[0].co)
            sheets.append(tuple(Vector(v.co) for v in (q if n.dot(Vector(inward)) < 0 else q[::-1])) + (mat,))
    for v in [v for row in grid for v in row]:
        trim.verts.remove(v)
sheets = []
fs = (-1, -0.75, -0.5, -0.25, 0, 0.25, 0.5, 0.75, 1)
pane([[screen(x, f * (w + 0.01), -0.010) for f in fs] for x, w in SCREEN], (-0.0015, 0, -0.0035))
for s in (1, -1):
    low = [(x, np.interp(-x, [-0.935, -0.50, 0.20], [0.16, 0.10, 0.09]) - 0.03) for x in (0.935, 0.72, 0.50, 0.345, 0.16, -0.02, -0.20)]
    up = [(x, np.interp(-x, [-0.935, -0.345], [0.62, 0.93]) + 0.03) for x, _ in low]
    # the front edge of the glass follows the pillar
    pane([[cab_side(x, a + (b - a) * k / 3, s, -0.010) for k in range(4)] for (x, a), (_, b) in zip(low, up)], (0, -0.003 * s, -0.003))
    pane([[cab_side(x, 0.07 + (b - 0.07) * k / 2, s, -0.010) for k in range(3)] for x, b in ((-0.272, 0.93), (-0.43, 0.75), (-0.588, 0.58))], (0, -0.003 * s, -0.003))
    # black frames: the split of the door glass and its opening rail
    bar(cab_side(0.37, 0.95, s, 0.0), cab_side(0.66, 0.10, s, 0.0), 0.022, 0.014, 'dark')
    bar(cab_side(0.455, 0.66, s, -0.004), cab_side(-0.20, 0.66, s, -0.004), 0.016, 0.010, 'dark')
pane([[(-0.645, -0.28, 0.87), (-0.645, 0.28, 0.87)], [(-0.645, -0.28, 1.01), (-0.645, 0.28, 1.01)]], (1, 0, 0))
# one pair of wipers, parked across the bottom of the windscreen
bar(screen(1.17, 0.30, 0.006), screen(1.03, -0.60, 0.010), 0.014, 0.008, 'dark')
bar(screen(1.17, 0.36, 0.006), screen(0.98, -0.16, 0.012), 0.010, 0.008, 'dark')

# ---------------------------------------------------------------- interior
frustum(0.60, 0.90, -0.72, 0.72, 0.42, 0.735, -0.70, 0.70, 0.42, 0.70, 'dark')  # dashboard
box(-0.50, 0.62, -0.13, 0.13, 0.36, 0.50, 'leather')  # tunnel
for s in (1, -1):
    c = s * 0.38
    frustum(-0.32, 0.20, c - 0.21, c + 0.21, 0.37, 0.475, c - 0.20, c + 0.20, 0.37, 0.52, 'leather')
    prism_y([(-0.26, 0.45), (-0.34, 0.43), (-0.53, 0.90), (-0.47, 0.93), (-0.40, 0.90)], c - 0.20, c + 0.20, 'leather')
hub, u, v = Vector((0.45, 0.38, 0.715)), Vector((0, 1, 0)), Vector((0.42, 0, 0.908))
rim = [hub + (u * math.cos(a) + v * math.sin(a)) * 0.165 for a in np.linspace(0, math.tau, 21)]
for a, b in zip(rim, rim[1:]):
    bar(a, b, 0.022, 0.022, 'dark')
for a in (0, math.tau / 3, math.tau * 2 / 3):
    bar(hub, hub + (u * math.cos(a + PI / 2) + v * math.sin(a + PI / 2)) * 0.16, 0.024, 0.010, 'chrome')
cylinder(hub, hub + Vector((0.20, 0, -0.09)), 0.024, 0.030, 'dark')

# ---------------------------------------------------------------- shut lines
def side_line(pts, n=12, w=0.006):
    for s in (1, -1):
        for (xa, za), (xb, zb) in zip(pts, pts[1:]):
            q = [(xa + (xb - xa) * k / n, za + (zb - za) * k / n) for k in range(n + 1)]
            q = [Vector((x, s * (side_y(x, z) + 0.0008), z)) for x, z in q]
            for a, b in zip(q, q[1:]):
                bar(a, b, 0.005, w, 'dark')
side_line([(1.05, 0.745), (0.90, 0.56), (0.79, 0.312)])           # front edge of the door
side_line([(0.82, 0.312), (-0.755, 0.312)], 24)                   # sill line
side_line([(-0.18, 0.752), (-0.145, 0.632)], 4)                   # rear edge of the door, broken by the intake
side_line([(-0.105, 0.556), (0.055, 0.312)], 6)

def seam(a, b, n=14, w=0.006):
    pts = [on_top(a[0] + (b[0] - a[0]) * k / n, a[1] + (b[1] - a[1]) * k / n, 0.0012) for k in range(n + 1)]
    for p, q in zip(pts, pts[1:]):
        bar(p, q, w, 0.004, 'dark')
for s in (1, -1):  # bonnet lid and the panel behind each lamp
    seam((1.215, s * 0.440), (2.105, s * 0.446))
    for a, b in (((1.66, 0.500), (1.66, 0.842)), ((1.66, 0.500), (1.845, 0.494)), ((1.66, 0.842), (1.845, 0.824)), ((1.845, 0.494), (1.845, 0.824))):
        seam((a[0], s * a[1]), (b[0], s * b[1]), 6)
cylinder(on_top(2.00, 0, -0.002), on_top(2.00, 0, 0.004), 0.020, 0.018, 'dark', 20)  # plain badge
for s in (1, -1):  # square marker ahead of the front wheel
    y = side_y(1.79, 0.41)
    box(1.775, 1.805, min(s * (y - 0.01), s * (y + 0.005)), max(s * (y - 0.01), s * (y + 0.005)), 0.397, 0.425, 'amber')

# ---------------------------------------------------------------- engine bay, rear shoulders
def bay(x):
    k = [b[0] for b in BAY][::-1]
    return np.interp(x, k, [b[1] for b in BAY][::-1]), np.interp(x, k, [b[2] for b in BAY][::-1])
for x in (-0.80, -0.925, -1.05, -1.175):  # painted louvres over the engine
    (w0, z0), (w1, z1) = bay(x), bay(x - 0.085)
    a = [(x, -w0, z0 + 0.034), (x, w0, z0 + 0.034), (x - 0.085, w1, z1 + 0.016), (x - 0.085, -w1, z1 + 0.016)]
    slab(a, (0, 0, -0.010), 'paint')
rows = [-1.29, -1.50, -1.72, -1.90, -2.045]
for xa, xb in zip(rows, rows[1:]):  # luggage lid
    for k in range(4):
        f0, f1 = -1 + k / 2, -1 + (k + 1) / 2
        (w0, z0), (w1, z1) = bay(xa), bay(xb)
        up = lambda x: 0.016 if x > -1.95 else 0.004
        slab([(xa, f0 * w0, z0 + up(xa)), (xa, f1 * w0, z0 + up(xa)), (xb, f1 * w1, z1 + up(xb)), (xb, f0 * w1, z1 + up(xb))], (0, 0, -0.012), 'paint')
for s in (1, -1):
    for k in range(7):  # slats in the shoulder vents
        t = (k + 0.5) / 7
        a, b = Vector(VENT[0]).lerp(Vector(VENT[3]), t), Vector(VENT[1]).lerp(Vector(VENT[2]), t)
        bar((a[0], s * a[1], cab_top(a[0], a[1]) - 0.010), (b[0], s * b[1], cab_top(b[0], b[1]) - 0.010), 0.022, 0.006, 'dark')
    for k in range(5):  # slats in the air boxes
        z = 0.815 + 0.032 * k
        bar((-0.655 - 0.004 * k, s * 0.622, z + 0.004), (-0.655 - 0.004 * k, s * (0.885 - 0.0075 * k), z - 0.010), 0.030, 0.006, 'dark')
    for k in range(4):  # blades in the side intake
        x = -0.255 - 0.045 * k
        box(x - 0.004, x + 0.004, min(s * 0.86, s * 0.925), max(s * 0.86, s * 0.925), 0.50 + 0.012 * (3 - k), 0.672, 'dark')

# ---------------------------------------------------------------- tail
for s in (1, -1):
    for k, lens in enumerate(('chrome', 'ledR', 'amber')):  # centres are known to tail_lamp.gdshader
        c = s * (0.515 + 0.125 * k)
        frustum(-2.092, -2.05, c - 0.050, c + 0.050, 0.595, 0.675, c - 0.055, c + 0.055, 0.590, 0.680, lens)
box(-2.103, -2.095, -0.43, 0.43, 0.528, 0.534, 'dark')  # edge of the lid
box(-2.055, -1.99, -0.50, 0.50, 0.300, 0.480, 'dark')
box(-2.085, -2.05, -0.27, 0.27, 0.322, 0.470, 'dark')  # number plate, digits drawn by car_paint.gdshader
frustum(-2.00, -1.66, -0.53, 0.53, 0.250, 0.360, -0.53, 0.53, 0.235, 0.33, 'dark')  # silencer

# ---------------------------------------------------------------- front
for s in (1, -1):
    for y in np.linspace(RIBS[0] + 0.012, RIBS[1] - 0.012, 11):
        box(2.130, front_x(y) - 0.003, s * y - 0.0065, s * y + 0.0065, 0.290, 0.350, 'dark')
    y0, y1 = sorted((s * (FOG[0] + 0.005), s * (FOG[1] - 0.005)))
    frustum(2.158, 2.190, y0, y1, 0.284, 0.356, y0 + 0.006, y1 - 0.006, 0.289, 0.351, 'fog')
    # under the lamp covers: indicator and two LED projectors over a light blade
    def under(u, v, deep):
        return lamp_at(u, v, s, -deep)
    slab([under(0.22, 0.10, 0.032), under(0.22, 0.38, 0.032), under(0.74, 0.38, 0.032), under(0.74, 0.10, 0.032)], (0, 0, -0.016), 'amber')
    for v in (0.55, 0.81):
        c, d = under(0.44, v, 0.050), Vector((0.45, 0.0, 0.89))
        cylinder(c, c + d * 0.022, 0.033, 0.036, 'chrome', 24)
        cylinder(c + d * 0.022, c + d * 0.0225, 0.031, 0.031, 'dark', 24)
        cylinder(c + d * 0.0225, c + d * 0.031, 0.019, 0.012, 'ledF', 20)
    slab([under(0.84, 0.10, 0.030), under(0.84, 0.95, 0.030), under(0.93, 0.95, 0.030), under(0.93, 0.10, 0.030)], (0, 0, -0.012), 'ledF')
    pane([[lamp_at(0.012 + 0.976 * i / 4, 0.012 + 0.976 * j / 4, s, -0.003) for j in range(5)] for i in range(5)], (0, 0, -0.003), 'cover')

# ---------------------------------------------------------------- triangles, normals, files
def crease_normals(tris, crease):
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
    lim = np.cos(np.radians(crease))
    for a, b in zip(starts[:-1], starts[1:]):
        c = order[a:b]
        f = c // 3
        near = (unit[f] @ unit[f].T) >= lim
        out[c] = near @ fn[f]
    ln = np.linalg.norm(out, axis=1, keepdims=True)
    return np.where(ln > 1e-12, out / np.maximum(ln, 1e-12), np.repeat(unit, 3, axis=0)).reshape(-1, 3, 3)


def write_glb(path, name, parts, crease, shade=None):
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
        v = np.concatenate([tris, crease_normals(tris, crease)], axis=2).reshape(-1, 6)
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
    """exhaust tips; their positions are known to add_flames()"""
    out = {k: [] for k in MAT_ORDER}
    for s in (1, -1):
        for z in (.365, .475):
            out['chrome'].append(turned([(1.92, .046), (2.130, .046), (2.150, .0485), (2.158, .0475), (2.159, .044), (2.150, .0405), (2.04, .039)], 26, .272, s * z))
            out['dark'].append(turned([(2.04, .0395), (2.04, .0)], 20, .272, s * z))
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
    """tyre, silver rim: deep lip, a ring of narrow vents round a flat centre with five big nuts, brake disc"""
    R, W = 0.31, 0.115
    tyre = lathe([(-W, .205), (-W - .004, .245), (-W + .004, .285), (-W + .020, .304), (-W + .034, R), (-.052, R), (-.049, .302), (-.041, .302),
                  (-.038, R), (-.004, R), (-.001, .302), (.007, .302), (.010, R), (.038, R), (.041, .302), (.049, .302), (.052, R),
                  (W - .034, R), (W - .020, .304), (W - .004, .285), (W + .004, .245), (W, .205)], 40)
    rim = [lathe([(-W, .214), (-W + .012, .200), (.030, .190), (.050, .172), (.056, .166), (.052, .160), (.040, .160)], 40),
           lathe([(.056, .166), (.060, .176), (.064, .190), (.098, .203), (.114, .210), (.121, .218), (.120, .225), (.108, .227)], 40),
           lathe([(.036, .128), (.060, .128), (.066, .122), (.066, .094), (.060, .088), (.060, .0)], 40),
           lathe([(.060, .040), (.078, .036), (.084, .026), (.084, .0)], 20)]
    spoke = np.array([(x, r, z) for r, h in ((.126, .0065), (.163, .0085)) for x, z in ((.036, -h), (.036, h), (.058, h), (.058, -h))])
    quads = ((0, 1, 2, 3), (7, 6, 5, 4), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0))
    spoke = np.array([spoke[[q[a], q[b], q[c]]] for q in quads for a, b, c in ((0, 2, 1), (0, 3, 2))])
    nut = lathe([(.058, .0135), (.080, .0130), (.084, .009), (.084, .0)], 6)
    for n, part, r, a0 in ((20, spoke, 0, 0), (5, nut, .065, .3)):
        for k in range(n):
            a = math.tau * k / n + a0
            c, sn = math.cos(a), math.sin(a)
            q = part + np.array([0, r, 0])
            rim.append(np.stack([q[..., 0], q[..., 1] * c - q[..., 2] * sn, q[..., 1] * sn + q[..., 2] * c], 2))
    return [('tyre', tyre), ('rim', np.concatenate(rim)), ('dark', lathe([(-.03, .190), (-.03, .0)], 24)), ('disc', lathe([(.000, .150), (.018, .150), (.018, .060)], 28))]


trim_ob = new_obj('trim', trim)
bm = bmesh.new()  # glass keeps its own winding
for *q, mat in sheets:
    bm.faces.new([bm.verts.new(p) for p in q]).material_index = IDX[mat]
glass = new_obj('glass', bm, closed=False)
for ob in (shell, bumper):  # crashes bend the body by its vertices: no long edges on flat panels
    bm = bmesh.new(); bm.from_mesh(ob.data)
    for _ in range(3):
        bmesh.ops.triangulate(bm, faces=bm.faces)
        bmesh.ops.subdivide_edges(bm, edges=[e for e in bm.edges if e.calc_length() > 0.20 and (ob is bumper or any(f.material_index == IDX['paint'] for f in e.link_faces))], cuts=1)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.to_mesh(ob.data); bm.free()
parts = round_parts()
for ob in (shell, trim_ob, glass, bumper, *boxes):
    for m, t in game_tris(ob).items():
        parts[m].append(t)
parts = [(m, np.concatenate(t)) for m, t in parts.items() if t]
every = np.concatenate([t.reshape(-1, 3) for _, t in parts])
print('CAR', sum(len(t) for _, t in parts), 'triangles, from', every.min(0).round(3), 'to', every.max(0).round(3))
assert np.abs(every[:, 0]).max() <= 2.35 and np.abs(every[:, 2]).max() <= 1.045, 'larger than the collision box'
write_glb(os.path.join(OUT, 'race_car.glb'), 'race_car', parts, 24, ambient([p for p in parts if p[0] not in ('cover', 'glass')]))
w = wheel()
t = w[0][1]
n, c = np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0]), t.mean(1)
assert ((n[:, 1:] * c[:, 1:]).sum(1)[np.hypot(c[:, 1], c[:, 2]) > .305] > 0).all(), 'tread faces inwards'
print('WHEEL', sum(len(t) for _, t in w), 'triangles')
write_glb(os.path.join(OUT, 'race_wheel.glb'), 'race_wheel', w, 38)
