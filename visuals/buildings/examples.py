"""Night previews of candidate buildings for review; not used by the game.
usage: blender -b --factory-startup -P visuals/buildings/examples.py -- hospital|market|fort [out_dir]
Frame: x along the street, y away from it (front wall at y = 0), z up, metres."""
import bpy, math, os, random, sys
from mathutils import Vector
args = sys.argv[sys.argv.index('--') + 1:]
WHICH = args[0]; OUT = args[1] if len(args) > 1 else os.path.dirname(os.path.abspath(__file__))
R = random.Random(7)
bpy.ops.wm.read_factory_settings(use_empty=True)
S = bpy.context.scene; M = {}; G = {}

def mat(name, col, rough=.8, metal=0, emit=0, tex=None):
    m = bpy.data.materials.new(name); m.use_nodes = True; n = m.node_tree.nodes; l = m.node_tree.links; b = n['Principled BSDF']
    b.inputs['Base Color'].default_value = (*col, 1); b.inputs['Roughness'].default_value = rough; b.inputs['Metallic'].default_value = metal
    if emit: b.inputs['Emission Color'].default_value = (*col, 1); b.inputs['Emission Strength'].default_value = emit
    if tex:
        co = n.new('ShaderNodeNewGeometry'); sep = n.new('ShaderNodeSeparateXYZ'); com = n.new('ShaderNodeCombineXYZ'); add = n.new('ShaderNodeMath')
        l.new(co.outputs['Position'], sep.inputs[0]); l.new(sep.outputs[0], add.inputs[0]); l.new(sep.outputs[1], add.inputs[1]); l.new(add.outputs[0], com.inputs[0]); l.new(sep.outputs[2], com.inputs[1])
        no = n.new('ShaderNodeTexNoise'); no.inputs['Scale'].default_value = .6; no.inputs['Detail'].default_value = 9; l.new(co.outputs['Position'], no.inputs['Vector'])
        ramp = n.new('ShaderNodeMapRange'); ramp.inputs[1].default_value = .3; ramp.inputs[2].default_value = .7; ramp.inputs[3].default_value = .55; ramp.inputs[4].default_value = 1.15; l.new(no.outputs[0], ramp.inputs[0])
        mix = n.new('ShaderNodeVectorMath'); mix.operation = 'SCALE'; l.new(ramp.outputs[0], mix.inputs['Scale']); mix.inputs[0].default_value = col
        if tex == 'brick':
            br = n.new('ShaderNodeTexBrick'); br.inputs['Scale'].default_value = 1; br.inputs['Brick Width'].default_value = .46; br.inputs['Row Height'].default_value = .15; br.inputs['Mortar Size'].default_value = .012
            br.inputs['Color1'].default_value = (*col, 1); br.inputs['Color2'].default_value = (*[c * .6 for c in col], 1); br.inputs['Mortar'].default_value = (.23, .19, .16, 1)
            l.new(com.outputs[0], br.inputs['Vector']); l.new(br.outputs['Color'], mix.inputs[0])
            bp = n.new('ShaderNodeBump'); bp.inputs['Strength'].default_value = .5; bp.inputs['Distance'].default_value = .02; bp.invert = True; l.new(br.outputs['Fac'], bp.inputs['Height']); l.new(bp.outputs[0], b.inputs['Normal'])
        l.new(mix.outputs[0], b.inputs['Base Color'])
    M[name] = m
