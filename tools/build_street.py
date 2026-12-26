"""Street pieces: shopfront bays, shutter, awning, balcony, AC unit, roof tank. Writes assets/street.glb (then run `node build.mjs`).
usage: blender -b --factory-startup -P tools/build_street.py [-- preview_dir]
Frame: x = along the front, seen from the street left to right, y = up, z = out from the wall, origin on the wall.
glass, door, shutter: 1 x 1 opening that the game stretches to a painted bay. awning, balcony: 1 wide, repeated along the front.
Depths, balcony heights, ac and tank are in metres. Placement: shop() in src/10_world.js.
"""
import bpy, math, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_traffic as T
from build_traffic import Model, P

for name, c in {'wall': (.45, .33, .22), 'frame': (.07, .06, .06), 'cloth': (.5, .05, .04), 'stripe': (.75, .68, .5), 'under': (.6, .25, .1), 'stone': (.5, .46, .4), 'iron': (.09, .10, .13),
                'slat': (.32, .35, .4), 'slat2': (.2, .22, .26), 'shell': (.62, .64, .64), 'tank': (.1, .25, .5)}.items():
    T.IDX[name] = len(T.MATS); T.MATS[name] = c
    bpy.data.materials.new(name).diffuse_color = (*c, 1)
pieces = []
def done(m, name):
    ob = m.object(name); pieces.append(ob); print(name, 'tris', len(ob.data.polygons))
box = lambda m, *a, skip='k': m.box(*a, both=False, skip=skip)

m = Model()                                                                   # display window over a low tiled wall
box(m, 0, 1, 0, .17, 0, .16, 'wall', skip='klrtb'); box(m, 0, 1, .17, .20, 0, .26, 'stone', skip='klr')
for x in (0, .965): box(m, x, x + .035, .20, 1, 0, .16, 'frame', skip='ktb')
box(m, .035, .965, .74, .775, 0, .10, 'frame', skip='klr'); box(m, .49, .51, .20, .74, 0, .08, 'frame', skip='ktb'); box(m, 0, 1, .965, 1, 0, .20, 'frame', skip='klrt')
done(m, 'glass')

m = Model()                                                                   # doorway: panels, jambs, head, step
for x in (0, .82): box(m, x, x + .18, 0, .84, 0, .12, 'wall', skip='ktb')
for x in (.17, .79): box(m, x, x + .04, 0, .84, 0, .20, 'frame', skip='ktb')
box(m, 0, 1, .82, .87, 0, .24, 'stone', skip='klr'); box(m, .12, .88, 0, .045, 0, .55, 'stone', skip='kb'); box(m, 0, 1, .965, 1, 0, .20, 'frame', skip='klrt')
done(m, 'door')

m = Model(); N = 9                                                            # rolled-down shutter: ribs, guides, drum box, bottom rail
for k in range(N):
    y0, y1 = .05 + k * .84 / N, .05 + (k + 1) * .84 / N; ym = y0 + (y1 - y0) * .7
    m.face([(.04, y0, .05), (.96, y0, .05), (.96, ym, .11), (.04, ym, .11)], 'slat', (.5, .5, -9)); m.face([(.04, ym, .11), (.96, ym, .11), (.96, y1, .05), (.04, y1, .05)], 'slat2', (.5, .5, -9))
box(m, .04, .96, 0, .05, 0, .13, 'iron', skip='klrb')
for x in (0, .96): box(m, x, x + .04, 0, .89, 0, .16, 'frame', skip='ktb')
box(m, 0, 1, .89, 1, 0, .30, 'slat2', skip='kt'); done(m, 'shutter')

m = Model(); D, OUT, V = .55, 1.8, .24                                        # striped awning with a scalloped edge, origin at its top edge
for k in range(4):
    a, b, mat = k / 4, (k + 1) / 4, 'stripe' if k % 2 else 'cloth'; c = (a + b) / 2
    m.face([(a, 0, 0), (b, 0, 0), (b, -D, OUT), (a, -D, OUT)], mat, (.5, -5, 0))
    m.face([(a, -D, OUT), (b, -D, OUT), (b, -D - V, OUT), (c, -D - V - .13, OUT), (a, -D - V, OUT)], mat, (.5, -D, 0))
m.face([(0, -.02, 0), (1, -.02, 0), (1, -D - .02, OUT), (0, -D - .02, OUT)], 'under', (.5, 5, 0)); m.face([(0, -D, OUT - .01), (1, -D, OUT - .01), (1, -D - V, OUT - .01), (0, -D - V, OUT - .01)], 'under', (.5, -D, 9))
done(m, 'awning')

m = Model()                                                                   # balcony: slab on a bracket, iron railing
box(m, 0, 1, 0, .12, 0, 1.0, 'stone', skip='klr'); box(m, 0, 1, .12, .17, .93, 1.05, 'stone', skip='klrb')
for s0 in (0,):
    q = [(.46, 0, 0), (.46, 0, .75), (.46, -.42, 0)]; r = [(.54, y, z) for x, y, z in q]
    m.face(q, 'stone', (.5, -.1, .2)); m.face(r, 'stone', (.5, -.1, .2)); m.face([q[1], r[1], r[2], q[2]], 'stone', (.5, 0, 0))
