"""cockpit.py OUT_FOLDER: the front of a high jet's cabin as seen past the pilot's helmet, from an eye at (0, 0, 0) that looks along -z: `cockpit`. What is in it
is laid out by where a picture of 3840 by 2160 shows it, and how many metres off. `cockpit_lights` is what shines there, one material to a colour, `cockpit_deck` the
clouds far below."""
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
    """`n` places as far apart as each other along a smooth line through `points`, of any number of dimensions."""
    p = np.array(points, float); c = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(p[:, :2], axis=0), axis=1))]); return PchipInterpolator(c, p)(np.linspace(0, c[-1], n))


def horizon(points):
    """How far up and clockwise the eye is turned to whom these places lie level."""
    d = np.array([at(*p, 1.0) for p in points]); u = np.linalg.svd(d)[2][-1]; u *= np.sign(u[1]); return np.degrees(np.arcsin(-u[2])), np.degrees(np.arctan2(-u[0], u[1]))


def both(shape): v, n, t = shape[:3]; k = len(v); return (np.concatenate([v, v - 0.001 * n]), np.concatenate([n, -n]), np.concatenate([t, t[:, ::-1] + k]), *([np.concatenate([shape[3]] * 2)] if len(shape) > 3 else []))


def towards(shape):
    """Turned so that it faces the eye."""
    v, n, t = shape[:3]; return shape if (n * -v).sum() > 0 else (v, -n, t[:, ::-1], *shape[3:])


def rounded(size, r, d, dent=None):
    """A box with round edges about the origin."""
    h = np.array(size) / 2; b = Block(-h - 3 * d, h + 3 * d, d); q = [np.abs(a) - (k - r) for a, k in zip((b.x, b.y, b.z), h)]
    f = r - np.sqrt(sum(np.maximum(a, 0) ** 2 for a in q)) - np.minimum(np.maximum(np.maximum(*q[:2]), q[2]), 0); f = np.minimum(f, dent(b)) if dent else f
    for k in range(3): i = [slice(None)] * 3; i[k] = [0, -1]; f[tuple(i)] = -1
    from laden import nets
    return nets(f.astype(np.float32), b.low, d)


def stand(x, y, far, roll=0.0, yaw=0.0):
    """How to stand something up where the picture shows (x, y): its right, up and front as columns, its front to the eye but for `yaw`; and the place."""
    o = at(x, y, far); f = -o / np.linalg.norm(o); up = np.array([np.sin(np.radians(roll)), np.cos(np.radians(roll)), 0]); r = np.cross(up, f); r /= np.linalg.norm(r); m = np.stack([r, np.cross(f, r), f], 1); return m @ lot.turn(yaw), o


def put(shape, m, o): v, n, t = shape[:3]; return (v @ m.T + o, n @ m.T, t, *shape[3:])


# The horizon's places in the picture, and those round the helmet's edge.
LEVEL = [(300, 1400), (1200, 1580), (3240, 1860), (3810, 1875)]
RIM = [(1480, 2000), (1560, 1800), (1640, 1650), (1800, 1440), (2000, 1270), (2200, 1175), (2400, 1150), (2600, 1190), (2830, 1360), (3000, 1600), (3100, 1850), (3165, 2160)]
# Along the seams of its shell, from the top one down.
SEAMS = [[(1730, 1430), (2000, 1285), (2190, 1235)], [(1675, 1550), (2000, 1360), (2200, 1310), (2400, 1285), (2630, 1300)], [(1660, 1630), (1950, 1520), (2200, 1460), (2500, 1430), (2700, 1435)], [(1880, 1690), (2200, 1640), (2500, 1618), (2870, 1620)]]


