import sys
import cv2
import numpy as np
from scipy.interpolate import PchipInterpolator
from scipy.optimize import least_squares
import lot
from lot import Parts, lumps, painted, pipe, quad, relief, sheet
from sculpt import Block, seen

LENS = (115, 0.5)
at = lambda x, y, far: seen(np.eye(3), *LENS, x / 2, y / 2, far)


def curve(points, n):
    p = np.array(points, float); c = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(p[:, :2], axis=0), axis=1))]); return PchipInterpolator(c, p)(np.linspace(0, c[-1], n))


def horizon(points):
    d = np.array([at(*p, 1.0) for p in points]); u = np.linalg.svd(d)[2][-1]; u *= np.sign(u[1]); return np.degrees(np.arcsin(-u[2])), np.degrees(np.arctan2(-u[0], u[1]))


def both(shape): v, n, t = shape[:3]; k = len(v); return (np.concatenate([v, v - 0.001 * n]), np.concatenate([n, -n]), np.concatenate([t, t[:, ::-1] + k]), *([np.concatenate([shape[3]] * 2)] if len(shape) > 3 else []))


def towards(shape):
    v, n, t = shape[:3]; return shape if (n * -v).sum() > 0 else (v, -n, t[:, ::-1], *shape[3:])


def rounded(size, r, d, dent=None):
    h = np.array(size) / 2; b = Block(-h - 3 * d, h + 3 * d, d); q = [np.abs(a) - (k - r) for a, k in zip((b.x, b.y, b.z), h)]
    f = r - np.sqrt(sum(np.maximum(a, 0) ** 2 for a in q)) - np.minimum(np.maximum(np.maximum(*q[:2]), q[2]), 0); f = np.minimum(f, dent(b)) if dent else f
    for k in range(3): i = [slice(None)] * 3; i[k] = [0, -1]; f[tuple(i)] = -1
    from laden import nets
    return nets(f.astype(np.float32), b.low, d)


def stand(x, y, far, roll=0.0, yaw=0.0):
    o = at(x, y, far); f = -o / np.linalg.norm(o); up = np.array([np.sin(np.radians(roll)), np.cos(np.radians(roll)), 0]); r = np.cross(up, f); r /= np.linalg.norm(r); m = np.stack([r, np.cross(f, r), f], 1); return m @ lot.turn(yaw), o


def put(shape, m, o): v, n, t = shape[:3]; return (v @ m.T + o, n @ m.T, t, *shape[3:])


LEVEL = [(300, 1400), (1200, 1580), (3240, 1860), (3810, 1875)]
RIM = [(1480, 2000), (1560, 1800), (1640, 1650), (1800, 1440), (2000, 1270), (2200, 1175), (2400, 1150), (2600, 1190), (2830, 1360), (3000, 1600), (3100, 1850), (3165, 2160)]
SEAMS = [[(1730, 1430), (2000, 1285), (2190, 1235)], [(1675, 1550), (2000, 1360), (2200, 1310), (2400, 1285), (2630, 1300)], [(1660, 1630), (1950, 1520), (2200, 1460), (2500, 1430), (2700, 1435)], [(1880, 1690), (2200, 1640), (2500, 1618), (2870, 1620)]]


class Helmet:
    def __init__(s):
        def miss(p):
            c, r = p[:3], p[3:]; d = np.array([at(*q, 1.0) for q in RIM]) / r; o = c / r; return ((d @ o) ** 2 - (d * d).sum(1) * (o @ o - 1)) / (d * d).sum(1)
        s.c, s.r = (q := least_squares(lambda p: np.concatenate([miss(p), 0.3 * (p[3:] - (0.132, 0.140, 0.155)) / 0.14, [0.2 * (p[2] + 0.30)]]), (0.09, -0.14, -0.30, 0.132, 0.14, 0.155)).x)[:3], q[3:]
        def spread(a): w = s.axis(a); return np.concatenate([(k := np.array([w @ s.hit(*q)[1] for q in line])) - k.mean() for line in SEAMS])
        s.up = s.axis(least_squares(spread, (0.0, 0.5)).x); s.levels = [float(np.mean([s.up @ s.hit(*q)[1] for q in line])) for line in SEAMS]

    def axis(s, a): w = np.array([np.sin(a[0]), np.cos(a[0]) * np.cos(a[1]), np.cos(a[0]) * np.sin(a[1])]); return w

    def hit(s, x, y, off=0.0):
        d, o = at(x, y, 1.0) / s.r, -s.c / s.r; a, b, c = d @ d, d @ o, o @ o - 1; h = b * b - a * c; k = (-b - np.sqrt(max(h, 0))) / a; q = o + k * d; q /= np.linalg.norm(q); n = q / s.r; return s.c + q * s.r + off * n / np.linalg.norm(n), q

    def sides(s): e = np.cross(s.up, (0, 0, 1)); e /= np.linalg.norm(e); return e, np.cross(e, s.up)

    def turned(s, x, y): e, f = s.sides(); q = s.hit(x, y)[1]; return np.array([np.arctan2(q @ f, q @ e) / 2 / np.pi % 1, (1 - q @ s.up) / 2])

    def shell(s):
        e, f = s.sides(); v, u = np.linspace(-1, 1, 260), np.linspace(0, 1, 400)
        a, h = np.meshgrid(2 * np.pi * u, np.sin(v * np.pi / 2)); r = np.sqrt(1 - h * h); q = (r * np.cos(a))[..., None] * e + (r * np.sin(a))[..., None] * f + h[..., None] * s.up
        n = q / s.r; n /= np.linalg.norm(n, axis=-1, keepdims=True); g = q * s.r + s.c; p, _, t, uv = sheet(g, np.stack([a / 2 / np.pi, (1 - h) / 2], -1)); n = n.reshape(-1, 3); k = np.einsum('ij,ij->i', np.cross(p[t[:, 1]] - p[t[:, 0]], p[t[:, 2]] - p[t[:, 0]]), n[t[:, 0]]).sum()
        return p, n, t if k > 0 else t[:, ::-1], uv


