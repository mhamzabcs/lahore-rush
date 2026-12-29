"""Street trees (neem, date palm, amaltas, peepal) built from code and one shared leaf atlas.
usage:
  blender -b --factory-startup -P tools/build_trees.py -- [--species neem|palm|amaltas|peepal|all]
      [--preview out.png] [--preview_dir DIR] [--export] [--atlas-only] [--no-atlas]

Writes:
  godot/assets/textures/trees/tree_atlas.png       (1024x1024 RGBA, shared by every tree)
  godot/assets/models/trees/{neem,palm,amaltas,peepal}.glb  (near) and *_far.glb (far)
  godot/captures/refs/built_trees.png              (when --preview_all is passed)

Frame is the game's: x = left, y = up, z = forward, metres, tree base at y = 0.
P(x, y, z) converts to Blender's Z-up axes; the GLB comes back to game axes on import.
Each GLB has ONE surface and ONE material slot using the shared atlas, <= 650 triangles near,
<= 160 far. Vertex colour: r = sway weight (0 base .. 1 tips), g = 1 leaf / 0 bark, b = variation.
"""
import bpy, bmesh, math, os, sys, struct, zlib
import numpy as np
from mathutils import Vector, Matrix, Euler

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ATLAS_PATH = os.path.join(ROOT, 'godot', 'assets', 'textures', 'trees', 'tree_atlas.png')
MODEL_DIR = os.path.join(ROOT, 'godot', 'assets', 'models', 'trees')
PREVIEW_REF = os.path.join(ROOT, 'godot', 'captures', 'refs', 'built_trees.png')
TEXW = TEXH = 1024

# atlas cells: (x, y, w, h) in image pixels, top-left origin
FULL_CELLS = {
    'bark_broad':   (0,   0,   256, 256),
    'bark_palm':    (256, 0,   256, 256),
    'far_neem':     (512, 0,   256, 256),
    'far_amaltas':  (768, 0,   256, 256),
    'neem_a':       (0,   256, 256, 256),
    'neem_b':       (256, 256, 256, 256),
    'amaltas_leaf': (512, 256, 256, 256),
    'amaltas_flower': (768, 256, 256, 256),
    'peepal_a':     (0,   512, 256, 256),
    'peepal_b':     (256, 512, 256, 256),
    'peepal_c':     (512, 512, 256, 256),
    'far_peepal':   (768, 512, 256, 256),
    'palm_a':       (0,   768, 512, 256),
    'palm_b':       (512, 768, 512, 256),
}
# UV rectangles tightly fitted to the painted pixels of the sparse cards (opaque content > 50%
# of the rect). Cards keep their physical paint scale but waste far less transparent area.
CELLS = dict(FULL_CELLS)
CELLS.update({
    'neem_a':   (18,  336, 220, 164),
    'neem_b':   (274, 336, 220, 164),
    'peepal_a': (19,  515, 165, 211),
    'peepal_b': (309, 515, 182, 219),
    'peepal_c': (553, 514, 190, 194),
    'far_peepal': (771, 512, 252, 207),
    'palm_a':   (8,   805, 504, 182),
    'palm_b':   (520, 805, 504, 182),
})


# ============================================================ tiny PNG writer (no PIL)

def write_png(path, arr):
    arr = np.ascontiguousarray(np.clip(arr * 255.0 + 0.5, 0, 255).astype(np.uint8))
    h, w, c = arr.shape
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        raw.extend(arr[y].tobytes())
    def chunk(tag, data):
        return struct.pack('>I', len(data)) + tag + data + struct.pack('>I', zlib.crc32(tag + data) & 0xffffffff)
    png = b'\x89PNG\r\n\x1a\n'
    png += chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 6 if c == 4 else 2, 0, 0, 0))
    png += chunk(b'IDAT', zlib.compress(bytes(raw), 6))
    png += chunk(b'IEND', b'')
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'wb') as f:
        f.write(png)


# ============================================================ atlas drawing

def vnoise(h, w, scale, rng):
    gh = max(2, int(h / scale) + 2); gw = max(2, int(w / scale) + 2)
    g = rng.random((gh, gw)).astype(np.float32)
    ys = np.linspace(0, gh - 1.001, h).astype(np.float32)
    xs = np.linspace(0, gw - 1.001, w).astype(np.float32)
    y0 = ys.astype(int); x0 = xs.astype(int)
    fy = (ys - y0)[:, None]; fx = (xs - x0)[None, :]
    fy = fy * fy * (3 - 2 * fy); fx = fx * fx * (3 - 2 * fx)
    a = g[y0][:, x0]; b = g[y0][:, x0 + 1]; c = g[y0 + 1][:, x0]; d = g[y0 + 1][:, x0 + 1]
    return a * (1 - fx) * (1 - fy) + b * fx * (1 - fy) + c * (1 - fx) * fy + d * fx * fy


def fbm(h, w, rng, scales=(32, 14, 6), gains=(0.55, 0.30, 0.15)):
    out = np.zeros((h, w), dtype=np.float32)
    for s, g in zip(scales, gains):
        out += vnoise(h, w, s, rng) * g
    return out


def new_cell(w, h, base):
    c = np.zeros((h, w, 4), dtype=np.float32)
    c[:, :, :3] = np.array(base, dtype=np.float32)
    return c


def paint_leaf(canvas, x0, y0, ang, length, width, color, vein, shape='oval', serr=0.0,
               noise=None, rng=None, alpha=1.0, tip_drip=False, edge_col=None, edge_amt=0.35):
    H, W = canvas.shape[:2]
    ca, sa = math.cos(ang), math.sin(ang)
    pad = width + 4
    xs = [x0, x0 + ca * length, x0 - sa * pad, x0 + sa * pad + ca * length]
    ys = [y0, y0 + sa * length, y0 + ca * pad, y0 - ca * pad + sa * length]
    xa = max(0, int(math.floor(min(xs)))); xb = min(W, int(math.ceil(max(xs)) + 1))
    ya = max(0, int(math.floor(min(ys)))); yb = min(H, int(math.ceil(max(ys)) + 1))
    if xb <= xa or yb <= ya:
        return
    yy, xx = np.mgrid[ya:yb, xa:xb].astype(np.float32)
    dx = xx + 0.5 - x0; dy = yy + 0.5 - y0
    along = dx * ca + dy * sa
    across = -dx * sa + dy * ca
    t = along / max(length, 1e-3)
    u = np.clip(t, 0.0, 1.0)
    if shape == 'oval':
        prof = np.abs(np.sin(np.pi * np.power(u, 0.72))) ** 0.80
    elif shape == 'lance':
        prof = np.power(u, 0.42) * np.power(1.0 - u, 0.62) * 2.05
    elif shape == 'heart':
        prof = np.abs(np.sin(np.pi * np.power(u, 0.55))) ** 0.72 * (1.0 - 0.20 * u)
        prof += 0.16 * np.exp(-((u - 0.06) / 0.11) ** 2)
    elif shape == 'palm':
        prof = np.power(np.clip(1.0 - u, 0.0, 1.0), 0.78) * np.power(u + 0.04, 0.22)
    else:
        prof = np.abs(np.sin(np.pi * u)) ** 0.8
    prof = np.nan_to_num(prof, nan=0.0, posinf=0.0, neginf=0.0)
    prof = np.clip(prof, 0.0, None)
    mx = float(prof.max())
    if mx > 1e-4:
        prof = prof / mx
    if serr > 0.0:
        prof = prof * (1.0 + serr * (np.sin(u * length * 0.30) + 0.5 * np.sin(u * length * 0.71 + 1.7)))
    wpx = width * prof
    end = np.minimum(along * 1.4, (length - along) * (3.2 if tip_drip else 1.4))
    cov = np.clip(np.minimum(wpx - np.abs(across), end) + 0.5, 0.0, 1.0)
    cov = cov * (t >= -0.02) * (t <= 1.02) * alpha
    if cov.max() <= 0.001:
        return
    col = np.array(color, dtype=np.float32)[None, None, :] * np.ones((yb - ya, xb - xa, 1), dtype=np.float32)
    col *= (0.84 + 0.30 * u)[:, :, None]
    # midrib
    rib_w = max(0.85, width * 0.055)
    rib = np.exp(-(across / rib_w) ** 2) * (0.95 - 0.35 * u)
    vc = np.array(vein, dtype=np.float32)[None, None, :]
    col = col * (1.0 - 0.52 * rib[:, :, None]) + vc * 0.52 * rib[:, :, None]
    # side veins
    sv = 0.5 + 0.5 * np.sin((along * 0.42 - np.abs(across) * 0.92) * 3.2 + 0.7)
    sv = np.power(sv, 6.0) * np.clip(1.0 - np.abs(across) / np.maximum(wpx, 1.0), 0.0, 1.0) * 0.34
    col = col * (1.0 - 0.5 * sv[:, :, None]) + vc * 0.5 * sv[:, :, None]
    if noise is not None:
        n = noise[ya:yb, xa:xb]
        col *= (0.84 + 0.32 * n)[:, :, None]
    ec = np.array(edge_col if edge_col is not None else vein, dtype=np.float32)[None, None, :]
    edge = np.clip(1.0 - (wpx - np.abs(across)) / max(1.5, width * 0.11), 0.0, 1.0) * edge_amt
    col = col * (1.0 - edge[:, :, None] * 0.55) + ec * edge[:, :, None] * 0.55
    col = np.clip(col, 0.0, 1.0)
    sub = canvas[ya:yb, xa:xb]
    sub[:, :, :3] = sub[:, :, :3] * (1.0 - cov[:, :, None]) + col * cov[:, :, None]
    sub[:, :, 3] = np.maximum(sub[:, :, 3], cov)


def paint_blob(canvas, cx, cy, rx, ry, color, noise=None, highlight=0.0, alpha=1.0, rng=None):
    H, W = canvas.shape[:2]
    xa = max(0, int(cx - rx - 2)); xb = min(W, int(cx + rx + 3))
    ya = max(0, int(cy - ry - 2)); yb = min(H, int(cy + ry + 3))
    if xb <= xa or yb <= ya:
        return
    yy, xx = np.mgrid[ya:yb, xa:xb].astype(np.float32)
    d = np.sqrt(((xx + 0.5 - cx) / max(rx, 0.5)) ** 2 + ((yy + 0.5 - cy) / max(ry, 0.5)) ** 2)
    cov = np.clip((1.0 - d) * min(rx, ry) + 0.5, 0.0, 1.0) * alpha
    if cov.max() <= 0.001:
        return
    base = np.array(color, dtype=np.float32)[None, None, :] * np.ones((yb - ya, xb - xa, 1), dtype=np.float32)
    shade = 0.72 + 0.34 * np.clip(1.0 - d, 0.0, 1.0)
    if highlight > 0.0:
        hl = np.exp(-(((xx - (cx - rx * 0.32)) / (rx * 0.45)) ** 2 + ((yy - (cy - ry * 0.35)) / (ry * 0.42)) ** 2))
        base = base * (1.0 + highlight * hl[:, :, None])
    if noise is not None:
        base *= (0.84 + 0.30 * noise[ya:yb, xa:xb])[:, :, None]
    base *= shade[:, :, None]
    base = np.clip(base, 0.0, 1.0)
    sub = canvas[ya:yb, xa:xb]
    sub[:, :, :3] = sub[:, :, :3] * (1.0 - cov[:, :, None]) + base * cov[:, :, None]
    sub[:, :, 3] = np.maximum(sub[:, :, 3], cov)


