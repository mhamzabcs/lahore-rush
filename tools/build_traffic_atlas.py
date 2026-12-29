"""Paints the shared 2048x2048 traffic art atlas (Pakistani truck-art style, original designs).
usage: python3 tools/build_traffic_atlas.py [out.png] [urdu_words.png]
The Urdu words are rendered by godot/tools/bake_truck_urdu.gd (same Noto Nastaliq font,
embolden and stretch as godot/tools/bake_signs.gd); everything else is drawn here with Pillow.
"""
import sys, os, math, random
from PIL import Image, ImageDraw, ImageFont, ImageFilter
import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, 'godot', 'assets', 'textures', 'traffic', 'traffic_atlas.png')
URDU = sys.argv[2] if len(sys.argv) > 2 else os.path.join(ROOT, 'godot', 'assets', 'textures', 'traffic', 'urdu_words.png')
ATLAS = 2048
WHITE = (0, 0, 32, 32)
# pixel rects (x, y, w, h), top-left origin -- shared with tools/build_traffic.py
CELLS = {
    'white':          (0, 0, 32, 32),
    'rick_back':      (0, 32, 768, 288),
    'rick_hood':      (768, 32, 768, 160),
    'rick_side':      (768, 192, 448, 448),
    'rick_tub':       (1216, 368, 512, 160),
    'bus_dest':       (1536, 32, 512, 104),
    'plate_f':        (1536, 136, 256, 80),
    'plate_r':        (1792, 136, 256, 80),
    'truck_crown':    (0, 656, 1024, 288),
    'truck_side_a':   (0, 960, 1024, 340),
    'truck_side_b':   (1024, 656, 1024, 340),
    'truck_tail':     (0, 1320, 768, 544),
}
WORDS = ["چائے", "کباب", "ہوٹل", "نان بیکری", "شاہی کھانا", "مٹھائی", "درزی", "دواخانہ"]
rng = random.Random(1907)


def hx(h):
    h = h.lstrip('#')
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


class Canvas:
    def __init__(self, w, h, bg):
        self.W, self.H, self.S = w, h, 2
        self.im = Image.new('RGB', (w * self.S, h * self.S), hx(bg))
        self.d = ImageDraw.Draw(self.im)
    def pt(self, x, y): return (x * self.S, y * self.S)
    def box(self, x0, y0, x1, y1, c, width=0):
        r = [x0 * self.S, y0 * self.S, x1 * self.S, y1 * self.S]
        cc = col(c)
        if width:
            self.d.rectangle(r, outline=cc, width=max(1, int(width * self.S)))
        else:
            self.d.rectangle(r, fill=cc)
    def poly(self, pts, fill, outline=None, width=1):
        p = [(x * self.S, y * self.S) for x, y in pts]
        self.d.polygon(p, fill=col(fill))
        if outline:
            self.d.line(p + [p[0]], fill=col(outline), width=max(1, int(width * self.S)), joint='curve')
    def line(self, pts, c, width=2):
        p = [(x * self.S, y * self.S) for x, y in pts]
        self.d.line(p, fill=col(c), width=max(1, int(width * self.S)), joint='curve')
    def ell(self, x, y, rx, ry, fill=None, outline=None, width=1):
        r = [(x - rx) * self.S, (y - ry) * self.S, (x + rx) * self.S, (y + ry) * self.S]
        f = col(fill) if fill is not None else None
        o = col(outline) if outline is not None else None
        self.d.ellipse(r, fill=f, outline=o, width=max(1, int(width * self.S)))
    def bez(self, p0, p1, p2, p3, c, width=2, n=18):
        pts = []
        for k in range(n + 1):
            t = k / n; u = 1 - t
            pts.append((u**3*p0[0]+3*u*u*t*p1[0]+3*u*t*t*p2[0]+t**3*p3[0],
                        u**3*p0[1]+3*u*u*t*p1[1]+3*u*t*t*p2[1]+t**3*p3[1]))
        self.line(pts, c, width)


PAL = {
    'gold': '#f4c430', 'yellow': '#ffe36a', 'orange': '#f28a1a', 'red': '#d62828', 'maroon': '#7b1126',
    'pink': '#ff5d8f', 'magenta': '#d81b7a', 'teal': '#12a8a0', 'turq': '#27d3cf', 'blue': '#1b56c4',
    'navy': '#112a6b', 'green': '#1f9d55', 'lime': '#a6e22e', 'cream': '#fff3c4', 'white': '#ffffff',
    'brown': '#5a2a12', 'black': '#16100c', 'silver': '#cfd8e3',
}