MARKS = [([(2510, 1876), (2544, 1910), (2580, 1928), (2608, 1936)], 5, 0.75), ([(2616, 1874), (2614, 1900)], 7, 0.45), ([(2654, 1872), (2652, 1908)], 7, 0.35), ([(2460, 1534), (2490, 1510), (2516, 1496)], 4, 0.45), ([(2280, 1614), (2292, 1580), (2300, 1560)], 3, 0.25), ([(2002, 1344), (2024, 1340)], 9, 0.5), ([(1938, 1638), (1920, 1660)], 5, 0.2), ([(2630, 2010), (2672, 2006)], 9, 0.45), ([(2780, 1764), (2822, 1762)], 9, 0.5), ([(2496, 2124), (2512, 2128)], 16, 0.85), ([(2866, 1628), (2872, 1634)], 12, 0.7), ([(2492, 1606), (2504, 1606)], 8, 0.5), ([(2430, 1864), (2470, 1868), (2492, 1856)], 9, 0.35), ([(2176, 1254), (2192, 1246)], 8, 0.35), ([(2158, 1438), (2162, 1440)], 9, 0.5), ([(2590, 1532), (2596, 1534)], 9, 0.5), ([(2510, 1364), (2530, 1368)], 11, 0.2), ([(2050, 1602), (2062, 1606)], 12, 0.25), ([(2260, 1508), (2290, 1502)], 6, 0.25), ([(1790, 1896), (1786, 1940), (1782, 1990)], 4, 0.35), ([(1606, 1952), (1680, 2070), (1722, 2170)], 4, 0.5), ([(1600, 1900), (2000, 1888), (2300, 1872)], 2.5, 0.3), ([(1790, 1640), (1860, 1602), (1920, 1574)], 2.5, 0.25), ([(1700, 1780), (1900, 1690), (2180, 1656)], 2.5, 0.25)]


def shell_paint(helmet, n=4096):
    levels = helmet.levels; v = 1 - 2 * (np.arange(n) + 0.5) / n; step = np.mean(np.diff(levels)); more = sorted(set(levels) | {levels[0] - step * k for k in range(1, 4)} | {levels[-1] + step * k for k in range(1, 9)}); wander = 0.0035 * lumps(n, 3, (5, 1), (19, 0.4))
    far = np.min([np.abs(v[:, None] - m + wander) for m in more], 0); lap = np.min([np.where((k := v[:, None] - m + wander) > 0, k, 9) for m in more], 0); line = np.exp(-(far / 0.0019) ** 2) * np.clip(0.62 + 0.30 * lumps(n, 4, (24, 1), (160, 0.5)), 0.2, 1); tone = np.zeros((n, 1), np.float32); r = np.random.default_rng(5)
    for m in more: tone[v < m] = r.normal(0, 0.02)
    dirt = lumps(n, 6, (6, 1), (21, 0.8), (90, 0.4), (400, 0.15)); mark = np.zeros((n, n), np.uint8); told = np.zeros((n, n), np.uint8); own = lambda q: (helmet.turned(*q) * n * 8).astype(int).tolist()
    for _ in range(90):
        x, y, a, l = r.uniform(0, n), r.uniform(0, n), r.normal(0.6, 0.9), 10 ** r.uniform(0.7, 1.6); c, s = np.cos(a), np.sin(a); cv2.line(mark, (int(x * 8), int(y * 8)), (int((x + l * c) * 8), int((y + l * s) * 8)), int(r.uniform(15, 80)), int(r.integers(1, 3)), cv2.LINE_AA, 3)
    for path, wide, dark in MARKS:
        for p, q in zip(path[:-1], path[1:]): cv2.line(told, own(p), own(q), int(255 * dark), max(1, round(wide * 0.6)), cv2.LINE_AA, 3)
    mark = np.maximum(cv2.GaussianBlur(mark, (0, 0), 0.9), cv2.GaussianBlur(told, (0, 0), 1.1)).astype(np.float32) / 255; spot = np.clip(lumps(n, 8, (330, 1)) - 3.3, 0, 0.5); smudge = np.clip(lumps(n, 10, (40, 1), (120, 0.6)) - 1.5, 0, 1)
    c = np.float32((0.60, 0.605, 0.60)) * np.exp(tone + 0.025 * dirt)[..., None] * (1 - 0.62 * line - 0.8 * mark - 0.7 * spot - 0.10 * smudge)[..., None] * (1 - 0.05 * np.exp(-lap / 0.012))[..., None]; h = 0.5 * np.exp(-np.clip(lap, 0, 1) / 0.004) - 0.8 * line - 0.2 * mark + 0.02 * lumps(n, 9, (60, 1), (300, 0.5))
    return painted(np.clip(c, 0.01, 1).astype(np.float32), np.clip(0.15 + 0.02 * dirt + 0.25 * mark + 0.25 * line + 0.12 * smudge, 0.08, 0.9), relief(h.astype(np.float32), 1.0))


def worn(c=(0.013, 0.013, 0.014), rough=0.48, chips=0.10, seed=2):
    n = 1024; chip = np.clip(lumps(n, seed, (40, 1), (130, 1), (330, 0.6)) - 2.5, 0, 1) * chips * 8; dust = np.clip(0.5 + 0.5 * lumps(n, seed + 1, (6, 1), (60, 0.6), (300, 0.8)), 0, 2)
    return painted((np.float32(c) * (1 + 0.5 * dust[..., None]) + np.float32((0.20, 0.19, 0.17)) * np.clip(chip, 0, 1)[..., None]).astype(np.float32), rough + 0.10 * dust, relief((0.3 * lumps(n, seed + 2, (200, 1), (500, 0.5)) - chip).astype(np.float32), 0.35))


def webbing(light, ribs, n=1024):
    u = np.arange(n) / n; rib = np.abs(np.sin(np.pi * ribs * u))[None] ** 0.7 * np.ones((n, 1)); weave = (0.5 + 0.5 * np.sin(2 * np.pi * 34 * u))[:, None]; fray = np.exp(0.08 * lumps(n, 61, (30, 1), (300, 1)))
    return painted((np.float32((1, 0.96, 1.0)) * (light * (0.10 + 0.90 * rib * (0.72 + 0.28 * weave)) * fray)[..., None]).astype(np.float32), 0.85 + 0 * rib, relief((4 * rib + 1.0 * weave * rib).astype(np.float32), 1.2))


