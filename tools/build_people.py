"""Street people (kameez+cap, kameez+waistcoat, dupatta, shirt+trousers) built from code.
usage:
  blender -b --factory-startup -P tools/build_people.py -- [--export] [--preview DIR]

Writes godot/assets/models/people/{ped_cap,ped_waistcoat,ped_dupatta,ped_shirt}.glb
Game frame: x = left, y = up, z = forward, metres, feet on y = 0. One mesh, one surface/material
("ped") per body. Vertex data baked into UVs:
  UV.x  = cloth role: 0 kameez/shirt, 1 trousers/shalwar, 2 skin, 3 hair, 4 accent cloth,
          5 shoes, 6 dark trim
  UV2.x = limb id: 0 body, 1 left leg, 2 right leg, 3 left arm, 4 right arm, 5 kameez hem
  UV2.y = limb swing weight (1.0 limbs; 0.0 body; 0..1 on the kameez hem so it bellows with the stride)
Hips pivots at (+-0.105, 0.86, 0), shoulders at (+-0.285, 1.38, 0). Triangles 650..980.
"""
import bpy, bmesh, math, os, sys
from mathutils import Vector

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_DIR = os.path.join(ROOT, 'godot', 'assets', 'models', 'people')
P = lambda x, y, z: Vector((x, -z, y))
ROLES = {'cloth': 0, 'pants': 1, 'skin': 2, 'hair': 3, 'accent': 4, 'shoe': 5, 'trim': 6}
PREVIEW_COLS = {
    'ped_cap':       [('#d8cfc0', '#d8cfc0', '#e0ac69', '#17181a', '#e8e2d4', '#2a1a12', '#20140e'), 'CAP + KAMEEZ'],
    'ped_waistcoat': [('#7c98a8', '#7c98a8', '#d9a46a', '#17181a', '#2c211d', '#241610', '#20140e'), 'WAISTCOAT + KAMEEZ'],
    'ped_dupatta':   [('#c05a78', '#2f8a82', '#e8b27e', '#2e2118', '#e09a3c', '#2a1a12', '#20140e'), 'DUPATTA'],
    'ped_shirt':     [('#c9a14a', '#2e3d52', '#d9a46a', '#17181a', '#e8e2d4', '#241610', '#20140e'), 'SHIRT + TROUSERS'],
}


class Builder:
    def __init__(self):
        self.v = []; self.f = []; self.role = []; self.limb = []; self.wt = []

    def vert(self, p, role, limb=0, wt=0.0):
        self.v.append(tuple(p)); self.role.append(ROLES[role] if isinstance(role, str) else role)
        self.limb.append(limb); self.wt.append(wt)
        return len(self.v) - 1

    def tri(self, a, b, c): self.f.append((a, b, c))
    def quad(self, a, b, c, d): self.f.extend([(a, b, c), (a, c, d)])

    def ring(self, y, rx, rz, n, cx=0.0, cz=0.0, role='cloth', limb=0, wt=0.0, limb_fn=None):
        out = []
        for k in range(n):
            th = math.tau * k / n
            x = cx + rx * math.sin(th); z = cz + rz * math.cos(th)
            lb, w = limb_fn(x, y, z) if limb_fn else (limb, wt)
            out.append(self.vert(P(x, y, z), role, lb, w))
        return out

    def bridge(self, a, b):
        n = len(a)
        for k in range(n): self.quad(a[k], a[(k + 1) % n], b[(k + 1) % n], b[k])

    def cap(self, ring, role, limb=0, wt=0.0, up=True):
        c = [sum(self.v[i][j] for i in ring) / len(ring) for j in range(3)]
        ci = self.vert(c, role, limb, wt)
        for k in range(len(ring)):
            if up: self.tri(ci, ring[k], ring[(k + 1) % len(ring)])
            else: self.tri(ci, ring[(k + 1) % len(ring)], ring[k])

    def loft(self, rings, role, limb=0, wt=0.0, cap_bottom=True, cap_top=True, limb_fn=None, cap_role=None):
        """rings: list of (y, rx, rz, cx, cz) bottom to top (or top to bottom)"""
        rs = []
        for (y, rx, rz, cx, cz) in rings:
            rs.append(self.ring(y, rx, rz, self._n, cx, cz, role, limb, wt, limb_fn))
        for a, b in zip(rs, rs[1:]): self.bridge(a, b)
        if cap_bottom: self.cap(rs[0], cap_role or role, limb, wt, up=False)
        if cap_top: self.cap(rs[-1], cap_role or role, limb, wt, up=True)
        return rs

    def ellipsoid(self, cx, cy, cz, rx, ry, rz, role, limb=0, wt=0.0, nlon=8, lats=(-60, -20, 20, 60)):
        ang = [math.radians(a) for a in lats]
        rings = []
        for la in ang:
            ring = []
            for k in range(nlon):
                th = math.tau * k / nlon
                c = math.cos(la)
                ring.append(self.vert(P(cx + rx * c * math.sin(th), cy + ry * math.sin(la), cz + rz * c * math.cos(th)), role, limb, wt))
            rings.append(ring)
        for a, b in zip(rings, rings[1:]): self.bridge(a, b)
        bot = self.vert(P(cx, cy - ry, cz), role, limb, wt)
        top = self.vert(P(cx, cy + ry, cz), role, limb, wt)
        for k in range(nlon):
            self.tri(bot, rings[0][k], rings[0][(k + 1) % nlon])
            self.tri(top, rings[-1][(k + 1) % nlon], rings[-1][k])
        return rings

    def tris(self): return len(self.f)