class Helmet:
    """An egg that shows as `RIM`, and the way its seams' planes face."""
    def __init__(s):
        def miss(p):
            c, r = p[:3], p[3:]; d = np.array([at(*q, 1.0) for q in RIM]) / r; o = c / r; return ((d @ o) ** 2 - (d * d).sum(1) * (o @ o - 1)) / (d * d).sum(1)
        s.c, s.r = (q := least_squares(lambda p: np.concatenate([miss(p), 0.3 * (p[3:] - (0.132, 0.140, 0.155)) / 0.14, [0.2 * (p[2] + 0.30)]]), (0.09, -0.14, -0.30, 0.132, 0.14, 0.155)).x)[:3], q[3:]
        def spread(a): w = s.axis(a); return np.concatenate([(k := np.array([w @ s.hit(*q)[1] for q in line])) - k.mean() for line in SEAMS])
        s.up = s.axis(least_squares(spread, (0.0, 0.5)).x); s.levels = [float(np.mean([s.up @ s.hit(*q)[1] for q in line])) for line in SEAMS]

    def axis(s, a): w = np.array([np.sin(a[0]), np.cos(a[0]) * np.cos(a[1]), np.cos(a[0]) * np.sin(a[1])]); return w

    def hit(s, x, y, off=0.0):
        """Where the picture shows the shell at (x, y), or its edge nearest to there: the place, and it on the ball that the egg is a squeeze of."""
        d, o = at(x, y, 1.0) / s.r, -s.c / s.r; a, b, c = d @ d, d @ o, o @ o - 1; h = b * b - a * c; k = (-b - np.sqrt(max(h, 0))) / a; q = o + k * d; q /= np.linalg.norm(q); n = q / s.r; return s.c + q * s.r + off * n / np.linalg.norm(n), q

    def shell(s):
        """The whole egg, its texture round `up`: once round across, from pole to pole down."""
        e = np.cross(s.up, (0, 0, 1)); e /= np.linalg.norm(e); f = np.cross(e, s.up); v, u = np.linspace(-1, 1, 260), np.linspace(0, 1, 400)
        a, h = np.meshgrid(2 * np.pi * u, np.sin(v * np.pi / 2)); r = np.sqrt(1 - h * h); q = (r * np.cos(a))[..., None] * e + (r * np.sin(a))[..., None] * f + h[..., None] * s.up
        n = q / s.r; n /= np.linalg.norm(n, axis=-1, keepdims=True); g = q * s.r + s.c; p, _, t, uv = sheet(g, np.stack([a / 2 / np.pi, (1 - h) / 2], -1)); n = n.reshape(-1, 3); k = np.einsum('ij,ij->i', np.cross(p[t[:, 1]] - p[t[:, 0]], p[t[:, 2]] - p[t[:, 0]]), n[t[:, 0]]).sum()
        return p, n, t if k > 0 else t[:, ::-1], uv


def shell_paint(levels, n=4096):
    """White tape in rings, worn and handled: a dark line where two meet, scuffs, smears."""
    v = 1 - 2 * (np.arange(n) + 0.5) / n; step = np.mean(np.diff(levels)); more = sorted(set(levels) | {levels[0] - step * k for k in range(1, 4)} | {levels[-1] + step * k for k in range(1, 9)}); wander = 0.0025 * lumps(n, 3, (5, 1), (19, 0.4))
    far = np.min([np.abs(v[:, None] - m + wander) for m in more], 0); lap = np.min([np.where((k := v[:, None] - m + wander) > 0, k, 9) for m in more], 0); line = np.exp(-(far / 0.0022) ** 2) * np.clip(0.55 + 0.5 * lumps(n, 4, (40, 1), (160, 0.7)), 0.12, 1); tone = np.zeros((n, 1), np.float32); r = np.random.default_rng(5)
    for m in more: tone[v < m] = r.normal(0, 0.05)
    dirt = lumps(n, 6, (6, 1), (21, 0.8), (90, 0.5), (400, 0.3)); mark = np.zeros((n, n), np.uint8)
    for _ in range(260):
        x, y, a, l = r.uniform(0, n), r.uniform(0, n), r.normal(0.6, 0.9), 10 ** r.uniform(0.9, 2.1); c, s = np.cos(a), np.sin(a); cv2.line(mark, (int(x * 8), int(y * 8)), (int((x + l * c) * 8), int((y + l * s) * 8)), int(r.uniform(40, 230)), int(r.integers(1, 5)), cv2.LINE_AA, 3)
    mark = cv2.GaussianBlur(mark, (0, 0), 1.2).astype(np.float32) / 255; spot = np.clip(lumps(n, 8, (330, 1)) - 3.1, 0, 0.7)
    c = np.float32((0.60, 0.605, 0.60)) * np.exp(tone + 0.045 * dirt)[..., None] * (1 - 0.80 * line - 0.55 * mark - 0.8 * spot)[..., None] * (1 - 0.10 * np.exp(-lap / 0.012))[..., None]; h = 1.2 * np.exp(-np.clip(lap, 0, 1) / 0.004) - 2.2 * line - 0.4 * mark + 0.05 * lumps(n, 9, (60, 1), (300, 0.6))
    return painted(c.astype(np.float32), np.clip(0.36 + 0.05 * dirt + 0.3 * mark + 0.3 * line, 0.15, 0.9), relief(h.astype(np.float32), 1.4))


def worn(c=(0.013, 0.013, 0.014), rough=0.48, chips=0.10, seed=2):
    """Black paint, knocked down to the metal here and there, with dust in it."""
    n = 1024; chip = np.clip(lumps(n, seed, (40, 1), (130, 1), (330, 0.6)) - 2.5, 0, 1) * chips * 8; dust = np.clip(0.5 + 0.5 * lumps(n, seed + 1, (6, 1), (60, 0.6), (300, 0.8)), 0, 2)
    return painted((np.float32(c) * (1 + 0.5 * dust[..., None]) + np.float32((0.20, 0.19, 0.17)) * np.clip(chip, 0, 1)[..., None]).astype(np.float32), rough + 0.10 * dust, relief((0.3 * lumps(n, seed + 2, (200, 1), (500, 0.5)) - chip).astype(np.float32), 0.35))