def col(c):
    if not isinstance(c, str):
        return c
    return hx(PAL.get(c, c))


def border(cv, w, h, a='gold', b='red', c='green', d='navy', bw=16):
    # multi stripe frame + inner black line
    cv.box(0, 0, w, h, 'black')
    cv.box(2, 2, w - 2, h - 2, a)
    cv.box(2 + bw * .45, 2 + bw * .45, w - 2 - bw * .45, h - 2 - bw * .45, 'black')
    cv.box(2 + bw * .62, 2 + bw * .62, w - 2 - bw * .62, h - 2 - bw * .62, b)
    cv.box(2 + bw, 2 + bw, w - 2 - bw, h - 2 - bw, 'black')
    cv.box(2 + bw + 2, 2 + bw + 2, w - 2 - bw - 2, h - 2 - bw - 2, c)
    cv.box(2 + bw + 5, 2 + bw + 5, w - 2 - bw - 5, h - 2 - bw - 5, 'black')
    cv.box(2 + bw + 7, 2 + bw + 7, w - 2 - bw - 7, h - 2 - bw - 7, d)
    # scallops / dots inside frame
    step = max(20, int(min(w, h) / 14))
    for x in range(8 + step // 2, w - 8, step):
        for y in (4 + bw * .25, h - 4 - bw * .25):
            cv.ell(x, y, 3.2, 3.2, 'black'); cv.ell(x, y, 2.2, 2.2, 'yellow')


def triangles_row(cv, x0, x1, y, h, cols=('red', 'gold', 'green', 'turq'), up=True, step=None):
    step = step or h * 1.25
    n = max(1, int(round((x1 - x0) / step)))
    wstep = (x1 - x0) / n
    for i in range(n):
        xa = x0 + i * wstep; xb = xa + wstep
        if up:
            cv.poly([(xa, y + h), (xb, y + h), ((xa + xb) / 2, y)], col(cols[i % len(cols)]), 'black', 1.2)
        else:
            cv.poly([(xa, y), (xb, y), ((xa + xb) / 2, y + h)], col(cols[i % len(cols)]), 'black', 1.2)


def scallops_row(cv, x0, x1, y, r, cols=('gold', 'red', 'green', 'turq')):
    n = max(1, int(round((x1 - x0) / (2 * r))))
    wstep = (x1 - x0) / n
    for i in range(n):
        cx = x0 + (i + .5) * wstep
        cv.ell(cx, y, wstep * .5, r, col(cols[i % len(cols)]), 'black', 1.5)
        cv.ell(cx, y, wstep * .25, r * .5, 'black')
        cv.ell(cx, y, wstep * .3, r * .6, None, col('cream'), 1.5)


def flower(cv, x, y, r, pc='pink', cc='gold', outline='black', petals=8, rot=0.0):
    for i in range(petals):
        a = rot + math.tau * i / petals
        cx, cy = x + math.cos(a) * r * .58, y + math.sin(a) * r * .58
        rx, ry = r * .40, r * .24
        # rotated ellipse via polygon
        pts = []
        for k in range(14):
            t = math.tau * k / 14
            ex, ey = math.cos(t) * rx, math.sin(t) * ry
            pts.append((cx + ex * math.cos(a) - ey * math.sin(a), cy + ex * math.sin(a) + ey * math.cos(a)))
        cv.poly(pts, col(pc), col(outline), 1.5)
        # inner light streak
        cx2, cy2 = x + math.cos(a) * r * .45, y + math.sin(a) * r * .45
        cv.line([(cx2, cy2), (cx + (x - cx) * .2, cy + (y - cy) * .2)], col('yellow'), 1.5)
    cv.ell(x, y, r * .34, r * .34, col(cc), col(outline), 1.5)
    cv.ell(x, y, r * .22, r * .22, col('orange'), col(outline), 1.2)
    for i in range(8):
        a = math.tau * i / 8
        cv.ell(x + math.cos(a) * r * .13, y + math.sin(a) * r * .13, 1.6, 1.6, 'black')


def heart(cv, x, y, s, fill='red', outline='black', ow=3.0):
    pts = []
    for k in range(60):
        t = math.tau * k / 60
        px = 16 * math.sin(t) ** 3
        py = -(13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t))
        pts.append((x + px * s / 16.0, y + py * s / 16.0))
    cv.poly(pts, col(fill), col(outline), ow)
    return pts


