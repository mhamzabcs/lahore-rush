"""Fruit cart (rehri). Writes assets/cart.glb (then run `node build.mjs`).
usage: blender -b --factory-startup -P tools/build_cart.py [-- preview_dir]
Frame: +x along the cart, -y = the side that faces the road, +z up, metres, ground at z = 0.
Colours here are only for the previews: the game has its own (`COL` and `CLOTH` under "fruit carts" in src/10_world.js), and tints `cloth` per cart.
"""
import bpy, bmesh, math, os, random, sys
from mathutils import Matrix, Vector

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MATS = {'wood': (.36, .17, .07), 'plank': (.55, .30, .13), 'iron': (.05, .05, .06), 'orange': (1, .30, .02), 'banana': (1, .72, .06),
        'stem': (.16, .22, .04), 'cloth': (.75, .06, .05), 'trim': (.9, .82, .62), 'bulb': (1, .9, .6)}
IDX = {k: i for i, k in enumerate(MATS)}
bpy.ops.wm.read_factory_settings(use_empty=True)
for name, c in MATS.items():
    m = bpy.data.materials.new(name); m.diffuse_color = (*c, 1)
bm = bmesh.new()
random.seed(7)

def face(pts, mat, away=None):
    """one flat face; `away` = a point it must look away from (for the lighting; the game draws carts two-sided)"""
    f = bm.faces.new([bm.verts.new(p) for p in pts]); f.material_index = IDX[mat]; f.normal_update()
    if away is not None and f.normal.dot(f.calc_center_median() - Vector(away)) < 0: f.normal_flip()
    return f
def bar(a, b, w, h, mat, caps=False, side=(0, 1, 0)):
    """square bar from a to b, `w` wide along `side`"""
    a, b = Vector(a), Vector(b); d = (b - a).normalized(); s = Vector(side); s = (s - d * s.dot(d)).normalized(); u = d.cross(s)
    ring = [(s * i * w + u * j * h) / 2 for i, j in ((-1, -1), (1, -1), (1, 1), (-1, 1))]; mid = (a + b) / 2
    for k in range(4): face([a + ring[k], b + ring[k], b + ring[(k + 1) % 4], a + ring[(k + 1) % 4]], mat, mid)
    if caps:
        face([a + r for r in ring], mat, mid); face([b + r for r in ring], mat, mid)

# ---------------------------------------------------------------- wheels, axles, frame
N = 10; R = .29; AXLE = R * math.cos(math.pi / N)                         # stands on a flat of the ten-sided tyre
for x in (-.56, .56):
    bar((x, -.40, AXLE), (x, .40, AXLE), .05, .05, 'iron')
    for s in (1, -1):
        y0, y1 = s * .385, s * .445                                        # inner and outer face of the rim
        at = lambda k, r, y: (x + r * math.cos(k * math.tau / N), y, AXLE + r * math.sin(k * math.tau / N))
        for k in range(N):
            face([at(k, R, y0), at(k + 1, R, y0), at(k + 1, R, y1), at(k, R, y1)], 'iron', (x, (y0 + y1) / 2, AXLE))   # iron tyre
            face([at(k, R, y1), at(k + 1, R, y1), at(k + 1, R * .8, y1), at(k, R * .8, y1)], 'plank', (x, 0, AXLE))    # wooden rim
        for k in range(4):                                                 # eight spokes: four flat bars through the hub
            a = (k + .5) * math.pi / 4; d = Vector((math.cos(a), 0, math.sin(a))) * R * .84; n = Vector((-math.sin(a), 0, math.cos(a))) * .019; c = Vector((x, s * (.43 - k * .001), AXLE))
            face([c - d - n, c + d - n, c + d + n, c - d + n], 'plank', (x, 0, AXLE))
        face([(x + .055 * math.cos(k * math.tau / 6), s * .455, AXLE + .055 * math.sin(k * math.tau / 6)) for k in range(6)], 'iron', (x, 0, AXLE))