mat('brick', (.33, .085, .045), tex='brick'); mat('conc', (.46, .40, .32), tex='n'); mat('plaster', (.42, .31, .17), tex='n'); mat('plasterG', (.18, .30, .27), tex='n'); mat('plasterP', (.42, .20, .15), tex='n')
mat('stone', (.50, .36, .22), .85, tex='n'); mat('stone2', (.36, .20, .12), .85, tex='n'); mat('room', (.62, .58, .48)); mat('roomB', (.4, .5, .55)); mat('dark', (.02, .02, .025), .5); mat('iron', (.05, .055, .06), .45, .7)
mat('glass', (.015, .025, .035), .06, .3); mat('steel', (.35, .36, .38), .4, .6); mat('pave', (.15, .14, .13), .55, tex='n'); mat('road', (.022, .022, .025), .12); mat('white', (.7, .7, .68)); mat('green', (.03, .09, .02), .7, tex='n'); mat('trunk', (.10, .06, .035))
mat('tubeW', (.85, .95, 1), emit=16); mat('tubeY', (1, .72, .38), emit=14); mat('teal', (.08, .85, .65), emit=5); mat('red', (1, .05, .03), emit=5); mat('pharm', (.05, .8, .2), emit=1.6); mat('bake', (1, .42, .05), emit=1.4); mat('mob', (.08, .3, 1), emit=2.0); mat('ink', (1, 1, 1), emit=4); mat('tank', (.05, .16, .36), .5)
GOODS = []
for i, c in enumerate([(.7, .1, .08), (.8, .6, .1), (.1, .4, .6), (.75, .75, .7), (.2, .5, .2), (.6, .25, .5)]): mat(f'g{i}', c, .5); GOODS.append(f'g{i}')

CURTAINS = ['room', 'roomB', 'white'] if WHICH == 'hospital' else ['room', 'white', 'g0', 'g4']
def poly(m, vs, fs): v, f = G.setdefault(m, ([], [])); o = len(v); v += vs; f += [tuple(i + o for i in q) for q in fs]
def box(m, x0, x1, y0, y1, z0, z1): poly(m, [(x, y, z) for z in (z0, z1) for y in (y0, y1) for x in (x0, x1)], [(0, 2, 3, 1), (4, 5, 7, 6), (0, 1, 5, 4), (2, 6, 7, 3), (0, 4, 6, 2), (1, 3, 7, 5)])
def lathe(m, cx, cy, prof, n=32, rf=lambda a: 1):
    vs = [(cx + r * rf(2 * math.pi * k / n) * math.cos(2 * math.pi * k / n), cy + r * rf(2 * math.pi * k / n) * math.sin(2 * math.pi * k / n), z) for r, z in prof for k in range(n)]
    poly(m, vs, [(j * n + k, j * n + (k + 1) % n, (j + 1) * n + (k + 1) % n, (j + 1) * n + k) for j in range(len(prof) - 1) for k in range(n)])
def text(s, m, x, z, y, size, ext=.06):
    c = bpy.data.curves.new(s, 'FONT'); c.body = s; c.size = size; c.extrude = ext; c.align_x = 'CENTER'; c.align_y = 'CENTER'; o = bpy.data.objects.new(s, c); o.location = (x, y, z); o.rotation_euler = (math.pi / 2, 0, 0); o.data.materials.append(M[m]); S.collection.objects.link(o)
def lamp(x, y, z, e, col=(1, .9, .75), size=.6, to=None):
    d = bpy.data.lights.new('l', 'SPOT' if to else 'POINT'); d.energy = e; d.color = col; d.shadow_soft_size = size; o = bpy.data.objects.new('l', d); o.location = (x, y, z); S.collection.objects.link(o)
    if to: d.spot_size = 1.5; d.spot_blend = .8; o.rotation_euler = (Vector(to) - Vector((x, y, z))).to_track_quat('-Z', 'Y').to_euler()
def room(x0, x1, y, z0, z1, d=3, lit=None, deco=True):
    """A window opening: a real room behind it when lit, dark glass when not."""
    if not lit: box('glass', x0, x1, y, y + .03, z0, z1); return
    w = 'roomB' if lit == 'tubeW' else 'room'
    poly(w, [(x0, y, z0), (x1, y, z0), (x1, y + d, z0), (x0, y + d, z0), (x0, y, z1), (x1, y, z1), (x1, y + d, z1), (x0, y + d, z1)], [(3, 2, 6, 7), (0, 3, 7, 4), (1, 5, 6, 2), (0, 1, 2, 3), (4, 7, 6, 5)])
    c = (x0 + x1) / 2; box(lit, c - .55, c + .55, y + d * .5, y + d * .5 + .07, z1 - .10, z1 - .04)
    if not deco: return
    if R.random() < .6: box(R.choice(CURTAINS), x0, x0 + (x1 - x0) * R.uniform(.2, .45), y + .12, y + .16, z0, z1)
    if R.random() < .5: a = R.uniform(x0, x1 - .5); box('dark', a, a + .5, y + d - .5, y + d, z0, z0 + .9)