def leaf(cv, x, y, l, w, ang, fill='green', outline='black'):
    pts = []
    for k in range(18):
        t = math.tau * k / 18
        ex = math.cos(t) * l * .5
        ey = math.sin(t) * w * .5 * (1 - .35 * abs(math.cos(t)))
        pts.append((x + ex * math.cos(ang) - ey * math.sin(ang), y + ex * math.sin(ang) + ey * math.cos(ang)))
    cv.poly(pts, col(fill), col(outline), 1.4)
    cv.line([(x - math.cos(ang) * l * .4, y - math.sin(ang) * l * .4), (x + math.cos(ang) * l * .4, y + math.sin(ang) * l * .4)], col('lime'), 1.4)


def peacock(cv, x, y, s, flip=False, body='turq', eye='gold'):
    f = -1 if flip else 1
    # tail fan feathers
    for i in range(7):
        a = math.radians(-155 + i * 16) if not flip else math.radians(-25 - i * 16)
        # feathers fan from lower body behind
        bx, by = x, y + s * .15
        ex, ey = bx + math.cos(a) * s * 1.05, by + math.sin(a) * s * 1.05
        cv.bez((bx, by), (bx + math.cos(a) * s * .45, by + math.sin(a) * s * .45 - s * .12),
               (ex, ey + s * .08), (ex, ey), 'green', s * .055)
        cv.bez((bx, by), (bx + math.cos(a) * s * .45, by + math.sin(a) * s * .45 - s * .12),
               (ex, ey + s * .08), (ex, ey), 'lime', s * .02)
        cv.ell(ex, ey, s * .13, s * .09, col('navy'), 'black', 1.2)
        cv.ell(ex, ey, s * .089, s * .06, col(eye), 'black', 1.0)
        cv.ell(ex, ey, s * .045, s * .032, col('teal'), 'black', 1.0)
        cv.ell(ex - s * .012, ey - s * .01, s * .016, s * .012, 'black')
    # body
    cv.ell(x, y + s * .35, s * .30, s * .42, col(body), 'black', 2.0)
    cv.ell(x + f * s * .10, y + s * .34, s * .16, s * .28, col('blue'), None)
    cv.bez((x + f * s * .12, y + s * .05), (x + f * s * .30, y - s * .22), (x + f * s * .08, y - s * .42),
           (x + f * s * .24, y - s * .55), body, s * .10)
    cv.ell(x + f * s * .25, y - s * .55, s * .13, s * .11, col(body), 'black', 1.6)
    cv.poly([(x + f * s * .34, y - s * .56), (x + f * s * .56, y - s * .50), (x + f * s * .34, y - s * .47)], col('gold'), 'black', 1.2)
    cv.ell(x + f * s * .29, y - s * .58, s * .028, s * .028, 'black')
    for k in range(3):
        cv.line([(x + f * s * .25, y - s * .64), (x + f * s * (.25 + .05 * (k - 1)), y - s * .80)], 'black', 1.2)
        cv.ell(x + f * s * (.25 + .05 * (k - 1)), y - s * .81, s * .035, s * .035, col('turq'), 'black', 1)


def mirror(cv, x, y, r=4.0):
    cv.ell(x, y, r, r, col('silver'), 'black', 1.4)
    cv.ell(x - r * .25, y - r * .25, r * .38, r * .38, 'white')
    cv.ell(x + r * .3, y + r * .3, r * .22, r * .22, col('#7f8b99'))


def vines(cv, x0, y0, x1, y1, colv='green', n=5, amp=12):
    pts = []
    for k in range(n * 8 + 1):
        t = k / (n * 8)
        pts.append((x0 + (x1 - x0) * t, y0 + (y1 - y0) * t + math.sin(t * n * math.tau) * amp))
    cv.line(pts, col(colv), 3.0)
    for k in range(1, n * 2):
        t = k / (n * 2)
        px = x0 + (x1 - x0) * t; py = y0 + (y1 - y0) * t + math.sin(t * n * math.tau) * amp
        leaf(cv, px, py, 18, 9, rng.uniform(0, 6.28), colv if k % 2 else 'lime', 'black')


