"""Hero car model. Writes assets/car.glb (then run `node build.mjs`).
usage: blender -b --factory-startup -P tools/build_car.py [-- preview_dir]
Frame: +x forward, +z up, metres, ground at z = 0. Wheels are not included: the game adds its own at
x = 1.42 / -1.40, y = +-0.91, radius 0.31. Keep the shell inside +-1.04 wide and +-2.34 long (collision box).
"""
import bpy, bmesh, math, os, sys
from mathutils import Vector

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MATS = {'paint': (0.55, 0.02, 0.04), 'glass': (0.03, 0.06, 0.12), 'dark': (0.02, 0.02, 0.025), 'ledF': (0.9, 0.95, 1), 'ledR': (1, 0.05, 0.03), 'chrome': (.7, .72, .75)}
IDX = {k: i for i, k in enumerate(MATS)}
bpy.ops.wm.read_factory_settings(use_empty=True)
for name, c in MATS.items():
    bpy.data.materials.new(name).diffuse_color = (*c, 1)

def make(name, bm, closed=None):
    me = bpy.data.meshes.new(name)
    for m in MATS: me.materials.append(bpy.data.materials[m])
    bm.normal_update()      # recalc_face_normals trusts cached normals, which are stale after moving vertices
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces if closed is None else closed)
    bm.to_mesh(me); bm.free()
    ob = bpy.data.objects.new(name, me); bpy.context.collection.objects.link(ob)
    return ob

# ---------------------------------------------------------------- shell
# per station: x, bottom z, then half-section points (y, z): floor edge, sill, waist crease, shoulder, deck edge; last = centre z
ST = [
    (-2.30, .36, (.78, .36), (.90, .42), (.93, .58), (.88, .76), (.70, .80), .80),
    (-2.10, .29, (.80, .29), (.95, .37), (.99, .57), (.94, .81), (.72, .85), .85),
    (-1.40, .19, (.86, .19), (.98, .30), (1.03, .56), (.97, .84), (.74, .875), .87),
    (-0.92, .17, (.86, .17), (.95, .27), (1.00, .54), (.93, .81), (.73, .86), .86),
    (-0.45, .17, (.84, .17), (.91, .26), (.94, .52), (.89, .78), (.72, .84), .84),
    (0.72, .17, (.84, .17), (.91, .26), (.94, .51), (.91, .76), (.68, .79), .79),
    (1.02, .17, (.84, .17), (.94, .27), (.99, .51), (.95, .76), (.64, .735), .75),
    (1.42, .18, (.84, .18), (.97, .29), (1.03, .52), (.96, .80), (.62, .695), .705),
    (1.88, .20, (.80, .20), (.93, .30), (.97, .47), (.88, .64), (.56, .56), .58),
    (2.16, .22, (.70, .22), (.83, .30), (.86, .41), (.76, .51), (.48, .465), .485),
    (2.32, .25, (.56, .25), (.67, .32), (.70, .38), (.62, .435), (.40, .415), .43),
]
SUB = 4     # slices between two stations
ROUND = {1: .22, 3: .24, 4: .30}   # rounded corners of the section: point -> how far along its edges the curve starts
def pchip(xs, ys, x):
    """smooth curve through the stations that never overshoots them"""
    h = [q - p for p, q in zip(xs, xs[1:])]; d = [(q - p) / k for p, q, k in zip(ys, ys[1:], h)]
    m = [d[0]] + [0 if p * q <= 0 else 2 * p * q / (p + q) for p, q in zip(d, d[1:])] + [d[-1]]
    i = max(k for k in range(len(h)) if xs[k] <= x or k == 0); t = (x - xs[i]) / h[i]
    return (1 + 2*t) * (1-t)**2 * ys[i] + t * (1-t)**2 * h[i] * m[i] + t*t * (3 - 2*t) * ys[i+1] + t*t * (t - 1) * h[i] * m[i+1]
XS = [s[0] for s in ST]
def half(x):
    """section points of the right half from floor centre to deck centre, and the strip each following edge belongs to"""
    at = lambda f: pchip(XS, [f(s) for s in ST], x)
    P = [(0, at(lambda s: s[1]))] + [(at(lambda s: s[k][0]), at(lambda s: s[k][1])) for k in range(2, 7)] + [(0, at(lambda s: s[7]))]
    pts, strip = [P[0]], [0]
    for k in range(1, 6):          # P[k] = point k - 1 of a station
        r = ROUND.get(k - 1); c = Vector(P[k])
        if r:
            u, w = c.lerp(Vector(P[k-1]), r), c.lerp(Vector(P[k+1]), r)
            for t in (0, 1/3, 2/3): pts.append(tuple((1-t)**2 * u + 2*t*(1-t) * c + t*t * w)); strip.append('r')
            pts.append(tuple(w)); strip.append(k)
        else: pts.append(tuple(c)); strip.append(k)
    pts.append(P[6])
    return pts, strip
