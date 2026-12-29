"""train.py OUT [NAME…]: a garden railway, everything cut from formulas: `engine` with a round nose, `coach`, in metres of the real thing until they are written 1 in 29 of it, noses towards -z, their rails' top at 0."""
import sys
import cv2
import numpy as np
from PIL import Image
import decal
import glb
import lot
from sculpt import Block, smin, smax
from laden import nets

F, SMALL = np.float32, 1 / 29
YELLOW, BLACK, SILVER, GLASS = (0.76, 0.43, 0.008), (0.012, 0.012, 0.013), (0.33, 0.35, 0.33), (0.010, 0.012, 0.016)
smooth = lambda a, b, x: (lambda t: t * t * (3 - 2 * t))(np.clip((x - a) / (b - a), 0, 1))
rounded = lambda x, y, w, h, r: r - np.hypot(np.maximum(np.abs(x) - w + r, 0), np.maximum(np.abs(y) - h + r, 0)) - np.minimum(np.maximum(np.abs(x) - w + r, np.abs(y) - h + r), 0)  # how far inside a rectangle with round corners


BOARD, TOE = (1.27, 2.50, 0.62), 20  # where a number board stands and how many degrees it is turned out


def lathe(profile, at, way, k=64):
    """What a line of (radius, along) sweeps round the axis `way` from `at`; its front is where the line has the outside on its left."""
    way = np.asarray(way, float) / np.linalg.norm(way); e = np.cross(way, (0, 1.0, 0) if abs(way[1]) < 0.9 else (1.0, 0, 0)); e /= np.linalg.norm(e); g = np.cross(way, e); a = np.linspace(0, 2 * np.pi, k + 1)[None, :, None]; q = np.asarray(profile, float)
    # Corners stay sharp: each stretch of the line has points of its own.
    out = [lot.sheet(np.asarray(at) + s[:, None, :1] * (np.cos(a) * e + np.sin(a) * g) + s[:, None, 1:] * way, flip=True) for s in np.stack([q[:-1], q[1:]], 1)]; n = np.cumsum([0] + [len(o[0]) for o in out]); return np.concatenate([o[0] for o in out]), np.concatenate([o[1] for o in out]), np.concatenate([o[2] + i for o, i in zip(out, n)])


def pane(x, y):
    """How far inside a windshield's pane, metres; it is higher in the middle than at its side."""
    x = np.abs(x) - 0.70; return rounded(x, y - 3.68 + 0.10 * x, 0.56, 0.31 - 0.07 * x, 0.12)


def livery(p, front):
    """Paint of the engine at points: colour, roughness."""
    x, y, z = np.moveaxis(p, -1, 0); edge = lambda d, w=0.006: np.clip(0.5 + d / w, 0, 1)[..., None]; c = np.broadcast_to(F(YELLOW), p.shape).copy(); rough = np.full(x.shape, 0.30, F)
    def lay(m, tone, r=None): nonlocal c, rough; c = c * (1 - m) + F(tone) * m; rough = rough if r is None else rough * (1 - m[..., 0]) + r * m[..., 0]
    line = 1.42 + np.minimum(0.37 * np.abs(x) + 0.17 * np.clip(z, 0, 3), 0.87); low = 1.30; lay(edge(np.minimum(np.minimum(line - y, y - low), np.where(front, np.abs(x) - 0.42 - 0.35 * (line - y), 1.0))), SILVER, 0.34); lay(edge(np.minimum(y - line, line + 0.15 - y)), BLACK)
    lay(edge(np.minimum(y - 0.93, low - y)), BLACK, 0.45)
    if front:
        # The door in the nose, a joint in the mould; and a line of dirt under the panes' sill.
        for d in (np.abs(rounded(x, y - 2.08, 0.43, 0.50, 0.03)),): lay(edge(0.010 - d) * 0.75, (0.10, 0.05, 0.004))
    else:
        for a in (3.05, 3.78, 7.4, 11.2, 14.6): lay(edge(0.012 - np.abs(z - a)) * edge(y - 0.95) * 0.6, (0.06, 0.04, 0.01))
        lay(edge(np.minimum(np.minimum(y - 3.42, 4.02 - y), np.minimum(z - 3.95, 14.4 - z))), (0.20, 0.21, 0.205), 0.4)
    return c, rough