def paint_bark_broad(rng):
    w = h = 256
    noise = fbm(h, w, rng, (48, 18, 7), (0.5, 0.3, 0.2))
    xs = np.arange(w, dtype=np.float32)[None, :]
    ys = np.arange(h, dtype=np.float32)[:, None]
    # wavy vertical fibres / ridges
    wob = (vnoise(h, w, 34, rng) - 0.5) * 26.0 + (vnoise(h, w, 11, rng) - 0.5) * 8.0
    ridge = 0.5 + 0.5 * np.sin((xs + wob) * 0.42 + 0.9 * np.sin(ys * 0.05))
    ridge2 = 0.5 + 0.5 * np.sin((xs * 1.8 + wob * 1.6) * 0.55)
    groove = np.clip((ridge2 - 0.55) * 3.0, 0.0, 1.0)
    col = np.zeros((h, w, 3), dtype=np.float32)
    light = np.array((0.42, 0.34, 0.25), dtype=np.float32)
    dark = np.array((0.15, 0.115, 0.085), dtype=np.float32)
    t = np.clip(0.22 + 0.55 * ridge * (0.55 + 0.45 * noise) + 0.18 * noise, 0.0, 1.0)
    col[:] = dark[None, None, :] + (light - dark)[None, None, :] * t[:, :, None]
    col *= (1.0 - 0.55 * groove)[:, :, None]
    # pale lichen / dry patches
    patch = np.clip((vnoise(h, w, 26, rng) - 0.62) * 3.0, 0.0, 1.0) * 0.35
    col = col * (1 - patch[:, :, None]) + np.array((0.40, 0.39, 0.31), dtype=np.float32)[None, None, :] * patch[:, :, None]
    # horizontal cracks
    crack = np.clip((np.sin(ys * 0.17 + noise * 9.0) - 0.88) * 9.0, 0.0, 1.0)
    col *= (1.0 - 0.5 * crack)[:, :, None]
    c = new_cell(w, h, (0.24, 0.19, 0.14)); c[:, :, :3] = np.clip(col, 0, 1); c[:, :, 3] = 1.0
    return c


def paint_bark_palm(rng):
    w = h = 256
    noise = fbm(h, w, rng, (40, 15, 6), (0.5, 0.3, 0.2))
    xs = np.arange(w, dtype=np.float32)[None, :]
    ys = np.arange(h, dtype=np.float32)[:, None]
    wob = (vnoise(h, w, 30, rng) - 0.5) * 12.0
    # ringed leaf scars: stacked rings every ~26 px
    ring = 0.5 + 0.5 * np.sin((ys + wob) * 2.0 * math.pi / 26.0 + 0.4 * np.sin(xs * 0.04))
    groove = np.power(np.clip(1.0 - np.abs(ring - 0.5) * 2.0, 0.0, 1.0), 2.4) * 0.0
    groove = np.clip(np.power(ring, 3.0) * 1.25, 0.0, 1.0)  # dark groove between rings
    ridge = np.power(np.clip(1.0 - ring, 0.0, 1.0), 0.55)
    fib = vnoise(h, w, 4, rng) * 0.5 + vnoise(h, w, 12, rng) * 0.5
    base = np.array((0.42, 0.38, 0.30), dtype=np.float32)
    hi = np.array((0.68, 0.62, 0.48), dtype=np.float32)
    col = base[None, None, :] * (0.72 + 0.38 * ridge[:, :, None]) + hi[None, None, :] * (0.20 * ridge * (0.5 + 0.5 * fib))[:, :, None]
    col *= (0.78 + 0.44 * noise)[:, :, None]
    col *= (1.0 - 0.22 * groove)[:, :, None]
    # greenish fresh crown-shaft shading near top? subtle vertical streaks
    streak = np.clip((vnoise(h, w, 7, rng) - 0.58) * 3.0, 0.0, 1.0) * 0.20
    col = col * (1 - streak[:, :, None]) + np.array((0.38, 0.42, 0.24), dtype=np.float32)[None, None, :] * streak[:, :, None]
    c = new_cell(w, h, (0.40, 0.36, 0.28)); c[:, :, :3] = np.clip(col, 0, 1); c[:, :, 3] = 1.0
    return c


def paint_neem(rng, variant):
    """Compact feathery neem spray: 5 short pinnate branchlets, leaf tips kept clear of card edges."""
    w = h = 256
    if variant == 0:
        base = (0.10, 0.21, 0.08)
        pal = [(0.13, 0.28, 0.09), (0.18, 0.35, 0.11), (0.24, 0.43, 0.14), (0.16, 0.31, 0.10), (0.30, 0.46, 0.15)]
        vein = (0.42, 0.56, 0.24)
    else:
        base = (0.07, 0.16, 0.08)
        pal = [(0.08, 0.21, 0.10), (0.12, 0.28, 0.13), (0.16, 0.33, 0.15), (0.10, 0.24, 0.11), (0.20, 0.37, 0.16), (0.14, 0.30, 0.12)]
        vein = (0.38, 0.50, 0.26)
    c = new_cell(w, h, base)
    noise = fbm(h, w, rng, (30, 12, 5), (0.5, 0.3, 0.2))
    specs = [
        ((128, 242), -0.80, 0.035, 114, 0),
        ((126, 242), -1.20, -0.020, 126, 1),
        ((128, 240), -1.57, 0.010, 132, 2),
        ((130, 242), -1.94, 0.020, 126, 3),
        ((128, 242), -2.34, -0.035, 114, 4),
    ]
    for (bx, by), ang0, curve, length, pi in specs:
        steps = 44
        pts = [(float(bx), float(by))]
        x, y = float(bx), float(by)
        for i in range(steps):
            t = i / steps
            a = ang0 + curve * t * 4.2
            x += math.cos(a) * length / steps
            y += math.sin(a) * length / steps
            pts.append((x, y))
        for i in range(0, steps, 2):
            x0, y0 = pts[i]; x1, y1 = pts[i + 2]
            paint_leaf(c, x0, y0, math.atan2(y1 - y0, x1 - x0), 8.0, 1.5, (0.22, 0.30, 0.11), vein, shape='oval',
                       noise=noise, alpha=0.95)
        npairs = 9
        for k in range(npairs):
            t = 0.16 + 0.80 * k / (npairs - 1)
            idx = min(steps - 1, int(t * steps))
            px, py = pts[idx]
            tx, ty = pts[idx + 1][0] - px, pts[idx + 1][1] - py
            ra = math.atan2(ty, tx)
            llen = 24.0 + 15.0 * math.sin(math.pi * (0.10 + 0.82 * k / (npairs - 1)))
            lw = 4.1 + 1.1 * math.sin(math.pi * k / npairs)
            for sgn in (-1.0, 1.0):
                la = ra + sgn * (1.00 - 0.25 * t)
                col = pal[(k * 2 + (0 if sgn > 0 else 1) + pi) % len(pal)]
                col = tuple(np.clip(np.array(col) * rng.uniform(0.88, 1.12), 0, 1))
                paint_leaf(c, px, py, la, llen, lw, col, vein, shape='lance', serr=0.10,
                           noise=noise, alpha=1.0, edge_col=(0.34, 0.47, 0.16), edge_amt=0.22)
        tx, ty = pts[-2]; ex, ey = pts[-1]
        col = pal[(pi + 2) % len(pal)]
        paint_leaf(c, ex, ey, math.atan2(ey - ty, ex - tx), 26.0, 4.6, col, vein, shape='lance', serr=0.08, noise=noise)
    return c


def paint_amaltas_leaf(rng):
    w = h = 256
    base = (0.16, 0.30, 0.09)
    pal = [(0.20, 0.38, 0.11), (0.26, 0.45, 0.13), (0.31, 0.49, 0.16), (0.24, 0.42, 0.12), (0.36, 0.50, 0.18)]
    vein = (0.55, 0.64, 0.30)
    c = new_cell(w, h, base)
    noise = fbm(h, w, rng, (32, 13, 5), (0.5, 0.3, 0.2))
    rachises = [
        ((42, 236), -1.05, 0.10, 250, 6, 1.0),
        ((204, 246), -1.96, -0.10, 240, 6, 0.96),
        ((126, 132), -0.52, 0.06, 150, 4, 0.85),
    ]
    for (bx, by), ang0, curve, length, pairs, sc in rachises:
        steps = 48
        pts = [(float(bx), float(by))]
        x, y = float(bx), float(by)
        for i in range(steps):
            t = i / steps
            a = ang0 + curve * t
            x += math.cos(a) * length / steps
            y += math.sin(a) * length / steps
            pts.append((x, y))
        for i in range(0, steps, 2):
            x0, y0 = pts[i]; x1, y1 = pts[i + 2]
            paint_leaf(c, x0, y0, math.atan2(y1 - y0, x1 - x0), 11.0, 2.2, (0.30, 0.36, 0.14), vein, shape='oval', noise=noise)
        for k in range(pairs):
            t = 0.12 + 0.82 * k / max(pairs - 1, 1)
            idx = min(steps - 1, int(t * steps))
            px, py = pts[idx]
            tx, ty = pts[idx + 1][0] - px, pts[idx + 1][1] - py
            ra = math.atan2(ty, tx)
            llen = (64.0 - 14.0 * t) * sc
            lw = (19.0 - 4.0 * t) * sc
            for sgn in (-1.0, 1.0):
                la = ra + sgn * (0.95 - 0.18 * t)
                col = pal[(k + (0 if sgn > 0 else 2)) % len(pal)]
                col = tuple(np.clip(np.array(col) * rng.uniform(0.88, 1.12), 0, 1))
                paint_leaf(c, px, py, la, llen, lw, col, vein, shape='oval', serr=0.015,
                           noise=noise, edge_col=(0.42, 0.55, 0.20), edge_amt=0.3)
        ex, ey = pts[-1]; tx, ty = pts[-2]
        paint_leaf(c, ex, ey, math.atan2(ey - ty, ex - tx), 60 * sc, 20 * sc, pal[1], vein, shape='oval', noise=noise)
    return c


def paint_amaltas_flower(rng):
    w = h = 256
    base = (0.62, 0.40, 0.06)
    c = new_cell(w, h, base)
    noise = fbm(h, w, rng, (30, 12, 5), (0.5, 0.3, 0.2))
    yellows = [(0.98, 0.78, 0.16), (0.95, 0.62, 0.10), (1.00, 0.86, 0.30), (0.91, 0.50, 0.07), (0.99, 0.72, 0.12), (0.90, 0.82, 0.35)]
    # green backdrop leaves at the top so the cluster reads as a leaf spray with hanging racemes
    for i in range(9):
        x = rng.uniform(24, 232); y = rng.uniform(18, 104)
        ang = rng.uniform(0, math.tau)
        col = (rng.uniform(0.16, 0.27), rng.uniform(0.30, 0.42), rng.uniform(0.08, 0.14))
        paint_leaf(c, x, y, ang, rng.uniform(44, 66), rng.uniform(13, 18), col, (0.45, 0.55, 0.22), shape='oval', noise=noise)
    # drooping racemes
    chains = 8
    for ci in range(chains):
        x = 28 + ci * (200.0 / (chains - 1)) + rng.uniform(-8, 8)
        y = rng.uniform(28, 70)
        length = rng.uniform(140, 205)
        lean = rng.uniform(-0.28, 0.28)
        steps = 46
        for k in range(steps):
            t = k / steps
            px = x + lean * t * 46.0 + 7.0 * math.sin(t * 4.2 + ci)
            py = y + t * length
            if k % 2 == 0 and py < 246:
                # thin stem
                paint_leaf(c, px, py, math.pi * 0.5, 10, 1.6, (0.30, 0.28, 0.10), (0.35, 0.32, 0.12), shape='oval', noise=noise)
            if k > 2 and k % 3 == 0 and py < 242:
                r = rng.uniform(6.2, 10.2) * (1.0 - 0.32 * t)
                col = yellows[(ci + k) % len(yellows)]
                col = tuple(np.clip(np.array(col) * rng.uniform(0.9, 1.08), 0, 1))
                ox = px + rng.uniform(-9, 9); oy = py + rng.uniform(-8, 8)
                paint_blob(c, ox, oy, r, r * rng.uniform(0.8, 1.15), col, noise=noise, highlight=0.22)
                # small darker bud / petal shadow
                if rng.random() < 0.55:
                    paint_blob(c, ox + rng.uniform(-3, 3), oy + rng.uniform(1, 4), r * 0.48, r * 0.42,
                               (col[0] * 0.72, col[1] * 0.55, col[2] * 0.35), noise=noise)
    # top buds
    for i in range(14):
        px = rng.uniform(20, 236); py = rng.uniform(12, 70)
        r = rng.uniform(4.5, 8.0)
        paint_blob(c, px, py, r, r, yellows[i % len(yellows)], noise=noise, highlight=0.2)
    return c