def webbing(n=512):
    u = np.arange(n) / n; rib = np.abs(np.sin(np.pi * 16 * u))[:, None] ** 0.6 * np.ones((1, n)); weave = 0.5 + 0.5 * np.sin(2 * np.pi * 64 * u)[None]; return painted((np.float32((0.105, 0.105, 0.110)) * (0.35 + 0.65 * rib * (0.8 + 0.2 * weave))[..., None]).astype(np.float32), 0.85 + 0 * rib, relief((3 * rib + 0.6 * weave * rib).astype(np.float32), 1.2))


def between(a, b, across=((0, 0), (1, 0)), n=80):
    """A strip from the line `a` to the line `b`, each of (x, y, far); `across` says at which shares of the way from one to the other it lies how much farther off."""
    p, q = curve(a, n), curve(b, n); return towards(sheet([[at(*(u * (1 - k) + w * k + [0, 0, out])) for k, out in across] for u, w in zip(p, q)], None))


def letters(words, x, y, high, far, slant=0.0, thick=1):
    """`words` in the picture's own places, as many small squares."""
    size = 24; w = cv2.getTextSize(words, cv2.FONT_HERSHEY_SIMPLEX, size / 22, thick)[0][0] + 6; m = np.zeros((size + 14, w), np.uint8); cv2.putText(m, words, (3, size + 4), cv2.FONT_HERSHEY_SIMPLEX, size / 22, 255, thick, cv2.LINE_AA); s = high / size; out = []
    rows = m > 110; first = np.flatnonzero(np.r_[True, (rows[1:] != rows[:-1]).any(1)]); tall = np.diff(np.r_[first, len(rows)])  # rows alike are one, or the tool that thins meshes afar eats the letters
    for j, k in zip(first, tall):
        row = rows[j]
        e = np.flatnonzero(np.diff(np.concatenate([[0], row.astype(int), [0]]))); out += [[(x + i0 * s, y + (j - size) * s + slant * i0 * s), (x + i1 * s, y + (j - size) * s + slant * i1 * s), (x + i1 * s, y + (j + k - size) * s + slant * i1 * s), (x + i0 * s, y + (j + k - size) * s + slant * i0 * s)] for i0, i1 in e.reshape(-1, 2)]
    return patches(out, far)


def patches(corners, far):
    """Four-cornered pieces, by where the picture shows their corners."""
    v = np.array([[at(*c, far) for c in q] for q in corners]).reshape(-1, 3); k = 4 * np.arange(len(corners))[:, None, None]; t = (k + np.array([[0, 2, 1], [0, 3, 2]])).reshape(-1, 3); n = -v / np.linalg.norm(v, axis=1, keepdims=True); return v, n, t, np.zeros((len(v), 2))


def line(points, wide, far):
    p = np.array(points, float); out = []
    for a, b in zip(p[:-1], p[1:]): d = (b - a) / np.linalg.norm(b - a); o = np.array([-d[1], d[0]]) * wide / 2; e = d * wide / 3; out.append([a - e - o, b + e - o, b + e + o, a - e + o])
    return patches(out, far)