def nose():
    """The front 3.6 metres as a volume."""
    b = Block((-1.86, 0.18, -0.32), (1.86, 4.66, 3.62), 0.0155); x, y, z = b.x, b.y, b.z; ax = np.abs(x)
    # The nose bulges all round; behind it stand the cab and its roof, whose brow is round too.
    deep = (1 - ((ax / 1.60) ** 3.4 + (np.maximum(1.95 - z, 0) / 1.95) ** 2.6 + np.where(y > 1.7, (np.abs(y - 1.7) / 1.72) ** 3.6, (np.abs(y - 1.7) / 4.2) ** 2.2)) ** (1 / 2.8)) * 1.6
    section = (1 - ((ax / 1.60) ** 7 + (np.maximum(y - 2.5, 0) / 2.03) ** 3.1) ** (1 / 3.1)) * 1.6; shield = (z - 1.32 - 0.44 * (y - 3.3) - 0.17 * ax ** 1.7) * 0.9
    cab = smin(section, shield, 0.16); body = smax(np.minimum(deep, 3.7 - z), cab, 0.07)
    # The skirt under the band of ribs draws in towards the rails and is open in the middle for the coupler.
    draw = 0.30 * smooth(0.95, 0.30, y); full = (1 - ((ax / (1.60 - draw)) ** 3.4 + (np.maximum(1.95 - (z - 0.03 - 0.55 * draw), 0) / 1.95) ** 2.6) ** (1 / 2.8)) * 1.6
    shell = np.minimum(np.minimum(full, 0.07 - full), np.minimum(y - 0.26, 1.02 - y)); hole = np.maximum(rounded(x, y - 0.62, 0.98, 0.23, 0.05), rounded(x, y - 0.35, 0.34, 0.3, 0.02)); shell = np.minimum(shell, np.where(z < 1.4, -hole, 1)); shell = np.minimum(shell, 2.3 - z)
    body = np.minimum(body, y - 0.95); ribs = smooth(0.92, 0.96, y) * smooth(1.33, 1.29, y); body = body + ribs * (0.030 + 0.016 * np.cos((y - 0.93) * 2 * np.pi / 0.122))
    # Panes lie back in a raised rim; so do the cab's side windows and a door.
    ahead = z < 2.45; w = np.where(ahead & (y > 3.2), pane(x, y), -1.0); body = body + 0.018 * smooth(-0.075, -0.055, w) - 0.075 * smooth(-0.006, 0.006, w)
    side = np.where(ax > 1.2, rounded(z - 2.62, y - 3.42, 0.27, 0.33, 0.05), -1.0); body = body + 0.015 * smooth(-0.06, -0.045, side) - 0.06 * smooth(-0.006, 0.006, side)
    door = np.where(ax > 1.2, np.abs(rounded(z - 3.38, y - 2.55, 0.30, 1.30, 0.05)), 1.0); body = body - 0.022 * smooth(0.016, 0.004, door); lid = np.where(z < 1.0, np.abs(rounded(x, y - 2.08, 0.43, 0.50, 0.03)), 1.0); body = body - 0.016 * smooth(0.014, 0.004, lid)
    solid = np.maximum(body, shell)
    # Boards for the number stand out of the nose's sides, turned a little outwards.
    for k in (-1, 1):
        a = np.radians(TOE) * k; u, v = (x - BOARD[0] * k) * np.cos(a) + (z - BOARD[2]) * np.sin(a), (z - BOARD[2]) * np.cos(a) - (x - BOARD[0] * k) * np.sin(a); h = y - BOARD[1]; box = np.minimum(rounded(u, h, 0.43, 0.215, 0.05), np.minimum(v + 0.36, 0.5 - v)); solid = np.maximum(solid, np.minimum(box, np.maximum(-rounded(u, h, 0.375, 0.16, 0.02), v + 0.33)))
    return b, solid.astype(F)