box(m, 0, 1, .92, .99, .94, 1.03, 'iron', skip='klr'); box(m, 0, .035, .17, .95, .95, 1.01, 'iron', skip='ktb')
for k in range(1, 6): box(m, k / 6 + .008, k / 6 + .026, .17, .92, .97, .99, 'iron', skip='ktb')
done(m, 'balcony')
m = Model()                                                                   # its end, for the x = 0 side; both faces show
box(m, -.03, 0, 0, .17, 0, 1.05, 'stone', skip='kr'); box(m, -.03, .02, .92, .99, 0, 1.03, 'iron', skip='k')
for z in (.2, .4, .6, .8): box(m, -.02, 0, .17, .92, z - .012, z + .012, 'iron', skip='tb')
done(m, 'balconyEnd')

m = Model()                                                                   # outdoor AC unit on brackets, origin at its bottom middle
m.box(-.46, .46, 0, .64, .10, .44, 'shell', both=False, skip='k')
at = lambda r, k, z: (-.13 + r * math.cos((k + .5) * math.tau / 8), .32 + r * math.sin((k + .5) * math.tau / 8), z)
m.face([at(.27, k, .446) for k in range(8)], 'frame', (0, .3, 0)); m.face([at(.21, k, .452) for k in range(0, 8, 2)], 'slat2', (0, .3, 0)); m.face([at(.08, k, .458) for k in range(0, 8, 2)], 'shell', (0, .3, 0))
for y in (.12, .24, .36, .48): m.face([(.20, y, .446), (.41, y, .446), (.41, y + .05, .446), (.20, y + .05, .446)], 'slat2', (0, .3, 0))
for x in (-.36, .32): box(m, x, x + .04, -.05, 0, 0, .46, 'iron', skip='kt')
box(m, .47, .51, -.7, .25, .02, .06, 'frame', skip='ktb'); done(m, 'ac')

m = Model(); R = lambda r, y: [(r * math.cos((k + .5) * math.tau / 9), y, r * math.sin((k + .5) * math.tau / 9)) for k in range(9)]     # roof tank on a steel stand
m.loft([R(.80, .62), R(.80, 1.22), R(.86, 1.25), R(.86, 1.33), R(.80, 1.36), R(.80, 1.86), R(.34, 2.10)], 'tank', caps=False); m.loft([R(.36, 2.08), R(.30, 2.18)], 'frame')
box(m, -.78, .78, .52, .62, -.78, .78, 'stone', skip='')
for x in (-.72, .62):
    for z in (-.72, .62): box(m, x, x + .1, -.1, .52, z, z + .1, 'iron', skip='tb')
box(m, .82, .88, -.1, .80, -.03, .03, 'slat', skip='b'); done(m, 'tank')

bpy.ops.object.select_all(action='DESELECT')
for o in pieces: o.select_set(True)
bpy.ops.export_scene.gltf(filepath=os.path.join(T.ROOT, 'assets', 'street.glb'), export_format='GLB', export_normals=False, export_texcoords=False, use_selection=True)
if '--' in sys.argv:
    # a mock shopfront: three bays under an awning, balcony above, AC units, tank on the roof
    out = sys.argv[sys.argv.index('--') + 1]; by = {o.name: o for o in pieces}
    def put(n, x, y, z, sx=1, sy=1):
        o = by[n].copy(); bpy.context.collection.objects.link(o); o.location = P(x, y, z); o.scale = (sx, 1, sy)
    for i, n in enumerate(('glass', 'door', 'shutter')): put(n, i * 3 - 4.5, 0, 0, 3, 2.9)
    for k in range(4): put('awning', k * 2.25 - 4.5, 3.5, 0, 2.25)
    for k in range(3): put('balcony', k * 2 - 4.2, 5, 0, 2)
    put('balconyEnd', -4.2, 5, 0); put('balconyEnd', 1.8, 5, 0, -1); put('ac', 3.2, 5.2, 0); put('tank', -2.5, 8, -2); put('ac', 2.5, 8.05, -2)
    w = Model(); w.box(-4.6, 4.6, 0, 8, -5, 0, 'wall', both=False); w.object('mock')
    for o in pieces: o.hide_render = True
    sc = bpy.context.scene; sc.render.engine = 'BLENDER_WORKBENCH'; sc.view_settings.view_transform = 'Standard'; sc.render.resolution_x, sc.render.resolution_y = 800, 600
    sh = sc.display.shading; sh.light = 'STUDIO'; sh.color_type = 'MATERIAL'; sh.show_cavity = True; sh.show_shadows = True; sh.show_backface_culling = True
    sc.world = bpy.data.worlds.new('w'); sh.background_type = 'VIEWPORT'; sh.background_color = (.3, .32, .36)
    cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam; cam.data.lens = 40
    for name, loc, to in (('front', (0, 4, 17), (0, 4.6, 0)), ('side', (16, 4, 2.5), (0, 4.6, 0)), ('threequarter', (9, 2, 13), (0, 4.4, 0)), ('low', (-6, 1.6, 6), (-.5, 2.6, 0)), ('top', (7, 13, 9), (0, 7, -1)), ('rail', (-7, 6.4, 5), (-1.5, 5.3, 0))):
        cam.location = P(*loc); cam.rotation_euler = (P(*to) - cam.location).to_track_quat('-Z', 'Y').to_euler(); sc.render.filepath = os.path.join(out, f'street-{name}.png'); bpy.ops.render.render(write_still=True)