def _paint_peepal_legacy(rng, variant):
    """Legacy rosette painter: called only to advance the shared atlas RNG for other cells."""
    """Tight cluster of 24 small smooth heart leaves with long thin tips (about 15-25 cm in game)."""
    w = h = 256
    if variant == 0:
        base = (0.13, 0.25, 0.08)
        pal = [(0.16, 0.34, 0.11), (0.20, 0.40, 0.13), (0.24, 0.44, 0.15), (0.14, 0.31, 0.10), (0.28, 0.47, 0.17)]
        vein = (0.56, 0.66, 0.33)
    elif variant == 1:
        base = (0.07, 0.17, 0.10)
        pal = [(0.08, 0.24, 0.13), (0.11, 0.30, 0.16), (0.14, 0.34, 0.18), (0.09, 0.27, 0.14), (0.12, 0.32, 0.20)]
        vein = (0.48, 0.64, 0.42)
    else:
        base = (0.18, 0.30, 0.09)
        pal = [(0.28, 0.44, 0.14), (0.34, 0.48, 0.17), (0.25, 0.42, 0.13), (0.33, 0.50, 0.19), (0.38, 0.49, 0.20)]
        vein = (0.62, 0.68, 0.36)
    c = new_cell(w, h, base)
    noise = fbm(h, w, rng, (34, 14, 6), (0.5, 0.3, 0.2))
    twigs = [
        ((118, 228), -0.86, 0.10, 82),
        ((136, 230), -1.56, 0.02, 88),
        ((126, 220), -2.26, -0.10, 80),
    ]
    leaf_n = 0
    for (bx, by), ang0, curve, length in twigs:
        steps = 20
        pts = [(float(bx), float(by))]; x, y = float(bx), float(by)
        for i in range(steps):
            t = i / steps
            a = ang0 + curve * t
            x += math.cos(a) * length / steps
            y += math.sin(a) * length / steps
            pts.append((x, y))
        for i in range(0, steps, 2):
            x0, y0 = pts[i]; x1, y1 = pts[i + 2]
            paint_leaf(c, x0, y0, math.atan2(y1 - y0, x1 - x0), 10.0, 1.7, (0.25, 0.31, 0.13), vein, shape='oval', noise=noise)
        for k in range(3):
            t = 0.24 + 0.66 * k / 2.0
            idx = min(steps - 1, int(t * steps))
            px, py = pts[idx]
            tx, ty = pts[idx + 1][0] - px, pts[idx + 1][1] - py
            ra = math.atan2(ty, tx)
            for sgn in (-1.0, 1.0):
                la = ra + sgn * rng.uniform(0.68, 1.02)
                llen = rng.uniform(55.0, 64.0)
                lw = llen * rng.uniform(0.28, 0.34)
                col = pal[int(rng.integers(0, len(pal)))]
                col = tuple(np.clip(np.array(col) * rng.uniform(0.88, 1.12), 0, 1))
                paint_leaf(c, px, py, la, llen, lw, col, vein, shape='heart', serr=0.0, noise=noise,
                           tip_drip=True, edge_col=(0.40, 0.52, 0.22), edge_amt=0.26)
                leaf_n += 1
        ex, ey = pts[-1]; tx, ty = pts[-2]
        llen = rng.uniform(56.0, 65.0)
        col = pal[int(rng.integers(0, len(pal)))]
        col = tuple(np.clip(np.array(col) * rng.uniform(0.9, 1.1), 0, 1))
        paint_leaf(c, ex, ey, math.atan2(ey - ty, ex - tx), llen, llen * 0.30, col, vein, shape='heart', serr=0.0,
                   noise=noise, tip_drip=True, edge_col=(0.40, 0.52, 0.22), edge_amt=0.26)
        leaf_n += 1
    # 3 more leaves filling the middle (24 leaves per card)
    for (px, py, a) in ((104, 178, -2.25), (152, 180, -0.90), (128, 164, -1.55)):
        llen = rng.uniform(56.0, 64.0)
        col = pal[int(rng.integers(0, len(pal)))]
        paint_leaf(c, px, py, a, llen, llen * rng.uniform(0.28, 0.33), col, vein, shape='heart', serr=0.0,
                   noise=noise, tip_drip=True, edge_col=(0.40, 0.52, 0.22), edge_amt=0.26)
    return c



def _pp_poly_pts(ctrl):
    """Sample a quadratic/cubic-ish polyline through control points (smooth Catmull-like)."""
    pts = []
    n = len(ctrl)
    for i in range(n - 1):
        p0 = ctrl[max(0, i - 1)]; p1 = ctrl[i]; p2 = ctrl[i + 1]; p3 = ctrl[min(n - 1, i + 2)]
        for k in range(10):
            t = k / 10.0
            t2 = t * t; t3 = t2 * t
            x = 0.5 * ((2 * p1[0]) + (-p0[0] + p2[0]) * t + (2 * p0[0] - 5 * p1[0] + 4 * p2[0] - p3[0]) * t2 + (-p0[0] + 3 * p1[0] - 3 * p2[0] + p3[0]) * t3)
            y = 0.5 * ((2 * p1[1]) + (-p0[1] + p2[1]) * t + (2 * p0[1] - 5 * p1[1] + 4 * p2[1] - p3[1]) * t2 + (-p0[1] + 3 * p1[1] - 3 * p2[1] + p3[1]) * t3)
            pts.append((x, y))
    pts.append(ctrl[-1])
    return pts


def _pp_poly_at(pts, t):
    # cumulative arc-length lookup
    total = 0.0
    lens = []
    for a, b in zip(pts, pts[1:]):
        d = math.hypot(b[0] - a[0], b[1] - a[1])
        lens.append(d); total += d
    t = max(0.0, min(1.0, t))
    target = t * total
    acc = 0.0
    for i, d in enumerate(lens):
        if acc + d >= target or i == len(lens) - 1:
            u = 0.0 if d <= 1e-6 else (target - acc) / d
            a, b = pts[i], pts[i + 1]
            dx, dy = b[0] - a[0], b[1] - a[1]
            return (a[0] + dx * u, a[1] + dy * u, dx, dy)
        acc += d
    a, b = pts[-2], pts[-1]
    return (b[0], b[1], b[0] - a[0], b[1] - a[1])


_PEEPAL_GREENS = [
    [(0.15, 0.32, 0.10), (0.19, 0.38, 0.12), (0.23, 0.43, 0.14), (0.17, 0.35, 0.11), (0.21, 0.40, 0.13)],
    [(0.11, 0.26, 0.11), (0.14, 0.32, 0.14), (0.18, 0.37, 0.16), (0.12, 0.29, 0.13), (0.20, 0.40, 0.17)],
    [(0.18, 0.35, 0.11), (0.23, 0.42, 0.14), (0.27, 0.46, 0.16), (0.20, 0.39, 0.13), (0.25, 0.44, 0.15)],
]
_PEEPAL_LIGHTS = [(0.30, 0.45, 0.15), (0.35, 0.49, 0.18), (0.28, 0.43, 0.13), (0.38, 0.50, 0.20)]
_PEEPAL_COPPER = [(0.38, 0.34, 0.17), (0.34, 0.30, 0.15), (0.41, 0.37, 0.19)]


def _pp_draw_twig(c, noise, rng, ctrl, n_leaves, variant, copper_roll=0.0, copper_k=-1,
                  start_side=1.0, length_range=(52.0, 63.0), width_mult=1.0, thick=1.8):
    """A twig running along the card with alternating hanging heart leaves + short stalks.
    copper_roll keeps the historical RNG call pattern (geometry/alpha unchanged); copper_k is a
    deterministic single leaf per twig that gets the muted copper-green young colour."""
    pts = _pp_poly_pts(ctrl)
    vein = (0.58, 0.68, 0.36) if variant != 1 else (0.48, 0.64, 0.42)
    stem_col = (0.30, 0.28, 0.14)
    stem_vein = (0.40, 0.37, 0.19)
    for i in range(0, len(pts) - 1, 2):
        x0, y0 = pts[i]; x1, y1 = pts[i + 1]
        paint_leaf(c, x0, y0, math.atan2(y1 - y0, x1 - x0), 4.2, thick, stem_col, stem_vein, shape='oval', noise=noise)
    side = start_side
    leaves_done = 0
    for k in range(n_leaves):
        t = 0.04 + 0.94 * (float(k) + 0.5) / float(n_leaves)
        px, py, dx, dy = _pp_poly_at(pts, t)
        ang = math.pi * 0.5 + side * rng.uniform(0.40, 0.84) + rng.uniform(-0.08, 0.08)
        stalk = rng.uniform(4.0, 7.5)
        sx = px + math.cos(ang) * stalk
        sy = py + math.sin(ang) * stalk
        paint_leaf(c, px, py, ang, stalk + 2.0, 1.55, stem_col, stem_vein, shape='oval', noise=noise)
        u1 = rng.uniform(0.0, 1.0)
        was_copper = u1 < copper_roll
        if was_copper:
            ci = int(rng.integers(0, len(_PEEPAL_COPPER)))
            col = _PEEPAL_COPPER[ci]
            vcol = (0.64, 0.62, 0.40)
        else:
            u2 = rng.uniform(0.0, 1.0)
            if u2 < 0.24:
                ci = int(rng.integers(0, len(_PEEPAL_LIGHTS)))
                col = _PEEPAL_LIGHTS[ci]
                vcol = (0.66, 0.72, 0.40)
            else:
                pal = _PEEPAL_GREENS[variant % len(_PEEPAL_GREENS)]
                ci = int(rng.integers(0, len(pal)))
                col = pal[ci]
                vcol = vein
        # deterministic young-leaf selection: about 1 in 15, muted light copper-green
        is_young = (k == copper_k)
        if is_young:
            col = _PEEPAL_COPPER[(ci + variant) % len(_PEEPAL_COPPER)]
            vcol = (0.64, 0.62, 0.40)
        elif was_copper:
            pal = _PEEPAL_GREENS[variant % len(_PEEPAL_GREENS)]
            col = pal[ci % len(pal)]
            vcol = vein
        col = tuple(np.clip(np.array(col) * rng.uniform(0.90, 1.10), 0, 1))
        llen = rng.uniform(*length_range) * (0.82 + 0.18 * math.sin(math.pi * min(1.0, 0.2 + 0.8 * t)))
        lw = llen * rng.uniform(0.34, 0.40) * width_mult
        paint_leaf(c, sx, sy, ang, llen, lw, col, vcol, shape='heart', serr=0.0, noise=noise,
                   tip_drip=True, edge_col=tuple(np.clip(np.array(vcol) * 0.82, 0, 1)), edge_amt=0.30)
        side = -side
        leaves_done += 1
    return leaves_done


