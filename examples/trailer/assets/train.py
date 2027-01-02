import sys
import cv2
import numpy as np
from PIL import Image
from scipy.spatial import ConvexHull
from scipy.spatial.transform import Rotation
import decal
import glb
import lot
from sculpt import Block, smin, smax
from laden import nets

F, SMALL = np.float32, 1 / 29
YELLOW, BLACK, SILVER, GLASS, MIRROR = (0.72, 0.37, 0.004), (0.010, 0.010, 0.011), (0.33, 0.35, 0.33), (0.010, 0.012, 0.016), (0.24, 0.28, 0.37)
smooth = lambda a, b, x: (lambda t: t * t * (3 - 2 * t))(np.clip((x - a) / (b - a), 0, 1))
rounded = lambda x, y, w, h, r: r - np.hypot(np.maximum(np.abs(x) - w + r, 0), np.maximum(np.abs(y) - h + r, 0)) - np.minimum(np.maximum(np.abs(x) - w + r, np.abs(y) - h + r), 0)


BOARD, TOE, RAIL, LEAD = (1.135, 2.47, 0.655), 20, -0.41, 0.44
TOP, LOW, ROOF, CROWN = 4.62, -0.45, 1.92, 0.13


def lathe(profile, at, way, k=64):
    way = np.asarray(way, float) / np.linalg.norm(way); e = np.cross(way, (0, 1.0, 0) if abs(way[1]) < 0.9 else (1.0, 0, 0)); e /= np.linalg.norm(e); g = np.cross(way, e); a = np.linspace(0, 2 * np.pi, k + 1)[None, :, None]; q = np.asarray(profile, float)
    out = [lot.sheet(np.asarray(at) + s[:, None, :1] * (np.cos(a) * e + np.sin(a) * g) + s[:, None, 1:] * way, flip=True) for s in np.stack([q[:-1], q[1:]], 1)]; n = np.cumsum([0] + [len(o[0]) for o in out]); return np.concatenate([o[0] for o in out]), np.concatenate([o[1] for o in out]), np.concatenate([o[2] + i for o, i in zip(out, n)])


def pane(x, y):
    x = np.abs(x) - 0.76; return rounded(x, y - 3.805 + 0.16 * x, 0.59, 0.205 + 0.01 * x, 0.07)


def livery(p, front):
    x, y, z = np.moveaxis(p, -1, 0); edge = lambda d, w=0.006: np.clip(0.5 + d / w, 0, 1)[..., None]; c = np.broadcast_to(F(YELLOW), p.shape).copy(); rough = np.full(x.shape, 0.30, F)
    def lay(m, tone, r=None): nonlocal c, rough; c = c * (1 - m) + F(tone) * m; rough = rough if r is None else rough * (1 - m[..., 0]) + r * m[..., 0]
    ax = np.abs(x); line = 1.20 + np.minimum(0.22 * ax + 0.04 * np.clip(z - 0.3, 0, 2), 0.40); low = 1.13
    bar = smin(np.minimum(line - y - 0.015, y - low - 0.02), np.where(front, ax - 0.44, 1.0), 0.10); lay(edge(bar + 0.022), BLACK); lay(edge(bar), SILVER, 0.34); lay(edge(np.minimum(y - line, line + 0.17 - y)), BLACK, 0.36)
    lay(edge(np.minimum(y - 0.79, low - y)), BLACK, 0.45); lay(edge(np.minimum(0.030 + 0.030 * ax - np.abs(y - 3.45 + 0.13 * ax ** 1.7), np.minimum(z - 1.05, 1.50 - ax))) * front, (0.30, 0.45, 0.50), 0.4)
    if front:
        for d in (np.abs(rounded(x, y - 2.02, 0.355, 0.555, 0.03)),): lay(edge(0.010 - d) * 0.75, (0.10, 0.05, 0.004))
    else:
        for a in (3.05, 3.78, 7.4, 11.2, 14.6): lay(edge(0.012 - np.abs(z - a)) * edge(y - 0.95) * 0.6, (0.06, 0.04, 0.01))
        lay(edge(np.minimum(np.minimum(y - 3.30, 3.86 - y), np.minimum(z - 3.95, 14.4 - z))), (0.20, 0.21, 0.205), 0.4)
    return c, rough


def nose():
    b = Block((-1.86, LOW, -0.32), (1.86, 4.56, 3.62), 0.0155); x, y, z = b.x, b.y, b.z; ax = np.abs(x); face = -0.03 + 0.17 * np.maximum(y - 0.8, 0); deepness = lambda o: np.maximum(1.85 - (z - face - o), 0) / 1.85
    deep = (1 - ((ax / 1.60) ** 3.8 + deepness(0) ** 2.4 + (np.maximum(y - 2.4, 0) / 1.11) ** 3.4) ** (1 / 2.8)) * 1.6
    section = (1 - ((ax / 1.60) ** 8 + (np.maximum(y + CROWN * ax ** 2 * smooth(2.9, 4.0, y) - 2.5, 0) / ROOF) ** 3.1) ** (1 / 3.1)) * 1.6; shield = (z - 1.80 - 0.21 * (y - 3.58) - 0.18 * ax ** 1.7) * 0.95
    cab = smin(section, shield, 0.12); body = smax(np.minimum(deep, 3.7 - z), cab, 0.06)
    draw = 0.30 * smooth(0.70, -0.30, y); full = (1 - ((ax / (1.60 - draw)) ** 3.8 + deepness(0.30 * draw) ** 2.4) ** (1 / 2.8)) * 1.6
    shell = np.minimum(np.minimum(full, 0.07 - full), np.minimum(y + 0.34 + 0.05 * ax, 0.86 - y)); hole = np.maximum(rounded(x, y - 0.08, 0.70, 0.27, 0.05), rounded(ax - 1.20, y - 0.06, 0.07, 0.07, 0.01)); shell = np.minimum(shell, np.where(z < 1.4, -hole, 1)); shell = np.minimum(shell, 2.3 - z)
    body = np.minimum(body, y - 0.79); ribs = smooth(0.76, 0.80, y) * smooth(1.16, 1.12, y); body = body + ribs * (0.030 + 0.016 * np.cos((y - 0.79) * 2 * np.pi / 0.113))
    ahead = z < 2.70; w = np.where(ahead & (y > 3.2), pane(x, y), -1.0); body = body + 0.018 * smooth(-0.075, -0.055, w) - 0.075 * smooth(-0.006, 0.006, w)
    side = np.where(ax > 1.2, rounded(z - 2.86, y - 3.44, 0.24, 0.31, 0.05), -1.0); body = body + 0.015 * smooth(-0.06, -0.045, side) - 0.06 * smooth(-0.006, 0.006, side)
    door = np.where(ax > 1.2, np.abs(rounded(z - 3.40, y - 2.55, 0.20, 1.30, 0.05)), 1.0); body = body - 0.022 * smooth(0.016, 0.004, door); lid = np.where(z < 1.0, np.abs(rounded(x, y - 2.02, 0.355, 0.555, 0.03)), 1.0); body = body - 0.016 * smooth(0.014, 0.004, lid)
    solid = np.maximum(body, shell)
    for k in (-1, 1):
        a = np.radians(TOE) * k; u, v = (x - BOARD[0] * k) * np.cos(a) + (z - BOARD[2]) * np.sin(a), (z - BOARD[2]) * np.cos(a) - (x - BOARD[0] * k) * np.sin(a); h = y - BOARD[1]; box = np.minimum(rounded(u, h, 0.43, 0.215, 0.05), np.minimum(v + 0.36, 0.5 - v)); solid = np.maximum(solid, np.minimum(box, np.maximum(-rounded(u, h, 0.375, 0.16, 0.02), v + 0.33)))
    return b, solid.astype(F)