def tree(x, y, h):
    lathe('trunk', x, y, [(.22, 0), (.14, h * .55)], 8)
    for _ in range(420):
        a, b, r = R.uniform(0, 6.28), R.uniform(-1, 1), R.random() ** .4 * h * .33; q = math.sqrt(1 - b * b); p = Vector((x + r * q * math.cos(a), y + r * q * math.sin(a), h * .68 + r * b * .8))
        u = Vector((R.gauss(0, 1), R.gauss(0, 1), R.gauss(0, 1))).normalized() * .34; v = u.orthogonal().normalized() * .24; poly('green', [tuple(p - u), tuple(p + v), tuple(p + u), tuple(p - v)], [(0, 1, 2, 3)])
def ac(x, y, z): box('white', x, x + .85, y - .45, y - .05, z, z + .6); lathe('dark', x + .3, y - .46, [(.01, z + .3)], 3); box('dark', x + .08, x + .55, y - .47, y - .45, z + .06, z + .54)
def street(w=90): box('pave', -w, w, -5, 40, -.2, 0); box('conc', -w, w, -5.3, -5, -.2, .02); box('road', -w, w, -40, -5.3, -.35, -.18)

street()
if WHICH == 'hospital':
    F, N = 3.7, 5
    for x0, x1 in ((-34, -9), (9, 30)):
        box('conc', x0, x1, 6, 16, 0, N * F + 1.2)
        for f in range(N):
            z = f * F; box('conc', x0, x1, 2.2, 6, z, z + 1.15); box('conc', x0, x1, 2.2, 6, z + 3.05, z + F); box('conc', x0, x1, 1.75, 2.2, z + 2.95, z + 3.12)
            n = round((x1 - x0) / 2.1); w = (x1 - x0) / n
            for k in range(n):
                a = x0 + k * w; lit = R.choices([None, 'tubeW', 'tubeY'], [.42, .45, .13])[0]; room(a, a + w, 2.6, z + 1.15, z + 3.05, 3, lit); box('steel', a - .04, a + .04, 2.45, 2.6, z + 1.15, z + 3.05)
                if k % 4 == 0: box('brick', a - .3, a + .3, 1.95, 2.7, z, z + F)
            if f and R.random() < .8: ac(R.uniform(x0 + 2, x1 - 2), 2.2, z + .3)
        box('conc', x0, x1, 1.9, 2.4, N * F, N * F + 1.1)
    box('brick', -9, 9, 0, 10, 4.2, 22); box('brick', -9, -6, 0, 10, 0, 4.2); box('brick', 6, 9, 0, 10, 0, 4.2); box('conc', -9.15, 9.15, -.15, 10, 22, 22.45)
    box('brick', 30, 34.5, .6, 14, 0, 20.6); box('conc', 29.9, 34.6, .5, 14, 20.6, 20.95)
    text('JINNAH', 'teal', 0, 19.2, -.1, 2.6); text('HOSPITAL', 'teal', 0, 16.0, -.1, 2.6)
    room(-6, 6, 2, 0, 3.7, 7, 'tubeW', False); lamp(-3, 4.5, 3, 200, (.85, .95, 1)); lamp(3, 4.5, 3, 200, (.85, .95, 1)); box('white', -4, 1, 6.5, 7.2, 0, 1.1)
    for x in (-4, -1.3, 1.3, 4): box('steel', x - .05, x + .05, 1.9, 2, 0, 3.7); box('tubeW', x - .6, x + .6, 4, 4.1, 3.5, 3.58)
    box('conc', -8, 8, -4.2, 0, 3.75, 4.3); box('red', -5.2, 5.2, -4.3, -4.2, 3.72, 4.33); text('EMERGENCY', 'ink', 0, 4.03, -4.34, .62, .02)
    for x in (-7.4, 7.4): box('brick', x - .35, x + .35, -4, -3.3, 0, 3.75)
    for x in range(-34, 35, 3):
        if abs(x) < 9: continue
        box('brick', x - .25, x + .25, -4.9, -4.4, 0, 1.9); box('iron', x, x + 3, -4.7, -4.64, .35, .42); box('iron', x, x + 3, -4.7, -4.64, 1.55, 1.62)
        for k in range(1, 15): box('iron', x + k * .2 - .012, x + k * .2 + .012, -4.69, -4.65, .2, 1.75)
        box('green', x, x + 3, -3.9, -3, 0, .8 + R.random() * .15)
    for x, h in ((-29, 8), (-21, 9), (-13.5, 7), (14, 7.5), (22, 9), (31, 7)): tree(x, -1.6, h)
    for x in (-5, 5): lamp(x, -3, .3, 500, (1, .85, .7), .3, (x * .6, 0, 16))
    for x in (-26, -14, 14, 26): lamp(x, -7, 9.5, 1500)
    cam, at, lens = (-21, -35, 2.6), (1, 2, 8.6), 25
