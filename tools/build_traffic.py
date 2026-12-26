"""Traffic vehicles. Writes assets/hatch.glb, rickshaw.glb, truck.glb and bus.glb (then run `node build.mjs`).
usage: blender -b --factory-startup -P tools/build_traffic.py [-- preview_dir]
Frame, same as the game: x = left, y = up, z = forward, metres, road at y = 0 (P() turns it into Blender's axes).
Each file holds the vehicle without wheels. hatch.glb also has the `wheel`, centred on its own axle, outer side towards +x;
the game scales that one wheel for every kind, so all wheels stay one draw call.
Every material becomes one geometry in the game, which picks its colour (TRAFFIC_MODELS in src/20_vehicles.js).
Sizes must fit TRAFFIC_DEFS, axle positions must match TRAFFIC_WHEELS there.
"""
import bpy, bmesh, math, os, sys
from mathutils import Vector

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MATS = {'paint': (.55, .08, .06), 'glass': (.05, .09, .16), 'dark': (.03, .03, .035), 'chrome': (.6, .62, .65), 'amber': (1, .4, .02),
        'lampF': (1, .96, .85), 'lampR': (.9, .03, .02), 'tyre': (.02, .02, .022), 'rim': (.5, .52, .55),
        'paint2': (.75, .42, .05), 'gold': (.9, .6, .08), 'red': (.7, .06, .04), 'seat': (.25, .04, .04), 'shirt': (.12, .25, .42), 'cloth': (.5, .47, .4), 'skin': (.45, .25, .13), 'lampA': (1, .5, .08)}
IDX = {k: i for i, k in enumerate(MATS)}
bpy.ops.wm.read_factory_settings(use_empty=True)
for name, c in MATS.items(): bpy.data.materials.new(name).diffuse_color = (*c, 1)
P = lambda x, y, z: Vector((x, -z, y))

def pchip(xs, ys, x):
    """monotone cubic: smooth between the stations, never past them"""
    h = [b - a for a, b in zip(xs, xs[1:])]; d = [(b - a) / k for a, b, k in zip(ys, ys[1:], h)]
    m = [d[0]] + [0 if a * b <= 0 else 2 * a * b / (a + b) for a, b in zip(d, d[1:])] + [d[-1]]
    i = max(k for k in range(len(h)) if x >= xs[k] or k == 0); t = (x - xs[i]) / h[i]
    return ys[i] * (1 + 2 * t) * (1 - t) ** 2 + m[i] * h[i] * t * (1 - t) ** 2 + ys[i + 1] * t * t * (3 - 2 * t) + m[i + 1] * h[i] * t * t * (t - 1)
def smooth(stations, r=.28, sub=4):
    """denser shell stations: rounded section corners, curves instead of straight runs along z"""
    out = []
    for z, *h in stations:
        q = [h[0]]
        for a, b, c in zip(h, h[1:], h[2:]):
            p0, p2 = [tuple(v + (w - v) * r for v, w in zip(b, e)) for e in (a, c)]
            q += [p0, tuple((u + 2 * v + w) / 4 for u, v, w in zip(p0, b, p2)), p2]
        out.append((z, q + [h[-1]]))
    zs = [z for z, _ in out]; dense = []
    for i, ((z0, a), (z1, b)) in enumerate(zip(out, out[1:])):
        n = 1 if a == b else sub
        dense += [z0 + (z1 - z0) * k / n for k in range(n)]
    return [(z, *[tuple(pchip(zs, [q[k][j] for _, q in out], z) for j in (0, 1)) for k in range(len(out[0][1]))]) for z in dense + [zs[-1]]]