bm = bmesh.new()
rings, spans = [], []
for i in range(len(ST) - 1):
    for j in range(SUB): rings.append(XS[i] + (XS[i+1] - XS[i]) * j / SUB); spans.append(i)
rings.append(XS[-1])
strip = half(0)[1]
rings = [[bm.verts.new((x, y, z)) for y, z in half(x)[0]] + [bm.verts.new((x, -y, z)) for y, z in half(x)[0][-2:0:-1]] for x in rings]
F = {}   # (station, strip) -> faces on both sides; strips: 0 floor, 1 sill, 2 lower side, 3 upper side, 4 shoulder, 5 deck, r = rounded edge
n = len(rings[0])
for j, i in enumerate(spans):
    for k in range(n):
        f = bm.faces.new((rings[j][k], rings[j][(k + 1) % n], rings[j + 1][(k + 1) % n], rings[j + 1][k]))
        c = strip[k] if k < len(strip) else strip[n - 1 - k]
        F.setdefault((i, c), []).append(f)
        if c == 0 or (c == 1 and 2 <= i <= 6): f.material_index = IDX['dark']
tail = bm.faces.new(rings[0]); nose = bm.faces.new(rings[-1])
bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

def recess(faces, thick, depth, mat='dark'):
    """inset the patch of faces on each side and push it in: an opening with a crisp paint lip"""
    for side in (1, -1):         # left and right on their own, so patches that meet in the middle stay two openings
        part = [f for f in faces if f.calc_center_median().y * side > 0] if len(faces) > 1 else faces * (side > 0)
        if not part: continue
        bm.normal_update()
        bmesh.ops.inset_region(bm, faces=part, thickness=thick, depth=0, use_even_offset=True)
        bm.normal_update()
        wall = bmesh.ops.inset_region(bm, faces=part, thickness=.002, depth=-depth, use_even_offset=True)['faces']
        for f in part + wall: f.material_index = IDX[mat]
    return faces
recess(F[3, 2] + F[3, 3], .03, .07)           # side intakes ahead of the rear wheels
recess(F[6, 5], .06, .03)                      # bonnet vents
recess(recess(F[9, 3], .008, .012), .010, .003, 'ledF')   # slim headlights in dark housings, in the nose corners
recess([tail], .05, .045)                      # tail panel
bmesh.ops.triangulate(bm, faces=bm.faces)      # flat faces only, so the arch cuts below are exact
assert all(e.is_manifold for e in bm.edges), 'shell must be watertight before cutting'
shell = make('shell', bm)

# wheel arches: cut with 40-sided drums whose faces stay dark
for ax in (1.42, -1.40):
    for s in (1, -1):
        cb = bmesh.new()
        bmesh.ops.create_cone(cb, cap_ends=True, segments=40, radius1=.375, radius2=.375, depth=.44)
        for v in cb.verts: v.co = Vector((ax + v.co.x, s * 1.0 + v.co.z, .31 + v.co.y))
        for f in cb.faces: f.material_index = IDX['dark']
        cut = make('cut', cb)
        mod = shell.modifiers.new('arch', 'BOOLEAN'); mod.operation = 'DIFFERENCE'; mod.solver = 'EXACT'; mod.object = cut
        bpy.context.view_layer.objects.active = shell
        bpy.ops.object.modifier_apply(modifier=mod.name)
        bpy.data.objects.remove(cut)
from mathutils.bvhtree import BVHTree
tree = BVHTree.FromPolygons([v.co for v in shell.data.vertices], [p.vertices for p in shell.data.polygons])
for ax in (1.42, -1.40):                       # every arch must be open: rays from outside reach the inner wall
    for s in (1, -1):
        for a in range(10, 180, 10):
            hit = tree.ray_cast(Vector((ax + .35 * math.cos(math.radians(a)), s * 1.3, .31 + .35 * math.sin(math.radians(a)))), Vector((0, -s, 0)))[0]
            assert hit is None or abs(hit.y) < .80, f'paint covers the wheel arch at x={ax} side={s} angle={a}: {hit}'