elif WHICH == 'market':
    shops = [(-11.5, -4, 'plaster', 'pharm', 'SHIFA PHARMACY', 'tubeW'), (-4, 4.2, 'plasterP', 'bake', 'LAHORE SWEETS & BAKERS', 'tubeY'), (4.2, 11.5, 'plasterG', 'mob', 'MOBILE POINT', 'tubeW')]
    for i, (x0, x1, wall, sg, name, lit) in enumerate(shops):
        fl = (3, 2, 4)[i]; F = 3.4; top = 4.3 + fl * F
        box(wall, x0, x0 + .45, 0, 9, 0, 4.3); box(wall, x1 - .45, x1, 0, 9, 0, 4.3); box(wall, x0, x1, 0, 9, 3.2, 4.3); box('conc', x0, x1, -.9, .1, 0, .16)
        a, b = x0 + .45, x1 - .45; room(a, b, .5, .16, 3.2, 5.5, lit, False)
        for q in (.3, .7): lamp(a + (b - a) * q, 2.6, 2.7, 130, (.85, .93, 1) if lit == 'tubeW' else (1, .75, .45), .5)
        for k in range(3): box(lit, a + 1 + k * 2.1, a + 2.2 + k * 2.1, 1.6, 1.68, 3.02, 3.08)
        for sh in range(5):                                                   # stocked shelves on the back and side walls
            z = .5 + sh * .5; box('white', a, b, 5.45, 5.95, z, z + .04); x = a + .1
            while x < b - .3: w = R.uniform(.12, .34); box(R.choice(GOODS), x, x + w, 5.5, 5.8, z + .04, z + R.uniform(.2, .42)); x += w + .04
            y = .9
            while y < 5: w = R.uniform(.15, .3); box(R.choice(GOODS), a, a + .3, y, y + w, z + .04, z + R.uniform(.2, .4)); box(R.choice(GOODS), b - .3, b, y, y + w, z + .04, z + R.uniform(.2, .4)); y += w + .05
        box('steel', a + .8, b - .8, 2.6, 3.3, .16, 1.0); box('glass', a + .8, b - .8, 2.55, 2.6, .5, 1.25)
        if i == 2:                                                            # half-closed shutter
            for k in range(9): box('steel', a, b, .30 + (k % 2) * .05, .42, 3.2 - (k + 1) * .11, 3.2 - k * .11)
        box('steel', x0 + .1, x1 - .1, -.42, 0, 3.15, 4.15); box(sg, x0 + .18, x1 - .18, -.46, -.42, 3.22, 4.08); text(name, 'ink', (x0 + x1) / 2, 3.65, -.48, min(.72, (x1 - x0) * 1.45 / len(name)), .02)
        n = 3; w = (x1 - x0) / n
        for f in range(fl):
            z = 4.3 + f * F; box('conc', x0, x1, -.12, .3, z, z + .18); box(wall, x0, x1, .0, .35, z + .18, z + .95); box(wall, x0, x1, 0, .35, z + 2.55, z + F); box(wall, x0, x1, 3.6, 9, z, z + F)
            for k in range(n):
                c = x0 + (k + .5) * w; a, b = c - .72, c + .72; box(wall, x0 + k * w, a, 0, .35, z + .95, z + 2.55); box(wall, b, x0 + (k + 1) * w, 0, .35, z + .95, z + 2.55)
                room(a, b, .32, z + .95, z + 2.55, 3, R.choices([None, 'tubeW', 'tubeY'], [.5, .2, .3])[0]); box('conc', a - .12, b + .12, -.14, .05, z + .85, z + .95); box('conc', a - .12, b + .12, -.45, .05, z + 2.6, z + 2.68)
                for q in (a, c, b): box('white', q - .035, q + .035, .22, .30, z + .95, z + 2.55)
                if (f + k + i) % 3 == 0:
                    for g in range(9): box('iron', a + g * .18 - .01, a + g * .18 + .01, .06, .09, z + .95, z + 2.55)
                if (f * 2 + k + i) % 4 == 1: ac(b + .02, 0, z + 1.0); box('dark', b + .4, b + .43, -.03, 0, z - 1.2, z + 1.0)
            if f == 0:                                                        # balcony with iron railing
                box('conc', x0 + .3, x1 - .3, -1.15, 0, z + .02, z + .18); box('iron', x0 + .3, x1 - .3, -1.12, -1.07, z + 1.08, z + 1.14)
                for g in range(int((x1 - x0 - .6) / .16)): box('iron', x0 + .3 + g * .16, x0 + .32 + g * .16, -1.11, -1.08, z + .18, z + 1.1)
        box(wall, x0, x1, 0, 9, top, top + .15); box(wall, x0, x1, 0, .25, top, top + .95); box('conc', x0 - .05, x1 + .05, -.1, .32, top + .95, top + 1.08)
        lathe('tank', x0 + 2, 3, [(0, top + .9), (.75, top + .9), (.75, top + 2.3), (.3, top + 2.6), (0, top + 2.6)], 20); box('conc', x1 - 3, x1 - .6, 4, 7, top, top + 2.6)
    for x in (-13.5, 13.6): box('conc', x - .12, x + .12, -3.6, -3.4, 0, 8.2)
    for k in range(4):
        for q in range(24): t = q / 24; t2 = (q + 1) / 24; s = lambda t: 7.8 - k * .22 - 1.1 * (1 - (2 * t - 1) ** 2) * .8; p0, p1 = -13.5 + 27.1 * t, -13.5 + 27.1 * t2; poly('dark', [(p0, -3.5, s(t)), (p1, -3.5, s(t2)), (p1, -3.5, s(t2) + .03), (p0, -3.5, s(t) + .03)], [(0, 1, 2, 3)])
    for x, w in ((-19.5, 'plasterG'), (19.5, 'plaster')): box(w, x - 7.6, x + 7.6, .2, 9, 0, 11)
    for x in (-13, 1, 13): lamp(x, -7, 9, 1000)
    cam, at, lens = (-10, -17.5, 1.9), (.6, 0, 6.0), 24
