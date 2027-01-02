"""Cozy trees for Open Plains: puffy crowns like the painted clouds behind them, and layered pines.
usage:
  blender -b --factory-startup -P tools/build_plains_trees.py
Writes godot/assets/models/trees/{oak,elm,poplar,pine,bush}.glb, one mesh with one surface each.

Blender's Z is up; the exporter turns it into the game's Y. Metres, base at 0 (trunks reach 0.5 m below).
No textures: shaders/plains_tree.gdshader paints them from the vertex colour:
  r = 1 leaf / 0 wood, g = openness 0 (deep in the crown) .. 1, b = a different value for every puff.
"""
import bpy, bmesh, math, os, random
from mathutils import Vector
from mathutils.bvhtree import BVHTree

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'godot', 'assets', 'models', 'trees')
TAU = math.tau


def mesh_object(name, verts, faces):
    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    ob = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(ob)
    return ob


def apply(ob):
    bpy.context.view_layer.objects.active = ob
    for m in list(ob.modifiers):
        bpy.ops.object.modifier_apply(modifier=m.name)


def crown(balls, tris, voxel, seed):
    """One skin over many balls [x, y, z, r], with smaller puffs all over the outside."""
    rng = random.Random(seed)
    puffs = [(Vector(b[:3]), b[3]) for b in balls]
    for c, r in list(puffs):
        for i in range(16):
            d = Vector((rng.gauss(0, 1), rng.gauss(0, 1), rng.gauss(0.25, 0.8))).normalized()
            puffs.append((c + d * r * 0.88, r * rng.uniform(0.24, 0.40)))
    bm = bmesh.new()
    for c, r in puffs:
        at = len(bm.verts)
        bmesh.ops.create_icosphere(bm, subdivisions=2, radius=r)
        bm.verts.ensure_lookup_table()
        for v in bm.verts[at:]:
            v.co = Vector((v.co.x, v.co.y, v.co.z * 0.9)) + c
    me = bpy.data.meshes.new('crown')
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new('crown', me)
    bpy.context.collection.objects.link(ob)
    m = ob.modifiers.new('skin', 'REMESH')
    m.mode, m.voxel_size = 'VOXEL', voxel
    m = ob.modifiers.new('soften', 'SMOOTH')
    m.factor, m.iterations = 0.5, 1
    apply(ob)
    ob.data.calc_loop_triangles()
    m = ob.modifiers.new('fewer', 'DECIMATE')
    m.ratio = min(1.0, tris / len(ob.data.loop_triangles))
    apply(ob)
    return ob, puffs


def tube(path, sides=7):
    """Bark tube along [(x, y, z, r), ...], open at the ends."""
    verts, faces = [], []
    for i, p in enumerate(path):
        a, b = Vector(path[max(i - 1, 0)][:3]), Vector(path[min(i + 1, len(path) - 1)][:3])
        d = (b - a).normalized()
        u = d.cross(Vector((0.0, 1.0, 0.0))).normalized()
        w = d.cross(u)
        for k in range(sides):
            t = TAU * k / sides
            verts.append(Vector(p[:3]) + (u * math.cos(t) + w * math.sin(t)) * p[3])
    for i in range(len(path) - 1):
        for k in range(sides):
            n = (k + 1) % sides
            faces.append((i * sides + k, i * sides + n, (i + 1) * sides + n, (i + 1) * sides + k))
    return mesh_object('wood', verts, faces)