def cabin():
    p, h = Parts(), Helmet(); black, matt, tape, grey, cloth = worn(), worn((0.010, 0.010, 0.011), 0.75, 0.03, 12), worn((0.05, 0.048, 0.042), 0.5, 0.2, 22), worn((0.16, 0.165, 0.17), 0.5, 0.03, 32), webbing(); rubber = {'factor': (0.012, 0.012, 0.013), 'roughness': 0.62}; seal = worn((0.30, 0.30, 0.28), 0.45, 0.05, 42); steel = {'factor': (0.55, 0.54, 0.52), 'roughness': 0.3, 'metallic': 1}
    print('helmet', h.c.round(3), h.r.round(3), 'seams', np.round(h.levels, 3), 'eye turned', np.round(horizon(LEVEL), 2))
    # The bow that carries the canopy, its windows' frames in it.
    outer = [(-200, 1030, 1.05), (0, 960, 1.05), (370, 885, 1.05), (640, 895, 1.06), (930, 965, 1.07), (1230, 1120, 1.08), (1480, 1310, 1.10), (1620, 1480, 1.12), (1740, 1680, 1.15), (1800, 1900, 1.2)]; inner = [(-200, 1850, 1.40), (0, 1610, 1.40), (90, 1520, 1.40), (220, 1410, 1.40), (400, 1320, 1.40), (600, 1275, 1.40), (690, 1280, 1.40), (1060, 1340, 1.40), (1200, 1450, 1.40), (1370, 1620, 1.40), (1470, 1820, 1.42), (1530, 2060, 1.45)]
    p.add(black, between(outer, inner, ((0, 0.05), (0.01, 0.0), (0.09, -0.012), (0.10, 0.004), (0.40, 0.0), (0.43, -0.022), (0.50, -0.022), (0.53, 0.0), (0.78, 0.0), (0.80, -0.03), (0.97, -0.03), (1.0, 0.0), (1.0, 0.09)), 220), 0.35)
    o, i = curve(outer, 200), curve(inner, 200); r = np.random.default_rng(3)
    for k, far, wide, lo, hi in ((0.985, -0.034, 0.0016, 20, 175), (0.55, -0.004, 0.0013, 30, 120), (0.80, -0.034, 0.0010, 60, 190), (0.07, -0.012, 0.0010, 45, 150)): q = (o * (1 - k) + i * k)[lo:hi]; p.add(seal, pipe([at(*(c + [0, 0, far])) for c in q], wide * (1 + 0.35 * np.convolve(r.normal(size=len(q)), np.ones(5) / 5, 'same')), 6), 0.2)
    for k in (18, 40, 62, 84, 106, 124, 142, 158, 172):  # screws
        for f in (0.25, 0.66): m, c = stand(*(o[k] * (1 - f) + i[k] * f)[:2], (o[k] * (1 - f) + i[k] * f)[2] - 0.004, 40 * k); p.add(tape, put(rounded((0.013, 0.013, 0.006), 0.0028, 0.0007), m, c), 0.1)
    # Clamps on its right.
    for a, b in (((1375, 1220), (1430, 1270)), ((1475, 1305), (1520, 1355))): p.add(black, pipe([at(*a, 1.05), at(*b, 1.05)], 0.011, 10), 0.2)
    # The post between the front windows, bent to the glass.
    left, right = [(860, 1330, 1.55), (858, 1400, 1.55), (848, 1470, 1.56), (800, 1560, 1.57), (720, 1700, 1.58), (640, 1800, 1.60), (560, 1900, 1.62)], [(1050, 1325, 1.55), (1020, 1400, 1.55), (1000, 1440, 1.56), (930, 1590, 1.57), (850, 1720, 1.58), (740, 1840, 1.60), (650, 1960, 1.62)]
    p.add(tape, between(left, right, ((0, 0.05), (0.02, 0.0), (0.18, -0.012), (0.24, 0.006), (0.62, 0.0), (0.66, -0.014), (0.95, -0.010), (1.0, 0.05)), 80), 0.3); l, q = curve(left, 60), curve(right, 60)
    for k, wide in ((0.03, 0.0018), (0.24, 0.0010), (0.66, 0.0014), (1.02, 0.0016)): p.add(seal, pipe([at(*(a * (1 - k) + b * k + [0, 0, -0.012])) for a, b in zip(l, q)], wide * (1 + 0.4 * np.convolve(r.normal(size=60), np.ones(4) / 4, 'same')), 6), 0.2)
    # A mirror on the bow at the left.
    m, c = stand(95, 1230, 1.0, -28, 14); p.add(black, put(rounded((0.25, 0.20, 0.030), 0.012, 0.002), m, c), 0.3); p.add({'factor': (0.55, 0.58, 0.62), 'roughness': 0.04, 'metallic': 1}, put(rounded((0.225, 0.175, 0.008), 0.003, 0.0015), m, c + m @ (0, 0, 0.015)))
    # The canopy's rails from it to over the eye: a rod, a tube with tape about it, and a beam behind them.
    p.add(black, pipe([at(930, 962, 1.10), at(1380, 760, 0.97), at(1870, 495, 0.84), at(2240, 300, 0.75), at(2820, -5, 0.66), at(3100, -160, 0.62)], 0.0085, 16), 0.2)
    p.add(tape, pipe([at(900, 1100, 1.10), at(1250, 925, 1.00), at(1620, 745, 0.90), at(2115, 530, 0.79), at(2610, 330, 0.70), at(3250, 60, 0.62), at(3700, -140, 0.57)], 0.0145, 20), 0.12)
    low = [(1000, 1200, 1.12), (1240, 1115, 1.05), (1500, 1000, 0.97), (2000, 785, 0.85), (2560, 540, 0.75), (3120, 295, 0.67), (3560, 110, 0.60), (4000, -90, 0.55)]; high = [(860, 1110, 1.12), (1200, 960, 1.05), (1470, 830, 0.97), (1960, 610, 0.85), (2520, 380, 0.75), (3080, 130, 0.67), (3500, -60, 0.60), (3900, -260, 0.55)]
    p.add(black, between(high, low, ((0, 0.06), (0.0, 0.02), (0.55, 0.012), (0.58, 0.0), (0.80, 0.0), (0.82, 0.010), (0.97, 0.010), (1.0, 0.02), (1.0, 0.07)), 90), 0.3); e = curve(low, 90)
    p.add(seal, pipe([at(*(a + [0, -3, 0.008])) for a in e[2:]], 0.0007, 6), 0.2)
    # Loops of webbing round them.
    for a, b, c, d, far in (((2620, 292), (2872, 215), (2872, 312), (2668, 396), 0.655), ((2690, 468), (2882, 396), (2926, 502), (2744, 578), 0.690), ((1662, 902), (1828, 862), (1846, 962), (1716, 1008), 0.895), ((1450, 806), (1572, 748), (1606, 772), (1480, 856), 0.925)):
        q = np.array([[at(*((np.array(a) * (1 - u) + np.array(b) * u) * (1 - v) + (np.array(d) * (1 - u) + np.array(c) * u) * v), far - 0.012 * np.sin(np.pi * v) - 0.004 * np.sin(np.pi * u)) for u in np.linspace(0, 1, 14)] for v in np.linspace(0, 1, 14)]); g = np.stack(np.meshgrid(np.linspace(0, 1, 14), np.linspace(0, 1, 14)), -1); s = towards(sheet(q, g)); p.add(cloth, both(s))
        deep = np.array([q[-1] * (1 + 0.035 * np.sin(k)) + (q[-2] - q[-1]) * 0.9 * (1 - np.cos(k)) for k in np.linspace(0, np.pi, 12)]); p.add(cloth, both(towards(sheet(deep, np.stack(np.meshgrid(np.linspace(0, 1, 14), np.linspace(0, 0.3, 12)), -1)))))
    # The pilot's helmet.
    p.add(shell_paint(h.levels), h.shell()); top, foot = curve([(2190, 1182), (2260, 1148), (2400, 1140), (2530, 1165), (2600, 1215)], 40), curve([(2235, 1290), (2260, 1291), (2400, 1286), (2500, 1290), (2634, 1304)], 40)
    fuzz = 0.0008 * np.random.default_rng(6).normal(size=(24, 40)); p.add({'factor': (0.007, 0.007, 0.008), 'roughness': 0.95}, towards(sheet([[h.hit(*(a * (1 - v) + b * v), 0.0035 * min(1, 9 * v * (1 - v), 14 * u * (1 - u)) + 0.0003 + fuzz[j, i] * min(1, 9 * v * (1 - v)))[0] for i, (u, a, b) in enumerate(zip(np.linspace(0, 1, 40), top, foot))] for j, v in enumerate(np.linspace(0, 1, 24))])), 0.05)
    trim = curve([(1648, 1640), (1612, 1740), (1598, 1840), (1588, 1920), (1520, 2030), (1484, 2110), (1470, 2230)], 40); p.add(rubber, pipe([h.hit(*c, 0.001)[0] for c in trim], 0.0024, 10)); p.add(steel, pipe([h.hit(c[0] - 14, c[1], 0.0002)[0] for c in trim[14:]], 0.0007, 6))
    for a, b, wide in (((1588, 1612), (1722, 1412), 0.0085), ((2838, 1352), (3010, 1600), 0.0060)): c = curve([a, ((a[0] + b[0]) / 2 - 12, (a[1] + b[1]) / 2 - 8), b], 24); u = np.linspace(0, 1, 24); p.add(rubber, pipe([h.hit(*k, 0.004)[0] for k in c], wide * np.clip(np.sqrt(np.clip(1 - np.abs(2 * u - 1) ** 7, 0, 1)), 0.05, 1), 18))
    # The shield over the instruments and what lies on it.
    edge = curve([(-300, 1760, 1.22), (0, 1772, 1.22), (160, 1802, 1.22), (340, 1862, 1.20), (450, 1872, 1.20), (640, 1842, 1.20), (760, 1856, 1.20), (960, 1944, 1.18), (1110, 1992, 1.16), (1330, 2040, 1.12), (1600, 2100, 1.1)], 120); rim = edge + [0, 175, -0.24]
    p.add(matt, between(edge, rim, ((0, 0.2), (0, 0.0), (0.25, 0.0), (0.5, -0.02), (0.75, -0.01), (0.96, 0.0), (1, 0.012)), 120), 0.4); p.add(matt, between(rim + [0, 0, 0.012], rim + [0, 420, 0.06], ((0, 0), (0.02, 0.02), (1, 0.02)), 120), 0.4)
    for a, b, wide in (((165, 1806), (300, 1862), 0.0055), ((225, 1812), (395, 1876), 0.0050), ((330, 1850), (440, 1880), 0.0060)): p.add(grey, pipe([at(*a, 1.16), at(*b, 1.12)], wide, 14), 0.1)
    m, c = stand(20, 1800, 1.05, 0); p.add(matt, put(rounded((0.16, 0.05, 0.08), 0.02, 0.0025), m, c), 0.2)
    # A small camera on a stand, a box with two green bars, and its lead to the map.
    m, c = stand(547, 1716, 1.10, -4, 12); wide = np.linalg.norm(at(650, 1716, 1.1) - at(445, 1716, 1.1)); p.add(rubber, put(rounded((wide * 0.96, wide * 0.92, 0.036), 0.010, 0.0012), m, c)); p.add(matt, put(rounded((wide * 0.72, wide * 0.60, 0.004), 0.004, 0.0009), m, c + m @ (0.004, -0.002, 0.018)), 0.1); p.add(matt, pipe([at(540, 1800, 1.10), at(540, 1880, 1.12)], 0.013, 12), 0.1); p.add(rubber, pipe([at(465, 1836, 1.08), at(615, 1826, 1.08)], 0.008, 12))
    m, c = stand(828, 1898, 1.07, -10, 10); wide = np.linalg.norm(at(965, 1900, 1.07) - at(690, 1900, 1.07)); p.add(grey, put(rounded((wide, 0.052, 0.10), 0.008, 0.0014), m, c), 0.2); p.add(rubber, put(rounded((wide * 0.44, 0.046, 0.004), 0.004, 0.001), m, c + m @ (wide * 0.27, 0, 0.051)))
    p.add(rubber, pipe([at(*q) for q in curve([(960, 1908, 1.06), (1010, 1918, 1.05), (1050, 1950, 1.03), (1078, 1990, 1.0), (1100, 1960, 0.98), (1150, 1955, 0.96)], 30)], 0.0022, 8)); p.add(rubber, pipe([at(*q) for q in curve([(975, 1900, 1.06), (1040, 1935, 1.04), (1110, 1945, 0.97)], 20)], 0.0018, 8))
    # What hangs from the bow: a compass in its box.
    m, c = stand(765, 1385, 1.34, 14, -28); p.add(matt, put(rounded((0.115, 0.165, 0.12), 0.006, 0.0018), m, c), 0.2); m, c = stand(640, 1400, 1.30, 14, -40); p.add(rubber, put(rounded((0.030, 0.125, 0.075), 0.014, 0.0015), m, c)); p.add({'factor': (0.05, 0.052, 0.048), 'roughness': 0.08}, put(rounded((0.045, 0.10, 0.055), 0.022, 0.0012), m, c + m @ (-0.022, 0, 0))); p.add(steel, pipe([at(600, 1445, 1.29), at(690, 1482, 1.29)], 0.0016, 8))
    # The map's screen, and a panel's edge at the right.
    p.add(rubber, put(rounded((0.170, 0.30, 0.020), 0.010, 0.0016), *stand(1303, 1990, 0.90, 9))); dark = [(3745, 1080), (3860, 1050), (3860, 1600), (3860, 2230), (3530, 2230)]
    p.add(matt, towards(sheet([[at(*q, 0.36), at(4100, q[1], 0.34)] for q in curve([(3745, 1070), (3690, 1400), (3620, 1800), (3535, 2230)], 30)])), 0.2); p.add(matt, towards(sheet([[at(*q, 0.36), at(q[0] + 10, q[1], 0.40)] for q in curve([(3745, 1070), (3690, 1400), (3620, 1800), (3535, 2230)], 30)])), 0.2); p.add(black, pipe([at(3835, -50, 0.42), at(3828, 420, 0.42), at(3850, 900, 0.42)], 0.0060, 12), 0.2)
    # A bagel of plush on a chain, for luck: a ring sewn round, seeds on it, a tag.
    m, c = stand(1318, 1640, 0.86, 6, 24); b = Block((-0.075, -0.075, -0.045), (0.075, 0.075, 0.045), 0.0011); far = np.sqrt((np.hypot(b.x, b.y * 0.96) - 0.041) ** 2 + (1.12 * b.z) ** 2); ring = (0.0265 - far + 0.0011 * b.noise(0.022, 3, 2) + 0.0007 * b.noise(0.0032, 4, 1) - 0.0022 * np.exp(-((b.z - 0.002) / 0.0016) ** 2) * (np.hypot(b.x, b.y) > 0.041)).astype(np.float32); v, n, t = b.mesh(ring, None, None)[0:4:1][0], None, None
    q = b.mesh(ring, None); v, n, t = q[0], q[1], q[3]; front = v[t].mean(1)[:, 2] > 0.002
    for some, colour in ((front, (0.40, 0.17, 0.055)), (~front, (0.62, 0.42, 0.20))): p.add({'factor': colour, 'roughness': 0.95}, put((v, n, t[some]), m, c), 0.05)
    r = np.random.default_rng(8); seed = rounded((0.0055, 0.0030, 0.0020), 0.0009, 0.0004)
    for _ in range(64): a, g = r.uniform(0, 2 * np.pi), r.uniform(-1.0, 1.0); w = np.array([np.cos(a) * np.sin(g), np.sin(a) * np.sin(g), np.cos(g)]); s = np.array([np.cos(a), np.sin(a), 0]) * 0.041 + w * [0.0268, 0.0268, 0.0238]; e = np.cross(w, r.normal(size=3)); e /= np.linalg.norm(e); p.add({'factor': (0.80, 0.70, 0.48), 'roughness': 0.8} if False else SEED, put(seed, m @ np.stack([e, np.cross(w, e), w], 1), m @ s + c), 0.02)
    links = curve([(1338, 1290, 0.95), (1350, 1345, 0.92), (1346, 1400, 0.89), (1338, 1460, 0.87), (1334, 1492, 0.86)], 9)
    for k, q in enumerate(links): m_, c_ = stand(*q, 0, 90 * (k % 2)); a = np.linspace(0, 2 * np.pi, 19); p.add(steel, pipe(np.stack([0.0042 * np.cos(a), 0.0085 * np.sin(a), 0 * a], 1) @ m_.T + c_, 0.0011, 8))
    p.add(grey, put(rounded((0.017, 0.034, 0.0012), 0.0005, 0.0004), *stand(1330, 1835, 0.84, 4)), 0.05); p.write('cockpit')