def charts(b, f, side=4096):
    """Paint for the nose: a picture from ahead, one from the side and one from above; the same for both sides. Returns the picture and what turns points and normals into places on it."""
    k = side / 9.2; out, rough = np.zeros((side, side, 3), F), np.full((side, side), 0.4, F); inside = f > 0
    grid = lambda w, h: np.meshgrid((np.arange(int(w * k)) + 0.5) / k, h - (np.arange(int(h * k)) + 0.5) / k)
    def seen(axis, last, r, c):
        """The place of the first of the engine along `axis` for rows and columns of the volume."""
        g = inside if not last else np.flip(inside, axis); i = np.argmax(g, axis).astype(F); i = np.where(g.any(axis), i, 0); return cv2.remap(cv2.medianBlur(i, 5), c.astype(F), r.astype(F), cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE)
    def put(at, p, front):
        c, q = livery(p, front); r, a = at; out[r:r + c.shape[0], a:a + c.shape[1]] = c; rough[r:r + c.shape[0], a:a + c.shape[1]] = q
    X, Y = grid(3.72, 4.6); X = X - 1.86; Z = b.low[2] + b.d * seen(0, False, (Y - b.low[1]) / b.d, (X - b.low[0]) / b.d); put((0, 0), np.stack([X, Y, Z], -1), True); size = X.shape
    glass = smooth(-0.002, 0.004, pane(X, Y)) * (Y > 3.2); q = out[:size[0], :size[1]]; q[:] = q * (1 - glass[..., None]) + F(GLASS) * glass[..., None]; rough[:size[0], :size[1]] = rough[:size[0], :size[1]] * (1 - glass) + 0.05 * glass
    m = Image.fromarray(np.zeros((*size, 3), np.uint8)); at = lambda x, y: ((x + 1.86) * k, (4.6 - y) * k); decal.words(m, 'BAGEL', at(0, 2.69), 0.115 * k, (255,) * 3, slant=0.35, wide=1.45, weight='Bold', gap=0.10); m = np.asarray(m)[:, ::-1, :1].astype(F) / 255; q[:] = q * (1 - m) + F(BLACK) * m  # seen from ahead x runs to the left
    Zs, Y = grid(3.94, 4.6); Zs = Zs - 0.32; X = b.low[0] + b.d * (f.shape[2] - 1 - seen(2, True, (Zs - b.low[2]) / b.d, (Y - b.low[1]) / b.d)); at2 = (0, int(3.8 * k)); put(at2, np.stack([X, Y, Zs], -1), False); q = out[:Y.shape[0], at2[1]:at2[1] + Y.shape[1]]; r = rough[:Y.shape[0], at2[1]:at2[1] + Y.shape[1]]
    w = smooth(-0.002, 0.004, rounded(Zs - 2.62, Y - 3.42, 0.27, 0.33, 0.05)); q[:] = q * (1 - w[..., None]) + F(GLASS) * w[..., None]; r[:] = r * (1 - w) + 0.06 * w
    X, Zt = grid(3.72, 3.94); X, Zt = X - 1.86, Zt - 0.32; Yt = np.full(X.shape, 4.2); at3 = (int(4.7 * k), 0); put(at3, np.stack([X, Yt, Zt], -1), True)
    # Years in a garden: grime in the hollows and dust on what looks up, fine scratches.
    g = np.random.default_rng(5); big = lambda s: (lambda a: a / a.std())(cv2.resize(cv2.GaussianBlur(g.normal(size=(1024, 1024)).astype(F), (0, 0), s), (side, side), interpolation=cv2.INTER_CUBIC)); dirt = np.clip(0.055 + 0.05 * big(30) + 0.035 * big(4), 0, 0.4)[..., None]
    colour = out * (1 - dirt) + F((0.10, 0.08, 0.05)) * dirt; rough = np.clip(rough + 0.6 * dirt[..., 0] + 0.02 * big(1), 0.04, 1)
    def place(p, n):
        a = np.abs(n) * (0.8, 0.75, 1.0); ahead = (a[:, 2] >= a[:, 0]) & (a[:, 2] >= a[:, 1]) | (p[:, 2] < 0.25); above = ~ahead & (a[:, 1] > a[:, 0]) & (p[:, 1] > 2); u = np.stack([(p[:, 0] + 1.86) * k, (4.6 - p[:, 1]) * k], 1)
        u = np.where(ahead[:, None], u, np.where(above[:, None], np.stack([(p[:, 0] + 1.86) * k, at3[0] + (3.94 - p[:, 2] - 0.32) * k], 1), np.stack([at2[1] + (p[:, 2] + 0.32) * k, (4.6 - p[:, 1]) * k], 1))); return u / side, ahead * 2 + above
    return lot.painted(np.clip(colour, 0, 1), rough), place