URDU_IMG = Image.open(URDU).convert('RGBA') if os.path.exists(URDU) else None


def paste_urdu(cv, word_i, x, y, w, h, color='#fff3c4', outline='#4a0b12', shadow=False):
    if URDU_IMG is None:
        return
    col_i = word_i % 4; row_i = word_i // 4
    cell = URDU_IMG.crop((col_i * 256, row_i * 256, col_i * 256 + 256, row_i * 256 + 256))
    bbox = cell.getbbox()
    if bbox:
        cell = cell.crop(bbox)
    # fit into w x h preserving aspect
    sc = min((w * cv.S) / cell.width, (h * cv.S) / cell.height)
    nw, nh = max(1, int(cell.width * sc)), max(1, int(cell.height * sc))
    cell = cell.resize((nw, nh), Image.LANCZOS)
    alpha = cell.getchannel('A')
    def tinted(cstr):
        c = hx(cstr)
        im = Image.new('RGBA', (nw, nh), c + (255,))
        im.putalpha(alpha)
        return im
    px = int(x * cv.S + (w * cv.S - nw) / 2); py = int(y * cv.S + (h * cv.S - nh) / 2)
    # dark outline
    out = tinted(outline)
    dil = alpha.filter(ImageFilter.MaxFilter(7))
    out.putalpha(dil)
    for dx, dy in ((-3, 0), (3, 0), (0, -3), (0, 3), (-2, -2), (2, 2), (-2, 2), (2, -2)):
        cv.im.paste(out, (px + dx, py + dy), out)
    fill = tinted(color)
    cv.im.paste(fill, (px, py), fill)


def text_center(cv, text, x, y, size, color='#ffb020', core='#fff2a0', font=None):
    fnt = ImageFont.truetype(font or '/System/Library/Fonts/Supplemental/Impact.ttf', int(size * cv.S))
    d = cv.d
    for dx, dy in ((-2, 0), (2, 0), (0, -2), (0, 2), (-2, -2), (2, 2)):
        d.text((x * cv.S + dx, y * cv.S + dy), text, font=fnt, fill=col(color), anchor='mm')
    d.text((x * cv.S, y * cv.S), text, font=fnt, fill=col(core), anchor='mm')


def finish_panel(cv, w, h):
    return cv.im.resize((w, h), Image.LANCZOS)


def panel_rick_back():
    w, h = CELLS['rick_back'][2:]
    cv = Canvas(w, h, '#0c4f55')
    border(cv, w, h, 'gold', 'red', 'green', 'navy', 15)
    # inner sunburst rays
    for k in range(24):
        a = math.tau * k / 24
        cv.poly([(w * .5, h * .5), (w * .5 + math.cos(a) * w, h * .5 + math.sin(a) * w),
                 (w * .5 + math.cos(a + .09) * w, h * .5 + math.sin(a + .09) * w)], col('#11646a'))
    flower(cv, 105, h * .52, 56, 'yellow', 'orange', 'black', 10, .2)
    flower(cv, w - 105, h * .52, 56, 'yellow', 'orange', 'black', 10, .4)
    heart(cv, 195, h * .52, 42, 'pink', 'black', 2.2)
    heart(cv, w - 195, h * .52, 42, 'pink', 'black', 2.2)
    # central cartouche
    cv.ell(w * .5, h * .5, 205, 92, col('maroon'), col('black'), 3.0)
    cv.ell(w * .5, h * .5, 194, 82, col('orange'), col('gold'), 5.0)
    cv.ell(w * .5, h * .5, 180, 70, col('yellow'), col('black'), 2.0)
    paste_urdu(cv, 0, w * .5 - 140, h * .5 - 44, 280, 88, '#7b1126', '#fff3c4')
    scallops_row(cv, 26, w - 26, 27, 12, ('red', 'green', 'red', 'green'))
    scallops_row(cv, 26, w - 26, h - 27, 12, ('gold', 'teal', 'gold', 'teal'))
    for x in range(42, w - 30, 46):
        mirror(cv, x, h * .5, 4.5)
    for x, y in ((165, 78), (w - 165, 78), (165, h - 78), (w - 165, h - 78)):
        mirror(cv, x, y, 5.5)
    return finish_panel(cv, w, h)