SEED = {'factor': (0.80, 0.70, 0.48), 'roughness': 0.8}


def lights():
    """What shines, in this order: the ring about the sun, scratches it lights up in the glass, the map's blue, its white, its darker blue, green, red, and what the glass mirrors in green."""
    p = Parts(); kinds = [{'factor': (0, 0, 0.001 * k), 'roughness': 1} for k in range(9)]; ring, scratch, blue, white, sea, green, red, ghost, land = kinds; p.of = {id(k): [] for k in kinds}; r = np.random.default_rng(12)
    c, a = np.array((2703, 670.0)), np.linspace(0, 2 * np.pi, 49); moon = c + (2.5, 1.0); p.add(ring, patches([[c + 19 * np.array([np.cos(u), np.sin(u)]), c + 19 * np.array([np.cos(w), np.sin(w)]), moon + (8.6, 12.4) * np.array([np.cos(w), np.sin(w)]), moon + (8.6, 12.4) * np.array([np.cos(u), np.sin(u)])] for u, w in zip(a[:-1], a[1:])], 900.0))
    # Fine scratches shine where they lie round about it, and most along the way the canopy was wiped.
    some = []
    for _ in range(1500):
        wiped = r.uniform() < 0.45; far = 30 + (r.exponential(95) if not wiped else r.exponential(140)); g = r.uniform(0, 2 * np.pi) if not wiped else (np.pi / 2 - 0.24 + r.normal(0, 0.10)) + np.pi * (r.uniform() < 0.35)
        if far > 520: continue
        o = c + far * np.array([np.cos(g), np.sin(g)]); e = np.array([-np.sin(g), np.cos(g)]) @ np.array([[1, 0.0], [0, 1]]); l = r.uniform(1.5, 5) + 0.03 * far * r.uniform() ** 2; w = r.uniform(0.35, 1.0) * np.exp(-far / 420); n = np.array([-e[1], e[0]]); bow = n * l * l / far / 2
        some.append([o - e * l - n * w / 2, o + e * l - n * w / 2, o + e * l + n * w / 2, o - e * l + n * w / 2])
    p.add(scratch, patches(some, 0.52))
    # The map: a table over a coast, a way flown on it.
    lean = lambda x, y: (1165 + x + 9 * (1 - x / 250) - 0.13 * y, 1834 + y + 0.035 * x); far = 0.878; tile = lambda x0, y0, x1, y1: [lean(x0, y0), lean(x1, y0), lean(x1, y1), lean(x0, y1)]
    p.add(blue, patches([tile(0, 0, 250, 360)], far + 0.012)); p.add(sea, patches([tile(4 + 62 * i, 24 + 44 * j, 60 + 62 * i, 44 + 44 * j) for i in range(4) for j in range(3)], far + 0.0006)); tag = lambda words, x, y, high, kind=white: p.add(kind, letters(words, *lean(x, y), high, far, 0.035))
    for i, j, words in ((0, 0, 'DIST'), (1, 0, 'BRG'), (2, 0, 'TRK'), (3, 0, 'ETA'), (0, 1, '--.-'), (1, 1, '---'), (2, 1, '188'), (3, 1, '52190'), (0, 2, 'BATT'), (1, 2, '2310'), (2, 2, '--.-'), (3, 2, '17:51')): tag(words, 7 + 62 * i, 20 + 44 * j + 20 * (j > 0), 15 if j else 12)
    coast = [(168, 200), (182, 176), (205, 160), (214, 186), (240, 196), (226, 214), (252, 226), (236, 262), (212, 254), (224, 292), (246, 300), (238, 352), (214, 360), (196, 330), (180, 318), (190, 270), (176, 250), (188, 226)]; m = np.zeros((360, 256), np.uint8); cv2.fillPoly(m, [np.array(coast)], 1); rows = [(j, *e) for j in range(0, 360, 2) for e in np.flatnonzero(np.diff(np.concatenate([[0], m[j], [0]]))).reshape(-1, 2)]; p.add(land, patches([tile(a, j, b, j + 2) for j, a, b in rows], far + 0.0006))
    p.add(white, line([lean(*q) for q in ((98, 136), (92, 142), (92, 236), (98, 246), (106, 142), (98, 136))], 2.2, far)); p.add(white, line([lean(*q) for q in ((98, 200), (104, 262), (112, 312), (166, 340), (180, 356))], 2.2, far)); p.add(white, line([lean(86, 256), lean(106, 256)], 3, far)); p.add(white, line([lean(96, 244), lean(96, 266)], 3, far))
    # The first screen, a lamp and lit figures below the shield; two bars on the box, a red eye on the camera.
    p.add(blue, patches([[(172, 2092), (382, 2104), (376, 2240), (160, 2240)]], 0.990)); p.add(green, letters('AP', 176, 2116, 20, 0.974, 0.05)); p.add(green, letters('YD', 176, 2140, 20, 0.974, 0.05)); p.add(green, letters('NAV  50000  ALT', 224, 2112, 13, 0.974, 0.05)); u = np.linspace(-0.9, 0.9, 13); p.add(white, patches([[(275 + 88 * np.sin(k) - 1, 2205 - 88 * np.cos(k)), (275 + 88 * np.sin(k) + 1, 2205 - 88 * np.cos(k)), (275 + 78 * np.sin(k) + 1, 2205 - 78 * np.cos(k)), (275 + 78 * np.sin(k) - 1, 2205 - 78 * np.cos(k))] for k in u], 0.974)); p.add(red, letters('+ 10', 500, 2108, 24, 0.965, 0.03))
    q = np.linspace(0, 2 * np.pi, 25); p.add(green, patches([[(510, 1965), (510 + 14 * np.cos(a), 1965 + 14 * np.sin(a)), (510 + 14 * np.cos((a + b) / 2), 1965 + 14 * np.sin((a + b) / 2)), (510 + 14 * np.cos(b), 1965 + 14 * np.sin(b))] for a, b in zip(q[:-1], q[1:])], 0.985)); p.add(green, patches([[(892, 1873), (900, 1874), (903, 1892), (895, 1891)], [(910, 1876), (918, 1877), (921, 1895), (913, 1894)]], 1.0)); p.add(red, patches([[(493, 1714), (502, 1714), (502, 1724), (493, 1724)]], 1.0))
    # Figures of some screen behind, doubled in the glass.
    for x, y, words in ((1945, 1092, '1 8 0 5'), (2150, 880, 'N2 41'), (2150, 912, 'FF 88')): p.add(ghost, letters(words, x, y + 20, 30, 0.9, -0.06, 1))
    p.write('cockpit_lights')