def charts(b, f, side=4096):
    k, H = side / 9.4, TOP - LOW; out, rough = np.zeros((side, side, 3), F), np.full((side, side), 0.4, F); metal = np.zeros((side, side), F); inside = f > 0
    grid = lambda w, h, top: np.meshgrid((np.arange(int(w * k)) + 0.5) / k, top - (np.arange(int(h * k)) + 0.5) / k)
    def seen(axis, last, r, c):
        g = inside if not last else np.flip(inside, axis); i = np.argmax(g, axis).astype(F); i = np.where(g.any(axis), i, 0); return cv2.remap(cv2.medianBlur(i, 5), c.astype(F), r.astype(F), cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE)
    def put(at, p, front):
        c, q = livery(p, front); r, a = at; out[r:r + c.shape[0], a:a + c.shape[1]] = c; rough[r:r + c.shape[0], a:a + c.shape[1]] = q
    X, Y = grid(3.72, H, TOP); X = X - 1.86; Z = b.low[2] + b.d * seen(0, False, (Y - b.low[1]) / b.d, (X - b.low[0]) / b.d); put((0, 0), np.stack([X, Y, Z], -1), True); size = X.shape
    glass = smooth(-0.002, 0.004, pane(X, Y)) * (Y > 3.2); q = out[:size[0], :size[1]]; q[:] = q * (1 - glass[..., None]) + F(MIRROR) * glass[..., None]; metal[:size[0], :size[1]] = glass; rough[:size[0], :size[1]] = rough[:size[0], :size[1]] * (1 - glass) + 0.05 * glass
    m = Image.fromarray(np.zeros((*size, 3), np.uint8)); at = lambda x, y: ((x + 1.86) * k, (TOP - y) * k); decal.words(m, 'BAGEL', at(0, 2.76), 0.125 * k, (255,) * 3, slant=0.35, wide=1.45, weight='Bold', gap=0.10); m = np.asarray(m)[:, ::-1, :1].astype(F) / 255; q[:] = q * (1 - m) + F(BLACK) * m
    Zs, Y = grid(3.94, H, TOP); Zs = Zs - 0.32; X = b.low[0] + b.d * (f.shape[2] - 1 - seen(2, True, (Zs - b.low[2]) / b.d, (Y - b.low[1]) / b.d)); at2 = (0, int(3.8 * k)); put(at2, np.stack([X, Y, Zs], -1), False); q = out[:Y.shape[0], at2[1]:at2[1] + Y.shape[1]]; r = rough[:Y.shape[0], at2[1]:at2[1] + Y.shape[1]]
    w = smooth(-0.002, 0.004, rounded(Zs - 2.86, Y - 3.44, 0.24, 0.31, 0.05)); q[:] = q * (1 - w[..., None]) + F(GLASS) * w[..., None]; r[:] = r * (1 - w) + 0.06 * w
    X, Zt = grid(3.72, 3.94, 3.94); X, Zt = X - 1.86, Zt - 0.32; Yt = np.full(X.shape, 4.2); at3 = (int((H + 0.1) * k), 0); put(at3, np.stack([X, Yt, Zt], -1), True)
    g = np.random.default_rng(5); big = lambda s: (lambda a: a / a.std())(cv2.resize(cv2.GaussianBlur(g.normal(size=(1024, 1024)).astype(F), (0, 0), s), (side, side), interpolation=cv2.INTER_CUBIC)); dirt = np.clip(0.006 + 0.006 * big(40), 0, 0.3)[..., None]
    colour = out * (1 - dirt) + F((0.10, 0.08, 0.05)) * dirt; rough = np.clip(rough + 0.6 * dirt[..., 0] + 0.004 * big(2), 0.04, 1)
    def place(p, n):
        a = np.abs(n) * (0.8, 0.75, 1.0); ahead = (a[:, 2] >= a[:, 0]) & (a[:, 2] >= a[:, 1]) | (p[:, 2] < 0.25); above = ~ahead & (a[:, 1] > a[:, 0]) & (p[:, 1] > 2); u = np.stack([(p[:, 0] + 1.86) * k, (TOP - p[:, 1]) * k], 1)
        u = np.where(ahead[:, None], u, np.where(above[:, None], np.stack([(p[:, 0] + 1.86) * k, at3[0] + (3.94 - p[:, 2] - 0.32) * k], 1), np.stack([at2[1] + (p[:, 2] + 0.32) * k, (TOP - p[:, 1]) * k], 1))); return u / side, ahead * 2 + above
    return lot.painted(np.clip(colour, 0, 1), rough, metal=metal), place