def panel_rick_side():
    w, h = CELLS['rick_side'][2:]
    cv = Canvas(w, h, '#a7192b')
    border(cv, w, h, 'yellow', 'green', 'orange', 'maroon', 14)
    # diagonal lattice background
    for k in range(-h, w + h, 44):
        cv.line([(k, 24), (k + h, h - 24)], col('#8f1222'), 2)
        cv.line([(k + h, 24), (k, h - 24)], col('#8f1222'), 2)
    flower(cv, w * .5, 128, 74, 'pink', 'gold', 'black', 12, .1)
    flower(cv, 118, 108, 38, 'yellow', 'orange', 'black', 8, .3)
    flower(cv, w - 118, 108, 38, 'yellow', 'orange', 'black', 8, .3)
    # ribbon with Urdu word
    cv.poly([(40, 230), (w - 40, 230), (w - 26, 276), (w - 40, 322), (40, 322), (54, 276)], col('navy'), col('black'), 2.5)
    cv.line([(46, 236), (w - 46, 236)], col('gold'), 3)
    cv.line([(46, 316), (w - 46, 316)], col('gold'), 3)
    paste_urdu(cv, 1, 70, 236, w - 140, 78, '#ffe36a', '#160c08')
    peacock(cv, 118, 360, 86, False, 'turq', 'gold')
    peacock(cv, w - 118, 360, 86, True, 'turq', 'gold')
    scallops_row(cv, 28, w - 28, 31, 11, ('orange', 'yellow', 'red', 'pink'))
    scallops_row(cv, 28, w - 28, h - 31, 11, ('gold', 'teal', 'gold', 'pink'))
    for y in (88, 170, 276, 372):
        mirror(cv, 31, y, 5); mirror(cv, w - 31, y, 5)
    return finish_panel(cv, w, h)


def panel_rick_hood():
    w, h = CELLS['rick_hood'][2:]
    cv = Canvas(w, h, '#0b5d66')
    border(cv, w, h, 'gold', 'orange', 'green', 'maroon', 12)
    triangles_row(cv, 30, w - 30, 22, 30, ('red', 'yellow', 'green', 'pink', 'teal'), False, 46)
    triangles_row(cv, 30, w - 30, h - 52, 30, ('gold', 'red', 'teal', 'yellow', 'green'), True, 46)
    for i, x in enumerate(range(78, w - 40, 86)):
        flower(cv, x, h * .5, 25, ('pink', 'yellow', 'turq', 'orange', 'lime')[i % 5], 'gold', 'black', 8, i * .3)
        mirror(cv, x + 43, h * .5, 4.6)
    return finish_panel(cv, w, h)


def panel_rick_tub():
    w, h = CELLS['rick_tub'][2:]
    cv = Canvas(w, h, '#c2421c')
    border(cv, w, h, 'teal', 'gold', 'red', 'navy', 11)
    for k in range(-2, 12):
        cx = 36 + k * 44
        cv.poly([(cx, 30), (cx + 20, h * .5), (cx, h - 30), (cx - 20, h * .5)], col('teal' if k % 2 else 'gold'), 'black', 1.5)
    paste_urdu(cv, 2, w * .5 - 110, h * .5 - 38, 220, 76, '#fff3c4', '#5a0c12')
    return finish_panel(cv, w, h)