def base_legs(b, shalwar=True, limb_weight=1.0):
    for side, limb in ((-1, 1), (1, 2)):
        cx = 0.105 * side
        if shalwar:
            rings = [(0.10, .060, .066), (0.24, .080, .088), (0.50, .090, .100), (0.74, .086, .102), (0.88, .078, .094)]
        else:
            rings = [(0.10, .052, .060), (0.26, .062, .070), (0.52, .076, .084), (0.76, .084, .094), (0.88, .080, .092)]
        rs = [b.ring(y, rx, rz, 8, cx, 0.0, 'pants', limb, 1.0) for y, rx, rz in rings]
        for a, c in zip(rs, rs[1:]): b.bridge(a, c)
        b.cap(rs[-1], 'pants', limb, 1.0, up=True)
        # shoe: low rounded wedge, toe forward +z
        b.ellipsoid(cx, 0.055, 0.052, .060, .055, .125, 'shoe', limb, 1.0, nlon=5, lats=(-45, 15))


def base_head(b, hair=True, hair_role='hair', cap=False):
    # neck
    nr = [b.ring(1.42, .052, .052, 8, 0, -0.005, 'skin'), b.ring(1.52, .050, .050, 8, 0, -0.005, 'skin')]
    b.bridge(nr[0], nr[1])
    # head (slightly egg shaped, chin narrower)
    rings = []
    for y, rx, rz, cz in ((1.498, .068, .070, .008), (1.560, .094, .098, .004), (1.640, .098, .102, 0.0), (1.718, .070, .074, -0.006)):
        rings.append(b.ring(y, rx, rz, 10, 0.0, cz, 'skin'))
    for a, c in zip(rings, rings[1:]): b.bridge(a, c)
    b.cap(rings[0], 'skin', up=False); b.cap(rings[-1], 'skin', up=True)
    # soft rounded nose bump in skin colour (+z)
    b.ellipsoid(0.0, 1.600, .101, .023, .032, .030, 'skin', nlon=5, lats=(-30, 25))
    # ears
    for s in (1, -1):
        b.ellipsoid(s * .100, 1.60, -0.005, .018, .032, .022, 'skin', nlon=3, lats=(-35, 35))
    if hair:
        b.ellipsoid(0, 1.655, -0.022, .104, .105, .102, hair_role, nlon=8, lats=(-50, 5, 58))
    if cap:
        # rounded karakul cap, slightly wider than the head, flat-ish top
        cr = [b.ring(y, rx, rz, 10, 0, -0.010, 'accent') for y, rx, rz in
              ((1.678, .100, .104), (1.734, .117, .119), (1.786, .108, .110), (1.804, .052, .054))]
        for a, c in zip(cr, cr[1:]): b.bridge(a, c)
        b.cap(cr[0], 'accent', up=False); b.cap(cr[-1], 'accent', up=True)


