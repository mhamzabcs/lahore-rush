"""Race car and wheel for the Godot build (player and rivals), from the shared assets/car.glb.

car.glb stores positions only. This adds real normals: smooth over curved panels, sharp where faces
meet at more than CREASE degrees. It also builds a road wheel (tyre with shoulders and grooves, rim
lip, five spokes, hub, brake disc); the wheel's axle is +X, outward.
usage: python3 tools/build_race_car.py   (numpy only) -> godot/assets/models/race_car.glb, race_wheel.glb
"""
import json, os, struct
import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'godot', 'assets', 'models')
CREASE = 38.0
CT = {5121: np.uint8, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}


def read_glb(path):
    raw = open(path, 'rb').read()
    n = struct.unpack('<I', raw[12:16])[0]
    js = json.loads(raw[20:20 + n])
    blob = raw[28 + n:]

    def acc(i):
        a = js['accessors'][i]
        v = js['bufferViews'][a['bufferView']]
        w = {'SCALAR': 1, 'VEC3': 3}[a['type']]
        off = v.get('byteOffset', 0) + a.get('byteOffset', 0)
        return np.frombuffer(blob, CT[a['componentType']], a['count'] * w, off).reshape(-1, w)
    return [(js['materials'][p['material']]['name'], acc(p['attributes']['POSITION']).astype(float)[acc(p['indices']).ravel()].reshape(-1, 3, 3))
            for p in js['meshes'][0]['primitives']]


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


def write_glb(path, name, parts):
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
        prims.append({'attributes': {'POSITION': put(u[:, :3].copy(), 34962, 'VEC3'), 'NORMAL': put(u[:, 3:].copy(), 34962, 'VEC3')},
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


def hull_box(c):
    """8 corners: bottom ring then top ring, counter-clockwise seen from outside +top"""
    q = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
    c = np.array(c, float)
    t = np.array([[c[f[i]] for i in k] for f in q for k in ((0, 1, 2), (0, 2, 3))])
    out = (np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0]) * (t.mean(1) - c.mean(0))).sum(1) < 0
    t[out] = t[out][:, ::-1]
    return t


def wheel():
    R, W = 0.31, 0.115
    seg = 36
    tyre = lathe([(-W, .205), (-W - .004, .245), (-W + .004, .285), (-W + .020, .304), (-W + .034, R), (-.052, R), (-.049, .302), (-.041, .302),
                  (-.038, R), (-.004, R), (-.001, .302), (.007, .302), (.010, R), (.038, R), (.041, .302), (.049, .302), (.052, R),
                  (W - .034, R), (W - .020, .304), (W - .004, .285), (W + .004, .245), (W, .205)], seg)
    rim = [lathe([(-W, .207), (-W + .01, .196), (.01, .186), (.075, .190), (.104, .200), (.118, .213), (.122, .219), (.116, .222), (.100, .214)], seg)]
    spokes = 5
    for k in range(spokes):
        a = 2 * np.pi * k / spokes
        u, t = np.array([0, np.cos(a), np.sin(a)]), np.array([0, -np.sin(a), np.cos(a)])
        x = np.array([1.0, 0, 0])
        rows = [(.030, .034, .086, .050), (.095, .030, .100, .048), (.160, .036, .100, .050), (.196, .050, .092, .050)]  # r, half width, front x, back x
        for (r0, w0, f0, b0), (r1, w1, f1, b1) in zip(rows[:-1], rows[1:]):
            lo = [u * r0 - t * w0 + x * b0, u * r1 - t * w1 + x * b1, u * r1 + t * w1 + x * b1, u * r0 + t * w0 + x * b0]
            s = .72
            hi = [u * r0 - t * w0 * s + x * f0, u * r1 - t * w1 * s + x * f1, u * r1 + t * w1 * s + x * f1, u * r0 + t * w0 * s + x * f0]
            rim.append(hull_box(lo + hi))
    rim.append(lathe([(.050, .052), (.098, .050), (.110, .040), (.114, .026), (.114, .0)], 20))
    dark = [lathe([(-.03, .190), (-.03, .0)], 24)]
    for k in range(5):  # wheel nuts
        a = 2 * np.pi * (k + .5) / 5
        n = lathe([(.095, .008), (.117, .008), (.119, .0)], 6)
        n[:, :, 1] += .034 * np.cos(a)
        n[:, :, 2] += .034 * np.sin(a)
        dark.append(n)
    disc = lathe([(.004, .148), (.028, .148), (.028, .060)], 28)
    return [('tyre', tyre), ('rim', np.concatenate(rim)), ('dark', np.concatenate(dark)), ('disc', disc)]



def turned(profile, seg, y, z):
    """lathe() part whose +X end points to the rear of the car, centred on height y and side z"""
    t = lathe(profile, seg) * np.array([-1, 1, -1])  # half turn about Y keeps the winding
    return t + np.array([0, y, z])


def add_trim(parts):
    """real depth where the car is seen most: raised lamp bezels and open exhaust tips at the tail"""
    chrome, dark = [], []
    for z in (.46, .61, .76):
        for s in (1, -1):
            chrome.append(turned([(2.094, .073), (2.118, .072), (2.124, .068), (2.120, .062), (2.104, .060)], 28, .648, s * z))
    for z in (.365, .475):
        for s in (1, -1):
            chrome.append(turned([(1.98, .047), (2.165, .050), (2.178, .054), (2.184, .051), (2.180, .045), (2.10, .042)], 22, .272, s * z))
            dark.append(turned([(2.10, .0425), (2.10, .0)], 18, .272, s * z))
    extra = {'chrome': chrome, 'dark': dark}
    return [(m, np.concatenate([t] + extra[m]) if m in extra else t) for m, t in parts]


if __name__ == '__main__':
    write_glb(os.path.join(OUT, 'race_car.glb'), 'race_car', add_trim(read_glb(os.path.join(ROOT, 'assets', 'car.glb'))))
    w = wheel()
    t = w[0][1]
    n, c = np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0]), t.mean(1)
    assert ((n[:, 1:] * c[:, 1:]).sum(1)[np.hypot(c[:, 1], c[:, 2]) > .305] > 0).all(), 'tread faces inwards'
    write_glb(os.path.join(OUT, 'race_wheel.glb'), 'race_wheel', w)