def panel_truck_crown():
    w, h = CELLS['truck_crown'][2:]
    cv = Canvas(w, h, '#123a86')
    border(cv, w, h, 'gold', 'red', 'green', 'maroon', 16)
    # inner vertical panel bands
    cv.box(28, 28, w - 28, h - 28, '#0d2c68')
    for k in range(0, w, 46):
        cv.poly([(k, 28), (k + 23, 28), (k + 23, h - 28), (k, h - 28)], col('#102f72'))
    peacock(cv, 148, 155, 112, False, 'turq', 'gold')
    peacock(cv, w - 148, 155, 112, True, 'turq', 'gold')
    # crown plaque, arched top
    cv.ell(w * .5, 142, 286, 106, col('maroon'), col('black'), 3)
    cv.ell(w * .5, 142, 272, 95, col('red'), col('gold'), 6)
    cv.ell(w * .5, 142, 252, 82, col('gold'), col('black'), 2.5)
    cv.ell(w * .5, 142, 236, 70, col('yellow'), col('orange'), 3)
    paste_urdu(cv, 4, w * .5 - 215, 86, 430, 112, '#7b1126', '#fff3c4')
    for i, x in enumerate((315, w - 315)):
        flower(cv, x, 88, 38, 'pink' if i == 0 else 'teal', 'gold', 'black', 10, i)
    flower(cv, 288, 224, 35, 'orange', 'gold', 'black', 8, .4)
    flower(cv, w - 288, 224, 35, 'orange', 'gold', 'black', 8, .9)
    heart(cv, 390, 232, 28, 'pink', 'black', 1.8); heart(cv, w - 390, 232, 28, 'pink', 'black', 1.8)
    scallops_row(cv, 32, w - 32, 30, 12, ('red', 'gold', 'green', 'gold'))
    triangles_row(cv, 32, w - 32, h - 58, 26, ('gold', 'green', 'red', 'teal', 'yellow'), False, 40)
    for x in range(46, w - 32, 52):
        mirror(cv, x, h - 38, 4.4)
    for x, y in ((70, 72), (w - 70, 72), (70, 210), (w - 70, 210)):
        mirror(cv, x, y, 5.5)
    return finish_panel(cv, w, h)


def panel_truck_side(idx):
    w, h = CELLS['truck_side_a'][2:]
    if idx == 0:
        bg, border_cols, pcol, word, wcol = '#0a4d5c', ('gold', 'red', 'green', 'navy'), 'turq', 5, '#ffe36a'
    else:
        bg, border_cols, pcol, word, wcol = '#76132f', ('yellow', 'green', 'orange', 'maroon'), 'pink', 3, '#fff3c4'
    cv = Canvas(w, h, bg)
    border(cv, w, h, *border_cols, 14)
    # flowing vine background
    vines(cv, 34, h * .26, w - 34, h * .26, 'green', 5, 15)
    vines(cv, 34, h * .78, w - 34, h * .78, 'lime' if idx else 'green', 5, 13)
    peacock(cv, 138, 170, 96, False, pcol, 'gold')
    peacock(cv, w - 138, 170, 96, True, pcol, 'gold')
    for i, x in enumerate((268, w - 268)):
        flower(cv, x, 168, 42, 'yellow' if i == 0 else 'orange', 'red', 'black', 10, i * .4)
    # central plaque
    cv.poly([(w * .5 - 245, 115), (w * .5 - 222, 98), (w * .5 + 222, 98), (w * .5 + 245, 115),
             (w * .5 + 232, 238), (w * .5, 258), (w * .5 - 232, 238)], col('maroon' if idx else 'navy'), col('black'), 3)
    cv.poly([(w * .5 - 230, 117), (w * .5 - 212, 106), (w * .5 + 212, 106), (w * .5 + 230, 117),
             (w * .5 + 218, 225), (w * .5, 243), (w * .5 - 218, 225)], col('gold'), col('black'), 2)
    cv.poly([(w * .5 - 214, 120), (w * .5 + 214, 120), (w * .5 + 204, 213), (w * .5, 229), (w * .5 - 204, 213)], col('yellow' if idx == 0 else 'orange'))
    paste_urdu(cv, word, w * .5 - 170, 120, 340, 96, wcol if idx else '#7b1126', '#4a0b12' if idx else '#fff3c4')
    # hearts row
    for i, x in enumerate(range(300, w - 250, 68)):
        heart(cv, x, 268, 20, ('pink', 'red', 'orange', 'turq')[i % 4], 'black', 1.5)
    for x in range(42, w - 30, 62):
        mirror(cv, x, 33, 4.2); mirror(cv, x, h - 33, 4.2)
    for y in (76, 170, 264):
        mirror(cv, 31, y, 4.8); mirror(cv, w - 31, y, 4.8)
    return finish_panel(cv, w, h)