def base_arms(b, shirt_role='cloth'):
    for side, limb in ((-1, 3), (1, 4)):
        # rounded shoulder cap centred on the shader pivot (+-0.285, 1.38, 0): it overlaps the torso
        # and stays closed at any arm swing angle; the sleeve starts inside the cap/shoulder.
        b.ellipsoid(side * .285, 1.38, -0.002, .084, .082, .080, shirt_role, limb, 1.0, nlon=6, lats=(-45, 25))
        pts = [
            (0.86, .042, .046, side * .318, 0.045),
            (0.98, .052, .055, side * .308, 0.035),
            (1.16, .060, .065, side * .290, 0.015),
            (1.31, .066, .072, side * .270, 0.000),
            (1.40, .068, .074, side * .252, -0.004),
            (1.445, .052, .062, side * .232, -0.006),
        ]
        rs = [b.ring(y, rx, rz, 8, cx, cz, shirt_role, limb, 1.0) for y, rx, rz, cx, cz in pts]
        for a, c in zip(rs, rs[1:]): b.bridge(a, c)
        b.cap(rs[-1], shirt_role, limb, 1.0, up=True); b.cap(rs[0], shirt_role, limb, 1.0, up=False)
        # hand
        b.ellipsoid(side * .320, 0.815, 0.052, .042, .068, .038, 'skin', limb, 1.0, nlon=6, lats=(-40, 25))


def kameez(b, hem_y=0.50, flare=1.0, shirt_role='cloth', collar_top=1.46, leg_split=0.86):
    # torso + flared kameez skirt to the knee; hem follows the legs a little through weight
    rings = [
        (hem_y, .250 * flare, .188 * flare, 0.0, 0.0),
        (hem_y + .11, .236 * flare, .174 * flare, 0.0, 0.0),
        (hem_y + .25, .212 * flare, .152 * flare, 0.0, 0.0),
        (1.00, .190, .128, 0.0, 0.0),
        (1.16, .205, .138, 0.0, 0.0),
        (1.30, .212, .142, 0.0, 0.0),
        (1.385, .224, .138, 0.0, 0.0),
        (1.445, .172, .116, 0.0, 0.0),
        (collar_top, .072, .076, 0.0, 0.004),
    ]
    def lim(x, y, z):
        if y >= leg_split: return (0, 0.0)
        t = min(1.0, (leg_split - y) / max(0.001, leg_split - hem_y))
        return (5, t)  # hem group: vertex shader bellows the kameez with the stride
    rs = [b.ring(y, rx, rz, 10, cx, cz, shirt_role, limb_fn=lim) for y, rx, rz, cx, cz in rings]
    for a, c in zip(rs, rs[1:]): b.bridge(a, c)
    b.cap(rs[-1], shirt_role, up=True)
    # hem underside cap (shirt colour, static enough)
    b.cap(rs[0], shirt_role, up=False)
    return rings


def cap_body():
    b = Builder(); b._n = 10
    base_legs(b, shalwar=True)
    kameez(b, hem_y=0.47, flare=1.0)
    base_head(b, hair=True, cap=True)
    base_arms(b)
    # kameez collar band / placket hint
    for s in (1, -1):
        b.ellipsoid(s * .095, 1.452, -0.036, .060, .045, .085, 'cloth', nlon=6, lats=(-50, 10))
    return b


def waistcoat_body():
    b = Builder(); b._n = 10
    base_legs(b, shalwar=True)
    kameez(b, hem_y=0.52, flare=1.0)
    base_head(b, hair=True, cap=False)
    base_arms(b)
    # waistcoat: outer shell slightly proud of the kameez, from shoulders to below the waist
    vr = [
        (1.02, .210, .146, 0.0, 0.0),
        (1.16, .218, .152, 0.0, 0.0),
        (1.32, .228, .156, 0.0, 0.0),
        (1.395, .232, .144, 0.0, 0.0),
        (1.452, .174, .120, 0.0, 0.0),
        (1.475, .092, .088, 0.0, 0.0),
    ]
    rs = [b.ring(y, rx, rz, 9, cx, cz, 'accent') for y, rx, rz, cx, cz in vr]
    for a, c in zip(rs, rs[1:]): b.bridge(a, c)
    b.cap(rs[-1], 'accent', up=True)
    # front opening: a V of kameez cloth following the curved waistcoat front
    rows = [(1.445, .066, .104), (1.345, .052, .153), (1.245, .036, .161), (1.145, .018, .162), (1.06, .004, .154)]
    vcols = [[b.vert(P(-w, y, z), 'cloth'), b.vert(P(w, y, z), 'cloth')] for y, w, z in rows]
    for a, c in zip(vcols, vcols[1:]): b.quad(a[0], a[1], c[1], c[0])
    # buttons down the front, just proud of the waistcoat
    for y, z in ((1.10, .158), (1.24, .158), (1.36, .140)):
        b.ellipsoid(0.0, y, z, .014, .014, .010, 'trim', nlon=3, lats=(-15,))
    return b