def _pp_new_cell(variant):
    w = h = 256
    base = (0.12, 0.22, 0.08)
    c = new_cell(w, h, base)
    rng = np.random.default_rng(905101 + variant * 7919)
    noise = fbm(h, w, rng, (34, 14, 6), (0.5, 0.3, 0.2))
    if variant == 0:
        # layout A: twig running diagonally from upper-left down-right, leaves alternating left/right
        _pp_draw_twig(c, noise, rng, [(54, 6), (68, 38), (86, 72), (108, 106), (130, 140), (148, 172)], 21, 0,
                      copper_roll=0.04, copper_k=12, start_side=1.0, length_range=(54.0, 65.0))
    elif variant == 1:
        # layout B: twig running from upper-right down-left, deeper greens, different leaf rhythm
        _pp_draw_twig(c, noise, rng, [(200, 6), (184, 40), (160, 74), (134, 108), (106, 142), (86, 174)], 21, 1,
                      copper_roll=0.0, copper_k=7, start_side=-1.0, length_range=(54.0, 65.0))
    else:
        # layout C: short main stem forking into two hanging branches, lighter young leaves + copper tips
        _pp_draw_twig(c, noise, rng, [(128, 5), (127, 30), (128, 56)], 0, 2, copper_roll=0.0)
        _pp_draw_twig(c, noise, rng, [(128, 52), (106, 76), (82, 102), (60, 132)], 10, 2,
                      copper_roll=0.09, copper_k=4, start_side=1.0, length_range=(54.0, 64.0))
        _pp_draw_twig(c, noise, rng, [(128, 52), (152, 78), (178, 106), (200, 146)], 11, 2,
                      copper_roll=0.09, copper_k=7, start_side=-1.0, length_range=(54.0, 64.0))
    return c


def paint_peepal_new(variant):
    return _pp_new_cell(variant)


def paint_far_peepal_new():
    """Dense far cluster of the same hanging twig leaves/colours for the 52-68 m crossfade."""
    w = h = 256
    c = new_cell(w, h, (0.11, 0.22, 0.08))
    rng = np.random.default_rng(905999)
    noise = fbm(h, w, rng, (34, 14, 6), (0.5, 0.3, 0.2))
    # four hanging twigs across the full card, overlapping alternating leaves
    _pp_draw_twig(c, noise, rng, [(28, 4), (36, 40), (50, 82), (68, 124), (82, 168)], 15, 0,
                  copper_roll=0.05, copper_k=7, start_side=1.0, length_range=(46, 57), width_mult=1.10, thick=2.2)
    _pp_draw_twig(c, noise, rng, [(94, 2), (92, 42), (98, 84), (112, 126), (124, 170)], 15, 2,
                  copper_roll=0.06, copper_k=7, start_side=-1.0, length_range=(46, 57), width_mult=1.10, thick=2.2)
    _pp_draw_twig(c, noise, rng, [(158, 2), (164, 44), (152, 86), (146, 128), (142, 170)], 15, 1,
                  copper_roll=0.05, copper_k=7, start_side=1.0, length_range=(46, 57), width_mult=1.10, thick=2.2)
    _pp_draw_twig(c, noise, rng, [(224, 4), (214, 46), (204, 86), (196, 126), (190, 168)], 14, 0,
                  copper_roll=0.05, copper_k=7, start_side=-1.0, length_range=(46, 57), width_mult=1.10, thick=2.2)
    return c

def paint_far_cluster(rng, kind):
    w = h = 256
    if kind == 'neem':
        base = (0.10, 0.22, 0.08)
        pal = [(0.11, 0.26, 0.09), (0.16, 0.34, 0.11), (0.20, 0.40, 0.13), (0.09, 0.22, 0.09), (0.17, 0.36, 0.13)]
        shape = 'oval'
        lens = (34, 60); wids = (10, 17)
    elif kind == 'amaltas':
        base = (0.18, 0.32, 0.09)
        pal = [(0.22, 0.40, 0.12), (0.29, 0.47, 0.15), (0.34, 0.50, 0.17), (0.20, 0.36, 0.11)]
        shape = 'oval'
        lens = (34, 56); wids = (13, 21)
    else:
        base = (0.12, 0.25, 0.08)
        pal = [(0.15, 0.33, 0.11), (0.20, 0.40, 0.13), (0.25, 0.44, 0.15), (0.10, 0.25, 0.12), (0.28, 0.40, 0.16)]
        shape = 'heart'
        lens = (42, 72); wids = (20, 34)
    vein = (0.45, 0.58, 0.26)
    c = new_cell(w, h, base)
    noise = fbm(h, w, rng, (30, 12, 5), (0.5, 0.3, 0.2))
    # dense cloud in 4 overlapping lobes leaving an irregular, lobed silhouette with a few gaps
    lobes = [(86, 104, 62), (168, 96, 60), (82, 164, 58), (170, 166, 60), (128, 128, 66)]
    for lx, ly, lr in lobes:
        n = 24 if kind == 'neem' else 18
        for i in range(n):
            a = rng.uniform(0, math.tau); rr = lr * math.sqrt(rng.uniform(0.0, 1.0))
            px = lx + math.cos(a) * rr; py = ly + math.sin(a) * rr
            ang = rng.uniform(0, math.tau)
            ll = rng.uniform(*lens); lw = rng.uniform(*wids)
            if py < 12 or py > 244 or px < 12 or px > 244:
                continue
            col = pal[int(rng.integers(0, len(pal)))]
            col = tuple(np.clip(np.array(col) * rng.uniform(0.85, 1.12), 0, 1))
            paint_leaf(c, px, py, ang, ll, lw, col, vein, shape=shape, serr=0.02, noise=noise,
                       tip_drip=(shape == 'heart'))
    if kind == 'amaltas':
        yellows = [(0.98, 0.78, 0.16), (0.95, 0.62, 0.10), (1.00, 0.86, 0.30), (0.92, 0.52, 0.07)]
        for i in range(34):
            lx, ly, lr = lobes[i % len(lobes)]
            a = rng.uniform(0, math.tau); rr = lr * math.sqrt(rng.uniform(0.1, 1.0))
            px = lx + math.cos(a) * rr; py = ly + math.sin(a) * rr
            if px < 16 or px > 240 or py < 16 or py > 240:
                continue
            r = rng.uniform(5.0, 9.0)
            col = yellows[i % len(yellows)]
            paint_blob(c, px, py, r, r * rng.uniform(0.9, 1.25), col, noise=noise, highlight=0.22)
    return c


def paint_palm_frond(rng, variant):
    """Narrow date-palm frond: thin rachis with separated narrow leaflets, no orange/brown leaflets."""
    w, h = 512, 256
    if variant == 0:
        base = (0.10, 0.24, 0.08)
        pal = [(0.12, 0.30, 0.10), (0.15, 0.35, 0.12), (0.19, 0.41, 0.14), (0.10, 0.27, 0.10), (0.22, 0.43, 0.16), (0.25, 0.45, 0.15)]
        rachis = (0.46, 0.53, 0.28)
    else:
        base = (0.09, 0.22, 0.09)
        pal = [(0.10, 0.27, 0.11), (0.12, 0.31, 0.13), (0.15, 0.36, 0.15), (0.08, 0.24, 0.10), (0.18, 0.39, 0.17), (0.13, 0.33, 0.14)]
        rachis = (0.42, 0.50, 0.26)
    c = new_cell(w, h, base)
    noise = fbm(h, w, rng, (34, 13, 5), (0.5, 0.3, 0.2))
    # thin central rachis spanning the cell, kept inside a 4 px top/bottom-safe strip
    for x in range(10, 504, 4):
        paint_leaf(c, x, 128.0, 0.0, 11.0, 1.4, rachis, (0.58, 0.62, 0.36), shape='oval', noise=noise)
    n = 48
    for side in (-1.0, 1.0):
        for k in range(n):
            t = 0.025 + 0.95 * k / (n - 1)
            px = 8.0 + t * 496.0
            # leaflet length: short at base/tip, up to ~104 px (thin, separated with gaps)
            llen = 22.0 + 82.0 * (math.sin(math.pi * (0.04 + 0.92 * t)) ** 0.60)
            # sweep angle ~62 deg at base to ~42 deg at tip, separated from neighbours
            ang = side * (1.08 - 0.34 * t) + 0.09 * math.sin(k * 1.7 + side)
            lw = 2.2 + 1.5 * math.sin(math.pi * t)  # half-width: 4.4-7.4 px full leaflet
            col = pal[(k + (0 if side > 0 else 2) + (variant * 2)) % len(pal)]
            col = tuple(np.clip(np.array(col) * rng.uniform(0.88, 1.12), 0, 1))
            paint_leaf(c, px, 128.0 + side * 1.5, ang, llen, lw, col, (0.34, 0.48, 0.22), shape='palm',
                       noise=noise, alpha=1.0, edge_col=(0.28, 0.42, 0.18), edge_amt=0.22)
    return c


def build_atlas(path=ATLAS_PATH):
    rng = np.random.default_rng(20261229)
    atlas = np.zeros((TEXH, TEXW, 4), dtype=np.float32)
    artists = {
        'bark_broad': lambda: paint_bark_broad(rng),
        'bark_palm': lambda: paint_bark_palm(rng),
        'far_neem': lambda: paint_far_cluster(rng, 'neem'),
        'far_amaltas': lambda: paint_far_cluster(rng, 'amaltas'),
        'neem_a': lambda: paint_neem(rng, 0),
        'neem_b': lambda: paint_neem(rng, 1),
        'amaltas_leaf': lambda: paint_amaltas_leaf(rng),
        'amaltas_flower': lambda: paint_amaltas_flower(rng),
        'peepal_a': lambda: _paint_peepal_legacy(rng, 0),
        'peepal_b': lambda: _paint_peepal_legacy(rng, 1),
        'peepal_c': lambda: _paint_peepal_legacy(rng, 2),
        'far_peepal': lambda: paint_far_cluster(rng, 'peepal'),
        'palm_a': lambda: paint_palm_frond(rng, 0),
        'palm_b': lambda: paint_palm_frond(rng, 1),
    }
    new_peepal = {
        'peepal_a': lambda: paint_peepal_new(0),
        'peepal_b': lambda: paint_peepal_new(1),
        'peepal_c': lambda: paint_peepal_new(2),
        'far_peepal': lambda: paint_far_peepal_new(),
    }
    for name, (x, y, w, h) in FULL_CELLS.items():
        cell = artists[name]()  # advances the shared RNG exactly as before for every cell
        if name in new_peepal:
            cell = new_peepal[name]()  # peepal uses its own RNGs so other cells stay identical
        atlas[y:y + h, x:x + w] = cell
        cov = float((cell[:, :, 3] > 0.4).mean())
        print('ATLAS cell %-15s %dx%d coverage %.1f%%' % (name, w, h, cov * 100))
    write_png(path, atlas)
    print('ATLAS ->', path)


# ============================================================ mesh construction

def P(x, y, z):
    # game frame (x left, y up, z forward) -> Blender (z up, y back); glTF export maps back
    return Vector((x, -z, y))