# ---------------------------------------------------------------- everything else goes in one extra mesh
bm = bmesh.new()
def outward(f):
    """open panels have no inside, so point them away from the cabin (the game culls back faces)"""
    f.normal_update()
    if f.normal.dot(f.calc_center_median() - Vector((-.3, 0, .6))) < 0: f.normal_flip()
def poly(pts, mat, both=True):
    out = []
    for s in ((1, -1) if both else (1,)):
        q = [bm.verts.new((x, y * s, z)) for x, y, z in pts]
        f = bm.faces.new(q if s == 1 else q[::-1]); f.material_index = IDX[mat]; outward(f); out.append(f)
    return out
def window(faces, frame=.035, sink=.012):
    ring = bmesh.ops.inset_individual(bm, faces=faces, thickness=frame, depth=-sink)['faces']
    for f in ring: f.material_index = IDX['paint']
def block(x0, x1, y0, y1, z0, z1, mat, both=True, top=None):
    """box; `top` = (dx0, dx1) shifts the upper edge along x for raked shapes"""
    d0, d1 = top or (0, 0)
    for s in ((1, -1) if both else (1,)):
        c = [bm.verts.new(p) for p in ((x0, y0*s, z0), (x1, y0*s, z0), (x1, y1*s, z0), (x0, y1*s, z0), (x0+d0, y0*s, z1), (x1+d1, y0*s, z1), (x1+d1, y1*s, z1), (x0+d0, y1*s, z1))]
        for q in ((3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)):
            bm.faces.new([c[i] for i in q]).material_index = IDX[mat]

def side_y(x, z):
    """how far out the body is at height z"""
    p = half(x)[0]; p = p[:next(i for i, s in enumerate(half(x)[1]) if s == 4) + 1]
    for (y0, z0), (y1, z1) in zip(p[1:], p[2:]):
        if min(z0, z1) <= z <= max(z0, z1) and z0 != z1: return y0 + (y1 - y0) * (z - z0) / (z1 - z0)
    return p[-1][0]
def face(pts, mat, toward):
    f = bm.faces.new([bm.verts.new(p) for p in pts]); f.material_index = IDX[mat]; f.normal_update()
    if f.normal.dot(Vector(toward)) < 0: f.normal_flip()
    panels.add(f)
def tube(x0, x1, y, z, ro, ri, mat, seg=14):
    """open pipe pointing backwards: polished outside and lip, dark inside"""
    c = [(math.cos(k * math.tau / seg), math.sin(k * math.tau / seg)) for k in range(seg + 1)]
    for (a, b), (d, e) in zip(c, c[1:]):
        o = (0, a + d, b + e); q = lambda x, r, u: (x, y + u[0] * r, z + u[1] * r)
        face([q(x0, ro, (a, b)), q(x0, ro, (d, e)), q(x1, ro, (d, e)), q(x1, ro, (a, b))], mat, o)
        face([q(x0, ro, (a, b)), q(x0, ro, (d, e)), q(x0, ri, (d, e)), q(x0, ri, (a, b))], mat, (-1, 0, 0))
        face([q(x0, ri, (a, b)), q(x0, ri, (d, e)), q(x1, ri, (d, e)), q(x1, ri, (a, b))], 'dark', (0, -o[1], -o[2]))
        face([(x1, y, z), q(x1, ri, (a, b)), q(x1, ri, (d, e))], 'dark', (-1, 0, 0))

# cabin: raked screen, flat roof, two side windows, buttresses running into the tail
A, B, C, D, E = (1.00, .60, .735), (.12, .50, 1.075), (-.70, .49, 1.075), (-1.95, .56, .855), (-.62, .74, .84)
Mb, Mt = (-.12, .725, .82), (-.22, .498, 1.078)
window(poly([(1.00, -.60, .735), A, B, (.12, -.50, 1.075)], 'glass', both=False), .05)
window(poly([A, Mb, Mt, B][::-1], 'glass')); window(poly([Mb, E, C, Mt][::-1], 'glass'))
poly([B, Mt, C, (-.70, 0, 1.10), (.12, 0, 1.10)][::-1], 'paint'); poly([B, (.12, 0, 1.10), (.12, 0, 1.075)], 'paint')
poly([E, D, C][::-1], 'paint')
poly([(-.70, -.49, 1.075), (-.70, .49, 1.075), (-1.95, .56, .855), (-1.95, -.56, .855)], 'dark', both=False)
panels = set(bm.faces)
for k in range(5):                                                 # louvres over the engine
    t = .10 + k * .17; x = -.70 - 1.25 * t; z = 1.075 - .22 * t
    block(x - .13, x, 0, .44 + .05 * t, z - .02, z + .018, 'paint', top=(0, -.03))