def wrapped(n=1024):
    """A rail's skin round (across) and along (down): a soft sheen on one side, with a few creases."""
    a = np.arange(n) / n * 360 - 180; sheen = np.exp(-((a + 22) / 27) ** 2)[None]; crease = np.clip(lumps(n, 72, (7, 1), (23, 0.8)) - 1.5, 0, 1) * np.abs(lumps(n, 73, (40, 1), (90, 0.5))); long = np.repeat(lumps(n, 74, (6, 1), (40, 0.5)).mean(1)[:, None], n, 1); long /= long.std()
    return painted((np.float32((0.30, 0.295, 0.29)) * (0.06 + sheen * (0.9 + 0.12 * long + 0.9 * crease) * np.exp(0.06 * lumps(n, 75, (60, 1), (350, 0.7))))[..., None]).astype(np.float32), 0.42 + 0 * crease, relief((1.5 * crease).astype(np.float32), 0.6))


def tube(points, r, k=48):
    """A round rail, its uv running from its far side round past the eye, and along it."""
    n = len(points); p = np.array([at(*q) for q in points]); w = np.gradient(p, axis=0); w /= np.linalg.norm(w, axis=1, keepdims=True); f = -p / np.linalg.norm(p, axis=1, keepdims=True); f -= (f * w).sum(1, keepdims=True) * w; f /= np.linalg.norm(f, axis=1, keepdims=True); s = np.cross(w, f); s *= np.sign(s[:, 1:2])
    a = np.linspace(-np.pi, np.pi, k + 1); d = np.cos(a)[None, :, None] * f[:, None] + np.sin(a)[None, :, None] * s[:, None]; v, m, t, uv = sheet(p[:, None] + r[:, None, None] * d, np.stack(np.meshgrid(a / 2 / np.pi + 0.5, np.linspace(0, 1, n)), -1)); m = d.reshape(-1, 3)
    return v, m, t if np.einsum('ij,ij->i', np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]]), m[t[:, 0]]).sum() > 0 else t[:, ::-1], uv


def between(a, b, across=((0, 0), (1, 0)), n=80):
    p, q = curve(a, n), curve(b, n); return towards(sheet([[at(*(u * (1 - k) + w * k + [0, 0, out])) for k, out in across] for u, w in zip(p, q)], None))


def strokes(words, x, y, high, slant=0.0, thick=1):
    size = 24; w = cv2.getTextSize(words, cv2.FONT_HERSHEY_SIMPLEX, size / 22, thick)[0][0] + 6; m = np.zeros((size + 14, w), np.uint8); cv2.putText(m, words, (3, size + 4), cv2.FONT_HERSHEY_SIMPLEX, size / 22, 255, thick, cv2.LINE_AA); s = high / size; out = []
    rows = m > 110; first = np.flatnonzero(np.r_[True, (rows[1:] != rows[:-1]).any(1)]); tall = np.diff(np.r_[first, len(rows)])
    for j, k in zip(first, tall):
        row = rows[j]
        e = np.flatnonzero(np.diff(np.concatenate([[0], row.astype(int), [0]]))); out += [[(x + i0 * s, y + (j - size) * s + slant * i0 * s), (x + i1 * s, y + (j - size) * s + slant * i1 * s), (x + i1 * s, y + (j + k - size) * s + slant * i1 * s), (x + i0 * s, y + (j + k - size) * s + slant * i0 * s)] for i0, i1 in e.reshape(-1, 2)]
    return out


def letters(words, x, y, high, far, slant=0.0, thick=1): return patches(strokes(words, x, y, high, slant, thick), far)


def scuffed(points, wide, seed, bare=0.35):
    """A bead of sealant worn through in places."""
    r = np.random.default_rng(seed); n = len(points); rough = np.convolve(r.normal(size=n + 8), np.ones(3) / 3, 'valid')[:n] + 1.6 * np.interp(np.arange(n), np.arange(0, n + 9, 9), r.normal(size=len(np.arange(0, n + 9, 9)))); keep = np.clip(rough / 1.2 + 0.5 - bare, 0, 1.5); return pipe(points, np.maximum(wide * keep, 1e-5), 6)


def patches(corners, far):
    v = np.array([[at(*c, far) for c in q] for q in corners]).reshape(-1, 3); k = 4 * np.arange(len(corners))[:, None, None]; t = (k + np.array([[0, 2, 1], [0, 3, 2]])).reshape(-1, 3); n = -v / np.linalg.norm(v, axis=1, keepdims=True); return v, n, t, np.zeros((len(v), 2))


def line(points, wide, far):
    p = np.array(points, float); out = []
    for a, b in zip(p[:-1], p[1:]): d = (b - a) / np.linalg.norm(b - a); o = np.array([-d[1], d[0]]) * wide / 2; e = d * wide / 3; out.append([a - e - o, b + e - o, b + e + o, a - e + o])
    return patches(out, far)