class TreeBuilder:
    def __init__(self, name, height):
        self.name = name
        self.height = height
        self.lod_a = 1.0 # vertex colour alpha: 1 near LOD, 0 far LOD (dither crossfade flag)
        self.verts = []   # game coords
        self.norms = []   # game coords
        self.uvs = []     # atlas pixels (px, py) top-left image coords, converted on finalize
        self.cols = []    # r sway, g leaf, b variation, a 1
        self.tris = []

    def _v(self, p, n, uvpx, col):
        i = len(self.verts)
        self.verts.append((float(p[0]), float(p[1]), float(p[2])))
        ln = math.sqrt(n[0] * n[0] + n[1] * n[1] + n[2] * n[2]) or 1.0
        self.norms.append((n[0] / ln, n[1] / ln, n[2] / ln))
        self.uvs.append(uvpx)
        self.cols.append(col)
        return i

    def tri(self, p0, p1, p2, n0, n1, n2, uv0, uv1, uv2, c0, c1, c2):
        i0 = self._v(p0, n0, uv0, c0); i1 = self._v(p1, n1, uv1, c1); i2 = self._v(p2, n2, uv2, c2)
        self.tris.append((i0, i1, i2))

    def sway(self, y):
        if y <= 0.0:
            return 0.0
        return max(0.0, min(1.0, (float(y) / self.height) ** 1.6))

    def tube(self, pts, radii, sides, cell, v_tile=1.0, twist=0.0):
        cx, cy, cw, ch = CELLS[cell]
        # stable frame per ring
        rings = []
        for i, (p, r) in enumerate(zip(pts, radii)):
            p = Vector(p)
            if i == 0:
                tan = (Vector(pts[1]) - p).normalized()
            elif i == len(pts) - 1:
                tan = (p - Vector(pts[i - 1])).normalized()
            else:
                tan = (Vector(pts[i + 1]) - Vector(pts[i - 1])).normalized()
            ref = Vector((0, 0, 1)) if abs(tan.z) < 0.85 else Vector((1, 0, 0))
            bx = tan.cross(ref).normalized()
            by = tan.cross(bx).normalized()
            ring = []
            for k in range(sides):
                ang = math.tau * k / sides + twist * i
                radial = bx * math.cos(ang) + by * math.sin(ang)
                ring.append((p + radial * r, radial, k / sides))
            rings.append(ring)
        # cumulative length for v
        dists = [0.0]
        for i in range(1, len(pts)):
            dists.append(dists[-1] + (Vector(pts[i]) - Vector(pts[i - 1])).length)
        total = max(dists[-1], 1e-3)
        for i in range(len(rings) - 1):
            ra, rb = rings[i], rings[i + 1]
            va = dists[i] / total * v_tile
            vb = dists[i + 1] / total * v_tile
            for k in range(sides):
                a0, na0, ua0 = ra[k]
                a1, na1, ua1 = ra[(k + 1) % sides]
                b0, nb0, ub0 = rb[k]
                b1, nb1, ub1 = rb[(k + 1) % sides]
                def uvp(u, v):
                    return (cx + 2.0 + min(max(u, 0.0), 1.0) * (cw - 4.0),
                            cy + 2.0 + (v % 1.0) * (ch - 4.0))
                # seam handling: v % 1 wraps; texture is vertically tileable enough for bark
                uv_a0 = uvp(ua0, va); uv_a1 = uvp(ua1, va); uv_b0 = uvp(ub0, vb); uv_b1 = uvp(ub1, vb)
                if ua1 < ua0:  # seam quad: UV goes 0..1 across the last face
                    uv_a1 = uvp(1.0 + ua1, va); uv_b1 = uvp(1.0 + ub1, vb)
                c_a0 = (self.sway(a0.y), 0.0, 1.0, self.lod_a); c_a1 = (self.sway(a1.y), 0.0, 1.0, self.lod_a)
                c_b0 = (self.sway(b0.y), 0.0, 1.0, self.lod_a); c_b1 = (self.sway(b1.y), 0.0, 1.0, self.lod_a)
                # quad a0,a1,b1,b0 (CCW outward)
                self.tri(a0, b0, b1, na0, nb0, nb1, uv_a0, uv_b0, uv_b1, c_a0, c_b0, c_b1)
                self.tri(a0, b1, a1, na0, nb1, na1, uv_a0, uv_b1, uv_a1, c_a0, c_b1, c_a1)

    def card(self, center, normal_hint, size_w, size_h, cell, clump_center, roll=None, flip=False,
             variation=1.0, alpha_uv_inset=2.0, up_bias=0.35, normal_mode='clump'):
        cx, cy, cw, ch = CELLS[cell]
        center = Vector(center)
        if roll is None:
            # random orientation around a normal biased towards hint
            n = Vector(normal_hint).normalized()
        else:
            n = Vector(normal_hint).normalized()
        # build orthonormal basis (right, up) perpendicular to normal_hint
        ref = Vector((0, 1, 0)) if abs(n.y) < 0.9 else Vector((1, 0, 0))
        right = n.cross(ref).normalized()
        up = right.cross(n).normalized()
        if roll is not None:
            cr, sr = math.cos(roll), math.sin(roll)
            right, up = right * cr + up * sr, up * cr - right * sr
        right = right * (size_w * 0.5)
        up = up * (size_h * 0.5)
        corners = [center - right - up, center + right - up, center + right + up, center - right + up]
        u0, v0 = cx + alpha_uv_inset, cy + alpha_uv_inset
        u1, v1 = cx + cw - alpha_uv_inset, cy + ch - alpha_uv_inset
        if flip:
            uvs = [(u1, v1), (u0, v1), (u0, v0), (u1, v0)]
        else:
            uvs = [(u0, v1), (u1, v1), (u1, v0), (u0, v0)]
        ns = []
        for c in corners:
            if normal_mode == 'clump':
                rad = (c - Vector(clump_center))
                if rad.length < 1e-4:
                    rad = Vector((0, 1, 0))
                rad = rad.normalized()
                nn = (rad + Vector((0, up_bias, 0))).normalized()
            elif normal_mode == 'up':
                nn = Vector((0, 1, 0)) + (c - Vector(clump_center)).normalized() * 0.25
                nn = nn.normalized()
            else:
                nn = Vector(normal_hint).normalized()
            ns.append(nn)
        cols = [(self.sway(c.y), 1.0, variation, self.lod_a) for c in corners]
        # two triangles, correct winding not critical since cull_disabled, keep same as quad
        self.tri(corners[0], corners[1], corners[2], ns[0], ns[1], ns[2], uvs[0], uvs[1], uvs[2], cols[0], cols[1], cols[2])
        self.tri(corners[0], corners[2], corners[3], ns[0], ns[2], ns[3], uvs[0], uvs[2], uvs[3], cols[0], cols[2], cols[3])

    def count_tris(self):
        return len(self.tris)

    def to_object(self, name):
        me = bpy.data.meshes.new(name)
        verts = [P(*v) for v in self.verts]
        faces = self.tris
        me.from_pydata(verts, [], faces)
        me.update()
        # blender expects bottom-left UV, atlas pixels are top-left with y down
        uv_layer = me.uv_layers.new(name='UVMap')
        normals = [P(*n) for n in self.norms]
        # non-indexed: loop i == vertex i
        uv_flat = []
        for i in range(len(self.verts)):
            px, py = self.uvs[i]
            uv_flat.extend((px / TEXW, 1.0 - py / TEXH))
        uv_layer.data.foreach_set('uv', uv_flat)
        col_layer = me.color_attributes.new(name='Col', type='BYTE_COLOR', domain='CORNER')
        col_flat = []
        for c in self.cols:
            col_flat.extend((c[0], c[1], c[2], c[3]))
        col_layer.data.foreach_set('color', col_flat)
        me.color_attributes.active_color = col_layer
        me.color_attributes.render_color_index = me.color_attributes.find('Col')
        for p in me.polygons:
            p.use_smooth = True
        me.normals_split_custom_set_from_vertices(normals)
        me.update()
        ob = bpy.data.objects.new(name, me)
        bpy.context.collection.objects.link(ob)
        return ob


# ============================================================ deterministic helpers

def rnd(seed):
    return np.random.default_rng(seed)


def make_material(atlas_path=ATLAS_PATH):
    mat = bpy.data.materials.get('TreeAtlasMat')
    if mat is not None:
        return mat
    mat = bpy.data.materials.new('TreeAtlasMat')
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new('ShaderNodeOutputMaterial')
    bsdf = nt.nodes.new('ShaderNodeBsdfPrincipled')
    bsdf.inputs['Roughness'].default_value = 0.82
    try:
        bsdf.inputs['Specular IOR Level'].default_value = 0.25
    except Exception:
        pass
    tex = nt.nodes.new('ShaderNodeTexImage')
    img = bpy.data.images.load(atlas_path, check_existing=True)
    img.colorspace_settings.name = 'sRGB'
    tex.image = img
    tex.interpolation = 'Linear'
    nt.links.new(tex.outputs['Color'], bsdf.inputs['Base Color'])
    nt.links.new(tex.outputs['Alpha'], bsdf.inputs['Alpha'])
    nt.links.new(bsdf.outputs['BSDF'], out.inputs['Surface'])
    try:
        mat.surface_render_method = 'DITHERED'
    except Exception:
        pass
    return mat


# ============================================================ species: shared clump layouts

NEEM_HEIGHT = 8.9
NEEM_CLUMPS = [
    # (cx, cy, cz, rx, ry, rz, cells, ncards)
    ((0.10, 7.65, 0.00), 1.65, 1.35, 1.55, ('neem_a',), 16),
    ((-1.85, 6.85, 0.35), 1.60, 1.25, 1.50, ('neem_a', 'neem_b'), 17),
    ((1.80, 6.95, -0.30), 1.55, 1.25, 1.50, ('neem_a',), 17),
    ((-0.75, 6.45, -1.65), 1.40, 1.15, 1.35, ('neem_a', 'neem_b'), 12),
    ((0.95, 6.55, 1.65), 1.40, 1.15, 1.35, ('neem_a',), 12),
    ((-0.15, 8.55, 0.25), 1.18, 1.00, 1.15, ('neem_a',), 9),
]