for s in (1, -1): bar((-.88, s * .33, .60), (.88, s * .33, .60), .07, .10, 'wood')
for x in (-.56, .56):
    for s in (1, -1): face([(x - .07, s * .33, .56), (x + .07, s * .33, .56), (x, s * .33, AXLE - .04)], 'wood', (x, 0, AXLE))   # axle brackets

# ---------------------------------------------------------------- deck with raised sides, push handles
DECK = .70
face([(-.88, -.46, DECK), (.88, -.46, DECK), (.88, .46, DECK), (-.88, .46, DECK)], 'plank', (0, 0, 0))
for s in (1, -1): bar((-.90, s * .46, DECK + .035), (.90, s * .46, DECK + .035), .035, .19, 'wood', True)
for s in (1, -1): bar((s * .885, -.445, DECK + .035), (s * .885, .445, DECK + .035), .035, .19, 'wood', side=(1, 0, 0))
for s in (1, -1): bar((.88, s * .30, .64), (1.0, s * .30, .80), .04, .04, 'wood')
bar((1.0, -.36, .80), (1.0, .36, .80), .04, .04, 'wood', side=(1, 0, 0))

# ---------------------------------------------------------------- canopy: four posts, sagging cloth with a scalloped fringe
TOP = 2.18; PX, PY = .84, .43
for x in (-PX, PX):
    for y in (-PY, PY): bar((x, y, DECK - .05), (x, y, TOP - .10), .04, .04, 'wood')
CX, CY, NX, NY = .98, .55, 4, 4
def cloth(i, j):
    u, v = 2 * i / NX - 1, 2 * j / NY - 1
    sag = .13 * (1 - u * u) * (1 - .35 * v * v) + .07 * (1 - v * v)
    return Vector((u * CX, v * CY, TOP - sag))
for i in range(NX):
    for j in range(NY): face([cloth(i, j), cloth(i + 1, j), cloth(i + 1, j + 1), cloth(i, j + 1)], 'cloth', (0, 0, 0))
edge = [cloth(i, 0) for i in range(NX + 1)] + [cloth(NX, j) for j in range(1, NY + 1)] + [cloth(i, NY) for i in range(NX - 1, -1, -1)] + [cloth(0, j) for j in range(NY - 1, 0, -1)]
for k, a in enumerate(edge):
    b = edge[(k + 1) % len(edge)]; m = (a + b) / 2
    face([a, b, b - Vector((0, 0, .07)), m - Vector((0, 0, .15)), a - Vector((0, 0, .07))], 'trim' if k % 2 else 'cloth', (0, 0, m.z))

# ---------------------------------------------------------------- fruit
def orange(x, y, z, r=.1):
    """five-sided ball, open underneath where nobody sees it"""
    t = random.random() * 6; c = Vector((x, y, z))
    ring = lambda lat, off: [c + r * Vector((math.cos(lat) * math.cos(t + (k + off) * math.tau / 5), math.cos(lat) * math.sin(t + (k + off) * math.tau / 5), math.sin(lat))) for k in range(5)]
    hi, lo = ring(.62, 0), ring(-.45, .5)
    for k in range(5):
        n = (k + 1) % 5
        face([c + Vector((0, 0, r)), hi[k], hi[n]], 'orange', c); face([hi[k], lo[k], hi[n]], 'orange', c); face([hi[n], lo[k], lo[n]], 'orange', c)
for layer, (nx, ny) in enumerate(((4, 3), (3, 2), (2, 1))):
    for i in range(nx):
        for j in range(ny):
            if layer == 0 and j and 0 < i < nx - 1: continue               # buried, or out of sight at the back
            orange(-.42 + (i - (nx - 1) / 2) * .19, (j - (ny - 1) / 2) * .2, DECK + .07 + layer * .14)