def pine_skirts(seed):
    """Drooping skirts with a scalloped hem, each turned a little against the one below."""
    rng = random.Random(seed)
    verts, faces, puffs = [], [], []
    tiers = [(1.15, 2.45, 2.3), (2.45, 2.05, 2.1), (3.7, 1.62, 1.9), (4.85, 1.2, 1.7), (5.9, 0.75, 1.6)]
    for n, (z, r, h) in enumerate(tiers):
        lobes = 9 - n
        seg = lobes * 2
        cx, cy, turn = rng.uniform(-0.1, 0.1), rng.uniform(-0.1, 0.1), rng.uniform(0, TAU)
        wob = [rng.uniform(0.9, 1.1) for _ in range(lobes)]
        at = len(verts)
        verts.append(Vector((cx, cy, z + h)))
        # share of the radius, height above the hem; the last ring is tucked in under the skirt
        for share, up, scallop in ((0.36, 0.64, 0.02), (0.74, 0.30, 0.05), (0.98, 0.03, 0.09), (0.66, 0.08, 0.04)):
            for k in range(seg):
                tip = 1.0 if k % 2 == 0 else -1.0
                q = r * share * (1.0 + scallop * tip) * (wob[k // 2] if tip > 0 else 1.0)
                a = turn + TAU * k / seg
                verts.append(Vector((cx + math.cos(a) * q, cy + math.sin(a) * q, z + h * up - (0.20 * share * r * 0.5 if tip > 0 else 0.0))))
        ring = lambda i, k: at + 1 + i * seg + k % seg
        for k in range(seg):
            faces.append((at, ring(0, k), ring(0, k + 1)))
            for i in range(3):
                faces.append((ring(i, k), ring(i + 1, k), ring(i + 1, k + 1), ring(i, k + 1)))
        faces.append(tuple(ring(3, k) for k in reversed(range(seg))))
        puffs.append((Vector((cx, cy, z + h * 0.4)), r))
    return mesh_object('skirts', verts, faces), puffs


def openness(ob):
    """Share of the sky (and a bit of the sides) every vertex sees past the whole tree."""
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    tree = BVHTree.FromBMesh(bm)
    bm.free()
    dirs = []
    for i in range(48):
        z = 1.0 - 1.35 * (i + 0.5) / 48
        r = math.sqrt(1 - z * z)
        dirs.append(Vector((math.cos(i * 2.39996) * r, math.sin(i * 2.39996) * r, z)))
    out = []
    for v in ob.data.vertices:
        seen = total = 0.0
        for d in dirs:
            k = v.normal.dot(d) + 0.35
            if k > 0.0:
                total += k
                if tree.ray_cast(v.co + v.normal * 0.06 + d * 0.02, d, 2.5)[0] is None:
                    seen += k
        out.append(seen / total if total else 0.0)
    return out


def finish(name, leaves, puffs, woods):
    for ob, leaf in [(leaves, 1.0)] + [(w, 0.0) for w in woods]:
        col = ob.data.color_attributes.new('Col', 'FLOAT_COLOR', 'POINT')
        for i, v in enumerate(ob.data.vertices):
            near = min(range(len(puffs)), key=lambda j: (v.co - puffs[j][0]).length - puffs[j][1])
            col.data[i].color = (leaf, 1.0, (near * 0.618) % 1.0, 1.0)
        for p in ob.data.polygons:
            p.use_smooth = True
    bpy.ops.object.select_all(action='DESELECT')
    for ob in [leaves] + woods:
        ob.select_set(True)
    bpy.context.view_layer.objects.active = leaves
    bpy.ops.object.join()
    ob = leaves
    ob.name = ob.data.name = name
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.to_mesh(ob.data)
    bm.free()
    for i, o in enumerate(openness(ob)):
        ob.data.color_attributes['Col'].data[i].color[1] = o
    ob.data.materials.clear()
    ob.data.materials.append(bpy.data.materials.new('tree'))
    os.makedirs(OUT, exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, name + '.glb'), export_format='GLB', export_normals=True,
                              export_texcoords=False, export_vertex_color='ACTIVE', export_all_vertex_colors=False,
                              export_materials='EXPORT', use_selection=True)
    size = ob.dimensions
    print('BUILT %s: %d triangles, %.1f x %.1f x %.1f m' % (name, len(ob.data.polygons), *size))
    bpy.data.objects.remove(ob)


for o in list(bpy.data.objects):
    bpy.data.objects.remove(o)

# broad and round, a little lopsided
c, p = crown([(0, 0, 5.2, 2.0), (1.7, 0.4, 4.5, 1.5), (-1.7, -0.3, 4.3, 1.55), (0.2, 1.5, 4.2, 1.35), (-0.1, -1.5, 4.4, 1.4)], 1800, 0.13, 1)
finish('oak', c, p, [
    tube([(0, 0, -0.5, 0.62), (0, 0, 0.1, 0.48), (0.06, 0.02, 0.8, 0.32), (-0.04, 0, 1.9, 0.27), (0.05, 0, 3.0, 0.22), (0, 0, 4.6, 0.12)]),
    tube([(-0.02, 0, 1.9, 0.17), (-0.7, -0.1, 2.8, 0.14), (-1.4, -0.2, 3.8, 0.08)], 5),
    tube([(0.03, 0, 2.2, 0.15), (0.7, 0.2, 3.0, 0.12), (1.3, 0.3, 3.9, 0.07)], 5)])
# an open crown in separate clouds on a forked, leaning trunk
c, p = crown([(-1.7, 0.3, 3.7, 1.6), (-2.8, -0.3, 3.1, 1.05), (0.7, -0.3, 5.0, 1.9), (2.3, 0.5, 4.1, 1.35), (0.1, 1.6, 3.9, 1.3), (0.3, -1.7, 3.7, 1.25)], 1800, 0.13, 2)
finish('elm', c, p, [
    tube([(0.2, 0, -0.5, 0.56), (0.15, 0, 0.1, 0.42), (0, 0, 0.9, 0.28), (-0.05, 0, 1.9, 0.25), (0.25, -0.05, 3.0, 0.19), (0.6, -0.15, 4.6, 0.10)]),
    tube([(-0.03, 0, 1.2, 0.19), (-0.6, 0.05, 2.1, 0.15), (-1.4, 0.15, 3.3, 0.09)], 5)])
# tall and slim
c, p = crown([(0, 0, 2.5, 0.95), (0.12, 0.05, 3.8, 1.2), (-0.1, 0, 5.2, 1.15), (0.08, -0.05, 6.6, 0.95), (0, 0, 7.8, 0.65), (0.03, 0, 8.6, 0.38)], 1300, 0.12, 3)
finish('poplar', c, p, [tube([(0, 0, -0.5, 0.42), (0, 0, 0.1, 0.32), (0.03, 0, 0.8, 0.22), (0, 0, 2.6, 0.17)])])
c, p = pine_skirts(4)
finish('pine', c, p, [tube([(0, 0, -0.5, 0.42), (0, 0, 0.1, 0.32), (0, 0, 0.7, 0.23), (0, 0, 1.9, 0.19)])])
c, p = crown([(0, 0, 0.6, 0.85), (0.95, 0.2, 0.42, 0.65), (-0.85, -0.3, 0.4, 0.62), (0.1, 0.7, 0.35, 0.5)], 420, 0.08, 5)
finish('bush', c, p, [])