def dupatta_body():
    b = Builder(); b._n = 10
    base_legs(b, shalwar=True)
    kameez(b, hem_y=0.43, flare=1.06)
    base_head(b, hair=False)
    base_arms(b)
    # one smooth hood/veil around the face and down the back (no separate side pieces)
    b.ellipsoid(0.0, 1.600, -0.075, .150, .188, .155, 'accent', nlon=10, lats=(-55, -5, 45))
    # shawl over the shoulders and upper chest (broad yoke, like the board)
    yr = [
        (1.205, .246, .172, 0.0, 0.010),
        (1.275, .248, .170, 0.0, 0.004),
        (1.360, .228, .150, 0.0, 0.0),
        (1.425, .178, .124, 0.0, 0.0),
        (1.475, .124, .106, 0.0, 0.0),
    ]
    rs = [b.ring(y, rx, rz, 10, cx, cz, 'accent') for y, rx, rz, cx, cz in yr]
    for a, c in zip(rs, rs[1:]): b.bridge(a, c)
    b.cap(rs[-1], 'accent', up=True)
    # soft bib of dupatta falling over the chest, slightly proud of the kameez front
    bib = []
    for y, hw, z in ((1.30, .192, .176), (1.20, .172, .178), (1.11, .130, .160), (1.03, .074, .147)):
        bib.append([b.vert(P(-hw * (1 - 2 * k / 4), y, z - .016 * (1 - (1 - 2 * k / 4) ** 2)), 'accent') for k in range(5)])
    for a, c in zip(bib, bib[1:]):
        for k in range(4): b.quad(a[k], a[k + 1], c[k + 1], c[k])
    # back drape down to the waist
    back = []
    for y, w, z in ((1.42, .160, -.104), (1.25, .170, -.136), (1.08, .155, -.142), (0.98, .130, -.136)):
        back.append([b.vert(P(-w, y, z), 'accent'), b.vert(P(w, y, z), 'accent')])
    for a, c in zip(back, back[1:]): b.quad(a[0], a[1], c[1], c[0])
    return b


def shirt_body():
    b = Builder(); b._n = 10
    base_legs(b, shalwar=False)
    # shirt torso to the hip with a slight untucked hem
    rings = [
        (0.86, .202, .140, 0.0, 0.0),
        (0.90, .206, .142, 0.0, 0.0),
        (1.00, .198, .132, 0.0, 0.0),
        (1.14, .204, .136, 0.0, 0.0),
        (1.28, .214, .142, 0.0, 0.0),
        (1.385, .222, .136, 0.0, 0.0),
        (1.445, .170, .112, 0.0, 0.0),
        (1.465, .074, .078, 0.0, 0.004),
    ]
    rs = [b.ring(y, rx, rz, 10, cx, cz, 'cloth') for y, rx, rz, cx, cz in rings]
    for a, c in zip(rs, rs[1:]): b.bridge(a, c)
    b.cap(rs[-1], 'cloth', up=True); b.cap(rs[0], 'cloth', up=False)
    base_head(b, hair=True, cap=False)
    base_arms(b)
    # collar: two small folded triangles / band around the neck
    for s in (1, -1):
        b.ellipsoid(s * .070, 1.452, .022, .060, .030, .042, 'cloth', nlon=5, lats=(-45, 20))
        b.ellipsoid(s * .090, 1.452, -0.036, .060, .045, .085, 'cloth', nlon=5, lats=(-50, 10))
    # placket line
    for y in (1.02, 1.16, 1.30, 1.40):
        b.ellipsoid(0.0, y, .140 if y < 1.3 else .132, .011, .011, .007, 'trim', nlon=4, lats=(-30, 30))
    return b


BODIES = {'ped_cap': cap_body, 'ped_waistcoat': waistcoat_body, 'ped_dupatta': dupatta_body, 'ped_shirt': shirt_body}