block(-.72, -.66, 0, .47, 1.06, 1.10, 'paint')

# aero, mirrors, lamps
block(1.98, 2.335, 0, .74, .185, .215, 'dark', top=(0, -.02))      # splitter
block(2.24, 2.330, 0, .44, .275, .375, 'dark', top=(0, -.01))      # centre intake
block(-.98, .98, .82, .955, .15, .20, 'dark')                      # side skirts
block(-2.30, -1.90, 0, .70, .22, .34, 'dark', top=(-.02, 0))       # diffuser
for y in (.12, .34, .56): block(-2.33, -1.95, y - .012, y + .012, .17, .33, 'dark')
for y0, y1 in ((.36, .50), (.52, .66), (.68, .80)):                 # tail lights: three lenses a side in dark housings
    block(-2.300, -2.25, y0, y1, .585, .705, 'dark')
    block(-2.310, -2.25, y0 + .012, y1 - .012, .600, .690, 'ledR')
for z in (.60, .63, .66, .69): block(-2.285, -2.25, 0, .345, z - .006, z + .006, 'dark')   # grille between them
block(-2.292, -2.28, 0, .05, .632, .658, 'chrome')                 # badge
block(-2.335, -2.25, 0, .84, .355, .400, 'paint', top=(.012, 0))   # bumper lip under the plate
for z in (.300, .325, .350): block(2.325, 2.336, 0, .43, z - .003, z + .003, 'chrome')      # front grille bars
for z in (.40, .47, .54, .61, .68):                                # blades across the side intakes
    y = min(side_y(-1.34, z), side_y(-.98, z)); block(-1.35, -.97, y - .05, y - .012, z - .009, z + .009, 'dark', top=(0, 0))
block(-.52, -.36, side_y(-.44, .70) - .01, side_y(-.44, .70) + .012, .690, .712, 'dark')    # door handles
for y in (.02, -.42):                                              # wipers lying on the screen
    w = lambda x, y: (x, y, .735 + (1 - x) * .386 + .012); face([w(.965, y), w(.945, y), w(.80, y + .40), w(.812, y + .41)], 'dark', (.4, 0, 1))
block(-2.33, -2.06, 0, .86, .925, .955, 'paint', top=(-.01, -.05)) # wing + end supports
block(-2.26, -2.10, .60, .635, .83, .93, 'dark')
block(-2.335, -2.03, .86, .878, .875, .985, 'dark', top=(0, -.07))  # wing end plates
block(.50, .66, .86, 1.00, .84, .925, 'paint', top=(.02, -.05)); block(.494, .50, .872, .988, .852, .913, 'chrome', top=(.02, .02)); block(.55, .62, .74, .88, .81, .85, 'dark')  # mirrors
for s in (1, -1):                                                  # twin exhausts (nitro flames start here)
    for dy in (-.055, .055): tube(-2.335, -2.10, s * .42 + dy, .40 - .085, .046, .038, 'chrome')
for ax in (1.42, -1.40):                                           # rolled lips round the wheel arches
    for s in (1, -1):
        arc = []
        for k in range(25):
            a = math.radians(4 + 172 * k / 24); c, sn = math.cos(a), math.sin(a)
            y = tree.ray_cast(Vector((ax + .40 * c, s * 1.3, .31 + .40 * sn)), Vector((0, -s, 0)))[0].y
            arc.append([(ax + r * c, y + s * d, .31 + r * sn) for r, d in ((.372, -.05), (.372, .010), (.392, .012), (.412, -.004))] + [(c, sn)])
        for p, q in zip(arc, arc[1:]):
            face([p[0], p[1], q[1], q[0]], 'dark', (-p[4][0], 0, -p[4][1]))
            face([p[1], p[2], q[2], q[1]], 'paint', (0, s, 0)); face([p[2], p[3], q[3], q[2]], 'paint', (p[4][0] * .3, s, p[4][1] * .3))

# shut lines: thin dark ribbons just proud of the paint
def ribbon(pts, w=.011, lift=.004):
    for s in (1, -1):
        for a, b in zip(pts, pts[1:]):
            q = [(a[0]-w/2, a[1], a[2]), (a[0]+w/2, a[1], a[2]), (b[0]+w/2, b[1], b[2]), (b[0]-w/2, b[1], b[2])]
            f = bm.faces.new([bm.verts.new((x, (y + lift) * s, z + lift * .5)) for x, y, z in q]); f.material_index = IDX['dark']; outward(f); panels.add(f)