def cabin():
    p, h = Parts(), Helmet(); black, matt, tape, grey, cloth, tight = worn((0.045, 0.046, 0.046), 0.33, 0.012), worn((0.022, 0.022, 0.022), 0.6, 0.01, 12), wrapped(), worn((0.16, 0.165, 0.17), 0.45, 0.02, 32), webbing(0.90, 19), webbing(0.42, 22); rubber = {'factor': (0.028, 0.028, 0.029), 'roughness': 0.5}; lip = worn((0.085, 0.084, 0.080), 0.35, 0.02, 52); hem = worn((0.80, 0.77, 0.77), 0.8, 0.02, 62); faint = {'factor': (0.075, 0.074, 0.075), 'roughness': 0.7}; hide = worn((0.070, 0.070, 0.074), 0.6, 0.02, 72); seal = worn((0.42, 0.42, 0.39), 0.5, 0.05, 42); steel = {'factor': (0.55, 0.54, 0.52), 'roughness': 0.3, 'metallic': 1}
    print('helmet', h.c.round(3), h.r.round(3), 'seams', np.round(h.levels, 3), 'eye turned', np.round(horizon(LEVEL), 2))
    outer = [(-200, 1030, 1.05), (0, 960, 1.05), (370, 885, 1.05), (640, 895, 1.06), (930, 965, 1.07), (1230, 1120, 1.08), (1480, 1310, 1.10), (1620, 1480, 1.12), (1740, 1680, 1.15), (1800, 1900, 1.2)]; inner = [(-200, 1850, 1.40), (0, 1610, 1.40), (90, 1520, 1.40), (220, 1410, 1.40), (400, 1320, 1.40), (600, 1275, 1.40), (690, 1280, 1.40), (1060, 1340, 1.40), (1200, 1450, 1.40), (1370, 1620, 1.40), (1470, 1820, 1.42), (1530, 2060, 1.45)]
    p.add(black, between(outer, inner, ((0, 0.05), (0.01, 0.0), (0.09, -0.012), (0.10, 0.004), (0.40, 0.0), (0.43, -0.022), (0.50, -0.022), (0.53, 0.0), (0.78, 0.0)), 220), 0.35); p.add(lip, between(outer, inner, ((0.78, 0.0), (0.80, -0.03), (0.97, -0.03), (1.0, 0.0), (1.0, 0.09)), 220), 0.35)
    o, i = curve(outer, 200), curve(inner, 200); r = np.random.default_rng(3)
    for m, (k, far, wide, lo, hi, bare) in enumerate(((0.985, -0.034, 0.0022, 20, 60, 0.5), (0.985, -0.034, 0.0012, 60, 175, 0.55), (0.94, -0.034, 0.0016, 5, 52, 0.6), (0.50, -0.022, 0.0012, 40, 130, 0.25), (0.80, -0.034, 0.0008, 90, 190, 0.4), (0.07, -0.012, 0.0006, 45, 150, 0.6))): q = (o * (1 - k) + i * k)[lo:hi]; p.add(seal, scuffed(np.array([at(*(c + [0, 0, far])) for c in q]), wide, 40 + m, bare), 0.2)
    for k in (18, 40, 62, 84, 106, 124, 142, 158, 172):
        for f in (0.25, 0.66): m, c = stand(*(o[k] * (1 - f) + i[k] * f)[:2], (o[k] * (1 - f) + i[k] * f)[2] - 0.002, 40 * k); p.add(black, put(rounded((0.011, 0.011, 0.004), 0.0018, 0.0006), m, c), 0.1)
    for a, b in (((1375, 1220), (1430, 1270)), ((1475, 1305), (1520, 1355))): p.add(black, pipe([at(*a, 1.05), at(*b, 1.05)], 0.011, 10), 0.2)
    left, right = [(860, 1330, 1.55), (858, 1400, 1.55), (848, 1470, 1.56), (800, 1560, 1.57), (720, 1700, 1.58), (640, 1800, 1.60), (560, 1900, 1.62)], [(1050, 1325, 1.55), (1020, 1400, 1.55), (1000, 1440, 1.56), (930, 1590, 1.57), (850, 1720, 1.58), (740, 1840, 1.60), (650, 1960, 1.62)]
    p.add(black, between(left, right, ((0, 0.05), (0.02, 0.0), (0.18, -0.012), (0.24, 0.006), (0.62, 0.0), (0.66, -0.014), (0.95, -0.010), (1.0, 0.05)), 80), 0.3); l, q = curve(left, 60), curve(right, 60)
    for m, (k, wide, bare) in enumerate(((0.03, 0.0014, 0.2), (0.24, 0.0009, 0.3), (0.66, 0.0017, 0.35), (0.72, 0.0010, 0.6), (1.02, 0.0012, 0.35))): p.add(seal, scuffed(np.array([at(*(a * (1 - k) + b * k + [0, 0, -0.012])) for a, b in zip(l, q)]), wide, 60 + m, bare), 0.2)
    span = lambda q, size: size * np.array([np.linalg.norm(at(x + 2, y, d) - at(x, y, d)) for x, y, d in q]); deep = lambda x: np.interp(x, (480, 1000, 1240, 1500, 2000, 2560, 3120, 3560, 4000), (1.14, 1.12, 1.05, 0.97, 0.85, 0.75, 0.67, 0.60, 0.55)); line_of = lambda q: [(2 * x, 2 * y, deep(2 * x)) for x, y in q]
    rod = curve(line_of([(470, 489), (560, 439), (660, 383), (780, 317), (840, 285), (960, 221), (1080, 159), (1200, 98), (1300, 47), (1400, -3), (1560, -80)]), 80); p.add(rubber, pipe([at(*q) for q in rod], span(rod, np.interp(rod[:, 0], (1100, 1700, 2600), (10, 13, 17))), 20), 0.2); p.add(lip, pipe([at(x, y - 6, d - 0.002) for x, y, d in rod], span(rod, np.interp(rod[:, 0], (1100, 1700, 2600), (9, 12, 16))), 20), 0.2)
    high = line_of([(440, 540), (560, 476), (660, 424), (840, 333), (960, 273), (1080, 215), (1200, 156), (1300, 106), (1420, 50), (1500, 12), (1640, -54), (1900, -176)]); low = line_of([(440, 610), (520, 592), (600, 564), (660, 539), (780, 488), (840, 458), (960, 411), (1080, 358), (1200, 306), (1300, 263), (1420, 214), (1500, 181), (1700, 95), (1890, 5), (2050, -70)])
    rail = np.array([(x, y + 2 * k, d - 0.008) for (x, y, d), k in zip(curve(high, 60), np.interp(curve(high, 60)[:, 0], (1100, 1700, 2160, 3000), (9, 15, 18, 26)))]); p.add(tape, tube(rail, span(rail, np.interp(rail[:, 0], (1100, 1700, 2160, 3000), (8, 13, 15.5, 23)))))
    p.add(matt, between(high, low, ((0, 0.06), (0.03, 0.02), (0.55, 0.012), (0.58, 0.0), (0.80, 0.0), (0.82, 0.010), (0.97, 0.010), (1.0, 0.02), (1.0, 0.07)), 90), 0.3); e = curve(low, 90)
    p.add(seal, scuffed(np.array([at(*(a + [0, -3, 0.008])) for a in curve(low, 400)[10:]]), 0.00065, 80, -0.1), 0.2); p.add(lip, pipe([at(*(a + [0, -43, -0.004])) for a in curve(low, 120)[6:]], 0.0016, 10), 0.2)
    for words, x, y, far, high in (('TELIP SHADE 4', 1262, 1008, 0.965, 25), ('S 40 ZT-94-Q', 1900, 716, 0.815, 30)): p.add(faint, letters(words, x, y, high, far, -0.43))
    for a, b, c, d, far in (((2620, 292), (2872, 215), (2872, 312), (2668, 396), 0.630), ((2690, 468), (2882, 396), (2926, 502), (2744, 578), 0.690), ((1662, 902), (1828, 862), (1846, 962), (1716, 1008), 0.895), ((1450, 806), (1572, 748), (1606, 772), (1480, 856), 0.925)):
        q = np.array([[at(*((np.array(a) * (1 - u) + np.array(b) * u) * (1 - v) + (np.array(d) * (1 - u) + np.array(c) * u) * v), far - 0.012 * np.sin(np.pi * v) - 0.004 * np.sin(np.pi * u)) for u in np.linspace(0, 1, 14)] for v in np.linspace(0, 1, 14)]); g = np.stack(np.meshgrid(np.linspace(0, 1, 14), np.linspace(0, 1, 14)), -1); s = towards(sheet(q, g)); p.add(cloth if far == 0.630 else tight, both(s)); wide = 0.0009 if far == 0.630 else 0.0006; p.add(hem, pipe(q[-1] * 0.999, wide, 8)); p.add(hem, pipe(q[:, 0] * 0.999, wide * 0.8, 8))
        deep = np.array([q[-1] * (1 + 0.035 * np.sin(k)) + (q[-2] - q[-1]) * 0.9 * (1 - np.cos(k)) for k in np.linspace(0, np.pi, 12)]); p.add(cloth if far == 0.630 else tight, both(towards(sheet(deep, np.stack(np.meshgrid(np.linspace(0, 1, 14), np.linspace(0, 0.3, 12)), -1)))))
    p.add(shell_paint(h), h.shell()); top, foot = curve([(2190, 1184), (2200, 1168), (2225, 1158), (2300, 1149), (2400, 1146), (2490, 1160), (2550, 1184), (2590, 1220)], 110), curve([(2215, 1262), (2228, 1284), (2262, 1293), (2340, 1290), (2420, 1288), (2500, 1293), (2590, 1302), (2630, 1302)], 110)
    fuzz = 0.00018 * np.random.default_rng(6).normal(size=(60, 110)); p.add({'factor': (0.007, 0.007, 0.008), 'roughness': 0.95}, towards(sheet([[h.hit(*(a * (1 - v) + b * v), 0.0035 * min(1, 9 * v * (1 - v), 14 * u * (1 - u)) + 0.0003 + fuzz[j, i] * min(1, 9 * v * (1 - v)))[0] for i, (u, a, b) in enumerate(zip(np.linspace(0, 1, 110), top, foot))] for j, v in enumerate(np.linspace(0, 1, 60))])), 0.05)
    trim = curve([(1648, 1640), (1612, 1740), (1598, 1840), (1588, 1920), (1520, 2030), (1484, 2110), (1470, 2230)], 40); p.add(rubber, pipe([h.hit(*c, 0.001)[0] for c in trim], 0.0006, 10))
    for a, b, wide in (((1588, 1612), (1722, 1412), 0.0085), ((2836, 1364), (2978, 1566), 0.0026)): c = curve([a, ((a[0] + b[0]) / 2 - 12, (a[1] + b[1]) / 2 - 8), b], 24); u = np.linspace(0, 1, 24); p.add(rubber, pipe([h.hit(*k, 0.004)[0] for k in c], wide * np.clip(np.sqrt(np.clip(1 - np.abs(2 * u - 1) ** 7, 0, 1)), 0.05, 1), 18))
    p.add(rubber, egg(3186, 2074, 0.152, 52, 128, 30, -16)); p.add(rubber, egg(3222, 2170, 0.150, 50, 130, 30, -8))
    edge = curve([(-300, 1760, 1.22), (0, 1772, 1.22), (160, 1802, 1.22), (340, 1862, 1.20), (450, 1872, 1.20), (640, 1842, 1.20), (760, 1856, 1.20), (960, 1944, 1.18), (1110, 1992, 1.16), (1330, 2040, 1.12), (1600, 2100, 1.1)], 120); rim = edge + [0, 175, -0.24]
    p.add(matt, between(edge, rim, ((0, 0.2), (0, 0.0), (0.25, 0.0), (0.5, -0.02), (0.75, -0.01), (0.96, 0.0), (1, 0.012)), 120), 0.4); p.add(matt, between(rim + [0, 0, 0.012], rim + [0, 420, 0.06], ((0, 0), (0.02, 0.02), (1, 0.02)), 120), 0.4)
    for a, b, wide in (((165, 1806), (300, 1862), 0.0055), ((225, 1812), (395, 1876), 0.0050), ((330, 1850), (440, 1880), 0.0060)): p.add(grey, pipe([at(*a, 1.16), at(*b, 1.12)], wide, 14), 0.1)
    p.add(black, pipe([at(*q) for q in curve([(-80, 1790, 1.05), (40, 1776, 1.05), (120, 1800, 1.05), (140, 1850, 1.05), (90, 1882, 1.05), (-80, 1890, 1.05)], 40)], 0.008, 14), 0.2); r = np.random.default_rng(8)
    for x in range(130, 480, 14): p.add((matt, rubber, grey)[int(r.choice(3, p=(0.5, 0.42, 0.08)))], egg(x, 1795 + 0.19 * (x - 130) + r.uniform(-6, 16), 1.14, r.uniform(8, 26), r.uniform(7, 17), 12, r.uniform(-40, 20)))
    m, c = stand(546, 1720, 1.10, -6, 20); wide = np.linalg.norm(at(650, 1716, 1.1) - at(445, 1716, 1.1)); p.add(rubber, put(rounded((wide * 0.96, wide * 0.92, 0.036), 0.010, 0.0012), m, c)); p.add(matt, put(rounded((wide * 0.72, wide * 0.60, 0.004), 0.004, 0.0009), m, c + m @ (0.004, -0.002, 0.018)), 0.1); p.add(matt, pipe([at(540, 1800, 1.10), at(540, 1880, 1.12)], 0.013, 12), 0.1); p.add(rubber, pipe([at(465, 1836, 1.08), at(615, 1826, 1.08)], 0.008, 12))
    m, c = stand(822, 1904, 1.07, -3, 8); wide = np.linalg.norm(at(965, 1900, 1.07) - at(690, 1900, 1.07)); p.add(grey, put(rounded((wide, 0.046, 0.10), 0.009, 0.0014), m, c), 0.2); p.add(rubber, put(rounded((wide * 0.34, 0.038, 0.004), 0.004, 0.001), m, c + m @ (wide * 0.31, 0, 0.051)))
    p.add(rubber, pipe([at(*q) for q in curve([(960, 1908, 1.06), (1010, 1918, 1.05), (1050, 1950, 1.03), (1078, 1990, 1.0), (1100, 1960, 0.98), (1150, 1955, 0.96)], 30)], 0.0022, 8)); p.add(rubber, pipe([at(*q) for q in curve([(975, 1900, 1.06), (1040, 1935, 1.04), (1110, 1945, 0.97)], 20)], 0.0018, 8))
    m, c = stand(765, 1385, 1.34, 14, -28); p.add(matt, put(rounded((0.115, 0.165, 0.12), 0.006, 0.0018), m, c), 0.2); m, c = stand(640, 1400, 1.30, 14, -40); p.add(rubber, put(rounded((0.030, 0.125, 0.075), 0.014, 0.0015), m, c)); p.add({'factor': (0.05, 0.052, 0.048), 'roughness': 0.08}, put(rounded((0.045, 0.10, 0.055), 0.022, 0.0012), m, c + m @ (-0.022, 0, 0))); p.add(steel, pipe([at(600, 1445, 1.29), at(690, 1482, 1.29)], 0.0016, 8))
    p.add(rubber, put(rounded((0.170, 0.30, 0.020), 0.010, 0.0016), *stand(1303, 1990, 0.90, 9))); dark = [(3745, 1080), (3860, 1050), (3860, 1600), (3860, 2230), (3530, 2230)]
    p.add(hide, towards(sheet([[at(q[0] + k * (4100 - q[0]), q[1], 0.36 + 0.012 * max(0, 1 - 12 * k) ** 2 - 0.02 * k) for k in (0, 0.02, 0.04, 0.06, 0.09, 0.3, 1)] for q in curve([(3800, 1058), (3762, 1068), (3738, 1100), (3708, 1260), (3690, 1400), (3652, 1620), (3612, 1830), (3570, 2230)], 60)])), 0.12); p.add(matt, towards(sheet([[at(*q, 0.36), at(q[0] + 10, q[1], 0.40)] for q in curve([(3745, 1070), (3690, 1400), (3620, 1800), (3535, 2230)], 30)])), 0.2); p.add(grey, between([(3800, -60, 0.42), (3806, 300, 0.42), (3814, 560, 0.42), (3828, 800, 0.42), (3834, 1046, 0.42)], [(3960, -60, 0.42), (3960, 300, 0.42), (3960, 560, 0.42), (3960, 800, 0.42), (3960, 1046, 0.42)], ((0, 0.02), (0, 0), (1, 0)), 40), 0.2)
    for y in (236, 888): m, c = stand(3826, y, 0.417); p.add(steel, put(rounded((0.0045, 0.0045, 0.003), 0.0012, 0.0003), m, c))
    p.add(seal, scuffed(np.array([at(*q, 0.358) for q in curve([(3738, 1100), (3708, 1260), (3690, 1400), (3652, 1620), (3612, 1830), (3570, 2230)], 200)[90:]]), 0.00035, 90, -0.3), 0.2)
    toy(p); m, c = stand(1318, 1640, 0.86, 6, 24)
    links = curve([(1342, 1296, 0.95), (1354, 1345, 0.92), (1348, 1395, 0.89), (1338, 1435, 0.87), (1332, 1466, 0.865)], 9)
    for k, q in enumerate(links): m_, c_ = stand(*q, 0, 90 * (k % 2)); a = np.linspace(0, 2 * np.pi, 19); p.add(steel, pipe(np.stack([0.0042 * np.cos(a), 0.0085 * np.sin(a), 0 * a], 1) @ m_.T + c_, 0.0011, 8))
    dark = {'factor': (0.004, 0.004, 0.004), 'roughness': 1}
    for a, b, c in (((0.42, -0.6, -0.10), (0.42, 0.5, -0.10), (0.42, -0.6, 0.45)), ((-0.16, -0.6, 0.45), (-0.16, 0.8, 0.45), (0.42, -0.6, 0.45)), ((-0.02, 0.5, -0.20), (0.42, 0.5, -0.20), (-0.10, 0.5, 0.45)), ((-0.6, -0.62, -0.05), (0.42, -0.62, -0.05), (-0.6, -0.62, 0.45))): a, b, c = map(np.array, (a, b, c)); p.add(dark, both(sheet([[a, b], [c, b + c - a]])))
    p.write('cockpit')