def bunch(x, y, z, turn, size=1.3, n=4):
    """a hand of bananas: fanned out from one stem at the top, bowing outwards, dark tips; z = its lowest point"""
    M = Matrix.Translation((x, y, z)) @ Matrix.Rotation(turn, 4, 'Z') @ Matrix.Scale(size, 4)
    for k in range(n):
        a = (k - (n - 1) / 2) * .66
        out, side, rings = Vector((math.sin(a), -math.cos(a), 0)), Vector((math.cos(a), math.sin(a), 0)), []
        for o, h, t in ((.015, .31, .015), (.115, .25, .034), (.19, .13, .036), (.185, .015, .011)):   # distance out, height, thickness
            c = out * o + Vector((0, 0, h)); rings.append([M @ (c + side * t + out * t * .6), M @ (c - side * t + out * t * .6), M @ (c - out * t)])
        for p0, p1 in zip(rings, rings[1:]):
            mid = sum(p0 + p1, Vector()) / 6
            for e in range(3): face([p0[e], p1[e], p1[(e + 1) % 3], p0[(e + 1) % 3]], 'banana', mid)
        face(rings[-1], 'stem', M @ Vector((0, 0, .3)))
    bar(M @ Vector((0, 0, .27)), M @ Vector((0, .01, .37)), .05, .05, 'stem')
bunch(.22, -.06, DECK, -.25); bunch(.62, -.06, DECK, .25)
bunch(.42, -.24, 1.55, 0)                                                 # one hangs from the cloth

# ---------------------------------------------------------------- bulb on a cord, under the middle of the cloth
cz = cloth(NX // 2, NY // 2).z
bar((0, 0, cz), (0, 0, 1.80), .012, .012, 'iron')
b = bmesh.ops.create_uvsphere(bm, u_segments=4, v_segments=2, radius=.06)['verts']
for v in b: v.co += Vector((0, 0, 1.76))
for f in {f for v in b for f in v.link_faces}: f.material_index = IDX['bulb']

# ---------------------------------------------------------------- clean, check, export
bmesh.ops.triangulate(bm, faces=bm.faces)
me = bpy.data.meshes.new('cart')
for m in MATS: me.materials.append(bpy.data.materials[m])
bm.to_mesh(me); bm.free()
cart = bpy.data.objects.new('cart', me); bpy.context.collection.objects.link(cart)
co = [v.co for v in me.vertices]; size = [(min(c[i] for c in co), max(c[i] for c in co)) for i in range(3)]
count = {m: sum(p.material_index == i for p in me.polygons) for m, i in IDX.items()}
print('CART tris', len(me.polygons), count, 'bounds', [tuple(round(v, 3) for v in s) for s in size])
assert len(me.polygons) <= 930 and max(map(abs, size[0])) <= 1.03 and max(map(abs, size[1])) <= .56 and 0 <= size[2][0] < .01 and size[2][1] <= 2.21, 'cart is too big'
cart.select_set(True); bpy.context.view_layer.objects.active = cart
bpy.ops.export_scene.gltf(filepath=os.path.join(ROOT, 'assets', 'cart.glb'), export_format='GLB', export_normals=False, export_texcoords=False, use_selection=True)

# ---------------------------------------------------------------- optional previews
if '--' in sys.argv:
    out = sys.argv[sys.argv.index('--') + 1]
    sc = bpy.context.scene; sc.render.engine = 'BLENDER_WORKBENCH'; sc.view_settings.view_transform = 'Standard'; sc.render.resolution_x, sc.render.resolution_y = 800, 700
    sh = sc.display.shading; sh.light = 'STUDIO'; sh.color_type = 'MATERIAL'; sh.show_cavity = True; sh.show_shadows = True
    cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam; cam.data.lens = 50
    for name, loc in {'front': (0, -5, 1.3), 'side': (5, 0, 1.3), 'rear': (0, 5, 1.3), 'threequarter': (-3.1, -3.6, 2.5)}.items():
        cam.location = loc; cam.rotation_euler = (Vector((0, 0, 1.08)) - Vector(loc)).to_track_quat('-Z', 'Y').to_euler()
        sc.render.filepath = os.path.join(out, name + '.png'); bpy.ops.render.render(write_still=True)