def split(v, n, t, place):
    mid, face = v[t].mean(1), np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]]); face /= np.linalg.norm(face, axis=1, keepdims=True) + 1e-12; which = place(mid, n[t].mean(1))[1]; key = t * 4 + which[:, None]; some, at = np.unique(key, return_inverse=True); p, q = v[some // 4], some % 4
    way = F(((0.0, 0, 0), (0, 9, 0), (0, 0, -9), (0, 0, -9)))[q]; way[q == 0, 0] = 9 * np.sign(p[q == 0, 0]); return p, n[some // 4], at.reshape(-1, 3), place(np.where((q == 2)[:, None], p, p) if True else p, way)[0]


def engine():
    p = lot.Parts(); b, f = nose(); paint, place = charts(b, f)
    for k in range(3): i = [slice(None)] * 3; i[k] = [0, -1]; f[tuple(i)] = -1
    v, n, t = nets(f, b.low, b.d); keep = v[t][..., 2].max(1) < 3.58; p.add(paint, split(v, n, t[keep], place))
    def ahead(x, y): c = f[:, int(round((y - b.low[1]) / b.d)), int(round((x - b.low[0]) / b.d))]; return b.low[2] + b.d * np.argmax(c > 0)
    black, steel, lens = lot.plain(BLACK, 0.42, dust=0.02), lot.plain((0.56, 0.58, 0.62), 0.38, dust=0.02), {'factor': (0.02, 0.022, 0.025), 'roughness': 0.05}; yellow = lot.plain(YELLOW, 0.32, dust=0.01); lit, bulb = {'factor': (0.80, 0.52, 0.06), 'roughness': 0.25}, {'factor': (1.0, 0.72, 0.30), 'roughness': 0.2}
    for y, r, on in ((3.11, 0.25, False), (2.18, 0.255, True)):
        at, way = np.array([0, y, ahead(0, y) + 0.01]), (0, 0.06, -1.0); p.add(yellow, lathe([(0.7 * r, 0.02), (r, 0.0), (r * 1.06, 0.03), (r * 1.06, 0.19), (r, 0.22), (r * 0.90, 0.22), (r * 0.86, 0.16)][::-1], at, way)); p.add(lit if on else steel, lathe([(0.86 * r, 0.16), (0.6 * r, 0.09), (0.16 * r, 0.03), (0.001, 0.03)][::-1], at, way)); p.add(bulb if on else lens, lathe([(0.16 * r, 0.03), (0.15 * r, 0.11), (0.001, 0.13)][::-1], at, way))
    m = Image.new('RGB', (1024, 512), (9, 9, 10)); decal.words(m, '2719', (512, 256), 295, (225, 225, 218), wide=0.92, weight='Bold', gap=0.06); m = np.asarray(m.resize((1024, 1024))).astype(F) / 255; board = lot.painted(m ** 2.2, np.full((64, 64), 0.4, F))
    for k in (-1, 1):
        a = np.radians(TOE) * k; e, w = np.array([np.cos(a), 0, np.sin(a)]), np.array([-np.sin(a), 0, np.cos(a)]); m = np.array([BOARD[0] * k, *BOARD[1:]]) - 0.335 * w; q = [m - 0.38 * e * s + np.array([0, 0.165 * h, 0]) for s, h in ((-1, -1), (1, -1), (1, 1), (-1, 1))]; p.add(board, lot.quad(*q))
        p.add(yellow, lot.pipe([(0.57 * k, h, ahead(0.57 * k, h) + o) for h, o in ((1.84, 0.02), (1.87, -0.09), (2.20, -0.10), (2.51, -0.09), (2.54, 0.02))], 0.038)); p.add(yellow, lathe([(0.10, -0.02), (0.10, 0.05), (0.082, 0.06)][::-1], (1.19 * k, 2.86, ahead(1.19 * k, 2.86)), (0.55 * k, 0.3, -1))); p.add(lot.plain((0.09, 0.09, 0.09), 0.2, dust=0.02), lathe([(0.082, 0.06), (0.06, 0.045), (0.001, 0.05)][::-1], (1.19 * k, 2.86, ahead(1.19 * k, 2.86)), (0.55 * k, 0.3, -1)))
        draw = lambda y: 0.30 * float(smooth(0.70, -0.30, y)); front = lambda x, y: -0.03 + 0.30 * draw(y) + 1.85 * (1 - (1 - min(abs(x) / (1.60 - draw(y)), 0.97) ** 3.8) ** (1 / 2.4))
        p.add(yellow, lot.box((0.93 * k, 0.765, front(0.93 * k, 0.70) + 0.08), (0.56, 0.05, 0.36), lot.turn(-20 * k), 0.012))
        for i, s_ in enumerate((-0.195, -0.065, 0.065, 0.195)): u = 0.93 * k + s_; w = 0.95 * k + 0.55 * s_; p.add(black, lot.pipe([(u, 0.74, front(u, 0.60) - 0.05), (u, 0.60, front(u, 0.60) - 0.08), (u + 0.01 * (-1) ** i, 0.44, front(u, 0.44) - 0.10), (0.5 * (u + w) + 0.02 * (-1) ** i, 0.22, front(u, 0.2) - 0.09), (w, 0.04, front(u, 0.0) - 0.05), (w, -0.10, front(u, 0.0) - 0.03)], [0.056, 0.056, 0.040, 0.036, 0.044, 0.046], 12))
        p.add(black, lot.box((0.93 * k, 0.69, front(0.93 * k, 0.60) - 0.03), (0.50, 0.09, 0.10), lot.turn(-20 * k), 0.02)); p.add(black, lot.box((0.95 * k, -0.08, front(0.95 * k, 0.0) - 0.02), (0.32, 0.14, 0.10), lot.turn(-20 * k), 0.02))
        wipe = lambda x, y, o: (x * k, y, 1.80 + 0.21 * (y - 3.58) + 0.18 * x ** 1.7 - o); p.add(black, lot.pipe([wipe(0.62, 4.16, 0.0), wipe(0.74, 4.02, 0.05), wipe(0.92, 3.84, 0.05)], 0.016, 6)); p.add(lot.plain((0.10, 0.10, 0.10), 0.4, dust=0.03), lot.pipe([wipe(0.70, 4.07, 0.05), wipe(1.02, 3.72, 0.05)], 0.032, 8))
    for at_, size, e_ in (((0.0, 0.94, -0.05), (0.76, 0.34, 0.14), 0.02), ((0.0, 0.02, 0.10), (0.34, 0.50, 0.9), 0.04), ((0.02, -0.06, -0.24), (0.54, 0.56, 0.34), 0.07), ((-0.17, -0.04, -0.44), (0.16, 0.50, 0.26), 0.06), ((0.20, -0.04, -0.40), (0.14, 0.44, 0.20), 0.05), ((0, 0.45, 1.5), (2.3, 0.7, 1.2), 0.03)): p.add(black, lot.box(at_, size, edge=e_))
    p.add(black, lot.pipe([(0.0, 0.18, -0.22), (0.0, 0.45, -0.22)], 0.045, 10))
    hull(p, 3.56, 15.2, livery); truck(p, black, 4.0 - LEAD); truck(p, black, 12.6 - LEAD); written(p, 'train_engine', LEAD)


def section(o=0.0, high=ROOF):
    y = np.r_[np.linspace(0.79, 2.5, 24), 2.5 + high * np.sin(np.linspace(0, np.pi / 2, 40)[1:]) ** (2 / 3.1)]; x = 1.60 * np.maximum(1 - (np.maximum(y - 2.5, 0) / high) ** 3.1, 0) ** (1 / 8); y = y - CROWN * x ** 2 * smooth(2.9, 4.15, y); return np.stack([np.r_[x, -x[::-1][1:]], np.r_[y, y[::-1][1:]]], 1) * (1 + o)


def hull(p, a, b, paint, name=None, side=2048):
    s = section(); z = np.linspace(a, b, 60); g = np.stack([np.broadcast_to(s[:, 0], (len(z), len(s))), np.broadcast_to(s[:, 1], (len(z), len(s))), np.broadcast_to(z[:, None], (len(z), len(s)))], -1); way = np.r_[0, np.cumsum(np.hypot(*np.diff(s, axis=0).T))]; up = np.minimum(way, way[-1] - way) / (way[-1] / 2)
    Z, U = np.meshgrid(a + (np.arange(side) + 0.5) / side * (b - a), (np.arange(side) + 0.5) / side); half = way[-1] / 2; i = U * half; q = np.stack([np.interp(i, way, s[:, 0]), np.interp(i, way, s[:, 1]), Z], -1); c, r = paint(q, False); d = cv2.resize(np.random.default_rng(8).normal(size=(256, 256)).astype(F), (side, side), interpolation=cv2.INTER_CUBIC); d = np.clip(0.02 + 0.012 * d + 0.18 * smooth(3.7, 4.3, q[..., 1]), 0, 0.5)[..., None]
    uv = np.stack([np.broadcast_to(((z - a) / (b - a))[:, None], (len(z), len(s))), np.broadcast_to(up, (len(z), len(s)))], -1); v, n, t, uv = lot.sheet(g, uv); p.add(lot.painted(np.clip(c * (1 - d) + F((0.12, 0.095, 0.06)) * d, 0, 1), r + 0.4 * d[..., 0]), (v, n, t, uv))
    m = np.stack([s[:, 0], s[:, 1], np.full(len(s), b)], 1); c = np.array([[0, 2.2, b]]); k = np.arange(len(s) - 1); end = (np.concatenate([m, c]), np.tile(F((0, 0, 1)), (len(s) + 1, 1)), np.stack([k, np.full(len(k), len(s)), k + 1], 1)[:, ::-1]); p.add(lot.plain(BLACK, 0.6, dust=0.15), end)


def truck(p, black, z):
    steel = lot.plain((0.30, 0.29, 0.28), 0.35, 1.0, dust=0.15)
    for d in (-1.35, 1.35):
        for k in (-1, 1): p.add(steel, lathe([(0.001, 0.0), (0.49, 0.0), (0.51, 0.11), (0.56, 0.12), (0.56, 0.15), (0.001, 0.15)][::-1], (0.88 * k, 0.51 + RAIL, z + d), (-k, 0, 0), 40)); p.add(black, lot.box((1.12 * k, 0.58 + RAIL, z + d), (0.20, 0.42, 0.50), edge=0.04))
    for k in (-1, 1): p.add(black, lot.box((1.10 * k, 0.62 + RAIL, z), (0.16, 0.26, 3.9), edge=0.04)); p.add(black, lot.box((1.14 * k, 0.40 + RAIL, z), (0.12, 0.30, 1.0), edge=0.05))
    p.add(black, lot.box((0, 0.60, z), (2.4, 0.60, 2.6), edge=0.03))


def windows(p, front):
    x, y, z = np.moveaxis(p, -1, 0); edge = lambda d, w=0.010: np.clip(0.5 + d / w, 0, 1)[..., None]; c = np.broadcast_to(F(SILVER), p.shape).copy(); r = np.full(x.shape, 0.36, F)
    m = edge(np.minimum(y - 1.90, 3.52 - y)); c = c * (1 - m) + F(YELLOW) * m
    for a in (1.86, 3.56): m = edge(0.04 - np.abs(y - a)); c = c * (1 - m) + F(BLACK) * m
    u = np.mod(z, 1.55) - 0.775; w = np.where((z > 3.1) & (z < 21.7), rounded(u, y - 2.62, 0.36, 0.32, 0.04), rounded(np.mod(z, 22) - 1.1, y - 2.72, 0.24, 0.42, 0.04)); m = edge(w + 0.05); c = c * (1 - m) + F((0.10, 0.09, 0.07)) * m; m = edge(w); c = c * (1 - m) + F(GLASS) * m; return c, r * (1 - m[..., 0]) + 0.08 * m[..., 0]


def coach():
    p = lot.Parts(); black = lot.plain(BLACK, 0.6, dust=0.04); hull(p, 0.0, 24.2, windows); s = section(); m = np.stack([s[:, 0], s[:, 1], np.zeros(len(s))], 1); k = np.arange(len(s) - 1); p.add(black, (np.concatenate([m, [[0, 2.2, 0]]]), np.tile(F((0, 0, -1)), (len(s) + 1, 1)), np.stack([k, np.full(len(k), len(s)), k + 1], 1)))
    for z in (3.2, 21.0): truck(p, black, z)
    for z in (-0.35, 24.55): p.add(black, lot.box((0, 2.3, z), (1.1, 2.6, 0.72), edge=0.03)); p.add(black, lot.box((0, 0.25, z), (0.3, 0.3, 0.9), edge=0.04))
    written(p, 'train_coach')


BEND, FROM = 0.734, (-0.002, -0.393)


def track(s, r=BEND):
    s = np.asarray(s, float); a = np.clip(-s / r, 0, np.pi / 2); on = np.where(s > 0, s, np.minimum(s + r * np.pi / 2, 0)); way = np.stack([np.sin(a), 0 * s, np.cos(a)], -1); b = np.maximum(s - 0.24, 0) / 1.3; on = np.minimum(on, 0.24); aside = 1.3 * np.stack([1 - np.cos(b), 0 * b, np.sin(b)], -1); ahead = np.where(b[..., None] > 0, np.stack([np.sin(b), 0 * b, np.cos(b)], -1), way); return np.stack([-r + r * np.cos(a) + FROM[0], 0 * s, FROM[1] - r * np.sin(a)], -1) + on[..., None] * way + aside, ahead


def house(p, box):
    r = np.random.default_rng(9); EAVE, LONG, DEEP = 0.165, 0.18, 0.105; b = Block((-0.20, -0.02, -0.13), (0.20, 0.36, 0.13), 0.0012); x, y, z = b.x, b.y, b.z; gable = EAVE + 0.003 + 0.62 * (0.115 - np.abs(z))
    body = np.minimum(np.minimum(np.minimum(LONG - np.abs(x), DEEP - np.abs(z)), y), gable - y).astype(F) * np.ones(b.shape, F); body += 0.0004 * b.noise(0.012, 2) + 0.0006 * b.noise(0.05, 3); lips = np.full(b.shape, -1, F)
    panes, frame, white, trim, plinth = lot.plain((0.012, 0.013, 0.016), 0.10, dust=0.02), lot.plain((0.030, 0.016, 0.011), 0.45, dust=0.04), lot.plain((0.60, 0.60, 0.57), 0.55, dust=0.05), lot.plain((0.40, 0.40, 0.37), 0.75, dust=0.10), lot.plain((0.060, 0.062, 0.068), 0.8, dust=0.05)
    def opening(along, k, u, low, w, h, arch, kind):
        q, out, half = (x, z, DEEP) if along else (z, x, LONG); d = np.minimum(np.minimum(w - np.abs(q - u), y - low), np.where(y > low + h - w, w - np.hypot(q - u, y - low - h + w), 1) if arch else low + h - y)
        nonlocal body, lips; body = np.minimum(body, -np.minimum(d, k * out - half + 0.016)); lips = np.maximum(lips, np.minimum(d + 0.0008, np.minimum(half - 0.0135 - k * out, k * out - half + 0.019))); lips = np.maximum(lips, np.minimum(np.minimum(d + 0.0008, 0.0026 - d), np.minimum(half + 0.0004 - k * out, k * out - half + 0.019)))
        def put(m, a, c, size, deep=0.0): size = (size[0], size[1], size[2]); at = (a, c, k * (half - 0.0125 + deep)) if along else (k * (half - 0.0125 + deep), c, a); box(m, at, size if along else size[::-1])
        if kind == 'door': put(frame, u, low + 0.40 * h, (1.5 * w, 0.80 * h, 0.003)); [put(panes, u + a * w, low + c * h, (0.52 * w, 0.28 * h, 0.0034)) for a in (-0.36, 0.36) for c in (0.20, 0.58)]; return
        g, base = (0.62 * w, 0.52 * h, ), low + 0.50 * h; g = (0.70 * w, 0.80 * h) if arch else g; base = low + 0.48 * h if arch else base; put(frame, u, base, (2 * g[0] + 0.005, g[1] + 0.005, 0.002)); put(panes, u, base, (2 * g[0], g[1], 0.0026))
        for a in (-0.95, 0.0, 0.95): put(white, u + a * g[0], base, (0.0022, g[1], 0.0040))
        for c in (np.linspace(-0.48, 0.48, 4) if arch else (-0.47, 0.0, 0.47)): put(white, u, base + c * g[1], (2 * g[0], 0.0020, 0.0038))
        if not arch: [put(frame, u + a * 0.845 * w, base, (0.27 * w, g[1] + 0.006, 0.0044)) for a in (-1, 1)]
    line, p.of = p.of, {}
    for k in (-1, 1):
        for u in (-0.060, 0.0, 0.060): opening(False, k, u, 0.108, 0.0265, 0.058, False, 'window')
        opening(False, k, -0.043, 0.0, 0.030, 0.084, True, 'door'); opening(False, k, 0.045, 0.008, 0.033, 0.072, True, 'window')
        for u, low, w, h, kind in ((-0.115, 0.016, 0.030, 0.084, 'window'), (0.0, 0.0, 0.032, 0.105, 'door'), (0.115, 0.016, 0.030, 0.084, 'window')): opening(True, k, u, low, w, h, True, kind)
        for face in (-1, 1): box(trim, ((LONG - 0.0068) * k, EAVE / 2, (DEEP - 0.0068) * face), (0.0165, EAVE - 0.001, 0.0165), edge=0.0012)
        box(plinth, (0, -0.004, k * (DEEP + 0.001)), (2 * LONG + 0.006, 0.014, 0.006), edge=0.001); box(plinth, (k * (LONG + 0.001), -0.004, 0), (0.006, 0.014, 2 * DEEP + 0.006), edge=0.001)
    for k in range(3): i = [slice(None)] * 3; i[k] = [0, -1]; body[tuple(i)] = lips[tuple(i)] = -1
    n = 1024; g = lot.lumps(n, 3, (3, 0.25), (14, 0.4), (60, 0.6), (180, 0.5)); stain = smooth(0.9, 2.4, lot.lumps(n, 5, (9, 0.6), (50, 0.8)))[..., None]; c = F((0.58, 0.33, 0.075)) * (1 + 0.035 * g[..., None]) * (1 - 0.06 * stain); plaster = lot.painted(np.clip(c, 0.01, 1), 0.80 + 0.03 * g)
    p.add(plaster, nets(body, b.low, b.d), 0.25); p.add(trim, nets(lips, b.low, b.d), 0.2)
    tiles, gutter, flake = lot.plain((0.020, 0.019, 0.022), 0.30, dust=0.03), lot.plain((0.11, 0.12, 0.12), 0.45, 0.5, dust=0.06), lot.plain((0.42, 0.42, 0.50), 0.6, dust=0.05)
    for face in (-1, 1):
        lean = np.degrees(np.arctan(0.62)) * face; e = np.array([0, -np.sin(np.radians(abs(lean))), np.cos(np.radians(lean)) * face]); up = np.array([0, e[2] * face, -e[1] * face]); top = np.array([0, EAVE + 0.0795, 0.0])
        for row in range(26):
            for col in np.linspace(-0.197, 0.197, 8)[5 * (row > 23):]: box(tiles, top + e * (0.006 + 0.0084 * row) + np.array([col + 0.006 * (row % 2), 0.0026 + r.normal(0, 0.00022), 0]), (0.0575, 0.0026, 0.0112), lot.turn(r.normal(0, 0.12), lean + 15 * face + r.normal(0, 0.7), r.normal(0, 0.15)), 0.0007)
        for q in np.linspace(-0.19, 0.19, 9): box(frame, (q, EAVE - 0.012, 0.142 * face), (0.007, 0.008, 0.088), lot.turn(0, lean), 0.001)
        for q in (-0.172, -0.06, 0.06, 0.172): box(frame, (q, EAVE - 0.052, 0.130 * face), (0.008, 0.008, 0.088), lot.turn(0, -48 * face), 0.001); box(frame, (q, EAVE - 0.05, (DEEP + 0.003) * face), (0.008, 0.075, 0.006), edge=0.001)
        for k in (-1, 1): box(frame, top + e * 0.104 + np.array([0.226 * k, -0.005, 0]), (0.006, 0.016, 0.212), lot.turn(0, lean), 0.001); box(frame, (0.205 * k, EAVE - 0.03, 0.098 * face), (0.055, 0.007, 0.007), lot.turn(0, 0, 40 * k), 0.001)
        box(frame, top + e * 0.100 + np.array([0, -0.006, 0]), (0.445, 0.004, 0.200), lot.turn(0, lean)); rim = top + e * 0.208 - up * 0.004; p.add(gutter, lot.pipe([rim + (-0.222, 0, 0), rim + (0.072, 0, 0)], 0.0062, 12)); p.add(gutter, lot.pipe([rim + e * 0.017 + (0.064, 0, 0), rim + e * 0.017 + (0.224, 0, 0)], 0.0062, 12)); box(frame, top + e * 0.098 + up * 0.007 + (-0.10, 0, 0), (0.17, 0.003, 0.007), lot.turn(0, lean)); p.add(frame, lot.pipe([rim + (-0.10, -0.004, 0), rim + (-0.10, -0.040, 0), (-0.10, EAVE - 0.075, (DEEP + 0.008) * face), (-0.21, EAVE - 0.100, (DEEP + 0.006) * face)], 0.0042, 8))
        for _ in range(11): a = r.uniform(0.01, 0.19); q = top + e * a + up * 0.0055 + (r.uniform(-0.2, 0.2), 0, 0); [box(flake, q + r.normal(0, 0.002, 3) * (1, 0.3, 1), r.uniform(0.35, 1, 3) * (0.010, 0.0016, 0.006), lot.turn(r.uniform(0, 180), lean + r.normal(0, 14), r.normal(0, 14))) for _ in range(3)]
    p.add(tiles, lot.pipe([(-0.226, EAVE + 0.0835, 0), (0.226, EAVE + 0.0835, 0)], 0.0055))
    turn, place = lot.turn(0, 0, 1.8) @ np.stack([np.array([0.242, 0, -0.970]) * 0.82, np.array([0, 0.80, 0]), np.array([0.875, 0, 0.485]) * 0.83], 1), np.array([0.279, 0.012, -0.520]); faces = lambda m: (lambda q: q / np.linalg.norm(q, axis=1, keepdims=True))(m @ np.linalg.inv(turn))
    box(plinth, (0, -0.024, 0), (0.38, 0.03, 0.23), edge=0.002); walls, p.of = p.of, line
    for k, parts in walls.items(): p.of.setdefault(k, []).extend([(q[0] @ turn.T + place, faces(q[1]), *q[2:]) for q in parts])


def tower(p, box):
    o, yaw = np.array([-0.44, 0.001, -1.44]), lot.turn(33); red, pale, dark = lot.plain((0.115, 0.062, 0.050), 0.7, dust=0.08), lot.plain((0.20, 0.18, 0.17), 0.6, dust=0.10), lot.plain((0.02, 0.02, 0.02), 0.5, dust=0.05)
    at = lambda u, h, v: o + yaw @ np.array([u, h, v]); four = [(-1, -1), (1, -1), (1, 1), (-1, 1)]; leg = lambda h, k: at(k[0] * (0.062 - 0.045 * h), h, k[1] * (0.050 - 0.036 * h))
    for i, k in enumerate(four):
        n = four[(i + 1) % 4]; p.add(red, lot.pipe([leg(-0.10, k), leg(0.42, k)], 0.0052, 4))
        for a, c in ((0.02, 0.17), (0.17, 0.32), (0.335, 0.412)): p.add(red, lot.pipe([leg(a, k), leg(c, n)] if (i + (a > 0.1)) % 2 else [leg(a, n), leg(c, k)], 0.0036, 4)); p.add(red, lot.pipe([leg(c, k), leg(c, n)], 0.0038, 4))
    box(red, at(0, 0.330, 0), (0.140, 0.006, 0.112), yaw, 0.001); box(red, at(0, 0.414, 0), (0.112, 0.010, 0.088), yaw, 0.001)
    for i, (w, d) in enumerate(((0.108, 0.084), (0.084, 0.108), (0.108, 0.084), (0.084, 0.108))):
        k = yaw @ lot.turn(90 * i); put = lambda m, u, h, size: box(m, o + k @ np.array([u, h, d / 2]), size, k, 0.0006)
        put(red, 0, 0.444, (w, 0.052, 0.004)); put(red, 0, 0.5085, (w, 0.008, 0.004)); [put(red, u * w, 0.488, (0.004, 0.036, 0.004)) for u in (-0.48, -0.17, 0.17, 0.48)]
    for h, w, d, deep in ((0.512, 0.136, 0.112, 0.003),): box(dark, at(0, h, 0), (w, deep, d), yaw)
    for a, wide, h0, h1, small in ((pale, 1.0, 0.514, 0.543, 0.24), (pale, 0.20, 0.543, 0.556, 0.01)):
        low, high = [at(0.070 * u * wide, h0, 0.058 * v * wide) for u, v in four], [at(0.070 * u * small, h1, 0.058 * v * small) for u, v in four]
        for i in range(4): q = [low[i], low[(i + 1) % 4], high[(i + 1) % 4], high[i]]; m = np.cross(q[1] - q[0], q[2] - q[0]); m *= np.sign(m[1]) / np.linalg.norm(m); t = np.array([[0, 1, 2], [0, 2, 3]]); t = t if np.cross(q[1] - q[0], q[2] - q[0])[1] > 0 else t[:, ::-1]; p.add(a, (np.array(q), np.tile(m, (4, 1)), t), 0.2)


def rocks(p):
    n = 1024; g = lot.lumps(n, 21, (4, 0.3), (18, 0.5), (70, 0.6), (200, 0.6)); rust = smooth(0.55, 1.15, lot.lumps(n, 22, (7, 0.5), (26, 0.5), (90, 0.5)) + 0.25 * g)[..., None]; pale = smooth(1.3, 2.0, lot.lumps(n, 23, (40, 0.5), (130, 0.6)))[..., None]
    c = F((0.050, 0.042, 0.036)) * (1 + 0.30 * g[..., None]); c = c * (1 - rust) + F((0.23, 0.095, 0.035)) * (1 + 0.22 * g[..., None]) * rust; c = c * (1 - 0.5 * pale) + F((0.15, 0.125, 0.085)) * 0.5 * pale; paint = lot.painted(np.clip(c, 0.004, 1), 0.72 + 0.06 * g)
    for seed, at, size, turn in ((1, (-0.226, 0.000, -0.606), (0.215, 0.085, 0.11), (-42, 6, 10)), (2, (-0.170, -0.022, -0.560), (0.13, 0.035, 0.08), (-34, -3, 4)), (3, (-0.305, -0.006, -0.560), (0.13, 0.06, 0.10), (-30, 5, -6)), (4, (0.62, 0.14, -1.30), (0.20, 0.13, 0.15), (40, 0, 5)), (5, (0.86, 0.15, -1.22), (0.17, 0.12, 0.14), (-20, 8, 0))):
        r = np.random.default_rng(40 + seed); half = np.array(size) / 2; b = Block(-1.35 * half, 1.35 * half, min(size) / 46); ways = np.concatenate([np.eye(3), -np.eye(3)]) + r.normal(0, 0.16, (6, 3)); more = r.normal(size=(6, 3)); more /= np.linalg.norm(more, axis=1, keepdims=True)
        f = b.cut([(w * half, w) for w in ways] + [(w * half * r.uniform(0.9, 1.25), w / half) for w in more], 0.05 * min(size)); f = f + min(size) * (0.030 * b.noise((0.5 * size[0], 0.07 * size[1], 0.5 * size[2]), seed) + 0.035 * b.noise(0.22 * min(size), seed + 9, 3)); v, m, uv, t, _ = b.mesh(f.astype(F), None, 0.26); k = lot.turn(*turn); p.add(paint, (v @ k.T + at, m @ k.T, t, uv + 0.17 * seed))


def garden():
    p = lot.Parts(); r = np.random.default_rng(4); brass, tie = lot.plain((0.36, 0.26, 0.13), 0.34, 1.0, dust=0.10), lot.plain((0.030, 0.019, 0.014), 0.8, dust=0.06)
    WOOD = {'name': 'weathered_board'}; box = lambda m, at, size, k=np.eye(3), edge=0.0, tile=0.6: p.add(m, lot.box(at, size, k, edge), tile)
    s = np.linspace(-3.6, 2.4, 520); at, way = track(s); side = np.stack([way[:, 2], 0 * s, -way[:, 0]], -1)
    for k in (-1, 1):
        for wide, low, high in ((0.0033, -0.0084, -0.0070), (0.0009, -0.0070, -0.0028), (0.0016, -0.0028, 0.0)):
            m = at + side * 0.0238 * k; ring = [m + side * a * wide + np.array([0, y, 0]) for a, y in ((-1, low), (-1, high), (1, high), (1, low))]
            for i in range(3): p.add(brass, lot.sheet(np.stack([ring[i], ring[i + 1]], 1)), 0.05)
    for q in np.arange(-3.6, 2.4, 0.030):
        m, w = track(q); box(tie, m + (0, -0.0125, 0), (0.088 + r.normal(0, 0.001), 0.0085, 0.0130), lot.turn(-np.degrees(np.arctan2(w[0], w[2])) + r.normal(0, 0.6)), 0.0012, 0.35)
    house(p, box); tower(p, box); rocks(p); FENCE = -4.0
    for i in range(-44, 30): q = 0.145 * i; h = 2.35 + r.normal(0, 0.014); box(WOOD, (q, 0.96 - 1.175 + r.normal(0, 0.012), FENCE + r.normal(0, 0.005)), (0.142 + r.normal(0, 0.002), h, 0.018), lot.turn(r.normal(0, 0.7), r.normal(0, 0.3), r.normal(0, 0.5)), 0.002, 0.6)
    for y in (-0.55, 0.47): box(WOOD, (-1.1, y, FENCE + 0.04), (10.4, 0.10, 0.040), edge=0.004, tile=0.6)
    p.add(WOOD, lot.box((0.06, 0.70, FENCE + 0.045), (0.095, 0.66, 0.036), lot.turn(0, 0, 42), 0.004), 0.6); p.add(lot.plain((0.34, 0.36, 0.38), 0.35, 0.8, dust=0.05), lot.pipe([(0.66, -1.0, FENCE + 0.09), (0.66, 0.80, FENCE + 0.09)], 0.027, 12))
    pale = lot.plain((0.47, 0.46, 0.42), 0.75, dust=0.10); a, b = np.array([1.5, 0, -4.1]), np.array([3.1, 0, -0.4]); way = (b - a) / np.linalg.norm(b - a)
    for q in np.arange(0, np.linalg.norm(b - a), 0.152): box(pale, a + way * q + (0, 0.55 + r.normal(0, 0.01), 0), (0.147, 2.1, 0.018), lot.turn(np.degrees(np.arctan2(way[2], way[0])) + r.normal(0, 0.5), 0, r.normal(0, 0.3)), 0.002)
    p.write('train_garden')


def crushed(r, sizes, shapes, faces):
    """A heap's loose pieces: for each size one of a few hulls of points thrown on an egg, flat on every side as broken stone and bark are."""
    kinds = []
    for _ in range(shapes):
        q = r.normal(size=(faces, 3)); q /= np.linalg.norm(q, axis=1, keepdims=True); h = ConvexHull(q); t = h.simplices; f = np.cross(q[t[:, 1]] - q[t[:, 0]], q[t[:, 2]] - q[t[:, 0]]); t = np.where(((f * h.equations[:, :3]).sum(1) < 0)[:, None], t[:, ::-1], t); kinds.append(q[t])
    which = r.integers(0, shapes, len(sizes)); turn = Rotation.from_euler('yxz', np.stack([r.uniform(0, 2 * np.pi, len(sizes)), r.normal(0, 0.28, len(sizes)), r.normal(0, 0.28, len(sizes))], 1)).as_matrix(); return [(np.einsum('nij,nkj->nki', turn[which == k], np.tile(kinds[k].reshape(-1, 3), ((which == k).sum(), 1, 1)) * sizes[which == k][:, None] / 2), which == k) for k in range(shapes)]


def strewn(p, r, at, sizes, tones, shapes=9, faces=10):
    tone = r.choice(len(tones), len(at), p=[t[0] for t in tones]); paint = [lot.plain(t[1], t[2], dust=0.06, seed=i + 1) for i, t in enumerate(tones)]
    for v, mine in crushed(r, sizes, shapes, faces):
        v = v + at[mine][:, None]
        for i, m in enumerate(paint): q = v[tone[mine] == i].reshape(-1, 3); q = q if len(q) else None; q is None or p.add(m, (q, np.repeat((lambda n: n / (np.linalg.norm(n, axis=1, keepdims=True) + 1e-12))(np.cross(q[1::3] - q[::3], q[2::3] - q[::3])), 3, 0), np.arange(len(q)).reshape(-1, 3)), 0.02)


def ground():
    x0, z0, d = -6.0, -4.3, 0.012; x, z = np.meshgrid(np.arange(x0, 3.2, d), np.arange(z0, 1.4, d)); line = track(np.linspace(-3.6, 2.4, 300))[0]; near = np.min([np.hypot(x - q[0], z - q[2]) for q in line], 0); r = np.random.default_rng(6)
    lump = lambda size, seed: (lambda a: a / a.std())(cv2.GaussianBlur(np.random.default_rng(seed).normal(size=x.shape).astype(F), (0, 0), size / d)); away = smooth(0.055, 0.22, near); left = smooth(-0.10, -0.75, x); back = smooth(-0.9, -1.4, z)
    h = -0.022 + away * (0.022 + left * (0.075 + 0.05 * back) + 0.085 * smooth(0.02, 0.25, x) * smooth(-0.72, -1.0, z) + 0.010 * lump(0.10, 1) * (1 + 1.5 * left)) + (0.0018 + 0.003 * away) * lump(0.018, 2) - 0.25 * smooth(-1.9, -3.2, z); g = np.stack([x, h, z], -1)
    p = lot.Parts(); p.add({'name': 'bark_mulch'}, lot.sheet(g, np.stack([x, z], -1) / 0.36, flip=True)); tell = lambda a, u, v: a[np.clip((v - z0) / d, 0, len(z) - 1).astype(int), np.clip((u - x0) / d, 0, x.shape[1] - 1).astype(int)]
    u, v = r.uniform(-0.75, 0.50, 30000), r.uniform(-1.15, 0.35, 30000); n, u_ = tell(near, u, v), r.random(30000); k = ((n < 0.14) | ((u > 0) & (u < 0.34) & (v > -0.85) & (v < -0.16))) & (u_ < 0.95); u, v = u[k], v[k]; size = np.exp(r.normal(np.log(0.0062), 0.32, len(u)))[:, None] * r.uniform(0.6, 1.25, (len(u), 3)) * (1, 0.75, 1)
    strewn(p, r, np.stack([u, tell(h, u, v) + 0.0006 - 0.0085 * (tell(near, u, v) < 0.05), v], 1), size, ((0.66, (0.008, 0.010, 0.014), 0.42), (0.26, (0.015, 0.017, 0.022), 0.52), (0.08, (0.026, 0.019, 0.015), 0.6)))
    u, v = r.uniform(0.04, 1.3, 42000), r.uniform(-0.40, 1.0, 42000); k = (tell(near, u, v) > 0.06) & ((v > -0.20) | (u > 0.4)); u, v = u[k], v[k]; size = np.stack([np.exp(r.normal(np.log(0.019), 0.40, len(u))), r.uniform(0.0016, 0.0038, len(u)), np.exp(r.normal(np.log(0.0062), 0.35, len(u)))], 1)
    strewn(p, r, np.stack([u, tell(h, u, v) + 0.0012, v], 1), size, ((0.70, (0.0085, 0.0065, 0.0058), 0.46), (0.21, (0.024, 0.014, 0.010), 0.6), (0.07, (0.060, 0.032, 0.020), 0.7), (0.02, (0.20, 0.10, 0.045), 0.7)), 7, 8); p.write('train_ground')
    at = lambda a, u, v: float(tell(a, np.array(u), np.array(v))); rows = []
    def stand(kind, u, v, size, sunk=0.0, turn=None, y=None): t = r.uniform(0, np.pi) if turn is None else turn; rows.append((u, (at(h, u, v) if y is None else y) - sunk, v, size, 0, np.sin(t), 0, np.cos(t), kind))
    for u in np.arange(-2.3, 1.5, 0.052):
        for v in np.arange(-1.9, 1.0, 0.052):
            a, b = u + r.uniform(-0.03, 0.03), v + r.uniform(-0.03, 0.03); q = np.linalg.solve([[0.242, 0.875], [-0.970, 0.485]], (a - 0.279, b + 0.520)); n = at(near, a, b)
            if n < ((0.100 if b > -0.85 else 0.075) if a < track(min(b + 0.393, 0.0))[0][0] else 0.064) or (abs(q[0]) < 0.175 and abs(q[1]) < 0.108): continue
            hill, along = a < -0.06, np.clip(((a + 0.155) * -0.74 + (b + 0.67) * 0.67) / 0.20, 0, 1); stone = np.hypot(a + 0.155 + 0.148 * along, b + 0.67 - 0.134 * along) < 0.050; gravel = 0.10 < a < 0.34 and -0.62 < b < -0.16; mulch = a > 0.04 and b > -0.18
            if stone or (not hill and (gravel or mulch) and r.random() > (0.06 if b > -0.3 else 0.10)) or (not hill and b > -0.45 and a < 0.16 and r.random() > 0.5): continue
            stand(0, a, b, r.uniform(0.80, 1.15), 0.004)
    for u, v, size in ((-1.02, -1.36, 1.05), (-1.38, -1.30, 1.0), (-0.80, -1.50, 0.80), (-1.9, -1.45, 1.05), (-0.52, -0.50, 0.30), (-0.38, -0.60, 0.20), (1.05, -0.75, 0.85), (1.3, -1.2, 0.95)): stand(1, u, v, size)
    for u, v, size in ((0.10, -0.84, 0.30), (0.17, -0.78, 0.34), (0.27, -0.83, 0.33), (0.34, -0.93, 0.36), (0.07, -1.02, 0.34), (0.62, -0.20, 0.3), (0.75, -0.35, 0.36), (0.9, -0.15, 0.34), (0.75, 0.05, 0.3)): stand(2, u, v, size)
    stand(3, 0.21, -0.98, 0.26, 0.01, 0.3); stand(3, -0.54, -0.02, 0.215, 0.05, 1.1); stand(6, -0.714, -0.582, 1.0, 0.01, 0.6)
    for u, v, size, t in ((-3.5, -8.6, 0.85, 0.5), (-10.5, -12, 0.95, 1.9), (-0.5, -17, 1.0, 1.6), (-5.5, -18, 1.0, 2.4), (15.0, -15.0, 1.0, 0.2), (-15, -23, 1.1, 2.9), (-4, -28, 1.1, 0.9), (-24, -17, 1.1, 2.0), (22, -26, 1.1, 1.2)): stand(4, u, v, size, y=-1.3, turn=t)
    for u, v, size, t in ((0.268, -0.20, 1.0, 0.0), (-0.42, -2.45, 1.5, 1.0), (1.75, -2.5, 1.6, 2.0)): stand(5, u, v, size, 0.01, t)
    np.array(rows, '<f4').tofile(f'{lot.OUT}/garden.bin'); print('plants', np.bincount([int(q[-1]) for q in rows]))


def written(p, name, lead=0.0):
    for part in p.of.values(): part[:] = [((np.asarray(v) + (0, -RAIL, lead)) * SMALL, *rest) for v, *rest in part]
    p.write(name)


if __name__ == '__main__':
    lot.OUT = sys.argv[1]
    for name in sys.argv[2:] or ('engine', 'coach', 'garden', 'ground'): globals()[name]()