def section(x, a=1, b=5):
    """the body's outline at x between strips a and b, for a line that hugs it"""
    p, c = half(x); i0 = c.index(a); i1 = max(i for i, k in enumerate(c) if k == b - 1) + 1
    return [(x, *q) for q in p[i0:i1 + 1]]
ribbon(section(.72)); ribbon([(x + .035, y, z) for x, y, z in section(-.45)])   # doors
ribbon(section(2.10, 2, 6), w=.009); ribbon(section(-1.98, 2, 5), w=.009)       # bumpers
def along(x0, x1, pick, w=.009, steps=14):
    """a line running fore and aft; pick(x) = (y, z) on the body"""
    q = [(x0 + (x1 - x0) * k / steps, *pick(x0 + (x1 - x0) * k / steps)) for k in range(steps + 1)]
    for s in (1, -1):
        for a, b in zip(q, q[1:]): face([(a[0], (a[1]-w/2)*s, a[2]+.004), (a[0], (a[1]+w/2)*s, a[2]+.004), (b[0], (b[1]+w/2)*s, b[2]+.004), (b[0], (b[1]-w/2)*s, b[2]+.004)], 'dark', (0, 0, 1))
def deck(x, t):
    (y0, z0), (y1, z1) = half(x)[0][-2:]; return (y0 + (y1 - y0) * t, z0 + (z1 - z0) * t)
along(1.06, 2.10, lambda x: deck(x, .03))                                       # bonnet edges
trim = make('trim', bm, [f for f in bm.faces if f not in panels])

# ---------------------------------------------------------------- join, clean, export
for o in (shell, trim): o.select_set(True)
bpy.context.view_layer.objects.active = shell; bpy.ops.object.join()
bm = bmesh.new(); bm.from_mesh(shell.data)
bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
bmesh.ops.dissolve_degenerate(bm, edges=bm.edges, dist=1e-4)
bmesh.ops.triangulate(bm, faces=bm.faces)
bm.to_mesh(shell.data); bm.free(); shell.name = 'car'
co = [v.co for v in shell.data.vertices]
size = [(min(c[i] for c in co), max(c[i] for c in co)) for i in range(3)]
print('CAR tris', len(shell.data.polygons), 'verts', len(co), 'bounds', [tuple(round(v, 3) for v in s) for s in size])
assert max(abs(v) for v in size[0]) <= 2.34 and size[1][1] <= 1.04, 'shell is larger than the collision box'
os.makedirs(os.path.join(ROOT, 'assets'), exist_ok=True)
bpy.ops.export_scene.gltf(filepath=os.path.join(ROOT, 'assets', 'car.glb'), export_format='GLB', export_normals=False, export_texcoords=False, use_selection=True)

# ---------------------------------------------------------------- optional previews (with stand-in wheels)
if '--' in sys.argv:
    out = sys.argv[sys.argv.index('--') + 1]
    for ax in (1.42, -1.40):
        for s in (1, -1):
            bpy.ops.mesh.primitive_cylinder_add(vertices=20, radius=.31, depth=.19, location=(ax, s * .91, .31), rotation=(math.pi / 2, 0, 0))
            bpy.context.object.data.materials.append(bpy.data.materials['dark'])
            bpy.ops.mesh.primitive_cylinder_add(vertices=10, radius=.2, depth=.2, location=(ax, s * .91, .31), rotation=(math.pi / 2, 0, 0))
            m = bpy.data.materials.get('rim') or bpy.data.materials.new('rim'); m.diffuse_color = (.6, .63, .68, 1); bpy.context.object.data.materials.append(m)
    sc = bpy.context.scene; sc.render.engine = 'BLENDER_WORKBENCH'; sc.view_settings.view_transform = 'Standard'; sc.render.resolution_x, sc.render.resolution_y = 800, 450
    sh = sc.display.shading; sh.light = 'STUDIO'; sh.color_type = 'MATERIAL'; sh.show_cavity = True; sh.show_shadows = True
    cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam; cam.data.lens = 50
    for name, loc in {'front': (5.2, 4.0, 2.0), 'rear': (-5.4, 3.4, 2.4), 'side': (0, 7.4, 1.2), 'chase': (-7, 0, 2.8)}.items():
        cam.location = loc; cam.rotation_euler = (Vector((0, 0, .55)) - Vector(loc)).to_track_quat('-Z', 'Y').to_euler()
        sc.render.filepath = os.path.join(out, name + '.png'); bpy.ops.render.render(write_still=True)