class Model:
    def __init__(self): self.bm = bmesh.new()
    def face(self, pts, mat, inside=None):
        """flat face from game-frame points; `inside` = a point it must look away from"""
        f = self.bm.faces.new([self.bm.verts.new(P(*p)) for p in pts]); f.material_index = IDX[mat]; f.normal_update()
        if inside is not None and f.normal.dot(f.calc_center_median() - P(*inside)) < 0: f.normal_flip()
        return f
    def box(self, x0, x1, y0, y1, z0, z1, mat, both=True, front=0, back=0, skip=()):
        """box, mirrored when `both`; front / back shift the top edge along z; skip = hidden faces out of l r t b f k"""
        for s in ((1, -1) if both else (1,)):
            c = lambda i, j, k: (s * (x1 if i else x0), y1 if j else y0, (z1 if k else z0) + (front if k else back) * j)
            mid = (s * (x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2)
            q = {'l': [(1, 0, 0), (1, 0, 1), (1, 1, 1), (1, 1, 0)], 'r': [(0, 0, 0), (0, 0, 1), (0, 1, 1), (0, 1, 0)], 't': [(0, 1, 0), (1, 1, 0), (1, 1, 1), (0, 1, 1)],
                 'b': [(0, 0, 0), (1, 0, 0), (1, 0, 1), (0, 0, 1)], 'f': [(0, 0, 1), (1, 0, 1), (1, 1, 1), (0, 1, 1)], 'k': [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)]}
            for k, ring in q.items():
                if k not in skip: self.face([c(*r) for r in ring], mat, mid)
    def loft(self, rings, mat, caps=True):
        """convex solid through rings of game-frame points"""
        mid = [sum(p[i] for ring in rings for p in ring) / sum(map(len, rings)) for i in range(3)]
        for a, b in zip(rings, rings[1:]):
            for k in range(len(a)): self.face([a[k], a[(k + 1) % len(a)], b[(k + 1) % len(a)], b[k]], mat, mid)
        if caps: self.face(rings[0], mat, mid); self.face(rings[-1], mat, mid)
    def lamp(self, x, y, z, r, lens='lampF', rim='chrome', n=16):
        """pair of round lamps facing forward, slightly domed lens"""
        for s in (1, -1):
            at = lambda k, rad, zz: (s * x + rad * math.cos((k + .5) * math.tau / n), y + rad * math.sin((k + .5) * math.tau / n), zz)
            for k in range(n):
                self.face([at(k, r * 1.25, z - .07), at(k + 1, r * 1.25, z - .07), at(k + 1, r * 1.15, z), at(k, r * 1.15, z)], rim, (s * x, y, z - .05))
                self.face([at(k, r * 1.15, z), at(k + 1, r * 1.15, z), (s * x, y, z + .02)], rim, (s * x, y, z - 1))
                self.face([at(k, r, z + .006), at(k + 1, r, z + .006), (s * x, y, z + .035)], lens, (s * x, y, z - 1))
    def fringe(self, a, b, n, drop, inside, mats=('gold', 'red')):
        """row of hanging pennants from a to b, mirrored"""
        for s in (1, -1):
            at = lambda t: [s * (a[0] + (b[0] - a[0]) * t), a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t]
            for k in range(n):
                tip = at((k + .5) / n); tip[1] -= drop
                self.face([at(k / n), at((k + 1) / n), tip], mats[k % len(mats)], inside)
    def blob(self, x, y, z, rx, ry, rz, mat, seg=12):
        v = bmesh.ops.create_uvsphere(self.bm, u_segments=seg, v_segments=seg * 2 // 3, radius=1)['verts']
        for q in v: q.co = P(x + q.co.x * rx, y + q.co.z * ry, z + q.co.y * rz)
        self.turn_out(v, mat)
    def limb(self, a, b, r0, r1, mat, seg=10):
        a, b = P(*a), P(*b); rot = (b - a).to_track_quat('Z', 'Y')
        v = bmesh.ops.create_cone(self.bm, cap_ends=True, segments=seg, radius1=r0, radius2=r1, depth=(b - a).length)['verts']
        for q in v: q.co = rot @ q.co + (a + b) / 2
        self.turn_out(v, mat)
    def turn_out(self, verts, mat):
        new = list({f for v in verts for f in v.link_faces})
        for f in new: f.material_index = IDX[mat]
        bmesh.ops.recalc_face_normals(self.bm, faces=new)
    def person(self, x, y, z, shirt='shirt', legs='dark'):
        """seated figure, seat height y, facing forward, hands on the bar or in the lap"""
        at = lambda p, s=1: (x + s * p[0], y + p[1], z + p[2])
        for c, r, mat in (((0, .24, -.03), (.17, .27, .12), shirt), ((0, .42, -.03), (.205, .09, .095), shirt), ((0, .66, .02), (.078, .115, .095), 'skin'), ((0, .725, -.03), (.085, .08, .09), 'dark'), ((0, .64, .115), (.015, .025, .02), 'skin')): self.blob(*at(c), *r, mat)
        self.limb(at((0, .46, -.01)), at((0, .58, 0)), .05, .046, 'skin')
        for s in (1, -1):
            for a, b, r0, r1, mat in (((.19, .43, -.03), (.235, .19, .06), .062, .05, shirt), ((.235, .19, .06), (.17, .27, .27), .048, .036, shirt), ((.09, .06, -.03), (.12, .07, .37), .09, .068, legs), ((.12, .07, .37), (.12, -.30, .42), .062, .045, legs)): self.limb(at(a, s), at(b, s), r0, r1, mat)
            self.blob(*at((.165, .275, .31), s), .035, .035, .045, 'skin', 8); self.blob(*at((.235, .19, .06), s), .052, .052, .052, shirt, 8); self.blob(*at((.12, .07, .37), s), .07, .068, .07, legs, 8)
    def pane(self, pts, inside, frame=.035, sink=.01, both=True):
        """window: paint frame round a slightly sunk pane"""
        for s in ((1, -1) if both else (1,)):
            f = self.face([(s * x, y, z) for x, y, z in pts], 'glass', inside)
            for r in bmesh.ops.inset_individual(self.bm, faces=[f], thickness=frame, depth=-sink)['faces']: r.material_index = IDX['paint']
            for r in bmesh.ops.inset_individual(self.bm, faces=[f], thickness=.014, depth=-.004)['faces']: r.material_index = IDX['dark']   # rubber seal
    def shell(self, stations, dark_strips=(0,), mat='paint', rake=0):
        """watertight loft; station = z, then half-section points (x, y) from the floor edge up; the last one is (0, top)"""
        rings = []
        for z, *half in stations:   # rake leans the front end (z > 5) back with height
            lean = lambda y: z - (rake * (y - .4) if z > 5 else 0)
            left = [self.bm.verts.new(P(x, y, lean(y))) for x, y in half]
            right = [self.bm.verts.new(P(-x, y, lean(y))) for x, y in half[:-1]]
            rings.append([self.bm.verts.new(P(0, half[0][1], lean(half[0][1])))] + left + right[::-1])
        n = len(rings[0]); caps = [self.bm.faces.new(rings[0]), self.bm.faces.new(rings[-1])]
        for f in caps: f.material_index = IDX[mat]
        for a, b in zip(rings, rings[1:]):
            for k in range(n):
                f = self.bm.faces.new((a[k], a[(k + 1) % n], b[(k + 1) % n], b[k]))
                f.material_index = IDX['dark' if min(k, n - 1 - k) in dark_strips else mat]
        self.bm.normal_update(); bmesh.ops.recalc_face_normals(self.bm, faces=self.bm.faces); bmesh.ops.triangulate(self.bm, faces=self.bm.faces)
        assert all(e.is_manifold for e in self.bm.edges), 'shell must be watertight before cutting'
        return caps
    def object(self, name, weld=False):
        if weld: bmesh.ops.remove_doubles(self.bm, verts=self.bm.verts, dist=1e-4)   # a loft has to be closed before a boolean
        bmesh.ops.triangulate(self.bm, faces=self.bm.faces)
        me = bpy.data.meshes.new(name)
        for m in MATS: me.materials.append(bpy.data.materials[m])
        self.bm.to_mesh(me); self.bm.free()
        ob = bpy.data.objects.new(name, me); bpy.context.collection.objects.link(ob)
        return ob

def cut_arches(ob, axles, x, r, depth, y):
    """wheel arches: 28-sided drums whose faces stay dark"""
    for z in axles:
        for s in (1, -1):
            m = Model(); bmesh.ops.create_cone(m.bm, cap_ends=True, segments=28, radius1=r, radius2=r, depth=depth)
            for v in m.bm.verts: v.co = P(s * x + v.co.z, y + v.co.y, z + v.co.x)
            m.bm.normal_update(); bmesh.ops.recalc_face_normals(m.bm, faces=m.bm.faces)
            for f in m.bm.faces: f.material_index = IDX['dark']
            cut = m.object('cut')
            mod = ob.modifiers.new('arch', 'BOOLEAN'); mod.operation = 'DIFFERENCE'; mod.solver = 'EXACT'; mod.object = cut
            bpy.context.view_layer.objects.active = ob; bpy.ops.object.modifier_apply(modifier=mod.name); bpy.data.objects.remove(cut)

def wheel(r, w, n=24):
    """steel wheel: rounded tyre, rim lip, disc with cooling holes, nuts, hub cap; origin on the axle, outer side at +x"""
    m = Model(); at = lambda k, rad, x, off=0: (x, rad * math.sin((k + off) * math.tau / n), rad * math.cos((k + off) * math.tau / n)); h = w / 2
    rings = [(r * .9, -h, 0), (r * .975, -h * .9, 'tyre'), (r, -h * .62, 'tyre'), (r, h * .62, 'tyre'), (r * .975, h * .9, 'tyre'), (r * .87, h + .006, 'tyre'), (r * .69, h + .002, 'tyre'), (r * .67, h + .01, 'chrome'), (r * .62, h + .004, 'chrome'),
             (r * .58, h - .035, 'rim'), (r * .50, h - .034, 'rim'), (r * .36, h - .016, None), (r * .24, h - .012, 'rim'), (r * .22, h + .008, 'chrome'), (r * .12, h + .014, 'chrome')]
    for k in range(n):
        for (r0, x0, _), (r1, x1, mat) in zip(rings, rings[1:]):
            m.face([at(k, r0, x0), at(k + 1, r0, x0), at(k + 1, r1, x1), at(k, r1, x1)], mat or ('dark' if k % 3 == 1 else 'rim'), (-1, 0, 0) if x0 > h * .8 else (0, 0, 0))
    m.face([at(k, r * .12, h + .014) for k in range(0, n, 2)], 'chrome', (-1, 0, 0)); m.face([at(k, r * .9, -h) for k in range(0, n, 2)], 'dark', (1, 0, 0))
    return m.object('wheel')

def finish(body, file, size, limit, axles, r, w, own_wheel=False, soft=.012):
    """axles = (half track, z); join, check against the collision box, export, then optional previews"""
    for o in body[1:]: o.select_set(True)
    body[0].select_set(True); bpy.context.view_layer.objects.active = body[0]; bpy.ops.object.join(); ob = body[0]
    bm = bmesh.new(); bm.from_mesh(ob.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4); bmesh.ops.dissolve_degenerate(bm, edges=bm.edges, dist=1e-4); 
    # soft edges: long sharp ones get a narrow round-over that catches the light
    hard = {IDX[k] for k in ('glass', 'lampF', 'lampR', 'lampA', 'amber', 'red', 'skin')}; bm.normal_update()
    want = {e for e in bm.edges if e.is_manifold and e.is_contiguous and e.calc_length() > .16 and e.calc_face_angle() > .5 and not hard & {f.material_index for f in e.link_faces}}
    seen, parts = set(), []
    for v in bm.verts:   # part by part: one thin part would otherwise limit the width for all of them
        if v in seen: continue
        seen.add(v); part, todo = set(), [v]
        while todo:
            for e in todo.pop().link_edges:
                if e in want: part.add(e)
                for u in e.verts:
                    if u not in seen: seen.add(u); todo.append(u)
        if part: parts.append(list(part))
    for part in parts: bmesh.ops.bevel(bm, geom=part, offset=soft, segments=2, profile=.5, affect='EDGES', clamp_overlap=True, material=-1)
    bmesh.ops.dissolve_degenerate(bm, edges=bm.edges, dist=1e-4); bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.to_mesh(ob.data); bm.free()
    whl = wheel(.275, .17); co = [v.co for v in ob.data.vertices]; wid, l, h = size
    count = {m: sum(p.material_index == i for p in ob.data.polygons) for m, i in IDX.items()}
    total = len(ob.data.polygons) + 2 * len(axles) * len(whl.data.polygons)
    dims = [round(max(c[i] for c in co) - min(c[i] for c in co), 3) for i in range(3)]
    print(file, 'tris', total, 'body', count, 'wheel', len(whl.data.polygons), 'w l h', dims)
    assert total <= limit and all(abs(c.x) <= wid / 2 + .001 and abs(c.y) <= l / 2 + .001 and 0 < c.z <= h + .001 for c in co), 'bigger than TRAFFIC_DEFS or too many triangles'
    ob.data.name = ob.name
    bpy.ops.object.select_all(action='DESELECT'); ob.select_set(True); whl.select_set(own_wheel)
    bpy.ops.export_scene.gltf(filepath=os.path.join(ROOT, 'assets', file + '.glb'), export_format='GLB', export_normals=False, export_texcoords=False, use_selection=True)
    if '--' in sys.argv: preview(whl, file, l, h, axles, r, w)
    for o in list(bpy.data.objects): bpy.data.objects.remove(o)

def preview(whl, file, l, h, axles, r, w):
    out = sys.argv[sys.argv.index('--') + 1]
    for x, z in axles:
        for s in (1, -1):
            o = whl.copy(); bpy.context.collection.objects.link(o); o.location = P(s * x, r, z); o.scale = (w / .17, r / .275, r / .275); o.rotation_euler = (0, 0, 0 if s > 0 else math.pi)
    whl.hide_render = True
    sc = bpy.context.scene; sc.render.engine = 'BLENDER_WORKBENCH'; sc.view_settings.view_transform = 'Standard'; sc.render.resolution_x, sc.render.resolution_y = 800, 450
    sh = sc.display.shading; sh.light = 'STUDIO'; sh.color_type = 'MATERIAL'; sh.show_cavity = True; sh.show_shadows = True; sh.show_backface_culling = True   # like the game
    sc.world = bpy.data.worlds.new('w'); sh.background_type = 'VIEWPORT'; sh.background_color = (.3, .32, .36); sc.render.film_transparent = False
    cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam; cam.data.lens = 50
    k = max(l / 3.7, h / 1.6)
    for name, loc in {'front': (0, 1.1, 6.6), 'side': (6.6, 1.1, 0), 'rear': (0, 1.3, -6.6), 'threequarter': (3.9, 1.9, 4.9), 'chase': (-2.6, 2.6, -5.6)}.items():
        cam.location = P(*[v * k for v in loc]); cam.rotation_euler = (P(0, h * .47, 0) - cam.location).to_track_quat('-Z', 'Y').to_euler()
        sc.render.filepath = os.path.join(out, f'{file}-{name}.png'); bpy.ops.render.render(write_still=True)

# ================================================================ hatchback (small 1990s five-door, Mehran style)
def hatch():
    AXLES, TRACK, R = (1.19, -1.16), .69, .275
    ST = [   # z, floor edge, sill, rub-strip crease, shoulder, deck edge, centre
        (-1.77, (.62, .34), (.70, .40), (.735, .66), (.715, .86), (.655, .905), (0, .915)),
        (-1.69, (.66, .27), (.75, .35), (.775, .66), (.755, .87), (.69, .92), (0, .93)),
        (-1.16, (.68, .23), (.765, .31), (.79, .66), (.77, .87), (.70, .92), (0, .93)),
        (-.40, (.68, .22), (.765, .30), (.79, .66), (.77, .87), (.70, .92), (0, .93)),
        (.62, (.68, .22), (.765, .30), (.79, .66), (.765, .865), (.69, .91), (0, .93)),
        (1.19, (.68, .23), (.76, .31), (.785, .65), (.755, .815), (.665, .855), (0, .885)),
        (1.68, (.64, .27), (.74, .35), (.765, .63), (.735, .755), (.64, .79), (0, .815)),
        (1.77, (.60, .33), (.70, .39), (.735, .62), (.71, .725), (.63, .755), (0, .775)),
    ]; ST = smooth(ST)
    m = Model(); m.shell(ST); body = m.object('hatch')
    cut_arches(body, AXLES, .80, .33, .40, R)
    def side(y, z):
        """half-width of the shell at height y, position z"""
        for a, b in zip(ST, ST[1:]):
            if a[0] <= z <= b[0]:
                t = (z - a[0]) / (b[0] - a[0]); h = [(p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t) for p, q in zip(a[1:], b[1:])]
                for p, q in zip(h, h[1:]):
                    if p[1] <= y <= q[1]: return p[0] + (q[0] - p[0]) * (y - p[1]) / (q[1] - p[1])
    m = Model(); IN = (0, .9, -.4)
    # glasshouse: raked screen, two side windows, solid rear pillar, steep tailgate
    BY, TY, BX, TX = .905, 1.375, .70, .59
    A, B, C, D = (.80, .24), (-.36, -.36), (-1.32, -1.26), (-1.72, -1.52)      # pillar lines: z at the base, z at the roof
    lo, hi = (lambda q, x=BX: (x, BY, q[0])), (lambda q, x=TX: (x, TY, q[1]))
    m.pane([lo(A), lo(B), hi(B), hi(A)], IN); m.pane([lo(B), lo(C), hi(C), hi(B)], IN)
    for s in (1, -1): m.face([(s * x, y, z) for x, y, z in (lo(C), lo(D), hi(D), hi(C))], 'paint', IN)
    m.pane([lo(A), hi(A), hi(A, -TX), lo(A, -BX)], IN, .045, both=False); m.pane([lo(D), hi(D), hi(D, -TX), lo(D, -BX)], IN, .055, both=False)
    RY, r0, r1 = 1.42, .12, -1.41                                             # roof: flat top with a chamfer all round
    top = [(.47, RY, r0), (.47, RY, r1), (-.47, RY, r1), (-.47, RY, r0)]; m.face(top, 'paint', IN)
    for s in (1, -1): m.face([(s * TX, TY, A[1]), (s * TX, TY, D[1]), (s * .47, RY, r1), (s * .47, RY, r0)], 'paint', IN)
    for z, r in ((A[1], r0), (D[1], r1)): m.face([(TX, TY, z), (-TX, TY, z), (-.47, RY, r), (.47, RY, r)], 'paint', IN)
    for s in (1, -1): m.box(*sorted((s * .592, s * .61)), TY - .005, TY + .018, -1.50, .22, 'dark', both=False)   # rain gutters
    # nose: black grille between square lamps, amber corner lights
    m.box(0, .36, .585, .72, 1.70, 1.785, 'dark', skip='rbk'); 
    for y in (.625, .672): m.box(0, .35, y - .008, y + .008, 1.78, 1.795, 'chrome', skip='rbk')
    m.box(.375, .635, .575, .725, 1.70, 1.79, 'dark', skip='bk'); m.box(.395, .615, .592, .708, 1.75, 1.805, 'lampF', skip='bk')
    m.box(.645, .72, .59, .705, 1.68, 1.775, 'amber', skip='rbk')
    # bumpers, wrapping round the corners
    for z0, z1, zc in ((1.74, 1.85, 1.52), (-1.74, -1.85, -1.52)):
        for s in (1, -1):
            q = [(s * .70, z1), (s * .78, z1 - math.copysign(.10, z1)), (s * .795, zc)]
            for a, b in zip([(0, z1)] + q, q):
                m.face([(a[0], .33, a[1]), (b[0], .33, b[1]), (b[0], .49, b[1]), (a[0], .49, a[1])], 'dark', IN if abs(a[0]) else (0, .4, 0))
                m.face([(a[0], .49, a[1]), (b[0], .49, b[1]), (b[0] * .93, .505, b[1] - math.copysign(.09, z1)), (a[0] * .93, .505, a[1] - math.copysign(.09, z1))], 'dark', (0, 0, 0))
    m.box(.52, .60, .385, .435, 1.80, 1.853 - .004, 'amber', skip='rbk')
    # tail: tall lamps with a white reversing light, plate panel, handle, wiper, exhaust
    m.box(.50, .70, .615, .83, -1.79, -1.70, 'dark', skip='bf')
    m.box(.515, .685, .69, .815, -1.80, -1.74, 'lampR', skip='rbf'); m.box(.515, .595, .63, .68, -1.80, -1.74, 'chrome', skip='rbf'); m.box(.605, .685, .63, .68, -1.80, -1.74, 'amber', skip='rbf')
    m.box(0, .30, .60, .75, -1.785, -1.74, 'dark', skip='rbf'); m.box(0, .10, .80, .825, -1.79, -1.75, 'dark', skip='rbf')
    t = lambda y: D[0] + (y - BY) / (TY - BY) * (D[1] - D[0]) - .012
    m.face([(.02, .955, t(.955)), (.045, .955, t(.955)), (.33, 1.10, t(1.10)), (.30, 1.10, t(1.10))], 'dark', IN)
    m.box(-.46, -.40, .25, .30, -1.83, -1.60, 'chrome', both=False)
    # sides: rub strip, shut lines, handles, mirrors, bonnet lines, screen wipers
    strip = [-1.70 + 3.36 * k / 16 for k in range(17)]; UP = (0, .66, 0)
    for s in (1, -1):
        for a, b in zip(strip, strip[1:]):
            xa, xb = side(.68, a) + .012, side(.68, b) + .012
            m.face([(s * xa, .655, a), (s * xb, .655, b), (s * xb, .705, b), (s * xa, .705, a)], 'dark', (0, .68, (a + b) / 2))
        def line(z0, z1, y0, y1):
            ys = [y0 + (y1 - y0) * k / 10 for k in range(11)]
            for ya, yb in zip(ys, ys[1:]):
                za, zb = [z0 + (z1 - z0) * (y - y0) / (y1 - y0) for y in (ya, yb)]; xa, xb = side(ya, za) + .004, side(yb, zb) + .004
                m.face([(s * xa, ya, za - .006), (s * xa, ya, za + .006), (s * xb, yb, zb + .006), (s * xb, yb, zb - .006)], 'dark', (0, ya, za))
        line(.72, .72, .32, .865); line(-.36, -.36, .32, .865); line(-1.16, -1.16, .66, .865); line(-.80, -1.10, .34, .60)
        for z in (-.18, -.98): m.box(*sorted((s * .765, s * .795)), .775, .80, z - .07, z + .07, 'dark', both=False)
    m.box(.76, .80, .93, 1.03, .54, .64, 'dark', front=-.03); m.box(.69, .77, .94, .97, .56, .61, 'dark', skip='lr')
    g = lambda z: .885 + (.93 - .885) * (z - 1.19) / (.62 - 1.19) if z < 1.19 else .815 + (.885 - .815) * (z - 1.68) / (1.19 - 1.68)
    for s in (1, -1): m.face([(s * .60, g(.82) - .013, .82), (s * .612, g(.82) - .013, .82), (s * .60, g(1.19) - .022, 1.19), (s * .588, g(1.19) - .022, 1.19)], 'dark', (0, 0, .9))
    w = lambda y: A[0] - (y - BY) / (TY - BY) * (A[0] - A[1]) + .012
    for x in (-.02, -.46): m.face([(x, .945, w(.945)), (x + .03, .945, w(.945)), (x + .33, 1.03, w(1.03)), (x + .30, 1.035, w(1.035))], 'dark', IN)
    # rolled arch lips, mirror glass, badges, aerial, fuel flap, tailgate and bonnet lines, mud flaps
    for s in (1, -1):
        for z in AXLES:
            arc = lambda r, dx: [(s * (side(max(R + r * math.sin(a), .32), z + r * math.cos(a)) + dx), R + r * math.sin(a), z + r * math.cos(a)) for a in [math.radians(2 + 176 * k / 20) for k in range(21)]]
            a, b, c = arc(.318, -.03), arc(.324, .012), arc(.362, -.002)
            for k in range(20): m.face([a[k], a[k + 1], b[k + 1], b[k]], 'paint', (a[k][0], 2 * a[k][1] - R, 2 * a[k][2] - z)); m.face([b[k], b[k + 1], c[k + 1], c[k]], 'paint', (0, .6, z))
        m.face([(s * .705, .945, .538), (s * .705, 1.015, .538), (s * .79, 1.015, .538), (s * .79, .945, .538)], 'chrome', (0, 1, 2))
        m.box(*sorted((s * .60, s * .73)), .13, .28, -1.555, -1.54, 'dark', both=False)
    for z0, z1, y0, y1 in ((-1.50, -1.50, .70, .84), (-1.36, -1.36, .70, .84), (-1.50, -1.36, .70, .702), (-1.50, -1.36, .84, .842)):
        q = [(side(y, z) + .003, y, z) for y, z in ((y0, z0), (y0, z1 + .008), (y1, z1 + .008), (y1, z0))]; m.face(q, 'dark', (0, .77, (z0 + z1) / 2))
    m.box(-.035, .035, .745, .775, 1.765, 1.785, 'chrome', both=False); m.box(.32, .46, .845, .865, -1.785, -1.73, 'chrome', both=False)
    m.limb((.50, 1.38, .16), (.52, 1.455, -.20), .006, .003, 'dark', 6)
    for y0, y1 in ((.89, .90),): m.face([(-.60, y0, -1.776), (.60, y0, -1.776), (.60, y1, -1.776), (-.60, y1, -1.776)], 'dark', (0, .9, 0))
    finish([body, m.object('trim')], 'hatch', (1.6, 3.7, 1.46), 12000, [(TRACK, z) for z in AXLES], R, .17, own_wheel=True, soft=.02)

# ================================================================ auto rickshaw
def rickshaw():
    R, REAR = .25, -.95
    ring = lambda y, x, z0, z1, c=.07: [(x, y, z0 + c), (x, y, z1 - c), (x - c, y, z1), (c - x, y, z1), (-x, y, z1 - c), (-x, y, z0 + c), (c - x, y, z0), (x - c, y, z0)]
    m = Model(); m.loft([ring(.28, .60, -1.38, -.44), ring(.40, .69, -1.43, -.42), ring(.62, .70, -1.43, -.42)], 'paint'); tub = m.object('rickshaw', weld=True)
    cut_arches(tub, (REAR,), .62, .31, .30, R)
    m = Model(); IN = (0, 1.1, -.3)
    # tub walls round an open cabin, bench, two people
    m.box(.61, .70, .62, .93, -1.36, -.42, 'paint', front=-.12, skip='b'); m.box(0, .66, .62, .93, -1.43, -1.33, 'paint', skip='rb')
    m.box(.60, .708, .93, .965, -1.36, -.54, 'gold', skip='b'); m.box(0, .66, .93, .965, -1.44, -1.32, 'gold', skip='rb')
    m.box(0, .58, .62, .72, -1.12, -.46, 'seat', skip='rb'); m.box(0, .58, .70, 1.18, -1.30, -1.16, 'seat', skip='rbk')
    m.person(.27, .72, -.88, 'cloth', 'cloth'); m.person(0, .68, .16); m.box(-.17, .17, .37, .68, .48, .58, 'dark', both=False, skip='tb')
    m.box(0, .22, .34, .68, .02, .30, 'dark', skip='rb')                       # driver's seat
    m.box(0, .62, .30, .37, -.45, .80, 'paint', skip='r')   # floor
    # nose: narrow at the fork, as wide as the screen at the top
    nose = lambda y, x, zf: [(x, y, .74), (x, y, zf - .24), (x * .55, y, zf), (-x * .55, y, zf), (-x, y, zf - .24), (-x, y, .74)]
    m.loft([nose(.46, .24, 1.20), nose(.62, .40, 1.31), nose(.86, .53, 1.29), nose(1.05, .585, 1.16)], 'paint')
    m.loft([nose(1.05, .60, 1.175), nose(1.085, .60, 1.165)], 'gold')
    A, B = (.585, 1.085, .92), (.56, 1.56, .66)                                 # screen
    f0, f1 = (.40, 1.085, 1.12), (.40, 1.56, .82)
    m.pane([(0, *f0[1:]), f0, f1, (0, *f1[1:])], IN, .022); m.pane([f0, A, B, f1], IN, .022)
    for s in (1, -1):
        m.face([(s * A[0], A[1], A[2]), (s * B[0], B[1], B[2]), (0, 1.56, .66), (0, 1.085, .92)], 'dark', (0, 1.3, 3))
        m.face([(s * x, y, z) for x, y, z in ((0, 1.085, 1.12), f0, A, (0, 1.085, .92))], 'dark', (0, 0, 1))
    m.lamp(.2, .83, 1.36, .085); m.box(.10, .30, .74, .92, 1.24, 1.30, 'paint', skip='k')
    m.box(0, .09, .60, .72, 1.28, 1.325, 'dark', skip='rk'); m.box(.36, .44, .68, .75, 1.10, 1.235, 'amber', skip='rbk')
    # front mudguard, fork
    arc = [(.30 * math.sin(a) + R, .30 * math.cos(a) + 1.10) for a in [math.radians(d) for d in range(10, 131, 12)]]
    for (y0, z0), (y1, z1) in zip(arc, arc[1:]):
        m.face([(.10, y0, z0), (-.10, y0, z0), (-.10, y1, z1), (.10, y1, z1)], 'paint2', (0, R, 1.1))
        for s in (1, -1): m.face([(s * .10, y0, z0), (s * .10, y1, z1), (s * .10, y1 - .05, z1), (s * .10, y0 - .05, z0)], 'paint2', (0, R, 1.1))
    m.box(.105, .135, .24, .50, 1.07, 1.12, 'chrome', skip='tb')
    m.box(0, .30, 1.10, 1.13, .55, .58, 'dark', skip='r'); m.box(.27, .30, 1.10, 1.13, .46, .58, 'chrome')     # handlebar
    m.box(.60, .69, 1.16, 1.27, .84, .87, 'dark')
    # canvas hood: bowed roof, rear quarters, back wall
    H = lambda z, d=0: (z, (.68 + d, 1.50), (.685 + d, 1.60 + d), (.56 + d, 1.765 + d), (.30, 1.825 + d), (0, 1.835 + d))
    m2 = Model(); m2.shell(smooth([(-1.40, (.66, 1.50), (.665, 1.58), (.53, 1.70), (.28, 1.74), (0, 1.75)), H(-1.24), H(.40), (.86, (.63, 1.50), (.635, 1.56), (.51, 1.66), (.28, 1.71), (0, 1.72))]), (), 'paint2'); hood = m2.object('hood')
    for z in (-.80, -.15):                                                # hoops
        q = [(.692, 1.50), (.697, 1.61), (.57, 1.777), (.30, 1.838), (0, 1.848)]
        for s in (1, -1):
            for (x0, y0), (x1, y1) in zip(q, q[1:]): m.face([(s * x0, y0, z - .025), (s * x0, y0, z + .025), (s * x1, y1, z + .025), (s * x1, y1, z - .025)], 'dark', (0, 1.4, z))
    for s in (1, -1):
        for x in (.69, .655): m.face([(s * x, .965, -1.40), (s * x, .965, -1.02), (s * x, 1.50, -.78), (s * x, 1.50, -1.38)], 'paint2', (0 if x > .67 else s * 2, 1.2, -1.2))
        m.box(*sorted((s * .625, s * .66)), .965, 1.52, -.56, -.52, 'chrome', both=False, skip='tb')
    m.box(0, .69, .965, 1.52, -1.425, -1.36, 'paint2', back=.03, skip='rb')
    m.fringe((.695, 1.51, .62), (.695, 1.51, -1.36), 11, .085, (0, 1.5, 0)); m.fringe((0, 1.57, .885), (.62, 1.55, .87), 5, .07, (0, 1.6, -1))
    # tail: lamps, engine louvres, bumper
    m.box(.39, .61, .62, .78, -1.455, -1.42, 'dark', skip='f'); m.box(.41, .52, .64, .76, -1.47, -1.44, 'lampR', skip='f'); m.box(.53, .59, .64, .76, -1.468, -1.44, 'amber', skip='f')
    for y in (.80, .845, .89): m.box(0, .30, y - .013, y + .013, -1.445, -1.42, 'dark', skip='rf')
    m.box(0, .58, .31, .37, -1.47, -1.42, 'chrome', skip='rf')
    finish([tub, hood, m.object('trim')], 'rickshaw', (1.42, 2.95, 1.86), 12000, [(.035, 1.10), (.60, REAR)], R, .13)

# ================================================================ jingle truck
def truck():
    R, FRONT = .46, 2.25
    ring = lambda y, x, zf, c=.16: [(x, y, 1.34), (x, y, zf - c), (x - c * 1.1, y, zf), (c * 1.1 - x, y, zf), (-x, y, zf - c), (-x, y, 1.34)]
    m = Model(); m.loft([ring(.70, 1.02, 3.24), ring(.82, 1.07, 3.30), ring(1.40, 1.07, 3.30), ring(1.72, 1.04, 3.24)], 'paint2'); cab = m.object('truck', weld=True)
    cut_arches(cab, (FRONT,), .98, .56, .44, R)
    m = Model(); IN = (0, 1.9, 2.2); BOX = (0, 1.8, -1)
    # glasshouse: split screen, door windows
    m.pane([(0, 1.72, 3.22), (.86, 1.72, 3.22), (.83, 2.40, 3.00), (0, 2.40, 3.00)], IN, .045); m.pane([(1.03, 1.72, 3.06), (1.03, 1.72, 2.02), (.99, 2.40, 2.02), (.99, 2.40, 2.86)], IN, .05)
    for s in (1, -1):
        m.face([(s * .86, 1.72, 3.22), (s * 1.03, 1.72, 3.06), (s * .99, 2.40, 2.86), (s * .83, 2.40, 3.00)], 'paint2', IN)
        m.face([(s * 1.03, 1.72, 2.02), (s * 1.03, 1.72, 1.34), (s * .99, 2.40, 1.34), (s * .99, 2.40, 2.02)], 'paint2', IN)
    m.box(0, 1.01, 2.40, 2.47, 1.30, 3.04, 'paint', skip='r')
    # crown (taj): arched board leaning forward over the cab, with side boards running back to the load bed
    out = [(1.13, 2.46), (1.13, 2.74), (.92, 2.88), (.52, 2.985), (0, 3.04)]; out = out + [(-x, y) for x, y in out[-2::-1]]
    zf = lambda y: 3.14 + (y - 2.46) * .47
    m.loft([[(x, y, zf(y)) for x, y in out], [(x, y, zf(y) - .10) for x, y in out]], 'paint2')
    for a, b in zip(out[1:], out[2:-1]): m.face([(a[0], a[1], zf(a[1]) + .012), (b[0], b[1], zf(b[1]) + .012), (b[0] * .93, b[1] - .06, zf(b[1] - .06) + .012), (a[0] * .93, a[1] - .06, zf(a[1] - .06) + .012)], 'gold', (0, 2.6, 0))
    m.box(1.06, 1.12, 2.46, 2.74, 1.2, 3.10, 'paint2', front=.10); m.box(1.05, 1.13, 2.74, 2.79, 1.2, 3.18, 'gold', skip='b')
    m.fringe((0, 2.465, 3.15), (1.10, 2.465, 3.15), 8, .10, (0, 2.5, 0)); m.fringe((1.125, 2.46, 3.05), (1.125, 2.46, 1.35), 9, .10, (0, 2.5, 2))
    # face: chrome grille, round lamps, painted bumper
    m.box(0, .56, .92, 1.50, 3.26, 3.335, 'dark', skip='rk'); m.box(0, .58, 1.48, 1.54, 3.26, 3.36, 'chrome', skip='rk'); m.box(.54, .60, .90, 1.50, 3.26, 3.36, 'chrome', skip='bk')
    for y in (1.0, 1.1, 1.2, 1.3, 1.4): m.box(0, .54, y - .022, y + .022, 3.32, 3.355, 'chrome', skip='rbk')
    m.lamp(.80, 1.02, 3.37, .125); m.box(.72, .90, 1.26, 1.34, 3.22, 3.33, 'amber', skip='rbk')
    m.box(0, 1.12, .48, .76, 3.24, 3.40, 'chrome', skip='r'); m.box(.92, 1.12, .48, .76, 2.88, 3.24, 'chrome', skip='rf')
    for k in range(5):
        x0 = .04 + k * .21
        for s in (1, -1): m.face([(s * (x0 + .09), .50, 3.408), (s * (x0 + .18), .62, 3.408), (s * (x0 + .09), .74, 3.408), (s * x0, .62, 3.408)], ('red', 'paint', 'gold')[k % 3], (0, .6, 0))
    m.fringe((0, .48, 3.38), (1.10, .48, 3.38), 9, .12, (0, .6, 0), ('chrome', 'gold'))
    # doors: diamond panel, gold strip, handle, step, mirror
    for s in (1, -1):
        d = lambda r, x: [(s * x, 1.18 - r * .62, 1.62), (s * x, 1.18, 1.62 + r), (s * x, 1.18 + r * .62, 1.62), (s * x, 1.18, 1.62 - r)]
        m.face(d(.25, 1.078), 'gold', IN); m.face(d(.18, 1.086), 'red', IN); m.face(d(.09, 1.094), 'gold', IN)
        m.box(*sorted((s * 1.02, s * 1.088)), 1.60, 1.66, 1.36, 3.05, 'gold', both=False, skip='bk')
        m.box(*sorted((s * 1.06, s * 1.10)), 1.48, 1.52, 1.98, 2.14, 'chrome', both=False)
    m.box(.86, 1.08, .52, .60, 1.36, 1.68, 'dark'); m.box(1.03, 1.14, 1.78, 2.16, 3.06, 3.11, 'chrome'); m.box(1.02, 1.05, 1.94, 1.98, 2.96, 3.08, 'dark')
    # chassis, tank, spare wheel, mudguards
    m.box(0, .46, .62, 1.0, -3.34, 3.2, 'dark', skip='rt'); 
    for s in (1, -1):   # round tank with straps
        m.limb((s * .84, .71, .30), (s * .84, .71, 1.12), .215, .215, 'chrome', 24)
        for z in (.50, .88): m.limb((s * .84, .71, z), (s * .84, .71, z + .05), .222, .222, 'gold', 24)
    m.box(.62, 1.10, .98, 1.02, -3.20, -.90, 'dark'); m.box(.78, 1.12, .30, 1.0, -3.24, -3.21, 'dark', skip='t'); m.box(.84, 1.06, .42, .60, -3.25, -3.24, 'gold', skip='f')
    # load bed: planked walls, posts, rails; the game adds the painted panels between them
    m.box(0, 1.09, 1.02, 2.74, -3.36, 1.18, 'paint', skip='r')
    m.box(0, 1.14, 1.0, 1.11, -3.40, 1.22, 'paint2', skip='r'); m.box(0, 1.14, 2.68, 2.80, -3.40, 1.22, 'paint2', skip='r')
    for z in (-3.38, -2.27, .05, 1.14): m.box(1.08, 1.145, 1.11, 2.68, z - .05, z + .05, 'gold', skip='rtb')
    m.box(1.04, 1.13, 1.11, 2.68, -3.42, -3.34, 'gold', skip='tbf')
    for z in (-3.0, -1.9, -.8, .3): m.box(1.11, 1.148, 2.71, 2.77, z - .05, z + .05, 'lampA', skip='r')
    m.fringe((1.142, 1.0, -.95), (1.142, 1.0, 1.2), 14, .17, BOX, ('chrome', 'gold')); m.fringe((1.142, 2.68, -3.3), (1.142, 2.68, 1.1), 20, .09, BOX, ('gold', 'red'))
    # load above the walls: sacks under a tarpaulin
    m.loft([[(1.0, 2.80, z0), (.72, 2.98, z0 + .1), (-.72, 2.98, z0 + .1), (-1.0, 2.80, z0)] if e else [(1.0, 2.80, z0), (.72, 2.98, z0 - .1), (-.72, 2.98, z0 - .1), (-1.0, 2.80, z0)] for z0, e in ((-3.2, 1), (1.05, 0))], 'dark')
    for z in (-2.4, -1.2, 0): m.loft([[(1.01, 2.80, z + d), (.725, 2.99, z + d), (-.725, 2.99, z + d), (-1.01, 2.80, z + d)] for d in (-.03, .03)], 'gold', caps=False)
    # tail
    m.box(0, 1.12, .56, .74, -3.44, -3.30, 'chrome', skip='r')
    for k in range(5):
        x0 = .32 + k * .16
        for s in (1, -1): m.face([(s * x0, .57, -3.445), (s * (x0 + .08), .57, -3.445), (s * (x0 + .14), .73, -3.445), (s * (x0 + .06), .73, -3.445)], 'red', (0, .6, 0))
    m.box(.70, 1.10, .77, .98, -3.40, -3.34, 'dark', skip='f'); m.box(.88, 1.08, .79, .96, -3.44, -3.38, 'lampR', skip='f'); m.box(.73, .85, .79, .96, -3.435, -3.38, 'amber', skip='f')
    finish([cab, m.object('trim')], 'truck', (2.3, 6.9, 3.05), 16000, [(.98, FRONT), (.98, -1.55), (.98, -2.6)], R, .28, soft=.02)

# ================================================================ Metrobus
def bus():
    R, AXLES = .48, (3.45, -3.25)
    sec = lambda z, w=0, t=0: (z, (1.10 - w, .34), (1.21 - w, .46), (1.23 - w, 1.42), (1.205 - w, 2.42 - t), (1.12 - w, 2.76 - t), (.92 - w, 2.90 - t), (0, 2.93 - t))
    m = Model(); m.shell(smooth([sec(-5.52, .10, .05), sec(-5.42, .01), sec(5.36, .01), sec(5.54, .12, .05)], .3, 3), rake=.05); body = m.object('bus')
    cut_arches(body, AXLES, 1.10, .58, .44, R)
    m = Model(); IN = (0, 1.6, 0); fz = lambda y: 5.54 - .05 * (y - .4)
    # face: wrap-round screen in a black mask, sign housing, lamps, bumper
    m.box(0, 1.08, 1.36, 2.84, 5.36, 5.55, 'dark', front=-.075, skip='rbk')
    m.pane([(0, 1.44, 5.553), (1.04, 1.44, 5.553), (1.02, 2.44, 5.503), (0, 2.44, 5.503)], IN, .02)
    m.pane([(1.10, 1.44, 5.50), (1.232, 1.44, 5.33), (1.215, 2.40, 5.28), (1.08, 2.40, 5.45)], IN, .02)
    m.box(0, .98, 2.49, 2.82, 5.30, 5.515, 'dark', skip='rk')
    for x in (.12, -.62): m.face([(x, 1.47, 5.565), (x + .035, 1.47, 5.565), (x + .42, 2.05, 5.536), (x + .385, 2.05, 5.536)], 'dark', IN)
    m.box(0, 1.17, .36, .66, 5.36, 5.592, 'dark', back=0, skip='rk'); m.box(1.17, 1.245, .36, .66, 4.95, 5.44, 'dark', skip='rk')
    m.box(.60, 1.13, .76, 1.06, 5.40, 5.565, 'dark', skip='rk'); m.box(.80, 1.10, .81, 1.00, 5.50, 5.59, 'lampF', skip='rbk'); m.box(.64, .76, .83, .98, 5.50, 5.58, 'amber', skip='rbk')
    m.box(0, .40, .98, 1.04, 5.48, 5.57, 'chrome', skip='rk'); m.box(0, .56, .72, .92, 5.48, 5.555, 'dark', skip='rk')
    m.box(1.13, 1.255, 1.86, 2.26, 5.46, 5.56, 'dark'); m.box(1.10, 1.17, 2.26, 2.32, 5.36, 5.54, 'dark')
    # sides: two-tone band, skirt line, sweep of the second colour behind the rear axle, doors
    for s in (1, -1):
        q = lambda pts, mat: m.face([(s * x, y, z) for x, y, z in pts], mat, IN)
        for y0, y1, mat in ((1.22, 1.40, 'paint2'), (1.40, 1.47, 'dark'), (2.40, 2.47, 'paint2')):
            x = 1.24 if y1 < 2 else 1.225
            q([(x, y0, -5.40), (x, y0, 5.28), (x, y1, 5.28), (x, y1, -5.40)], mat); q([(x, y1, -5.40), (x, y1, 5.28), (x - .05, y1 + .005, 5.28), (x - .05, y1 + .005, -5.40)], mat)
        q([(1.237, .60, -2.55), (1.237, .60, -2.05), (1.239, 1.22, -1.05), (1.239, 1.22, -1.95)], 'paint2'); q([(1.237, .60, -1.85), (1.237, .60, -1.65), (1.239, 1.22, -.65), (1.239, 1.22, -.85)], 'gold')
        q([(1.238, .57, -2.6), (1.238, .57, 2.8), (1.238, .60, 2.8), (1.238, .60, -2.6)], 'dark')
        for z in (-4.6, -1.5, 2.2, 4.3): q([(1.232, .60, z - .012), (1.232, .60, z + .012), (1.236, 1.22, z + .012), (1.236, 1.22, z - .012)], 'dark')
        for k in range(1, 9):   # window pillars between the panes the game paints on
            z = -5.3 + 9.46 * k / 9
            if not -.1 < z < 1.4: m.box(*sorted((s * 1.20, s * 1.248)), 1.49, 2.39, z - .035, z + .035, 'dark', both=False, skip='tb')
        # the arches get a lip
        for z in AXLES:
            a = [(R + .60 * math.sin(t), z + .60 * math.cos(t)) for t in [math.radians(d) for d in range(0, 181, 10)]]; b = [(R + (y - R) * 1.12, z + (c - z) * 1.12) for y, c in a]
            for i in range(18): q([(1.24, *a[i]), (1.24, *a[i + 1]), (1.24, *b[i + 1]), (1.24, *b[i])], 'dark')
        # middle doors, front door on the kerb side only
        for z0, z1 in ([(-.05, 1.35)] + ([(4.22, 5.10)] if s > 0 else [])):
            m.box(*sorted((s * 1.18, s * 1.246)), .46, 2.40, z0, z1, 'dark', both=False, skip='b' + ('r' if s > 0 else 'l'))
            half = (z1 - z0) / 2
            for k in (0, 1):
                a, b = z0 + k * half + .05, z0 + (k + 1) * half - .05
                q([(1.253, .60, a), (1.253, .60, b), (1.253, 2.32, b), (1.253, 2.32, a)], 'glass'); q([(1.26, 1.18, a), (1.26, 1.18, b), (1.26, 1.24, b), (1.26, 1.24, a)], 'chrome')
    # tail: window mask, engine louvres, lamp towers, bumper
    m.box(0, 1.06, 1.46, 2.42, -5.548, -5.44, 'dark', skip='rf'); m.box(0, .76, .96, 1.28, -5.555, -5.44, 'dark', skip='rf')
    m.box(0, .72, .70, .92, -5.54, -5.44, 'dark', skip='rf')
    for y in (.74, .79, .84, .89): m.box(0, .70, y - .012, y + .012, -5.56, -5.50, 'chrome', skip='rbf')
    m.box(.88, 1.13, .72, 1.40, -5.56, -5.40, 'dark', skip='rf'); m.box(.91, 1.10, .74, 1.12, -5.59, -5.50, 'lampR', skip='rf'); m.box(.91, 1.10, 1.24, 1.37, -5.59, -5.50, 'amber', skip='rf'); m.box(.91, 1.10, 1.14, 1.22, -5.585, -5.50, 'chrome', skip='rf')
    m.box(0, 1.17, .36, .66, -5.59, -5.36, 'dark', skip='r'); m.box(1.17, 1.245, .36, .66, -5.44, -4.95, 'dark', skip='rf')
    m.box(-.80, -.72, .28, .34, -5.58, -5.2, 'chrome', both=False)
    # roof: two cooling units with grilles, hatches, side fairings
    for z in (2.0, -2.6):
        m.box(0, .72, 2.90, 3.12, z - 1.1, z + 1.1, 'paint2', front=-.18, back=.18, skip='rb')
        m.box(.14, .60, 3.12, 3.15, z - .75, z - .10, 'dark', skip='b'); m.box(.14, .60, 3.12, 3.15, z + .10, z + .75, 'dark', skip='b')
    m.box(0, .40, 2.91, 2.98, -.75, .15, 'dark', skip='rb'); m.box(.86, .94, 2.86, 3.0, -4.6, 4.4, 'paint', front=-.3, back=.3, skip='b')
    finish([body, m.object('trim')], 'bus', (2.52, 11.2, 3.16), 16000, [(1.08, z) for z in AXLES], R, .28, soft=.025)

if __name__ == '__main__': hatch(); rickshaw(); truck(); bus()