def build_neem(far=False):
    b = TreeBuilder('neem_far' if far else 'neem', NEEM_HEIGHT)
    if far:
        b.lod_a = 0.0
    r = rnd(101 if not far else 102)
    if not far:
        # tapered slightly bent trunk
        trunk = [(0.0, -0.05, 0.0), (0.02, 0.6, 0.02), (0.09, 1.7, 0.01), (0.16, 2.9, -0.03), (0.14, 3.8, 0.0), (0.05, 4.45, 0.03)]
        radii = [0.33, 0.22, 0.18, 0.15, 0.115, 0.075]
        b.tube(trunk, radii, 6, 'bark_broad', 1.0)
        # 5 visible branches into the clumps
        b_specs = [
            ((0.10, 3.55, 0.0), (-1.85, 6.85, 0.35), 0.085, 0.032),
            ((0.12, 3.75, 0.0), (1.80, 6.95, -0.30), 0.090, 0.034),
            ((0.12, 4.05, 0.0), (-0.75, 6.45, -1.65), 0.078, 0.030),
            ((0.08, 4.15, 0.0), (0.95, 6.55, 1.65), 0.078, 0.030),
            ((0.05, 4.35, 0.02), (-0.15, 8.35, 0.25), 0.070, 0.026),
        ]
        for (a, c, r0, r1) in b_specs:
            a = Vector(a); c = Vector(c)
            mid = a.lerp(c, 0.55) + Vector((0.0, 0.32, 0.0))
            b.tube([a, mid, c], [r0, (r0 + r1) * 0.5, r1], 4, 'bark_broad', 1.0, twist=0.2)
        for (center, rx, ry, rz, cells, n) in NEEM_CLUMPS:
            cc = Vector(center)
            for i in range(n):
                # point in ellipsoid shell, biased inside a little
                d = Vector((r.normal(0.0, 1.0), r.normal(0.0, 1.0), r.normal(0.0, 1.0)))
                if d.length < 1e-4:
                    d = Vector((0, 1, 0))
                d = d.normalized()
                rad = 0.55 + 0.48 * math.sqrt(float(r.random()))
                p = cc + Vector((d.x * rx, d.y * ry, d.z * rz)) * rad
                # card orientation: face roughly outward, random tilt and roll
                out = (p - cc).normalized()
                jitter = Vector((r.normal(0, 1), r.normal(0, 1), r.normal(0, 1))) * 0.55
                nh = (out + jitter).normalized()
                cell = cells[int(r.integers(0, len(cells)))]
                size = float(r.uniform(0.82, 1.02))
                asp = float(CELLS[cell][2]) / float(CELLS[cell][3])
                var = float(r.uniform(0.86, 1.12))
                b.card(p, nh, size * asp * float(r.uniform(0.95, 1.05)), size, cell, cc,
                       roll=float(r.uniform(0, math.tau)), flip=bool(r.random() < 0.5), variation=var)
    else:
        trunk = [(0.0, -0.05, 0.0), (0.06, 1.6, 0.01), (0.14, 3.3, -0.02), (0.05, 4.45, 0.03)]
        b.tube(trunk, [0.32, 0.19, 0.13, 0.06], 4, 'bark_broad', 1.0)
        for (a, c) in [((0.08, 3.7, 0.0), (-1.85, 6.85, 0.35)), ((0.10, 3.9, 0.0), (1.80, 6.95, -0.30)),
                       ((0.06, 4.2, 0.0), (-0.75, 6.45, -1.65)), ((0.05, 4.3, 0.0), (0.95, 6.55, 1.65))]:
            a = Vector(a); c = Vector(c)
            b.tube([a, c], [0.075, 0.025], 3, 'bark_broad')
        for (center, rx, ry, rz, cells, n) in NEEM_CLUMPS:
            cc = Vector(center)
            fn = max(2, int(round(n * 0.14)))
            for i in range(fn):
                d = Vector((r.normal(0.0, 1.0), r.normal(0.0, 1.0), r.normal(0.0, 1.0)))
                if d.length < 1e-4:
                    d = Vector((0, 1, 0))
                d = d.normalized()
                p = cc + Vector((d.x * rx, d.y * ry, d.z * rz)) * (0.30 + 0.45 * float(r.random()))
                nh = (d + Vector((r.normal(0, 1), r.normal(0, 1), r.normal(0, 1))) * 0.35).normalized()
                size = float(r.uniform(2.55, 3.25))
                b.card(p, nh, size, size * float(r.uniform(0.85, 1.05)), 'far_neem', cc,
                       roll=float(r.uniform(0, math.tau)), flip=bool(r.random() < 0.5), variation=float(r.uniform(0.9, 1.08)))
    return b


# ---- date palm
PALM_HEIGHT = 10.6
PALM_TOP = (0.42, 10.15, 0.08)


def build_palm(far=False):
    b = TreeBuilder('palm_far' if far else 'palm', PALM_HEIGHT)
    if far:
        b.lod_a = 0.0
    r = rnd(201 if not far else 202)
    # slightly leaning ringed trunk
    if not far:
        trunk = [(0.0, -0.05, 0.0), (0.06, 1.8, 0.0), (0.16, 3.8, 0.03), (0.28, 5.8, 0.06), (0.37, 7.8, 0.08), (0.42, 9.4, 0.08), (0.42, 10.2, 0.08)]
        radii = [0.36, 0.28, 0.24, 0.215, 0.195, 0.18, 0.17]
        b.tube(trunk, radii, 6, 'bark_palm', 1.0)
    else:
        trunk = [(0.0, -0.05, 0.0), (0.12, 2.8, 0.02), (0.32, 6.2, 0.06), (0.42, 10.2, 0.08)]
        b.tube(trunk, [0.35, 0.25, 0.19, 0.16], 5, 'bark_palm', 1.0)
    top = Vector(PALM_TOP)
    if not far:
        fronds = 19
        segs = 6
        layers = [('up', 4, 1.08, 1.44, 2.7, 3.25), ('mid', 8, 0.40, 0.88, 3.35, 4.05), ('low', 7, 0.02, 0.34, 3.25, 3.95)]
    else:
        fronds = 14
        segs = 3
        layers = [('up', 4, 1.08, 1.44, 2.8, 3.3), ('mid', 6, 0.40, 0.88, 3.4, 4.0), ('low', 4, 0.02, 0.34, 3.3, 3.9)]
    yaw0 = float(r.uniform(0, math.tau))
    idx = 0
    for li, (lname, count, el0, el1, l0, l1) in enumerate(layers):
        for k in range(count):
            yaw = yaw0 + idx * (math.tau / fronds) + float(r.uniform(-0.12, 0.12))
            el = float(r.uniform(el0, el1))
            length = float(r.uniform(l0, l1))
            droop = 0.55 if lname == 'up' else (1.05 if lname == 'mid' else 1.45)
            droop *= float(r.uniform(0.85, 1.15))
            # fronds twist to near-vertical planes so the thin leaflets read from street level
            roll = (1.18 + float(r.uniform(-0.20, 0.20))) * (1.0 if idx % 2 == 0 else -1.0)
            cell = 'palm_a' if (idx % 3 != 1) else 'palm_b'
            start = top + Vector((math.cos(yaw), 0.0, math.sin(yaw))) * 0.14 + Vector((0.0, 0.02 * (idx % 3 - 1), 0.0))
            hdir = Vector((math.cos(yaw), 0.0, math.sin(yaw)))
            side = Vector((-math.sin(yaw), 0.0, math.cos(yaw)))
            # roll the frond plane around its horizontal south direction
            cr, sr = math.cos(roll), math.sin(roll)
            width_dir = side * cr + Vector((0, 1, 0)) * sr
            # integrate curved rachis path
            path = [start.copy()]
            dirs = []
            tans = []
            for s in range(segs + 1):
                t = s / segs
                el_t = el - droop * (t ** 1.65) * (0.45 + 0.55 * t)
                dirv = (hdir * math.cos(el_t) + Vector((0, 1, 0)) * math.sin(el_t)).normalized()
                dirs.append(dirv)
                if s > 0:
                    path.append(path[-1] + dirv * (length / segs))
            # widths along s
            def fw(t):
                # narrow fronds: ~0.62-0.70 m at the widest point, slim at base and tip
                if far:
                    return 0.10 + 0.43 * math.sin(math.pi * min(1.0, t * 0.95 + 0.06)) ** 0.58
                return 0.085 + 0.41 * math.sin(math.pi * min(1.0, t * 0.95 + 0.06)) ** 0.58
            for s in range(segs):
                t0 = s / segs; t1 = (s + 1) / segs
                p0 = path[s]; p1 = path[s + 1]
                seg_dir = (p1 - p0).normalized()
                # keep card's width axis perpendicular to segment direction, blended with horizontal side (twist follows droop)
                w0 = (width_dir - seg_dir * width_dir.dot(seg_dir)).normalized()
                w1 = w0
                hw0 = fw(t0) * 0.5; hw1 = fw(t1) * 0.5
                # uv x along length, y across width: palm cell 512x256
                cx, cy, cw, ch = CELLS[cell]
                ua = cx + 2 + (cw - 4) * t0; ub = cx + 2 + (cw - 4) * t1
                v_top = cy + 2; v_bot = cy + ch - 2
                # vertex ordering around quad: left0, right0, right1, left1
                l0p = p0 - w0 * hw0; r0p = p0 + w0 * hw0
                l1p = p1 - w1 * hw1; r1p = p1 + w1 * hw1
                # normals: up + outward radial from crown
                def fn(p):
                    radial = p - Vector((top.x, top.y, top.z))
                    radial.y *= 0.3
                    if radial.length < 1e-4:
                        radial = Vector((0, 0, 1))
                    n = Vector((0, 1, 0)) + radial.normalized() * 0.45
                    return n.normalized()
                n0l, n0r, n1l, n1r = fn(l0p), fn(r0p), fn(l1p), fn(r1p)
                # sway grows along frond
                sw0 = min(1.0, 0.10 + 0.85 * t0); sw1 = min(1.0, 0.10 + 0.85 * t1)
                c0 = (sw0, 1.0, 1.0, b.lod_a); c1 = (sw1, 1.0, 1.0, b.lod_a)
                uv_l0 = (ua, v_bot); uv_r0 = (ua, v_top); uv_l1 = (ub, v_bot); uv_r1 = (ub, v_top)
                b.tri(l0p, r0p, r1p, n0l, n0r, n1r, uv_l0, uv_r0, uv_r1, c0, c0, c1)
                b.tri(l0p, r1p, l1p, n0l, n1r, n1l, uv_l0, uv_r1, uv_l1, c0, c1, c1)
            idx += 1
    return b


# ---- amaltas
AMALTAS_HEIGHT = 7.4
AMALTAS_CLUMPS = [
    ((0.05, 6.20, 0.10), 1.45, 1.15, 1.40, 12),
    ((-1.65, 5.75, 0.45), 1.40, 1.10, 1.35, 11),
    ((1.65, 5.85, -0.30), 1.40, 1.10, 1.35, 11),
    ((-0.75, 5.55, -1.45), 1.25, 1.00, 1.25, 9),
    ((0.85, 5.65, 1.50), 1.25, 1.00, 1.25, 9),
    ((0.05, 6.85, -0.15), 1.05, 0.90, 1.05, 6),
]