def panel_truck_tail():
    w, h = CELLS['truck_tail'][2:]
    cv = Canvas(w, h, '#b2241d')
    border(cv, w, h, 'gold', 'green', 'red', 'navy', 17)
    # radial rays
    for k in range(32):
        a = math.tau * k / 32
        cv.poly([(w * .5, h * .5), (w * .5 + math.cos(a) * w, h * .5 + math.sin(a) * w),
                 (w * .5 + math.cos(a + .08) * w, h * .5 + math.sin(a + .08) * w)], col('#c73a20' if k % 2 else '#991b19'))
    # big heart frame
    heart(cv, w * .5, h * .50, 195, 'yellow', 'black', 4.0)
    heart(cv, w * .5, h * .50, 176, 'red', 'black', 3.0)
    heart(cv, w * .5, h * .50, 158, 'pink', 'gold', 3.0)
    heart(cv, w * .5, h * .50, 138, 'cream', 'black', 2.2)
    paste_urdu(cv, 2, w * .5 - 145, h * .5 - 88, 290, 128, '#7b1126', '#fff3c4')
    # top & bottom decoration
    peacock(cv, 142, 152, 102, False, 'turq', 'gold')
    peacock(cv, w - 142, 152, 102, True, 'turq', 'gold')
    flower(cv, 150, 392, 46, 'orange', 'gold', 'black', 10, .2)
    flower(cv, w - 150, 392, 46, 'orange', 'gold', 'black', 10, .6)
    flower(cv, w * .5, 420, 38, 'pink', 'yellow', 'black', 8, .3)
    scallops_row(cv, 34, w - 34, 34, 14, ('gold', 'red', 'green', 'gold', 'teal'))
    triangles_row(cv, 34, w - 34, h - 66, 30, ('gold', 'green', 'turq', 'yellow', 'red'), False, 42)
    for x in range(48, w - 30, 54):
        mirror(cv, x, 68, 4.6); mirror(cv, x, h - 46, 4.6)
    for y in range(100, h - 60, 58):
        mirror(cv, 35, y, 3.4); mirror(cv, w - 35, y, 3.4)
    return finish_panel(cv, w, h)


def panel_bus_dest():
    w, h = CELLS['bus_dest'][2:]
    cv = Canvas(w, h, '#090807')
    cv.box(5, 5, w - 5, h - 5, '#4a2a06', width=3)
    # amber LED matrix dots behind text
    for y in range(14, h - 12, 8):
        for x in range(14, w - 12, 8):
            cv.ell(x, y, 1.2, 1.2, '#3b2204')
    text_center(cv, 'LAHORE', w * .36, h * .46, 66, '#e06a00', '#ffc23a')
    text_center(cv, '12', w * .84, h * .46, 66, '#e06a00', '#ffd35a')
    # small route squares
    for i, x in enumerate((40, w - 40)):
        cv.box(x - 14, h * .5 - 14, x + 14, h * .5 + 14, '#ff9a00')
        cv.box(x - 7, h * .5 - 7, x + 7, h * .5 + 7, '#2a1400')
    return finish_panel(cv, w, h)


def panel_plate(idx=0):
    w, h = CELLS['plate_f'][2:]
    cv = Canvas(w, h, '#e9e4d2')
    border(cv, w, h, '#d8d3c2', '#b7b1a0', '#d8d3c2', '#b7b1a0', 7)
    cv.box(10, 10, w - 10, h - 10, '#f4f0e0')
    text_center(cv, 'LEB 4091', w * .5, h * .5 + 2, 54, '#1b1a17', '#181713')
    cv.ell(22, h * .5, 5, 5, '#8f8a7a')
    cv.ell(w - 22, h * .5, 5, 5, '#8f8a7a')
    return finish_panel(cv, w, h)


def main():
    atlas = Image.new('RGB', (ATLAS, ATLAS), hx('#d9d2c4'))
    for name, fn in (('white', lambda: Image.new('RGB', (32, 32), (255, 255, 255))),
                     ('rick_back', panel_rick_back), ('rick_side', panel_rick_side),
                     ('rick_hood', panel_rick_hood), ('rick_tub', panel_rick_tub),
                     ('truck_crown', panel_truck_crown), ('truck_side_a', lambda: panel_truck_side(0)),
                     ('truck_side_b', lambda: panel_truck_side(1)), ('truck_tail', panel_truck_tail),
                     ('bus_dest', panel_bus_dest), ('plate_f', lambda: panel_plate(0)),
                     ('plate_r', lambda: panel_plate(1))):
        x, y, w, h = CELLS[name]
        im = fn()
        atlas.paste(im, (x, y))
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    atlas.save(OUT)
    print('ATLAS ->', OUT, atlas.size, 'cells', len(CELLS))


if __name__ == '__main__':
    main()