else:
    def merlons(m, x0, x1, y, z, w=.9):
        n = int((x1 - x0) / (w * 1.25)); d = (x1 - x0) / n
        for k in range(n): a = x0 + k * d + d * .1; b = a + w; poly(m, [(a, y, z), (b, y, z), (b, y, z + .9), ((a + b) / 2, y, z + 1.5), (a, y, z + .9), (a, y + .5, z), (b, y + .5, z), (b, y + .5, z + .9), ((a + b) / 2, y + .5, z + 1.5), (a, y + .5, z + .9)], [(0, 1, 2, 3, 4), (9, 8, 7, 6, 5), (1, 6, 7, 2), (0, 4, 9, 5), (2, 7, 8, 3), (3, 8, 9, 4)])
    H, W, AH = 17, 6.2, 11.5                                                  # gate block with a deep pointed arch
    arch = lambda hw, h, x: h * .55 + h * .45 * (.72 * (1 - (abs(x) / hw) ** 2.2) ** .5 + .28 * (1 - abs(x) / hw))
    def front(m, y, hw, h, X, top, n=40, depth=0):
        for k in range(n):
            xa, xb = -hw + 2 * hw * k / n, -hw + 2 * hw * (k + 1) / n; za, zb = arch(hw, h, xa), arch(hw, h, xb); poly(m, [(xa, y, za), (xb, y, zb), (xb, y, top), (xa, y, top)], [(0, 1, 2, 3)])
            if depth: poly(m, [(xa, y, za), (xb, y, zb), (xb, y + depth, zb), (xa, y + depth, za)], [(3, 2, 1, 0)])
        for s in (-1, 1):
            a, b = sorted((s * hw, s * X)); poly(m, [(a, y, 0), (b, y, 0), (b, y, top), (a, y, top)], [(0, 1, 2, 3)])
            if depth: poly(m, [(s * hw, y, 0), (s * hw, y + depth, 0), (s * hw, y + depth, h * .55), (s * hw, y, h * .55)], [(0, 1, 2, 3)])
    front('stone', 0, 4.3, AH, W + 1, H, depth=3); front('stone2', 2.4, 3.3, 9, 4.4, 12, depth=3); box('dark', -3.4, 3.4, 5.4, 5.6, 0, 9.5)
    for s in (-1, 1): box('trunk', s * 1.7 - 1.6, s * 1.7 + 1.6, 5.1, 5.3, 0, 7.5)
    for r in range(9):
        for c in range(9):
            if r < 9: box('iron', -3.1 + c * .77, -2.98 + c * .77, 5.0, 5.1, .5 + r * .8, .62 + r * .8)
    for x in (-5.2, 5.2):
        for z in (4, 7.6, 11.2): box('stone2', x - .75, x + .75, -.06, .02, z, z + 2.6); box('stone', x - .5, x + .5, -.09, -.05, z + .25, z + 2.35)
    box('stone2', -W - 1, W + 1, -.25, 1, H - 2.1, H - 1.7); box('stone', -W - 1, W + 1, -.35, 1.5, H, H + .4); merlons('stone', -W - .5, W + .5, -.3, H + .4)
    for s in (-1, 1):                                                         # fluted bastions on lotus bases, domed kiosks on top
        cx, cy = s * 13, 1.5; lobes = lambda a: 1 + .055 * abs(math.sin(a * 8)) - .02
        lathe('stone', cx, cy, [(8.2, 0), (8.2, .8), (7.6, 1.5), (7.0, 3.2), (6.7, 5), (6.45, H - 1.5), (6.5, H)], 192, lobes)
        for k in range(32):                                                   # lotus petals
            a = k * math.pi / 16; q = lambda r, da, z: (cx + r * math.cos(a + da), cy + r * math.sin(a + da), z); poly('stone2', [q(8.5, -.085, .3), q(8.5, .085, .3), q(8.15, .085, 1.6), q(7.7, 0, 2.9), q(8.15, -.085, 1.6)], [(0, 1, 2, 3, 4)])
        for z in (6.2, H - 2.2): lathe('stone2', cx, cy, [(6.95, z), (7.1, z + .15), (7.1, z + .4), (6.9, z + .55)], 192, lobes)
        lathe('stone', cx, cy, [(6.6, H), (7.2, H + .3), (7.2, H + .6), (0, H + .6)], 96)
        for k in range(34):
            a = k * 2 * math.pi / 34; c, n = math.cos(a), math.sin(a); t = Vector((-n, c, 0)) * .48; p = Vector((cx + 7 * c, cy + 7 * n, H + .6)); poly('stone', [tuple(p - t), tuple(p + t), tuple(p + t + Vector((0, 0, .8))), tuple(p + Vector((0, 0, 1.4))), tuple(p - t + Vector((0, 0, .8)))], [(0, 1, 2, 3, 4)])
        z = H + .6; lathe('stone', cx, cy, [(3.9, z), (3.9, z + .7), (0, z + .7)], 8)
        for k in range(8): a = (k + .5) * math.pi / 4; lathe('white', cx + 3.2 * math.cos(a), cy + 3.2 * math.sin(a), [(.32, z + .7), (.2, z + 1.1), (.2, z + 3.6), (.4, z + 4.1)], 12)
        lathe('stone2', cx, cy, [(3.4, z + 4), (4.5, z + 4.15), (4.4, z + 4.3), (3.4, z + 4.7), (3.3, z + 5)], 8)
        lathe('white', cx, cy, [(3.1 * r, z + 5 + 3.4 * h) for r, h in ((1, 0), (1.08, .15), (1.08, .32), (.98, .5), (.78, .68), (.5, .83), (.22, .94), (.07, 1.02), (.05, 1.3), (0, 1.32))], 40); lamp(cx, cy, z + 3.4, 500, (1, .62, .3), .3)
        a, b = sorted((s * 19, s * 48)); box('stone2', a, b, 2, 5, 0, 12.5); merlons('stone2', a, b, 2, 12.5)
        for x in range(21, 48, 5): box('stone', s * x - 1.3, s * x + 1.3, 1.9, 2, 2.2, 10.5); lamp(s * x, -.6, .3, 420, (1, .62, .28), .3, (s * x, 2, 12))
        for q in (-5, 0, 5): lamp(cx + q, -11, .3, 2600, (1, .72, .42), .4, (cx + q * .4, -5, 14)); lamp(cx + q, -8.6, .3, 90, (1, .72, .42), .3)
    lamp(0, 3.2, 1, 700, (1, .5, .2), .4); lamp(0, -9, .3, 4500, (1, .66, .32), .4, (0, 0, 14))
    for x, h in ((-30, 7), (30, 8)): tree(x, -3, h)
    cam, at, lens = (-15, -36, 2.2), (0, 0, 11), 24