def plush(rows, far, deep, paint, nap=0.35, seed=0, n=1024):
    """A stuffed body: `rows` gives its left and right edge down the picture, `paint(x, y)` its colour there."""
    k = np.linalg.norm(at(rows[0][1] + 10, rows[0][0], far) - at(rows[0][1], rows[0][0], far)) / 10; y, l, q = curve([(r[0], r[1], r[2]) for r in rows], 90).T; shut = np.sqrt(np.clip(1 - np.abs(np.linspace(-1, 1, 90)) ** 9, 0, 1)); mid, half = (l + q) / 2, (q - l) / 2 * shut; r = np.random.default_rng(seed); a = np.linspace(0, 2 * np.pi, 121)
    wool = nap * r.normal(size=(90, 120)); wool = np.c_[wool, wool[:, :1]]; g = np.array([[at(mid[j] + (half[j] + wool[j, i]) * np.cos(b), y[j], far - deep * k * (half[j] + wool[j, i]) * np.sin(b)) for i, b in enumerate(a)] for j in range(90)]); v, _, t, uv = sheet(g, np.stack(np.meshgrid(a / 2 / np.pi, np.linspace(0, 1, 90)), -1)); nn = sheet(np.array([[at(mid[j] + half[j] * np.cos(b), y[j], far - deep * k * half[j] * np.sin(b)) for b in a] for j in range(90)]))[1]
    if (nn * (v - v.mean(0))).sum() < 0: nn, t = -nn, t[:, ::-1]
    row = np.linspace(0, 1, n); u = 2 * np.pi * row; X = np.interp(row, np.linspace(0, 1, 90), mid)[:, None] + np.interp(row, np.linspace(0, 1, 90), half)[:, None] * np.cos(u)[None]; Y = np.interp(row, np.linspace(0, 1, 90), y)[:, None] * np.ones((1, n)); fur = lumps(n, 90 + seed, (90, 1), (260, 0.9), (500, 0.6))
    return painted((paint(X, Y) * np.exp(0.10 * fur)[..., None]).astype(np.float32), 0.92 + 0 * fur, relief(fur.astype(np.float32), 0.35)), (v, nn, t, uv)