def build_amaltas(far=False):
    b = TreeBuilder('amaltas_far' if far else 'amaltas', AMALTAS_HEIGHT)
    if far:
        b.lod_a = 0.0
    r = rnd(301 if not far else 302)
    if not far:
        trunk = [(0.0, -0.05, 0.0), (0.03, 0.55, 0.01), (0.10, 1.45, 0.02), (0.16, 2.45, -0.02), (0.08, 3.25, 0.02), (0.0, 3.65, 0.02)]
        b.tube(trunk, [0.30, 0.20, 0.17, 0.145, 0.11, 0.075], 6, 'bark_broad', 1.0)
        for (a, c, r0, r1) in [
            ((0.06, 3.0, 0.0), (-1.65, 5.75, 0.45), 0.085, 0.032),
            ((0.08, 3.15, 0.0), (1.65, 5.85, -0.30), 0.090, 0.034),
            ((0.10, 3.35, 0.0), (-0.75, 5.55, -1.45), 0.078, 0.030),
            ((0.05, 3.45, 0.0), (0.85, 5.65, 1.50), 0.078, 0.030),
            ((0.0, 3.6, 0.0), (0.05, 6.75, -0.15), 0.070, 0.028),
        ]:
            a = Vector(a); c = Vector(c)
            mid = a.lerp(c, 0.55) + Vector((0, 0.35, 0))
            b.tube([a, mid, c], [r0, (r0 + r1) * 0.5, r1], 4, 'bark_broad', 1.0, twist=0.2)
        for (center, rx, ry, rz, n) in AMALTAS_CLUMPS:
            cc = Vector(center)
            for i in range(n):
                d = Vector((r.normal(0.0, 1.0), r.normal(0.0, 1.0), r.normal(0.0, 1.0)))
                if d.length < 1e-4:
                    d = Vector((0, 1, 0))
                d = d.normalized()
                rad = 0.55 + 0.48 * math.sqrt(float(r.random()))
                p = cc + Vector((d.x * rx, d.y * ry, d.z * rz)) * rad
                out = (p - cc).normalized()
                jitter = Vector((r.normal(0, 1), r.normal(0, 1), r.normal(0, 1))) * 0.55
                nh = (out + jitter).normalized()
                size = float(r.uniform(1.22, 1.65))
                # 65% leaf clusters, 35% flower clusters in the canopy
                cell = 'amaltas_flower' if r.random() < 0.34 else 'amaltas_leaf'
                b.card(p, nh, size * float(r.uniform(0.9, 1.1)), size, cell, cc,
                       roll=float(r.uniform(0, math.tau)), flip=bool(r.random() < 0.5), variation=float(r.uniform(0.88, 1.10)))
        # hanging flower chains along the lower / outer edge of clumps
        hang_specs = [
            ((0.05, 5.35, 0.10), 3), ((-1.65, 4.95, 0.45), 3), ((1.65, 5.05, -0.30), 3),
            ((-0.75, 4.80, -1.45), 2), ((0.85, 4.90, 1.50), 2),
        ]
        for (base, cnt) in hang_specs:
            base = Vector(base)
            for j in range(cnt):
                a = r.uniform(0, math.tau)
                rad = float(r.uniform(0.75, 1.45))
                p = base + Vector((math.cos(a) * rad, float(r.uniform(-0.15, 0.25)), math.sin(a) * rad))
                w = float(r.uniform(0.68, 0.92)); hh = float(r.uniform(1.15, 1.55))
                # vertical hanging card facing outward from clump center
                out = Vector((math.cos(a), 0.0, math.sin(a)))
                nrm = Vector((-math.sin(a), 0.0, math.cos(a)))  # card plane normal perpendicular to radial? roll around outward axis
                # use card with normal tangential (so card hangs across), roll=90deg so up axis vertical
                cc = base
                b.card(p + Vector((0, -hh * 0.35, 0)), nrm, w, hh, 'amaltas_flower', cc,
                       roll=0.0, flip=bool(r.random() < 0.5), variation=float(r.uniform(0.9, 1.1)))
    else:
        trunk = [(0.0, -0.05, 0.0), (0.07, 1.4, 0.01), (0.13, 2.6, -0.02), (0.0, 3.65, 0.02)]
        b.tube(trunk, [0.28, 0.18, 0.13, 0.06], 4, 'bark_broad', 1.0)
        for (a, c) in [((0.08, 3.2, 0.0), (-1.65, 5.75, 0.45)), ((0.08, 3.3, 0.0), (1.65, 5.85, -0.30)),
                       ((0.08, 3.45, 0.0), (-0.75, 5.55, -1.45)), ((0.04, 3.55, 0.0), (0.85, 5.65, 1.50))]:
            a = Vector(a); c = Vector(c)
            b.tube([a, a.lerp(c, 0.55) + Vector((0, 0.22, 0)), c], [0.075, 0.045, 0.025], 3, 'bark_broad')
        for (center, rx, ry, rz, n) in AMALTAS_CLUMPS:
            cc = Vector(center)
            fn = max(2, int(round(n * 0.18)))
            for i in range(fn):
                d = Vector((r.normal(0.0, 1.0), r.normal(0.0, 1.0), r.normal(0.0, 1.0)))
                if d.length < 1e-4:
                    d = Vector((0, 1, 0))
                d = d.normalized()
                p = cc + Vector((d.x * rx, d.y * ry, d.z * rz)) * (0.30 + 0.45 * float(r.random()))
                nh = (d + Vector((r.normal(0, 1), r.normal(0, 1), r.normal(0, 1))) * 0.35).normalized()
                size = float(r.uniform(2.25, 2.80))
                b.card(p, nh, size, size * float(r.uniform(0.85, 1.05)), 'far_amaltas', cc,
                       roll=float(r.uniform(0, math.tau)), flip=bool(r.random() < 0.5), variation=float(r.uniform(0.9, 1.08)))
    return b


# ---- peepal
PEEPAL_HEIGHT = 10.4
PEEPAL_CLUMPS = [
    ((0.10, 8.15, 0.00), 1.82, 1.50, 1.75, 44, ('peepal_a', 'peepal_b')),
    ((-2.30, 7.45, 0.35), 1.82, 1.48, 1.70, 44, ('peepal_a', 'peepal_b', 'peepal_c')),
    ((2.32, 7.50, -0.32), 1.82, 1.48, 1.70, 44, ('peepal_a', 'peepal_b')),
    ((-1.12, 7.05, -1.78), 1.62, 1.35, 1.55, 38, ('peepal_a', 'peepal_c')),
    ((1.24, 7.12, 1.78), 1.62, 1.35, 1.55, 38, ('peepal_a', 'peepal_b')),
    ((-0.12, 8.98, 0.22), 1.48, 1.28, 1.42, 32, ('peepal_a', 'peepal_c')),
    ((1.98, 6.88, 1.15), 1.48, 1.25, 1.42, 22, ('peepal_b', 'peepal_a')),
]


def _peepal_card_variation(center_y, rad_factor, r):
    clump_top = max(0.0, min(1.0, (center_y - 6.7) / (9.0 - 6.7)))
    v = 0.16 + 0.56 * clump_top + 0.34 * rad_factor + r.uniform(-0.07, 0.07)
    return max(0.0, min(1.0, v))


def build_peepal(far=False):
    b = TreeBuilder('peepal_far' if far else 'peepal', PEEPAL_HEIGHT)
    if far:
        b.lod_a = 0.0
    r = rnd(401 if not far else 402)
    if not far:
        trunk = [(0.0, -0.05, 0.0), (0.06, 0.9, 0.01), (0.16, 2.4, 0.0), (0.15, 3.6, 0.0), (0.03, 4.65, 0.02)]
        b.tube(trunk, [0.40, 0.26, 0.20, 0.14, 0.09], 6, 'bark_broad', 1.0)
        branches = [
            ((0.08, 3.55, 0.0), (-2.30, 7.40, 0.35), 0.105, 0.035),
            ((0.10, 3.75, 0.0), (2.32, 7.45, -0.32), 0.110, 0.038),
            ((0.14, 4.05, 0.0), (-1.12, 7.00, -1.78), 0.095, 0.034),
            ((0.08, 4.15, 0.0), (1.24, 7.07, 1.78), 0.095, 0.034),
            ((0.03, 4.45, 0.0), (-0.12, 8.92, 0.22), 0.100, 0.040),
            ((0.12, 3.9, 0.0), (1.98, 6.83, 1.15), 0.075, 0.030),
        ]
        for (a, c, r0, r1) in branches:
            a = Vector(a); c = Vector(c)
            mid = a.lerp(c, 0.5) + Vector((0, 0.45, 0))
            b.tube([a, mid, c], [r0, (r0 + r1) * 0.55, r1], 3, 'bark_broad', 1.0, twist=0.18)
        for (center, rx, ry, rz, n, cells) in PEEPAL_CLUMPS:
            cc = Vector(center)
            for i in range(n):
                d = Vector((r.normal(0.0, 1.0), r.normal(0.0, 1.0), r.normal(0.0, 1.0)))
                if d.length < 1e-4:
                    d = Vector((0, 1, 0))
                d = d.normalized()
                # half the cards form the outer shell silhouette, half fill the interior so the
                # clump has depth and overlapping leaves instead of a thin hollow layer
                if i % 2 == 0:
                    rad = 0.64 + 0.38 * float(r.random())
                else:
                    rad = 0.12 + 0.56 * float(r.random())
                p = cc + Vector((d.x * rx, d.y * ry, d.z * rz)) * rad
                out = (p - cc).normalized()
                jitter = Vector((r.normal(0, 1), r.normal(0, 1), r.normal(0, 1))) * 0.34
                nh = (out + jitter).normalized()
                cell = cells[int(r.integers(0, len(cells)))]
                size = float(r.uniform(0.82, 1.02))
                asp = float(CELLS[cell][2]) / float(CELLS[cell][3])
                # mostly upright cards (leaves hang down), some roll and mirrored copies
                roll = float(r.uniform(-0.58, 0.58))
                varv = _peepal_card_variation(float(center[1]), max(0.0, min(1.0, rad)), r)
                b.card(p, nh, size * asp * float(r.uniform(0.95, 1.05)), size, cell, cc,
                       roll=roll, flip=bool(r.random() < 0.5), variation=varv)
    else:
        trunk = [(0.0, -0.05, 0.0), (0.08, 1.8, 0.01), (0.16, 3.5, -0.02), (0.03, 4.65, 0.02)]
        b.tube(trunk, [0.39, 0.24, 0.15, 0.07], 4, 'bark_broad', 1.0)
        for (a, c) in [((0.08, 3.8, 0.0), (-2.30, 7.40, 0.35)), ((0.10, 3.95, 0.0), (2.32, 7.45, -0.32)),
                       ((0.12, 4.15, 0.0), (-1.12, 7.00, -1.78)), ((0.08, 4.25, 0.0), (1.24, 7.07, 1.78)),
                       ((0.03, 4.45, 0.0), (-0.12, 8.92, 0.22)), ((0.12, 4.0, 0.0), (1.98, 6.83, 1.15))]:
            a = Vector(a); c = Vector(c)
            b.tube([a, a.lerp(c, 0.55) + Vector((0, 0.25, 0)), c], [0.095, 0.055, 0.028], 3, 'bark_broad')
        for (center, rx, ry, rz, n, cells) in PEEPAL_CLUMPS:
            cc = Vector(center)
            fn = max(2, int(round(n * 0.12)))
            for i in range(fn):
                d = Vector((r.normal(0.0, 1.0), r.normal(0.0, 1.0), r.normal(0.0, 1.0)))
                if d.length < 1e-4:
                    d = Vector((0, 1, 0))
                d = d.normalized()
                if i % 2 == 0:
                    rad = 0.62 + 0.40 * float(r.random())
                else:
                    rad = 0.14 + 0.55 * float(r.random())
                p = cc + Vector((d.x * rx, d.y * ry, d.z * rz)) * rad
                out = (p - cc).normalized()
                nh = (out + Vector((r.normal(0, 1), r.normal(0, 1), r.normal(0, 1))) * 0.25).normalized()
                size = float(r.uniform(2.45, 2.95))
                asp = float(CELLS['far_peepal'][2]) / float(CELLS['far_peepal'][3])
                roll = float(r.uniform(-0.55, 0.55))
                varv = _peepal_card_variation(float(center[1]), max(0.0, min(1.0, rad)), r)
                b.card(p, nh, size * asp * float(r.uniform(0.95, 1.05)), size, 'far_peepal', cc,
                       roll=roll, flip=bool(r.random() < 0.5), variation=varv)
    return b

SPECIES = {
    'neem': (build_neem, lambda: build_neem(True)),
    'palm': (build_palm, lambda: build_palm(True)),
    'amaltas': (build_amaltas, lambda: build_amaltas(True)),
    'peepal': (build_peepal, lambda: build_peepal(True)),
}


# ============================================================ Blender scene, preview, export

def clear_scene():
    for ob in list(bpy.data.objects):
        bpy.data.objects.remove(ob, do_unlink=True)
    for me in list(bpy.data.meshes):
        bpy.data.meshes.remove(me)