def to_mesh(b, name, multi=False):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in b.v], [], [tuple(f) for f in b.f])
    me.update()
    bm = bmesh.new(); bm.from_mesh(me)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me); bm.free()
    me.update()
    # data layers: UV = role, UV2 = (limb, weight)
    uv = me.uv_layers.new(name='UVMap')
    uv2 = me.uv_layers.new(name='UV2')
    for poly in me.polygons:
        poly.use_smooth = True
        for li in poly.loop_indices:
            vi = me.loops[li].vertex_index
            uv.data[li].uv = (float(b.role[vi]) / 255.0, 0.0)
            # glTF export flips UV V: pre-flip so Godot UV2 = (limb id, swing weight)
            uv2.data[li].uv = (float(b.limb[vi]), 1.0 - float(b.wt[vi]))
    return me


def make_object(b, name, multi=False, kind=None):
    me = to_mesh(b, name, multi)
    if multi:
        cols = PREVIEW_COLS[kind or name][0]
        for c in cols:
            m = bpy.data.materials.new('pv_' + c)
            m.diffuse_color = (*[int(c[i:i + 2], 16) / 255.0 for i in (1, 3, 5)], 1.0)
            me.materials.append(m)
        for poly in me.polygons:
            vi = me.loops[poly.loop_start].vertex_index
            poly.material_index = b.role[vi]
    else:
        mat = bpy.data.materials.get('ped') or bpy.data.materials.new('ped')
        mat.diffuse_color = (0.7, 0.7, 0.7, 1.0)
        me.materials.append(mat)
    ob = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(ob)
    return ob


def export_glb(b, name):
    ob = make_object(b, name, False)
    bpy.ops.object.select_all(action='DESELECT'); ob.select_set(True); bpy.context.view_layer.objects.active = ob
    os.makedirs(OUT_DIR, exist_ok=True)
    path = os.path.join(OUT_DIR, name + '.glb')
    bpy.ops.export_scene.gltf(filepath=path, export_format='GLB', export_normals=True, export_texcoords=True,
                              export_vertex_color='NONE', export_materials='EXPORT', use_selection=True)
    print('EXPORT', path)
    bpy.data.objects.remove(ob)


def render_preview(out_dir):
    clear_scene()
    spacing = 0.95
    order = ['ped_cap', 'ped_waistcoat', 'ped_dupatta', 'ped_shirt']
    for i, name in enumerate(order):
        b = BODIES[name]()
        ob = make_object(b, 'pv_' + name, True, name)
        ob.location = P((i - 1.5) * spacing, 0, 0)
        ob.rotation_euler = (0, 0, math.radians(12))
    sc = bpy.context.scene
    sc.render.engine = 'BLENDER_WORKBENCH'
    sc.view_settings.view_transform = 'Standard'
    sc.render.resolution_x, sc.render.resolution_y = 1400, 560
    sh = sc.display.shading; sh.light = 'STUDIO'; sh.color_type = 'MATERIAL'; sh.show_cavity = True
    sh.show_shadows = True; sh.show_backface_culling = False
    sc.world = bpy.data.worlds.new('w'); sh.background_type = 'VIEWPORT'; sh.background_color = (0.16, 0.17, 0.26)
    cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
    cam.data.lens = 40
    cam.location = Vector((0.5, -7.2, 1.25))
    cam.rotation_euler = (Vector((0.0, 0.0, 0.92)) - cam.location).to_track_quat('-Z', 'Y').to_euler()
    # floor
    bpy.ops.mesh.primitive_plane_add(size=20, location=(0, 0, 0))
    fl = bpy.context.active_object; fm = bpy.data.materials.new('floor'); fm.diffuse_color = (0.12, 0.12, 0.16, 1); fl.data.materials.append(fm)
    os.makedirs(out_dir, exist_ok=True)
    sc.render.filepath = os.path.join(out_dir, 'people_preview.png')
    bpy.ops.render.render(write_still=True)
    print('PREVIEW', sc.render.filepath)


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def main():
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    do_export = '--export' in argv
    preview_dir = None
    if '--preview' in argv:
        preview_dir = argv[argv.index('--preview') + 1]
    if do_export:
        for name, fn in BODIES.items():
            b = fn()
            t = b.tris()
            print('BUILT %-14s tris=%d verts=%d' % (name, t, len(b.v)))
            if 650 <= t <= 980: export_glb(b, name)
    if preview_dir:
        render_preview(preview_dir)


if __name__ == '__main__':
    main()