def egg(x, y, far, wide, high, deep, roll=0.0):
    k = np.linalg.norm(at(x + 10, y, far) - at(x, y, far)) / 10; m, o = stand(x, y, far, roll); a, h = np.meshgrid(np.linspace(0, 2 * np.pi, 33), np.linspace(0, np.pi, 17)); d = np.stack([np.cos(a) * np.sin(h), np.cos(h), np.sin(a) * np.sin(h)], -1); v, n, t = sheet(d * np.array([wide, high, deep]) * k); n = v / (np.array([wide, high, deep]) * k) ** 2; n /= np.linalg.norm(n, axis=1, keepdims=True); f = np.einsum('ij,ij->i', np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]]), n[t].mean(1)).sum(); return put((v, n, t if f > 0 else t[:, ::-1]), m, o)


def toy(p):
    white, coal, beak, foot = (np.float32(c) for c in ((0.62, 0.61, 0.61), (0.014, 0.014, 0.015), (0.50, 0.17, 0.09), (0.62, 0.36, 0.06)))
    edge = lambda y: np.interp(y, [1534, 1620, 1690, 1730, 1764, 1780, 1788, 1794], [1251, 1240, 1235, 1242, 1264, 1288, 1304, 1700]); cap = lambda x: np.interp(x, [1240, 1280, 1304, 1330, 1342, 1350], [1446, 1448, 1454, 1470, 1496, 1540]); two = lambda some: np.where(some[..., None], white, coal)
    p.add(*plush([(1526, 1262, 1342), (1544, 1244, 1349), (1584, 1228, 1360), (1640, 1215, 1374), (1690, 1215, 1396), (1720, 1222, 1412), (1750, 1230, 1418), (1778, 1246, 1415), (1800, 1276, 1404), (1818, 1310, 1384)], 0.86, 0.85, lambda x, y: two((x < edge(y)) | (y > 1792))))
    p.add(*plush([(1440, 1272, 1318), (1448, 1256, 1334), (1466, 1244, 1344), (1490, 1243, 1348), (1514, 1250, 1347), (1530, 1258, 1342), (1538, 1270, 1326)], 0.85, 0.9, lambda x, y: two(y > cap(x)), 0.25, 1))
    p.add({'factor': beak.tolist(), 'roughness': 0.9}, egg(1228, 1466, 0.855, 26, 24, 16, 8)); p.add({'factor': (0.004, 0.004, 0.005), 'roughness': 0.12}, egg(1271, 1465, 0.812, 9, 9, 7)); m = {'factor': foot.tolist(), 'roughness': 0.9}
    for e in ((1194, 1824, 0.845, 34, 17, 15, 12), (1224, 1826, 0.84, 30, 24, 15, -20), (1244, 1796, 0.85, 14, 30, 13, 18)): p.add(m, egg(*e))
    p.add({'factor': (0.10, 0.11, 0.14), 'roughness': 0.8}, patches([[(1297, 1784), (1329, 1789), (1317, 1884), (1285, 1879)]], 0.80))