def assign_material(ob, mat):
    ob.data.materials.clear()
    ob.data.materials.append(mat)


def export_glb(builder, path, mat):
    clear_scene()
    ob = builder.to_object(builder.name)
    assign_material(ob, mat)
    bpy.ops.object.select_all(action='DESELECT')
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tri_count = len(ob.data.polygons)
    bpy.ops.export_scene.gltf(
        filepath=path, export_format='GLB', use_selection=True, export_apply=False,
        export_yup=True, export_normals=True, export_texcoords=True,
        export_materials='NONE', export_vertex_color='ACTIVE', export_all_vertex_colors=False,
        export_active_vertex_color_when_no_material=True, export_cameras=False, export_lights=False,
        export_animations=False, export_skins=False, export_morph=False,
    )
    print('EXPORT %-12s tris=%d verts=%d surfaces=1 -> %s' % (builder.name, tri_count, len(builder.verts), path))
    return tri_count


def setup_preview_scene(mat, width=640, height=640, lineup=False):
    sc = bpy.context.scene
    sc.render.engine = 'CYCLES'
    sc.cycles.device = 'CPU'
    sc.cycles.samples = 24
    sc.cycles.use_denoising = True
    sc.cycles.max_bounces = 4
    sc.render.resolution_x = width
    sc.render.resolution_y = height
    sc.render.resolution_percentage = 100
    sc.render.image_settings.file_format = 'PNG'
    sc.render.film_transparent = False
    sc.view_settings.look = 'AgX - Medium High Contrast'
    sc.view_settings.exposure = 1.0
    # dark dusky violet world
    world = bpy.data.worlds.new('TreePreviewWorld')
    world.use_nodes = True
    wnt = world.node_tree
    wnt.nodes.clear()
    wout = wnt.nodes.new('ShaderNodeOutputWorld')
    bg_cam = wnt.nodes.new('ShaderNodeBackground')
    bg_cam.inputs['Color'].default_value = (0.032, 0.030, 0.055, 1.0)
    bg_cam.inputs['Strength'].default_value = 1.0
    bg_env = wnt.nodes.new('ShaderNodeBackground')
    bg_env.inputs['Color'].default_value = (0.48, 0.49, 0.68, 1.0)
    bg_env.inputs['Strength'].default_value = 1.9
    lp = wnt.nodes.new('ShaderNodeLightPath')
    wmix = wnt.nodes.new('ShaderNodeMixShader')
    wnt.links.new(lp.outputs['Is Camera Ray'], wmix.inputs['Fac'])
    wnt.links.new(bg_env.outputs['Background'], wmix.inputs[1])
    wnt.links.new(bg_cam.outputs['Background'], wmix.inputs[2])
    wnt.links.new(wmix.outputs['Shader'], wout.inputs['Surface'])
    sc.world = world
    # floor
    bpy.ops.mesh.primitive_plane_add(size=80, location=(0, 0, 0))
    floor = bpy.context.object
    fm = bpy.data.materials.new('floor')
    fm.use_nodes = True
    fb = fm.node_tree.nodes.get('Principled BSDF')
    fb.inputs['Base Color'].default_value = (0.004, 0.003, 0.007, 1.0)
    fb.inputs['Roughness'].default_value = 0.9
    try:
        fb.inputs['Specular IOR Level'].default_value = 0.05
    except Exception:
        pass
    floor.data.materials.append(fm)
    # camera: 3/4 low angle like the reference board
    cam_data = bpy.data.cameras.new('cam')
    cam_data.lens = 50
    cam = bpy.data.objects.new('cam', cam_data)
    sc.collection.objects.link(cam)
    sc.camera = cam
    cam.location = (8.5, -15.0, 4.3)
    direction = Vector((0.0, 0.0, 4.5)) - cam.location
    cam.rotation_euler = direction.to_track_quat('-Z', 'Y').to_euler()
    # lights: warm key from front-left, magenta rim from right, soft violet overhead fill
    def add_area(name, loc, energy, color, size):
        ld = bpy.data.lights.new(name, 'AREA')
        ld.energy = energy; ld.color = color; ld.size = size
        lo = bpy.data.objects.new(name, ld)
        sc.collection.objects.link(lo)
        lo.location = loc
        dd = Vector((0, 0, 4.0)) - Vector(loc)
        lo.rotation_euler = dd.to_track_quat('-Z', 'Y').to_euler()
        return lo
    if lineup:
        add_area('fill_wide', (0.0, -22.0, 9.5), 52000, (0.80, 0.78, 0.98), 26.0)
        add_area('key_l', (-14.0, -16.0, 11.0), 38000, (1.0, 0.84, 0.66), 10.0)
        add_area('key_r', (14.0, -12.0, 9.0), 28000, (0.95, 0.38, 0.85), 10.0)
        add_area('back', (0.0, 9.0, 12.0), 16000, (0.55, 0.45, 1.0), 12.0)
        add_area('pool', (0.0, -2.4, 0.30), 220, (0.62, 0.45, 1.0), 2.0)
        up = add_area('uplight', (0.0, -9.0, 0.6), 30000, (0.78, 0.58, 1.0), 12.0)
        dd = Vector((0.0, 0.0, 6.0)) - Vector((0.0, -9.0, 0.6))
        up.rotation_euler = dd.to_track_quat('-Z', 'Y').to_euler()
    else:
        add_area('key', (5.0, -7.0, 8.5), 3600, (1.0, 0.86, 0.68), 4.0)
        add_area('rim', (-7.0, 3.0, 5.5), 2600, (0.95, 0.30, 0.85), 4.5)
        add_area('fill', (0.0, -9.0, 3.0), 1500, (0.50, 0.48, 1.0), 5.0)
        add_area('back', (2.0, 7.0, 7.0), 1800, (0.60, 0.45, 1.0), 4.5)
        add_area('pool', (0.0, -2.4, 0.35), 170, (0.62, 0.45, 1.0), 1.6)
        up = add_area('uplight', (0.0, -7.0, 0.5), 2600, (0.80, 0.62, 1.0), 6.0)
        dd = Vector((0.0, 0.0, 5.0)) - Vector((0.0, -7.0, 0.5))
        up.rotation_euler = dd.to_track_quat('-Z', 'Y').to_euler()
    return sc, cam


def add_label(text, cam, width=640, z=-6.0):
    # attach emissive gold label under the camera view
    cu = bpy.data.curves.new('label', 'FONT')
    cu.body = text
    cu.align_x = 'CENTER'
    cu.size = 0.26
    ob = bpy.data.objects.new('label', cu)
    bpy.context.scene.collection.objects.link(ob)
    ob.parent = cam
    ob.location = (0.0, -1.72, z)
    m = bpy.data.materials.new('labelmat')
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new('ShaderNodeOutputMaterial')
    em = nt.nodes.new('ShaderNodeEmission')
    em.inputs['Color'].default_value = (1.0, 0.62, 0.24, 1.0)
    em.inputs['Strength'].default_value = 1.3
    nt.links.new(em.outputs['Emission'], out.inputs['Surface'])
    cu.materials.append(m)
    return ob


def render_preview(species, builders, path, width=1600, height=520, labels=True):
    clear_scene()
    mat = make_material()
    objs = []
    if len(builders) == 1:
        name, b = builders[0]
        ob = b.to_object(name)
        assign_material(ob, mat)
        objs.append((name, ob, 0.0))
    else:
        spacing = 9.3
        n = len(builders)
        for i, (name, b) in enumerate(builders):
            ob = b.to_object(name)
            assign_material(ob, mat)
            x = (i - (n - 1) / 2.0) * spacing
            ob.location.x = x
            objs.append((name, ob, x))
    sc, cam = setup_preview_scene(mat, width, height, len(builders) > 1)
    if len(builders) == 1:
        b0 = builders[0][1]
        scl = max(1.0, b0.height / 10.0) * 1.12
        cam.location = Vector((8.5, -15.0, 2.9)) * scl
        target_y = min(b0.height * 0.55, 5.9)
        direction = Vector((0.0, 0.0, target_y)) - cam.location
        cam.rotation_euler = direction.to_track_quat('-Z', 'Y').to_euler()
    # camera framing wide for lineup (ground-level, low horizon like the reference board)
    if len(builders) > 1:
        cam.data.lens = 46
        cam.location = (0.0, -52.0, 2.9)
        direction = Vector((0.0, 0.0, 5.9)) - cam.location
        cam.rotation_euler = direction.to_track_quat('-Z', 'Y').to_euler()
        if labels:
            n = len(objs)
            for i, (name, ob, x) in enumerate(objs):
                cu = bpy.data.curves.new('label' + name, 'FONT')
                tb = builders[i][1].count_tris()
                cu.body = '%s  -  %d tris' % (name.upper(), tb)
                cu.align_x = 'CENTER'
                cu.size = 0.155
                lo = bpy.data.objects.new('label' + name, cu)
                sc.collection.objects.link(lo)
                lo.parent = cam
                lx = (i - (n - 1) / 2.0) * (5.9 / n)
                lo.location = (lx, -0.86, -8.0)
                m = bpy.data.materials.new('labelmat' + name)
                m.use_nodes = True
                nt = m.node_tree; nt.nodes.clear()
                out = nt.nodes.new('ShaderNodeOutputMaterial')
                em = nt.nodes.new('ShaderNodeEmission')
                em.inputs['Color'].default_value = (1.0, 0.64, 0.27, 1.0)
                em.inputs['Strength'].default_value = 1.1
                nt.links.new(em.outputs['Emission'], out.inputs['Surface'])
                cu.materials.append(m)
    else:
        add_label('%s - %d tris' % (species.upper(), len(builders[0][1].tris)), cam)
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
    print('PREVIEW ->', path)


def main():
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    species = 'all'
    do_export = False
    preview_path = None
    preview_all = False
    atlas_only = False
    no_atlas = False
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == '--species' and i + 1 < len(argv):
            species = argv[i + 1]; i += 2
        elif a == '--preview' and i + 1 < len(argv):
            preview_path = argv[i + 1]; i += 2
        elif a == '--preview_all':
            preview_all = True; i += 1
        elif a == '--export':
            do_export = True; i += 1
        elif a == '--atlas-only':
            atlas_only = True; i += 1
        elif a == '--no-atlas':
            no_atlas = True; i += 1
        else:
            i += 1
    if not no_atlas:
        build_atlas()
    if atlas_only:
        return
    names = list(SPECIES.keys()) if species == 'all' else [species]
    builders_near = {}
    builders_far = {}
    for nm in names:
        bn, bf = SPECIES[nm][0](), SPECIES[nm][1]()
        builders_near[nm] = bn; builders_far[nm] = bf
        print('BUILT %-8s near tris=%d (<=650) far tris=%d (<=160)' % (nm, bn.count_tris(), bf.count_tris()))
        assert bn.count_tris() <= 650, nm + ' near over budget'
        assert bf.count_tris() <= 160, nm + ' far over budget'
    if do_export:
        mat = make_material()
        for nm in names:
            export_glb(builders_near[nm], os.path.join(MODEL_DIR, nm + '.glb'), mat)
            export_glb(builders_far[nm], os.path.join(MODEL_DIR, nm + '_far.glb'), mat)
    if preview_path:
        render_preview(names[0], [(names[0], builders_near[names[0]])], preview_path, 640, 640)
    if preview_all:
        render_preview('trees', [(nm, builders_near[nm]) for nm in ['neem', 'palm', 'amaltas', 'peepal']], PREVIEW_REF, 1600, 560, True)


if __name__ == '__main__':
    main()