for m, (v, f) in G.items():
    me = bpy.data.meshes.new(m); me.from_pydata(v, [], f); me.materials.append(M[m]); ob = bpy.data.objects.new(m, me); S.collection.objects.link(ob)
print('TRIS', WHICH, sum(len(q) - 2 for _, f in G.values() for q in f))
w = bpy.data.worlds.new('w'); S.world = w; w.use_nodes = True; w.node_tree.nodes['Background'].inputs[0].default_value = (.035, .028, .06, 1); w.node_tree.nodes['Background'].inputs[1].default_value = .55
c = bpy.data.cameras.new('c'); c.lens = lens; o = bpy.data.objects.new('c', c); o.location = cam; o.rotation_euler = (Vector(at) - Vector(cam)).to_track_quat('-Z', 'Y').to_euler(); S.collection.objects.link(o); S.camera = o
if '--stop' in args: sys.exit()
S.render.engine = 'CYCLES'; S.cycles.samples = int(os.environ.get('SAMPLES', 40)); S.cycles.use_denoising = True; S.cycles.max_bounces = 4
S.view_settings.view_transform = 'AgX'; S.view_settings.exposure = 1.0; S.render.resolution_x = 1280; S.render.resolution_y = 720; S.render.filepath = os.path.join(OUT, WHICH + '.png'); bpy.ops.render.render(write_still=True)