def deck():
    """Clouds from 9 km above, 600 km on, drawn up to where the engine's sky ends, which is level, in rings ever wider; the recipe `cloud_deck` says how their one picture lies over them."""
    p = Parts(); r = np.concatenate([[0], np.geomspace(400, 600000, 160)]); a = np.linspace(0, 2 * np.pi, 193); way = np.stack([np.cos(a), np.sin(a)], -1); g = np.stack([r[:, None] * way[:, 0], (-9000.0 / (1 + (r / 250000) ** 2))[:, None] * np.ones(len(a)), r[:, None] * way[:, 1]], -1)
    v, n, t, uv = sheet(g, 0.5 + 0.5 * (r / (r + 120000))[:, None, None] * way); n = np.tile([0, 1.0, 0], (len(v), 1)); f = np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]])[:, 1].sum(); p.add({'name': 'cloud_deck'}, (v, n, t if f > 0 else t[:, ::-1], uv)); p.write('cockpit_deck')


if __name__ == '__main__':
    lot.OUT = sys.argv[1]; assert np.allclose(at(1920, 1080, 2.0), (0, 0, -2)) and abs(horizon([(0, 1080), (3840, 1080)])[1]) < 1e-6, 'the middle of the picture lies straight ahead'
    cabin(); lights(); deck()