def filled(corners, far, step=2):
    c = 2 * np.array(corners, float); low = c.min(0); w, h = (np.ceil((c.max(0) - low) / step) + 2).astype(int); m = np.zeros((h, w), np.uint8); cv2.fillPoly(m, [np.round((c - low) / step).astype(int)], 1)
    return patches([[(low[0] + step * a, low[1] + step * j), (low[0] + step * b, low[1] + step * j), (low[0] + step * b, low[1] + step * (j + 1)), (low[0] + step * a, low[1] + step * (j + 1))] for j in range(h) for a, b in np.flatnonzero(np.diff(np.concatenate([[0], m[j], [0]]))).reshape(-1, 2)], far)


KINDS = ('sun', 'white', 'blue', 'dark', 'head', 'strip', 'land', 'pfd', 'green', 'red', 'rose', 'pale', 'amber', 'ghost', 'ghost_green')


def lights():
    p = Parts(); k = {name: {'factor': (0, 0, 0.001 * i), 'roughness': 1} for i, name in enumerate(KINDS)}; p.of = {id(m): [] for m in k.values()}; add = lambda kind, shape: p.add(k[kind], shape); r = np.random.default_rng(12)
    c, a = np.array((2703.4, 670.0)), np.linspace(0, 2 * np.pi, 49); moon = c + (5.4, 1.0); add('sun', patches([[c + 19 * np.array([np.cos(u), np.sin(u)]), c + 19 * np.array([np.cos(w), np.sin(w)]), moon + (7.6, 11.6) * np.array([np.cos(w), np.sin(w)]), moon + (7.6, 11.6) * np.array([np.cos(u), np.sin(u)])] for u, w in zip(a[:-1], a[1:])], 900.0))
    lean = lambda x, y: (1174 + 0.964 * x - 0.13 * y, 1836 + y + 0.10 * x); far = 0.878; tile = lambda x0, y0, x1, y1: [lean(x0, y0), lean(x1, y0), lean(x1, y1), lean(x0, y1)]; tag = lambda words, x, y, high, kind='white', thick=1: add(kind, letters(words, *lean(x, y), high, far, 0.10, thick))
    add('blue', patches([tile(0, 0, 250, 360)], far + 0.012)); add('strip', patches([tile(0, 94, 18, 360)], far + 0.006)); add('strip', patches([tile(0, j * 31 - 1, 250, j * 31 + 0.6) for j in range(4)] + [tile(62.5 * i - 0.8, 0, 62.5 * i + 0.8, 93) for i in range(5)], far + 0.0003))
    add('head', patches([tile(1 + 62.5 * i, 31 * j, 62 + 62.5 * i, 11 + 31 * j) for i in range(4) for j in range(3)], far + 0.0006)); add('dark', patches([tile(1 + 62.5 * i, 11 + 31 * j, 62 + 62.5 * i, 30 + 31 * j) for i in range(4) for j in range(3)], far + 0.0006))
    for i, j, label, words in ((0, 0, 'DIST', '---'), (1, 0, 'BRG', '---'), (2, 0, 'TRK', '---'), (3, 0, 'ETA', '-:--'), (0, 1, 'NEXT', '----'), (1, 1, 'DTK', '---'), (2, 1, 'HDG', '188'), (3, 1, 'ALT', '52190'), (0, 2, 'BATT', ''), (1, 2, 'GS', '2310'), (2, 2, 'XTK', '---'), (3, 2, 'TIME', '17:51')): tag(label, 20 + 62.5 * i, 9 + 31 * j, 7); tag(words, (8 if len(words) < 5 else 3) + 62.5 * i, 27 + 31 * j, 13, thick=2)
    add('green', patches([tile(8, 74, 50, 90)], far))
    add('land', filled([(669, 1009), (676, 1012), (681, 1020), (686, 1030), (683, 1042), (684, 1060), (680, 1080), (672, 1080), (668, 1060), (651, 1053), (662, 1047), (668, 1044), (664, 1034), (648, 1030), (656, 1027), (652, 1021), (661, 1022), (662, 1014)], far + 0.0006))
    for path in (((627, 1034), (627, 980), (629, 976), (631, 980), (632, 1000), (631, 1014), (634, 1040), (639, 1060), (662, 1074)), ((568, 1081), (600, 1077), (640, 1073), (662, 1071)), ((631, 1014), (629, 1034)), ((622, 1035), (633, 1036)), ((627, 1029), (627, 1041))): add('white', line([(2 * x, 2 * y) for x, y in path], 3.0, far))
    add('pfd', patches([[(172, 2092), (382, 2104), (376, 2240), (160, 2240)]], 0.990)); add('green', letters('AP', 168, 2114, 20, 0.974, 0.05, 2)); add('green', letters('YD', 168, 2140, 20, 0.974, 0.05, 2)); add('green', letters('NAV 50000 ALT', 226, 2110, 13, 0.974, 0.05)); u = np.linspace(-0.9, 0.9, 13)
    add('white', patches([[(275 + 88 * np.sin(q) - 1, 2205 - 88 * np.cos(q)), (275 + 88 * np.sin(q) + 1, 2205 - 88 * np.cos(q)), (275 + 78 * np.sin(q) + 1, 2205 - 78 * np.cos(q)), (275 + 78 * np.sin(q) - 1, 2205 - 78 * np.cos(q))] for q in u], 0.974)); add('amber', filled([(134, 1060), (143, 1060), (138.5, 1068)], 0.974)); add('amber', filled([(138.5, 1068), (143, 1077), (134, 1077)], 0.974))
    add('red', letters('+ 10', 504, 2108, 22, 0.965, 0.03)); disc = lambda x, y, size: [(x + size * np.cos(q), y + size * np.sin(q)) for q in np.linspace(0, 2 * np.pi, 20)[:-1]]
    add('green', filled(disc(255, 982, 7), 0.985, 1)); add('green', patches([[(892, 1876), (900, 1877), (903, 1892), (895, 1891)], [(910, 1879), (918, 1880), (921, 1895), (913, 1894)]], 0.99)); add('red', filled(disc(249, 860, 3), 1.0, 1)); add('pale', patches([[(604 + 8 * i, 1680 + 2 * i), (606 + 8 * i, 1680 + 2 * i), (603 + 8 * i, 1691 + 2 * i), (601 + 8 * i, 1691 + 2 * i)] for i in range(2)], 1.0))
    for kind, words, x, y, high, slant in (('ghost', 'N241', 2146, 866, 24, -0.05), ('ghost', 'HF88', 2150, 898, 22, -0.05), ('ghost', '3M17', 2156, 928, 22, -0.05), ('ghost_green', 'BEGT:JI', 1944, 1108, 34, -0.14)): add(kind, patches([q for q in strokes(words, x, y, high, slant, 2) if np.random.default_rng([3, int(q[0][0] // 7), int(q[0][1] // 9)]).random() > 0.42], 0.9))
    h = Helmet(); q = np.array([h.hit(1630 + 17 * np.cos(u), 2126 + 19 * np.sin(u), 0.0012)[0] for u in np.linspace(0, 2 * np.pi, 25)[:-1]]); mid = h.hit(1630, 2126, 0.0016)[0]; v = np.concatenate([[mid], q]); add('rose', (v, np.tile(-mid / np.linalg.norm(mid), (25, 1)), np.array([[0, 1 + (i + 1) % 24, 1 + i] for i in range(24)]), np.zeros((25, 2))))
    p.write('cockpit_lights')


def deck():
    p = Parts(); r = np.concatenate([[0], np.geomspace(400, 700000, 160)]); high = (-9000.0 / (1 + (r / 250000) ** 2)) + 5500 * np.clip((r - 350000) / 350000, 0, 1) ** 2
    for name, turn in (('cloud_deck', 115), ('cloud_deck_dusk', -65)):
        a = np.radians(np.linspace(turn, turn + 180, 97)); way = np.stack([np.cos(a), np.sin(a)], -1); g = np.stack([r[:, None] * way[:, 0], high[:, None] * np.ones(len(a)), r[:, None] * way[:, 1]], -1)
        v, n, t, uv = sheet(g, 0.5 + 0.5 * (r / (r + 120000))[:, None, None] * way); n = np.tile([0, 1.0, 0], (len(v), 1)); f = np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]])[:, 1].sum(); p.add({'name': name}, (v, n, t if f > 0 else t[:, ::-1], uv))
    p.write('cockpit_deck')


if __name__ == '__main__':
    lot.OUT = sys.argv[1]; assert np.allclose(at(1920, 1080, 2.0), (0, 0, -2)) and abs(horizon([(0, 1080), (3840, 1080)])[1]) < 1e-6, 'the middle of the picture lies straight ahead'
    for part in sys.argv[2:] or ('cabin', 'lights', 'deck'): {'cabin': cabin, 'lights': lights, 'deck': deck}[part]()