def split(v, n, t, place):
    """A mesh whose triangles each lie on one of the charts of `place`; points on their borders are doubled."""
    mid, face = v[t].mean(1), np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]]); face /= np.linalg.norm(face, axis=1, keepdims=True) + 1e-12; which = place(mid, n[t].mean(1))[1]; key = t * 4 + which[:, None]; some, at = np.unique(key, return_inverse=True); p, q = v[some // 4], some % 4
    way = F(((0.0, 0, 0), (0, 9, 0), (0, 0, -9), (0, 0, -9)))[q]; way[q == 0, 0] = 9 * np.sign(p[q == 0, 0]); return p, n[some // 4], at.reshape(-1, 3), place(np.where((q == 2)[:, None], p, p) if True else p, way)[0]


def engine():
    p = lot.Parts(); b, f = nose(); paint, place = charts(b, f)
    for k in range(3): i = [slice(None)] * 3; i[k] = [0, -1]; f[tuple(i)] = -1
    v, n, t = nets(f, b.low, b.d); keep = v[t][..., 2].max(1) < 3.58; p.add(paint, split(v, n, t[keep], place))
    def ahead(x, y): c = f[:, int(round((y - b.low[1]) / b.d)), int(round((x - b.low[0]) / b.d))]; return b.low[2] + b.d * np.argmax(c > 0)  # how far back the front is there
    black, steel, lens = lot.plain(BLACK, 0.5, dust=0.025), lot.plain((0.42, 0.42, 0.40), 0.35, dust=0.04), {'factor': (0.02, 0.022, 0.025), 'roughness': 0.05}; yellow = lot.plain(YELLOW, 0.32, dust=0.04); lit = {'factor': (1.0, 0.72, 0.30), 'roughness': 0.2}
    # Two headlights, the lower one lit: a rim, a bright bowl, a glass.
    for y, r, on in ((3.02, 0.25, False), (2.18, 0.235, True)):
        at, way = np.array([0, y, ahead(0, y) + 0.06]), (0, 0.10 if not on else 0.0, -1.0); p.add(steel if not on else yellow, lathe([(0.7 * r, 0.02), (r, 0.0), (r * 1.06, 0.03), (r * 1.06, 0.19), (r, 0.22), (r * 0.90, 0.22), (r * 0.86, 0.16)][::-1], at, way)); p.add(lit if on else steel, lathe([(0.86 * r, 0.16), (0.6 * r, 0.09), (0.16 * r, 0.03), (0.001, 0.03)][::-1], at, way)); p.add(lit if on else lens, lathe([(0.16 * r, 0.03), (0.15 * r, 0.11), (0.001, 0.13)][::-1], at, way))
    # The number, white on black, in its boards.
    m = Image.new('RGB', (1024, 512), (9, 9, 10)); decal.words(m, '2719', (512, 256), 290, (225, 225, 218), wide=0.92, weight='Bold', gap=0.06); m = np.asarray(m.resize((1024, 1024))).astype(F) / 255; board = lot.painted(m ** 2.2, np.full((64, 64), 0.4, F))
    for k in (-1, 1):
        a = np.radians(TOE) * k; e, w = np.array([np.cos(a), 0, np.sin(a)]), np.array([-np.sin(a), 0, np.cos(a)]); m = np.array([BOARD[0] * k, *BOARD[1:]]) - 0.335 * w; q = [m - 0.38 * e * s + np.array([0, 0.165 * h, 0]) for s, h in ((-1, -1), (1, -1), (1, 1), (-1, 1))]; p.add(board, lot.quad(*q))
        # Rails to hold on by, a lamp, a step with slats, a wiper.
        p.add(yellow, lot.pipe([(0.64 * k, h, ahead(0.64 * k, h) + o) for h, o in ((1.70, 0.02), (1.72, -0.07), (2.05, -0.07), (2.36, -0.07), (2.38, 0.02))], 0.020)); p.add(steel, lathe([(0.09, -0.02), (0.09, 0.05), (0.06, 0.06), (0.05, 0.03), (0.001, 0.03)][::-1], (1.02 * k, 2.95, ahead(1.02 * k, 2.95)), (0.45 * k, 0.35, -1)))
        p.add(yellow, lot.box((1.06 * k, 0.93, 0.36), (0.52, 0.05, 0.40), lot.turn(-14 * k), 0.012))
        for s in np.linspace(-0.20, 0.20, 5): p.add(black, lot.pipe([(1.04 * k + s, 0.90, 0.22 + 0.2 * abs(s)), (1.02 * k + 0.75 * s, 0.32, 0.30 + 0.2 * abs(s))], 0.026, 8))
        for y in (0.87, 0.60, 0.34): p.add(black, lot.box((1.03 * k, y, 0.28), (0.46, 0.045, 0.16), lot.turn(-14 * k), 0.01))
        p.add(black, lot.pipe([(0.78 * k, 4.02, 1.70), (0.62 * k, 3.74, 1.49), (0.44 * k, 3.50, 1.36)], 0.014, 6)); p.add(black, lot.pipe([(0.60 * k, 3.80, 1.50), (0.40 * k, 3.47, 1.34)], 0.022, 6))
    # The coupler and what is dark behind the skirt.
    p.add(black, lot.box((0, 0.66, 0.18), (0.34, 0.30, 0.9), edge=0.03)); p.add(black, lot.box((0.05, 0.68, -0.34), (0.42, 0.40, 0.26), edge=0.06)); p.add(black, lot.box((-0.17, 0.68, -0.50), (0.13, 0.36, 0.22), edge=0.05)); p.add(black, lot.box((0, 0.75, 1.5), (2.3, 0.7, 1.2), edge=0.03)); p.add(black, lot.pipe([(0.48, 0.80, 0.35), (0.50, 0.52, 0.08), (0.52, 0.40, 0.30)], 0.045))
    hull(p, 3.56, 15.2, livery); truck(p, black, 4.0); truck(p, black, 12.6); written(p, 'train_engine')


def section(o=0.0, high=2.03):
    """Half a round of the body's outline from under one side over the roof, metres."""
    y = np.r_[np.linspace(0.95, 2.5, 24), 2.5 + high * np.sin(np.linspace(0, np.pi / 2, 40)[1:]) ** (2 / 3.1)]; x = 1.60 * np.maximum(1 - (np.maximum(y - 2.5, 0) / high) ** 3.1, 0) ** (1 / 7); return np.stack([np.r_[x, -x[::-1][1:]], np.r_[y, y[::-1][1:]]], 1) * (1 + o)


def hull(p, a, b, paint, name=None, side=2048):
    """The body from z = a to b, its side painted by `paint` and closed at the back."""
    s = section(); z = np.linspace(a, b, 60); g = np.stack([np.broadcast_to(s[:, 0], (len(z), len(s))), np.broadcast_to(s[:, 1], (len(z), len(s))), np.broadcast_to(z[:, None], (len(z), len(s)))], -1); way = np.r_[0, np.cumsum(np.hypot(*np.diff(s, axis=0).T))]; up = np.minimum(way, way[-1] - way) / (way[-1] / 2)
    Z, U = np.meshgrid(a + (np.arange(side) + 0.5) / side * (b - a), (np.arange(side) + 0.5) / side); half = way[-1] / 2; i = U * half; q = np.stack([np.interp(i, way, s[:, 0]), np.interp(i, way, s[:, 1]), Z], -1); c, r = paint(q, False); d = cv2.resize(np.random.default_rng(8).normal(size=(256, 256)).astype(F), (side, side), interpolation=cv2.INTER_CUBIC); d = np.clip(0.06 + 0.03 * d + 0.25 * smooth(3.9, 4.5, q[..., 1]), 0, 0.5)[..., None]
    uv = np.stack([np.broadcast_to(((z - a) / (b - a))[:, None], (len(z), len(s))), np.broadcast_to(up, (len(z), len(s)))], -1); v, n, t, uv = lot.sheet(g, uv); p.add(lot.painted(np.clip(c * (1 - d) + F((0.12, 0.095, 0.06)) * d, 0, 1), r + 0.4 * d[..., 0]), (v, n, t, uv))
    m = np.stack([s[:, 0], s[:, 1], np.full(len(s), b)], 1); c = np.array([[0, 2.2, b]]); k = np.arange(len(s) - 1); end = (np.concatenate([m, c]), np.tile(F((0, 0, 1)), (len(s) + 1, 1)), np.stack([k, np.full(len(k), len(s)), k + 1], 1)[:, ::-1]); p.add(lot.plain(BLACK, 0.6, dust=0.15), end)


def truck(p, black, z):
    """Two axles in their frame."""
    steel = lot.plain((0.30, 0.29, 0.28), 0.35, 1.0, dust=0.15)
    for d in (-1.35, 1.35):
        for k in (-1, 1): p.add(steel, lathe([(0.001, 0.0), (0.49, 0.0), (0.51, 0.11), (0.56, 0.12), (0.56, 0.15), (0.001, 0.15)][::-1], (0.88 * k, 0.51, z + d), (-k, 0, 0), 40)); p.add(black, lot.box((1.12 * k, 0.58, z + d), (0.20, 0.42, 0.50), edge=0.04))
    for k in (-1, 1): p.add(black, lot.box((1.10 * k, 0.62, z), (0.16, 0.26, 3.9), edge=0.04)); p.add(black, lot.box((1.14 * k, 0.40, z), (0.12, 0.30, 1.0), edge=0.05))
    p.add(black, lot.box((0, 0.86, z), (2.4, 0.24, 2.6), edge=0.03))


def windows(p, front):
    """Paint of a coach: silver, a yellow band with a row of dark windows, black lines."""
    x, y, z = np.moveaxis(p, -1, 0); edge = lambda d, w=0.010: np.clip(0.5 + d / w, 0, 1)[..., None]; c = np.broadcast_to(F(SILVER), p.shape).copy(); r = np.full(x.shape, 0.36, F)
    m = edge(np.minimum(y - 2.0, 3.72 - y)); c = c * (1 - m) + F(YELLOW) * m
    for a in (1.96, 3.76): m = edge(0.04 - np.abs(y - a)); c = c * (1 - m) + F(BLACK) * m
    u = np.mod(z, 1.55) - 0.775; w = np.where((z > 2.2) & (z < 22), rounded(u, y - 2.92, 0.52, 0.36, 0.08), rounded(np.mod(z, 24) - 1.1, y - 2.7, 0.30, 0.75, 0.05)); m = edge(w + 0.05); c = c * (1 - m) + F((0.10, 0.09, 0.07)) * m; m = edge(w); c = c * (1 - m) + F(GLASS) * m; return c, r * (1 - m[..., 0]) + 0.08 * m[..., 0]


def coach():
    p = lot.Parts(); black = lot.plain(BLACK, 0.6, dust=0.15); hull(p, 0.0, 24.2, windows); s = section(); m = np.stack([s[:, 0], s[:, 1], np.zeros(len(s))], 1); k = np.arange(len(s) - 1); p.add(black, (np.concatenate([m, [[0, 2.2, 0]]]), np.tile(F((0, 0, -1)), (len(s) + 1, 1)), np.stack([k, np.full(len(k), len(s)), k + 1], 1)))
    for z in (3.2, 21.0): truck(p, black, z)
    for z in (-0.35, 24.55): p.add(black, lot.box((0, 2.3, z), (1.1, 2.6, 0.72), edge=0.03)); p.add(black, lot.box((0, 0.7, z), (0.3, 0.3, 0.9), edge=0.04))
    written(p, 'train_coach')


def track(s, r=0.95):
    """Where the line is `s` metres on, and the way it goes there: straight from the left, a quarter turn, then straight on along z; the shot in src/land.zig has the same."""
    s = np.asarray(s, float); a = np.clip(-s / r, 0, np.pi / 2); on = np.where(s > 0, s, np.minimum(s + r * np.pi / 2, 0)); way = np.stack([np.sin(a), 0 * s, np.cos(a)], -1); return np.stack([-r + r * np.cos(a), 0 * s, -r * np.sin(a)], -1) + on[..., None] * way, way


def garden():
    """What stands about the line, in the garden's own metres: rails on their sleepers, a plaster house, a water tower, a board fence."""
    p = lot.Parts(); r = np.random.default_rng(4); brass, tie = lot.plain((0.32, 0.22, 0.10), 0.38, 1.0, dust=0.10), lot.plain((0.020, 0.016, 0.013), 0.85, dust=0.10)
    WOOD = {'name': 'weathered_board'}; box = lambda m, at, size, k=np.eye(3), edge=0.0, tile=0.6: p.add(m, lot.box(at, size, k, edge), tile)
    s = np.linspace(-3.6, 2.4, 420); at, way = track(s); side = np.stack([way[:, 2], 0 * s, -way[:, 0]], -1)
    for k in (-1, 1):
        # A foot, a web and a head, 8 mm high, the head's top at 0.
        for wide, low, high in ((0.0033, -0.0084, -0.0070), (0.0009, -0.0070, -0.0028), (0.0016, -0.0028, 0.0)):
            m = at + side * 0.0238 * k; ring = [m + side * a * wide + np.array([0, y, 0]) for a, y in ((-1, low), (-1, high), (1, high), (1, low))]
            for i in range(3): p.add(brass, lot.sheet(np.stack([ring[i], ring[i + 1]], 1)), 0.05)
    for q in np.arange(-3.6, 2.4, 0.036):
        m, w = track(q); box(tie, m + (0, -0.0125, 0), (0.092 + r.normal(0, 0.001), 0.0085, 0.0135), lot.turn(-np.degrees(np.arctan2(w[0], w[2])) + r.normal(0, 0.6)), 0.0012, 0.35)
    # The house: plaster walls with round-headed windows and a door set back in them, dark frames, eaves on brackets, rows of tiles.
    b = Block((-0.20, -0.02, -0.13), (0.20, 0.36, 0.13), 0.0016); x, y, z = b.x, b.y, b.z; EAVE = 0.165; gable = EAVE + 0.003 + 0.62 * (0.115 - np.abs(z)); body = np.minimum(np.minimum(np.minimum(0.18 - np.abs(x), 0.105 - np.abs(z)), y), gable - y).astype(F) * np.ones(b.shape, F); body += 0.0005 * b.noise(0.012, 2) + 0.0008 * b.noise(0.05, 3)
    lips, panes = np.full(b.shape, -1, F), lot.plain((0.02, 0.022, 0.028), 0.08, dust=0.02); frame = lot.plain((0.045, 0.025, 0.014), 0.55, dust=0.05); trim = lot.plain((0.42, 0.40, 0.34), 0.7, dust=0.12)
    line, p.of = p.of, {}
    for face in (-1, 1):
        for i, (u, low, w, h, round_) in enumerate([(-0.115, 0.045, 0.020, 0.062, 1), (0.0, 0.0, 0.026, 0.105, 1), (0.115, 0.045, 0.020, 0.062, 1)]):
            d = np.minimum(np.minimum(w - np.abs(x - u), y - low), np.where(y > low + h - w, w - np.hypot(x - u, y - low - h + w), 1) if round_ else low + h - y); deep = face * z - 0.093; body = np.minimum(body, -np.minimum(d, deep)); lips = np.maximum(lips, np.minimum(np.minimum(d + 0.007, -d), np.minimum(face * z - 0.095, 0.1072 - face * z)))
            m = np.array([u, low + h / 2, 0.0945 * face]); box(panes, m, (2 * w, h, 0.001)); 
            for q in (-0.5, 0.5): box(frame, m + (q * 2 * w * 0.94, 0, 0.0012 * face), (0.003, h, 0.003))
            for q in np.linspace(-0.5, 0.5, 4 if h < 0.1 else 5): box(frame, m + (0, q * h * 0.97, 0.0012 * face), (2 * w, 0.0025, 0.003))
            box(frame, m + (0, 0, 0.0012 * face), (0.0028, h, 0.003))
    # Its gables: a door and a round-headed window, three square ones over them.
    for k in (-1, 1):
        for u, low, w, h, round_ in [(-0.043, 0.0, 0.021, 0.088, 1), (0.043, 0.022, 0.021, 0.066, 1)] + [(q, 0.112, 0.020, 0.040, 0) for q in (-0.060, 0.0, 0.060)]:
            d = np.minimum(np.minimum(w - np.abs(z - u), y - low), np.where(y > low + h - w, w - np.hypot(z - u, y - low - h + w), 1) if round_ else low + h - y); body = np.minimum(body, -np.minimum(d, k * x - 0.168)); lips = np.maximum(lips, np.minimum(np.minimum(d + 0.007, -d), np.minimum(k * x - 0.170, 0.1822 - k * x)))
            m = np.array([0.1695 * k, low + h / 2, u]); box(panes, m, (0.001, h, 2 * w)); door = low == 0
            for q in (-0.94, 0.94): box(frame, m + (0.0012 * k, 0, q * w), (0.003, h, 0.003))
            for q in np.linspace(-0.5, 0.5, 4): box(frame, m + (0.0012 * k, q * h * 0.97, 0), (0.003, 0.0025, 2 * w))
            box(frame, m + (0.0012 * k, 0, 0), (0.003, h, 0.0028))
            if door: box(frame, m + (0.0006 * k, -0.2 * h, 0), (0.002, 0.6 * h, 2 * w))
        for face in (-1, 1): box(trim, (0.1735 * k, EAVE / 2 - 0.001, 0.0985 * face), (0.0165, EAVE - 0.002, 0.0165), edge=0.001); box(trim, (0.0, 0.004, 0.1055 * face), (0.36, 0.016, 0.004), edge=0.001)
    for k in range(3): i = [slice(None)] * 3; i[k] = [0, -1]; body[tuple(i)] = lips[tuple(i)] = -1
    turn, place = lot.turn(120) @ np.diag([0.98, 0.71, 0.98]), np.array([0.396, -0.015, -0.073]); faces = lambda m: (lambda q: q / np.linalg.norm(q, axis=1, keepdims=True))(m @ np.linalg.inv(turn)); n = 1024; g = lot.lumps(n, 3, (3, 0.25), (14, 0.4), (60, 0.6), (180, 0.5)); c = F((0.52, 0.31, 0.055)) * (1 + 0.10 * g[..., None]); c = c * (1 - 0.25 * smooth(0.6, 2.0, lot.lumps(n, 5, (9, 0.6), (120, 0.8)))[..., None]); plaster = lot.painted(np.clip(c, 0.01, 1), 0.86 + 0.03 * g)
    p.add(plaster, nets(body, b.low, b.d), 0.25); p.add(trim, nets(lips, b.low, b.d), 0.2); walls, p.of = p.of, line
    tiles = lot.plain((0.035, 0.032, 0.032), 0.55, dust=0.10); roof = []
    for face in (-1, 1):
        lean = np.degrees(np.arctan(0.62)) * face; e = np.array([0, -np.sin(np.radians(abs(lean))), np.cos(np.radians(lean)) * face]); top = np.array([0, EAVE + 0.0795, 0.0])
        for row in range(16):
            for col in np.arange(-0.215, 0.216, 0.0155): roof.append((tiles, lot.box(top + e * (0.008 + 0.0125 * row) + np.array([col + 0.0078 * (row % 2) + r.normal(0, 0.0003), 0.0030 + r.normal(0, 0.0003), 0]), (0.0148, 0.0026, 0.0165), lot.turn(0, lean + 7 * face + r.normal(0, 1.2), r.normal(0, 1.0)), 0.0007)))
        for q in np.linspace(-0.19, 0.19, 9): roof.append((frame, lot.box(np.array([q, EAVE - 0.012, 0.142 * face]), (0.007, 0.008, 0.088), lot.turn(0, lean), 0.001)))
        for q in (-0.165, 0.0, 0.165): roof.append((frame, lot.box(np.array([q, EAVE - 0.050, 0.132 * face]), (0.008, 0.008, 0.075), lot.turn(0, -44 * face), 0.001)))
        roof.append((frame, lot.box(top + e * 0.207 + np.array([0, -0.004, 0]), (0.44, 0.009, 0.004), lot.turn(0, lean), 0.001)))
    roof.append((tiles, lot.pipe([(-0.222, EAVE + 0.0845, 0), (0.222, EAVE + 0.0845, 0)], 0.006))); roof.append((plaster, lot.box((0.09, EAVE + 0.098, 0.03), (0.035, 0.09, 0.03), edge=0.002))); roof.append((trim, lot.box((0, -0.004, 0), (0.375, 0.02, 0.225), edge=0.003)))
    stands = lambda v: v @ turn.T + place
    for k, parts in walls.items(): p.of.setdefault(k, []).extend([(stands(q[0]), faces(q[1]), *q[2:]) for q in parts])
    for m, q in roof: p.add(m, (stands(q[0]), faces(q[1]), q[2]), 0.2)
    # The tower: four legs that lean in, crossed braces, a boarded cabin under a pointed roof.
    o = np.array([-0.31, 0.04, -0.95]); leg = lambda h, k: np.array([k[0], 0, k[1]]) * (0.085 - 0.10 * h) + np.array([0, h, 0]) + o; red = lot.plain((0.085, 0.042, 0.028), 0.75, dust=0.10); four = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
    for i, k in enumerate(four):
        n_ = four[(i + 1) % 4]; p.add(red, lot.pipe([leg(-0.12, k), leg(0.40, k)], 0.0055, 6))
        for a, c in ((0.02, 0.14), (0.14, 0.27), (0.27, 0.39)): p.add(red, lot.pipe([leg(a, k), leg(c, n_)], 0.003, 5)); p.add(red, lot.pipe([leg(a, n_), leg(c, k)], 0.003, 5)); p.add(red, lot.pipe([leg(c, k), leg(c, n_)], 0.0035, 5))
    box(red, o + (0, 0.405, 0), (0.15, 0.008, 0.15), edge=0.001)
    for i in range(4):
        k = lot.turn(90 * i)
        for q in np.linspace(-0.044, 0.044, 8): box(red, o + k @ np.array([q, 0.455, 0.050]), (0.0115, 0.09, 0.003), k, 0.0008)
        box(panes, o + k @ np.array([0, 0.468, 0.0525]), (0.030, 0.030, 0.001), k); a, c, d = (o + k @ np.array(v) for v in ((-0.072, 0.497, 0.072), (0.072, 0.497, 0.072), (0, 0.555, 0))); m = np.cross(c - a, d - a); m /= np.linalg.norm(m); p.add(red, (np.array([a, c, d]), np.tile(m, (3, 1)), np.array([[0, 1, 2]])), 0.2)
    # The fence: grey boards, none quite upright, two rails and a brace on this side of it.
    for i in range(-20, 66): q = -3.4 + 0.146 * i; h = 1.72 + r.normal(0, 0.012); box(WOOD, (q, -1.16 + h / 2, -2.55 + r.normal(0, 0.004)), (0.139 + r.normal(0, 0.002), h, 0.017), lot.turn(r.normal(0, 0.7), r.normal(0, 0.3), r.normal(0, 0.45)), 0.002, 0.6)
    for y in (-0.73, 0.24): box(WOOD, (0, y, -2.51), (12.6, 0.088, 0.038), edge=0.004, tile=0.6)
    p.add(WOOD, lot.box((1.05, -0.16, -2.50), (0.085, 1.25, 0.034), lot.turn(0, 0, 47), 0.004), 0.6); p.write('train_garden')


def ground():
    """The bed the line lies in, and banks on both sides of it under bark; and what grows there, as rows of place, size, turn (x, y, z, w) and kind (`garden.bin`): 0 round leaves in mats, 1 fern, 2 grass, 3 dwarf trees, 4 old oaks behind the fence, 5 a stone, 6 trees further off."""
    x0, z0, d = -5.4, -2.7, 0.012; x, z = np.meshgrid(np.arange(x0, 5.4, d), np.arange(z0, 1.6, d)); line = track(np.linspace(-3.6, 2.4, 240))[0]; near = np.min([np.hypot(x - q[0], z - q[2]) for q in line], 0); r = np.random.default_rng(6)
    lump = lambda size, seed: (lambda a: a / a.std())(cv2.GaussianBlur(np.random.default_rng(seed).normal(size=x.shape).astype(F), (0, 0), size / d)); away = smooth(0.055, 0.30, near); left = smooth(0.1, -0.4, x)
    h = -0.022 + away * (0.030 + 0.045 * left + 0.022 * lump(0.16, 1) - 0.05 * smooth(0.2, 0.9, x)) + (0.0022 + 0.004 * away) * lump(0.018, 2) + 0.0012 * lump(0.012, 3) - 0.9 * smooth(1.7, 2.4, -z); g = np.stack([x, h, z], -1)
    p = lot.Parts(); p.add({'name': 'bark_mulch'}, lot.sheet(g, np.stack([x, z], -1) / 0.36, flip=True)); p.write('train_ground')
    at = lambda a, u, v: a[int(np.clip((v - z0) / d, 0, len(z) - 1)), int(np.clip((u - x0) / d, 0, x.shape[1] - 1))]; rows = []
    def stand(kind, u, v, size, sunk=0.0, turn=None, y=None): t = r.uniform(0, np.pi) if turn is None else turn; rows.append((u, (at(h, u, v) if y is None else y) - sunk, v, size, 0, np.sin(t), 0, np.cos(t), kind))
    for u in np.arange(-2.2, 1.4, 0.066):
        for v in np.arange(-1.75, 0.95, 0.066):
            u_, v_ = u + r.uniform(-0.04, 0.04), v + r.uniform(-0.04, 0.04); house = np.hypot(u_ - 0.396, v_ + 0.073) < 0.24
            # All over the left bank; right of the line close beside it as far as the house stands, and before that a few.
            here = u_ < 0 or (v_ < -0.05 and u_ < 0.9) or r.random() < 0.10
            if at(near, u_, v_) > (0.125 if u_ < 0 else 0.105) and here and not house: stand(0, u_, v_, r.uniform(0.32, 0.48), 0.002)
    for u, v, size in ((-0.95, -1.45, 0.75), (-1.25, -1.60, 0.8), (-0.70, -1.95, 0.6), (-1.6, -1.5, 0.8), (-0.62, -0.62, 0.22)): stand(1, u, v, size)
    for u, v, size in ((0.20, -0.80, 0.36), (0.34, -0.98, 0.5), (0.52, -0.92, 0.45), (0.12, -1.35, 0.5), (0.75, -1.1, 0.5), (1.15, 0.05, 0.4), (1.3, -0.3, 0.45)): stand(2, u, v, size)
    for u, v, size in ((0.52, -1.26, 0.40), (0.52, 0.10, 0.25), (-0.90, -0.24, 0.27), (1.6, -1.5, 0.38)): stand(3, u, v, size, 0.02)
    for u, v, size in ((-2.0, -7.5, 0.72), (3.6, -10.5, 0.8), (-9.0, -9.0, 0.85), (11.0, -7.0, 0.8)): stand(4, u, v, size, y=-1.1)
    for u, v, size in ((-16, -27, 0.55), (-5, -31, 0.6), (6, -29, 0.5), (19, -26, 0.6)): stand(6, u, v, size, y=-1.1)
    stand(5, -0.20, -0.17, 0.055, 0.02, 0.4); stand(5, -0.33, 0.02, 0.05, 0.02, 1.9)
    np.array(rows, '<f4').tofile(f'{lot.OUT}/garden.bin'); print('plants', np.bincount([int(q[-1]) for q in rows]))


def written(p, name):
    for part in p.of.values(): part[:] = [(np.asarray(v) * SMALL, *rest) for v, *rest in part]
    p.write(name)


if __name__ == '__main__':
    lot.OUT = sys.argv[1]
    for name in sys.argv[2:] or ('engine', 'coach', 'garden', 'ground'): globals()[name]()
