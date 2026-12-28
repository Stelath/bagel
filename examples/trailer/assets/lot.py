"""lot.py TEXTURES OUT_FOLDER [NAME…]: a dirt lot with a take-off ramp and a landing beside it, a crane that holds a measuring pole,
and what stands about. The ramp's foot is at 0 and it goes up along -z; x to the right, y up, metres."""
import os
import sys
import cv2
import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates
import glb
from sculpt import boxed, surface, text

TEXTURES, OUT = (sys.argv + ['', ''])[1:3]
DECALS = os.environ.get('DECALS', '')


class Parts:
    """Triangles by material; `add` lays its texture on from the side each faces, `tile` metres to a copy."""
    def __init__(s): s.of = {}
    def add(s, material, shape, tile=1.0):
        v, n, t = shape[:3]
        s.of.setdefault(id(material), []).append(boxed(v, n, t, material, tile) if len(shape) == 3 else (v, n, shape[3], t, material))
    def write(s, name):
        out = []
        for ps in s.of.values():
            at = np.cumsum([0] + [len(p[0]) for p in ps]); out.append((*(np.concatenate([p[k] for p in ps]) for k in range(3)), np.concatenate([p[3] + a for p, a in zip(ps, at)]), ps[0][4]))
        glb.write(f'{OUT}/{name}.glb', out); print(name, sum(len(p[3]) for p in out), 'triangles', flush=True)


def turn(yaw=0, pitch=0, roll=0):
    """Degrees to the right, up and clockwise, as the example's own `turned`."""
    a, b, c = np.radians([-yaw, pitch, -roll]); s, k = np.sin, np.cos
    return np.array([[k(a), 0, s(a)], [0, 1, 0], [-s(a), 0, k(a)]]) @ np.array([[1, 0, 0], [0, k(b), -s(b)], [0, s(b), k(b)]]) @ np.array([[k(c), -s(c), 0], [s(c), k(c), 0], [0, 0, 1]])


def box(at, size, m=np.eye(3), edge=0.0):
    v, n, t = [], [], []
    for a in range(3):
        for s in (-1, 1):
            b, c = (a + 1) % 3, (a + 2) % 3; q = np.zeros((4, 3)); q[:, a] = s; q[:, b] = np.array([-1, 1, 1, -1]) * s; q[:, c] = [-1, -1, 1, 1]
            w = np.zeros(3); w[a] = s; t += [[len(v), len(v) + 1, len(v) + 2], [len(v), len(v) + 2, len(v) + 3]]; v += list(q * np.array(size) / 2); n += [w] * 4
    return np.array(v) @ m.T + at, np.array(n) @ m.T, np.array(t)


def pipe(path, r, k=10):
    path = np.array(path, float); r = np.broadcast_to(r, len(path)); v, n, side = [], [], None
    for i, p in enumerate(path):
        w = path[min(i + 1, len(path) - 1)] - path[max(i - 1, 0)]; w /= np.linalg.norm(w); side = np.cross(w, [0, 1.0, 0] if abs(w[1]) < 0.9 else [1.0, 0, 0]) if side is None else side - w * (side @ w); side /= np.linalg.norm(side); up = np.cross(w, side)
        a = np.linspace(0, 2 * np.pi, k, endpoint=False)[:, None]; o = np.cos(a) * side + np.sin(a) * up; v.append(p + r[i] * o); n.append(o)
    m = len(path); t = [q for i in range(m - 1) for j in range(k) for q in ([i * k + j, i * k + (j + 1) % k, (i + 1) * k + (j + 1) % k], [i * k + j, (i + 1) * k + (j + 1) % k, (i + 1) * k + j])]
    for i, s in ((0, -1), (m - 1, 1)): t += [[i * k, i * k + j, i * k + j + 1][::s] for j in range(1, k - 1)]
    return np.concatenate(v), np.concatenate(n), np.array(t)


def sheet(p, uv=None, flip=False):
    """A grid of points (rows, columns, 3), its front on the side that columns x rows face."""
    p = np.asarray(p, float); m, k = p.shape[:2]; n = np.cross(np.gradient(p, axis=1), np.gradient(p, axis=0)); n /= np.linalg.norm(n, axis=-1, keepdims=True) + 1e-9; i = np.arange(m * k).reshape(m, k)
    t = np.concatenate([np.stack([i[:-1, :-1], i[:-1, 1:], i[1:, 1:]], -1).reshape(-1, 3), np.stack([i[:-1, :-1], i[1:, 1:], i[1:, :-1]], -1).reshape(-1, 3)])
    if flip: n, t = -n, t[:, ::-1]
    return (p.reshape(-1, 3), n.reshape(-1, 3), t) if uv is None else (p.reshape(-1, 3), n.reshape(-1, 3), t, np.asarray(uv, float).reshape(-1, 2))


def lumps(n, seed, *sizes):
    """Tiling noise of unit height, lumps of so many to the side."""
    r = np.random.default_rng(seed); out = 0
    for k, a in sizes:
        q = np.pad(r.normal(size=(k, k)).astype(np.float32), 2, mode='wrap'); c = np.arange(n) / n * k + 1.5; out = out + a * cv2.remap(q, *np.meshgrid(np.float32(c + 0.5), np.float32(c + 0.5)), cv2.INTER_CUBIC)
    return out / out.std()


def relief(h, steep):
    n = np.stack([-(np.roll(h, -1, 1) - np.roll(h, 1, 1)) * steep, (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * steep, np.ones_like(h)], -1); n /= np.linalg.norm(n, axis=-1, keepdims=True); return glb.png((n * 127.5 + 128).astype(np.uint8))


def field(seed):
    """Smooth noise anywhere on the plane, about -1 to 1: f(x, z, size)."""
    a = np.random.default_rng(seed).normal(size=(64, 64)).astype(np.float32); a = gaussian_filter(a, 0.6, mode='wrap'); a /= 1.6 * a.std()
    return lambda x, z, size: map_coordinates(a, [np.asarray(z) / size + 17.3 * seed, np.asarray(x) / size + 7.7 * seed], order=3, mode='grid-wrap')


def painted(colour, rough, normal=None, metal=None):
    mr = np.zeros((*np.shape(rough), 3), np.uint8); mr[..., 1] = np.clip(rough, 0.04, 1) * 255
    if metal is not None: mr[..., 2] = np.clip(metal, 0, 1) * 255
    return {'color': glb.png(glb.srgb(colour)), 'rough': glb.png(mr), **({'normal': normal} if normal else {})}


def plain(c, rough=0.6, metal=0.0, dust=0.25, seed=1):
    """Paint or metal that has stood in the dust."""
    n = 512; d = np.clip(0.5 + 0.5 * lumps(n, seed, (4, 0.3), (17, 0.5), (70, 0.6), (200, 0.5)), 0, 1.6)[..., None] * dust
    return painted(np.float32(c) * (1 - np.clip(d, 0, 0.9)) + np.float32(EARTH) * np.clip(d, 0, 0.9), rough + 0.3 * d[..., 0], metal=metal * (1 - np.clip(d[..., 0], 0, 1)))


EARTH = (0.29, 0.145, 0.075)


def tread(paint=None, seed=3):
    """2.4 m of ramp: a sheet of black mesh, ridges in a lattice 24 mm wide, dirt in it and rubber on it; white paint over it for the line."""
    n = 4096; y, x = np.mgrid[0:n, 0:n].astype(np.float32) / n; k = 100
    a, b = np.abs(np.mod((x + y) * k, 1) - 0.5) * 2, np.abs(np.mod((x - y) * k, 1) - 0.5) * 2; ridge = np.maximum(np.clip((a - 0.62) / 0.22, 0, 1), np.clip((b - 0.62) / 0.22, 0, 1)); pit = 1 - ridge
    big = lumps(n, seed, (3, 0.5), (8, 0.6), (23, 0.8), (60, 0.9)); fine = lumps(n, seed + 1, (300, 1), (900, 1)); dirt = np.clip(0.014 + 0.006 * big + 0.012 * fine, 0, 1) * (0.35 + 0.85 * pit)
    c = np.float32((0.026, 0.024, 0.022)) * (0.35 + 1.25 * ridge[..., None]) if paint is None else np.float32(paint) * (0.85 + 0.15 * ridge[..., None])
    worn = np.clip(1.5 + 0.35 * lumps(n, seed + 2, (40, 1), (160, 1), (700, 0.6)), 0, 1)[..., None]
    if paint is not None: c = c * worn + np.float32((0.05, 0.045, 0.042)) * (1 - worn); dirt *= 0.45
    # Tyres go up it: broad soft bands of rubber; scrapes and bent scuffs where something came down, and chips and stones that lie about, pale.
    r = np.random.default_rng(seed); marks = np.zeros((n, n), np.float32); scrape = np.zeros((n, n), np.float32); chips = np.zeros((n, n), np.float32)
    for _ in range(9): x0 = r.uniform(0, n); lean = r.normal(0, 90); cv2.line(marks, (int(x0), -50), (int(x0 + lean), n + 50), float(r.uniform(0.10, 0.35)), int(r.uniform(90, 200)), cv2.LINE_AA)
    marks = cv2.GaussianBlur(marks, (0, 0), 22) * np.clip(0.9 + 0.3 * lumps(n, seed + 5, (12, 1), (90, 0.8)), 0, 1.4)
    for _ in range(110): q = r.uniform(0, n, 2); w = r.normal(0, 1, 2) * [60, 190]; m = q + w / 2 + r.normal(0, 26, 2); cv2.polylines(scrape, [np.int32([(1 - t) ** 2 * q + 2 * t * (1 - t) * m + t * t * (q + w) for t in np.linspace(0, 1, 12)])], False, float(r.uniform(0.15, 0.8)), int(r.integers(1, 4)), cv2.LINE_AA)
    for _ in range(190): q = r.uniform(0, n, 2); w = r.uniform(3, 11); cv2.fillPoly(chips, [np.int32(q + w * np.stack([np.cos(k), np.sin(k)], 1) * r.uniform(0.4, 1.0, (6, 1))) for k in [np.sort(r.uniform(0, 2 * np.pi, 6))]], 1.0, cv2.LINE_AA)
    sheets = np.kron(r.uniform(0.80, 1.12, (2, 1)), np.ones((n // 2, n)))
    c = c * sheets[..., None] * (1 - dirt[..., None]) + np.float32(EARTH) * 0.75 * dirt[..., None]; c *= 1 - 0.45 * np.clip(marks, 0, 1)[..., None]; c += (0.13 * scrape * ridge)[..., None]; c = c * (1 - 0.8 * chips[..., None]) + 0.8 * chips[..., None] * np.float32((0.42, 0.33, 0.25))
    # The sheets it is made of end every 1.2 m, in a seam with screws.
    seam = np.exp(-(np.minimum(np.mod(y * 2, 1), 1 - np.mod(y * 2, 1)) / 0.0022) ** 2); c *= 1 - 0.8 * seam[..., None]
    h = ridge - 0.5 * dirt - 1.5 * seam + 2.0 * chips
    return painted(c, 0.55 + 0.35 * dirt + 0.05 * fine * 0.3, relief(h, 0.9))


def board(words, back=(0.018, 0.019, 0.022), ink=(0.75, 0.75, 0.72), w=1024, h=256, rows=1, size=None):
    """A banner with our own name on it, dusty; its whole picture once over."""
    c = np.zeros((h, w, 3), np.float32) + np.float32(back); size = size or h * 0.42 / rows
    for i, line in enumerate(words): text(c, line, (w * 0.06, h * (i + 0.72) / len(words)), size, ink, 0.18)
    n = 1024; d = np.clip(0.03 + 0.02 * lumps(n, 9, (3, 1), (20, 0.5), (90, 0.4)), 0, 0.8); d = cv2.resize(d, (w, h))[..., None]
    side = 2 ** int(np.log2(max(w, h))); c = cv2.resize(c * (1 - d) + np.float32(EARTH) * d, (side, side), interpolation=cv2.INTER_AREA)
    return painted(c, np.full((64, 64), 0.6, np.float32))


def quad(a, b, c, d):
    """A picture from corner `a` (its left foot) round by `b` (right foot), `c` and `d`."""
    v = np.array([a, b, c, d], float); n = np.cross(v[1] - v[0], v[3] - v[0]); n /= np.linalg.norm(n)
    return v, np.tile(n, (4, 1)), np.array([[0, 1, 2], [0, 2, 3]]), np.array([[0, 1], [1, 1], [1, 0], [0, 0]], float)


def truss(parts, metal, a, b, w=0.35, step=0.5):
    """A square girder from `a` to `b` of pipes."""
    a, b = np.array(a, float), np.array(b, float); way = b - a; far = np.linalg.norm(way); way /= far; u = np.cross(way, [0, 1.0, 0] if abs(way[1]) < 0.9 else [1.0, 0, 0]); u /= np.linalg.norm(u); v = np.cross(way, u); c = [(u * i + v * j) * w / 2 for i, j in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
    for q in c: parts.add(metal, pipe([a + q, b + q], 0.024, 8))
    m = max(int(far / step), 1)
    for k in range(m):
        for i in range(4): parts.add(metal, pipe([a + way * far * k / m + c[(i + k) % 4], a + way * far * (k + 1) / m + c[(i + k + 1) % 4]], 0.012, 6))


# The take-off: how its slope grows along it (radians at s metres: BEND[0] s + BEND[1] s^2), its edges, its length, and the lower one beside it.
BEND, EDGES, LONG = (0.1366, -0.0039), (-3.527, 5.473), 17.0
LOWER = dict(bend=(0.132, 0.0), left=-5.949, right=-2.55, long=9.755, z=-1.456)
# A sheet of the mat: metres across and up the tile of materials/ramp_mat.zig, the holes in it, and how high its strands stand.
MAT, HOLES, HIGH = (9.0, 17.0), (108, 468), 0.008


def along(bend, s, z=0.0):
    """A sheet that lies level up to 0 and curves up from there along -z: height, place and slope at `s` metres."""
    t = np.linspace(min(s.min(), 0), max(s.max(), 0.01), 6000); a = np.where(t > 0, bend[0] * t + bend[1] * t * t, 0); step = np.diff(t, prepend=t[0]); y, d = np.cumsum(np.sin(a) * step), np.cumsum(np.cos(a) * step); y0, d0 = np.interp(0, t, y), np.interp(0, t, d)
    return np.interp(s, t, y) - y0, z - (np.interp(s, t, d) - d0), np.interp(s, t, a)


def raised(bend, left, right, lo, hi, z=0.0, shift=0, fine=True, up=0):
    """The mat on such a sheet with its strands in the shape: each rises out of the hole below it, widest where two meet, and breaks off at its crest; earth has filled those along the first seam. `shift` and `up` holes along the tile and up it."""
    w, h = MAT[0] / HOLES[0], MAT[1] / HOLES[1]; at = np.array([0, 0.50, 0.80, 0.96] if fine else [0, 0.90]); k = len(at); u, v = np.meshgrid(np.arange(int(round((right - left) / w * 2)) + 1), np.arange(int(np.ceil(lo / h * 2)), int(hi / h * 2)))
    ok = (u + v) % 2 == 0; u, v = u[ok], v[ok]; i, j = (v + u) // 2, (v - u) // 2; a, b = (g.reshape(-1) for g in np.meshgrid(np.arange(k), np.arange(k), indexing='ij'))
    P, Q = (i[:, None] * k + a), (j[:, None] * k + b); quads = np.stack([np.stack([P, Q], -1), np.stack([P + 1, Q], -1), np.stack([P + 1, Q + 1], -1), np.stack([P, Q + 1], -1)], 2).reshape(-1, 4, 2); low = quads.min((0, 1)); span = int(quads[..., 1].max() - low[1] + 1)
    key, index = np.unique((quads[..., 0] - low[0]) * span + quads[..., 1] - low[1], return_inverse=True); index = index.reshape(-1, 4); P, Q = key // span + low[0], key % span + low[1]; p, q = P // k + at[P % k], Q // k + at[Q % k]
    x, s, high = (p - q) / 2 * w, (p + q) / 2 * h, HIGH * (lambda r: r * r * (3 - 2 * r))(np.clip((np.maximum(at[P % k], at[Q % k]) + 0.5 * (np.minimum(at[P % k], at[Q % k]) - 0.5) - 0.30) / 0.50, 0, 1)); full = np.clip((0.036 - np.abs(s - 0.43)) / 0.010, 0, 1); high = high * (1 - full) + (HIGH * 1.3 + 0.0025 * np.sin(61 * x) * np.sin(23 * x + 1)) * full; y, d, e = along(bend, s, z)
    g = np.stack([left + x, y + high * np.cos(e), d + high * np.sin(e)], 1); t = np.concatenate([index[:, [0, 1, 2]], index[:, [0, 2, 3]]]); f = np.cross(g[t[:, 1]] - g[t[:, 0]], g[t[:, 2]] - g[t[:, 0]]); n = np.zeros_like(g)
    for c in range(3):
        for o in range(3): n[:, o] += np.bincount(t[:, c], f[:, o], len(g))
    return g, n / np.linalg.norm(n, axis=1, keepdims=True), t, np.stack([(x + shift * w) / MAT[0], -(s + up * h) / MAT[1]], 1)


def trim(parts, left, right, bend, lo, hi, z=0.0, wide=0.018):
    """The flat strips that hold such a mat down along both its edges, earth on them; they cover half a hole that the strands stand out."""
    out = MAT[0] / HOLES[0] / 2 + 0.004
    m = plain((0.022, 0.018, 0.017), 0.85, dust=0.03); s = np.linspace(lo, hi, 240); y, d, e = along(bend, s, z); up = np.stack([0 * e, np.cos(e), np.sin(e)], 1); mid = np.stack([0 * y, y, d], 1)
    for x, k in ((left, 1), (right, -1)):
        g = np.stack([mid + [x + a, 0, 0] + up * h for a, h in ((-out * k, -0.02), (-out * k, HIGH + 0.003), (wide * k, HIGH + 0.003))], 1); parts.add(m, sheet(g, flip=k < 0), 1.5)


def quarter(parts, face, side, metal, left, right, bend, long, z=0.0):
    """A take-off along such a sheet from the ground at `z`, and what holds it up. `face` lays its own skin on it by points and metres across and along."""
    s = np.linspace(0, long, 90); y, d, e = along(bend, s, z); prof = np.stack([y, d], 1); inner = prof + 0.10 * np.stack([-np.cos(e), -np.sin(e)], 1); wide, x = right - left, (left + right) / 2; sweep = lambda u, r: np.stack([np.stack([np.full(len(r), x + q), r[:, 0], r[:, 1]], -1) for q in u], 1)
    if face: face(lambda u: sweep(u, prof), s)
    # Its underside, a rim along each edge and the lip, ribs beneath and a tower at the back.
    parts.add(side, sheet(sweep((-wide / 2, wide / 2), inner), flip=True), 1.5)
    for k in (-1, 1): parts.add(side, sheet(np.stack([sweep((k * wide / 2,), r)[:, 0] for r in (prof, inner)], 1), flip=k > 0), 1.5)
    top = prof[-1]; deep = 1.6
    for k in np.linspace(-1, 1, 4):
        xs = x + k * (wide / 2 - 0.12); ring = [(xs, a - 0.10, q) for a, q in inner[::6]]; parts.add(metal, pipe(ring, 0.03, 8))
        for back in (0.25, deep): parts.add(metal, pipe([(xs, -0.3, top[1] - back), (xs, top[0] - (0.1 if back < 1 else 0.0), top[1] - back)], 0.03, 8))
        steps = np.linspace(0.3, top[0] - 0.2, 6)
        for i in range(5): parts.add(metal, pipe([(xs, steps[i], top[1] - (0.25 if i % 2 else deep)), (xs, steps[i + 1], top[1] - (deep if i % 2 else 0.25))], 0.02, 6)); parts.add(metal, pipe([(xs, steps[i], top[1] - 0.25), (xs, steps[i], top[1] - deep)], 0.018, 6))
        for a in np.linspace(0.8, top[0] - 0.8, 6):
            z1 = np.interp(a, prof[:, 0], prof[:, 1]); parts.add(metal, pipe([(xs, a, z1 - 0.12), (xs, max(a - 0.9, 0.1), top[1] - 0.25)], 0.02, 6)); parts.add(metal, pipe([(xs, a, z1 - 0.12), (xs, a, top[1] - 0.25)], 0.02, 6))
    for a in np.linspace(0.4, top[0] - 0.2, 7):
        for back in (0.25, deep): parts.add(metal, pipe([(left + 0.12, a, top[1] - back), (right - 0.12, a, top[1] - back)], 0.02, 6))
    parts.add(side, box((x, top[0] - 0.09, top[1] - 0.9), (wide, 0.06, 1.7)), 1.5)


# The landing: the middle of its ridge, its turn, and how it falls towards +z, its foot under the earth.
LANDING = dict(at=(-15.85, -12.3), yaw=-1.0, wide=14.5, high=10.98, low=0.5, run=9.05)


def ribbon(parts, material, points, wide, up):
    """A flat strip through `points`, `wide` metres, that faces `up`: a mark, a tape, a strap."""
    p = np.asarray(points, float); way = np.gradient(p, axis=0); o = np.cross(way, up); o *= np.reshape(wide, (-1, 1)) / 2 / np.linalg.norm(o, axis=1, keepdims=True); parts.add(material, sheet(np.stack([p - o, p + o], 1)))


def ramps():
    p = Parts(); mat, flat = {'name': 'ramp_mat_raised'}, {'name': 'ramp_mat', 'factor': (0.77, 1.05, 2.0)}; side, metal = plain((0.016, 0.016, 0.018), 0.7, dust=0.05), plain((0.03, 0.03, 0.032), 0.5, 0.6, 0.35, 5); pale, gold, sea = (0.68, 0.68, 0.65), (0.62, 0.40, 0.05), (0.10, 0.45, 0.42)
    # Level mats before it, as dusty as its foot, then the strands ever plainer the farther up.
    half = 61 * MAT[1] / HOLES[1]  # the level mats show the foot's part of the tile, past its first seam's earth
    for lo, hi, fine, up in ((-4.5, -half, True, 140), (-half, 0, True, 76), (0, 6.98, True, 0), (6.93, LONG, False, 0)): p.add(mat, raised(BEND, *EDGES, lo, hi, fine=fine, up=up))
    quarter(p, None, side, metal, *EDGES, BEND, LONG)
    trim(p, *EDGES, BEND, -4.5, LONG); trim(p, LOWER['left'], LOWER['right'], LOWER['bend'], -0.35, LOWER['long'], LOWER['z'])
    L = LOWER; p.add(mat, raised(L['bend'], L['left'], L['right'], -0.35, L['long'], L['z'], 52, False)); quarter(p, None, side, metal, L['left'], L['right'], L['bend'], L['long'], L['z'])
    s = np.array([15.85, 16.75]); y, d, e = along(BEND, s); up = np.array([0, np.cos(e[0]), np.sin(e[0])]); q = quad(*((x, y[k], d[k]) + 0.02 * up for x, k in ((1.75, 0), (4.92, 0), (4.92, 1), (1.75, 1)))); p.add(board(['BAGEL RAMPS'], h=290, w=1024, size=88), q)
    # The landing: a flat deck on legs, down towards +z, its foot in a bank of dirt.
    L = LANDING; m = turn(L['yaw']); place = lambda q: np.asarray(q, float) @ m.T + [L['at'][0], 0, L['at'][1]]; w, h, low, run = L['wide'], L['high'], L['low'], L['run']
    slope = np.array([0, low - h, run]); far = np.linalg.norm(slope); slope /= far; up = np.array([0, run, h - low]) / far; on = lambda x, d, lift=0.0: np.array([0, h, 0]) + slope * d + np.array([1.0, 0, 0]) * x + up * lift; t, u = np.linspace(0, far, 30), np.linspace(-w / 2, w / 2, 20)
    lay = lambda m_, shape: p.add(m_, (place(shape[0]), shape[1] @ m.T, *shape[2:]))
    # Two widths of the mat, clear of the tile's white line.
    for a, b in ((-w / 2, 0), (0, w / 2)): u = np.linspace(a, b, 12); lay(flat, sheet([[on(x, d) for x in u] for d in t], [[((x - a + 4.2) / MAT[0], d / MAT[1] + 0.3 * (a < 0)) for x in u] for d in t], flip=True))
    for x in (-w / 2, w / 2): lay(metal, pipe([on(x, 0, -0.03), on(x, far, -0.03)], 0.04, 8))
    q = quad(*(place(k) for k in ((w / 2, 3.0, -0.02), (-w / 2, 3.0, -0.02), (-w / 2, h, -0.02), (w / 2, h, -0.02)))); p.add(side, q[:3], 1.5)
    # Marks on it: a tape along the ridge, joints, the arcs that tyres leave where they come down, two banners.
    r = np.random.default_rng(14); mark = lambda m_, pts, wide: (lambda q: ribbon(p, m_, place(q), wide, m @ up))(np.array(pts)); tape, white, rubber = plain((0.62, 0.36, 0.02), 0.6), plain((0.60, 0.56, 0.44), 0.6), plain((0.012, 0.011, 0.011), 0.55, dust=0.12)
    mark(tape, [on(x, 0.10, 0.015) for x in np.linspace(-w / 2, w / 2, 9)], 0.14); mark(rubber, [on(x, 10.15, 0.012) for x in np.linspace(-w / 2, w / 2, 9)], 0.035)
    for d in np.arange(0.4, 10.0, 0.42):
        if r.uniform() < 0.8: mark(white, [on(w / 2 - 1.55 + 0.01 * r.normal(), d + k, 0.012) for k in (0, 0.10 + 0.22 * r.uniform())], 0.045)
    for k in range(17):
        x, d, wide, tall, a = -3.6 + 5.4 * r.uniform(), 4.0 + 5.8 * r.uniform(), r.uniform(1.2, 2.6), r.uniform(0.7, 1.7), np.linspace(0.05, r.uniform(1.8, 3.0), 26); mark(rubber, [on(x + wide * np.cos(c), d - tall * np.sin(c), 0.012 + 0.0006 * k) for c in a], r.uniform(0.06, 0.17) * np.sin(np.linspace(0.25, 3.0, 26)) ** 0.5)
    lie = lambda x0, x1, d0, d1: quad(*(place(on(x, d, 0.02)) for x, d in ((x0, d1), (x1, d1), (x1, d0), (x0, d0)))); p.add(BANNER[1], lie(-5.6, -2.2, 3.1, 3.7)); p.add(BANNER[2], lie(-5.6, -2.7, 4.8, 5.4))
    # Its right side is cloth with names on it, cut to the slope and laced to the frame under it.
    foot = 2.9; low_, run_ = foot, run * (h - foot) / (h - low); art = np.zeros((2048, 2048, 3), np.float32) + np.float32((0.012, 0.027, 0.060)); at = lambda z, y: (2048 - z / run_ * 2048, (h - y) / (h - foot) * 2048)
    for y, z, size, words, ink in ((h - 3.35, 0.7, 118, 'BAGEL', pale), (h - 4.15, 0.7, 92, 'NO ENGINE', pale), (h - 5.0, 0.7, 104, 'BUT OURS', pale), (h - 5.95, 0.7, 104, 'BAGEL HIGH AIR', gold), (h - 6.95, 0.7, 118, 'BUILT BY HAND', pale)): wide = cv2.getTextSize(words, cv2.FONT_HERSHEY_DUPLEX, size / 21.0, int(size * 0.17))[0][0]; x_, y_ = at(z, y); text(art, words, (x_ - wide, y_), size, ink, 0.12)
    # A ring with a bite out of it, under the lip.
    o = at(1.0, h - 1.7); o = (int(o[0]), int(o[1])); cv2.ellipse(art, o, (130, 190), 0, -30, 285, gold, 66, cv2.LINE_AA)
    for k in range(9): a_ = np.radians(-10 + 33 * k); cv2.circle(art, (int(o[0] + 130 * np.cos(a_)), int(o[1] + 190 * np.sin(a_))), 7, (0.7, 0.66, 0.5), -1, cv2.LINE_AA)
    d = np.clip(0.012 + 0.005 * lumps(2048, 9, (5, 1), (40, 0.5), (300, 0.5)) , 0, 0.8)[..., None]; crease = lumps(2048, 11, (4, 1), (9, 0.7), (30, 0.2)); art = painted(art * (1 - d) + np.float32(EARTH) * d, np.full((64, 64), 0.55, np.float32), relief(crease, 14.0))
    # Slack between its laces, with folds that run from the corners.
    f = field(33); c, b = np.meshgrid(np.linspace(0, 1, 120), np.linspace(0, 1, 120)); y = h - (h - foot) * b; z = run_ * b * c; loose = 4 * b * (1 - b) * np.minimum(1, 4 * c * (1 - c)); g = np.stack([w / 2 + 0.02 + 0.05 * loose + 0.03 * loose * f(b * 4 + 2 * c, c * 5, 0.9) + 0.012 * np.sin(b * 95) * np.exp(-((1 - c) * 14)), y, z], -1); lay(art, (lambda q: q if q[1][:, 0].mean() > 0 else sheet(g, np.stack([1 - z / run_, b], -1), flip=True))(sheet(g, np.stack([1 - z / run_, b], -1))))
    # What stands under it: scaffold pipes and old beams.
    wood = plain((0.23, 0.13, 0.065), 0.85, dust=0.4, seed=7); r = np.random.default_rng(15)
    for z in np.arange(0.2, run_ + 0.6, 0.75):
        for x in (w / 2 - 0.15, w / 2 - 2.2, w / 2 - 4.6): lay(metal, pipe([(x, 1.2, z), (x, min(h - (h - low) / run * z, foot + 1.2) - 0.1, z)], 0.026, 8))
        for a, b in ((0, 0.75), (0.75, 0)): lay(metal, pipe([(w / 2 - 0.2, 1.9, z + a), (w / 2 - 0.2, foot, z + b)], 0.018, 6))
    for y in (1.95, 2.4, 2.85): lay(metal, pipe([(w / 2 - 0.15, y, 0), (w / 2 - 0.15, y, run_ + 0.5)], 0.022, 6))
    for z in (0.9, 2.1, 3.0, 4.6, 5.3): v, n, t_ = box((w / 2 - 0.55 - r.uniform(0, 0.4), 2.3, z), (0.22, 2.0, 0.24), turn(0, r.uniform(-32, 32), 0)); lay(wood, (v, n, t_))
    p.write('ramps')


def lattice(paint=False, seed=71):
    """2.4 m of expanded sheet close up: strands 4 mm high about holes 48 mm wide and 28 long, their tops scuffed, a little sand in the holes, a flat strip screwed
    over each joint; for the line, white paint worn to grey."""
    n = 4096; y, x = np.mgrid[0:n, 0:n].astype(np.float32) / n; r = np.random.default_rng(seed); big, mid, fine = lumps(n, seed, (3, 0.5), (9, 0.7), (26, 0.6)), lumps(n, seed + 1, (90, 1), (230, 0.7)), lumps(n, seed + 2, (700, 1), (1600, 0.8))
    # Lines that cross in flat diamonds: how near the next of either family is, in halves of a hole.
    p, q = np.abs(np.mod(x * 50 + y * 85, 1) - 0.5) * 2, np.abs(np.mod(x * 50 - y * 85, 1) - 0.5) * 2; near = np.maximum(p, q); strand = np.clip((near - 0.52 + 0.03 * mid) / 0.22, 0, 1); strand = strand * strand * (3 - 2 * strand)
    sand = np.clip(-0.26 + 0.10 * big + 0.12 * mid + 0.10 * fine, 0, 1) * (1 - strand); bare = np.clip((near - 0.80) / 0.2, 0, 1) * np.clip(0.55 + 0.20 * big + 0.30 * mid, 0, 1)
    c = np.float32((0.026, 0.026, 0.027)) * (0.12 + 0.88 * strand[..., None]) * (1 + 0.16 * big[..., None]); c = c * (1 - 0.8 * bare[..., None]) + np.float32((0.085, 0.082, 0.078)) * 0.8 * bare[..., None]
    if paint: left = np.clip(1.0 + 0.10 * big + 0.12 * mid, 0, 1) * np.clip(strand * 1.3 - 0.05, 0, 1); tone = np.clip(0.86 + 0.13 * lumps(n, seed + 5, (5, 1), (17, 0.8), (50, 0.6)), 0.35, 1.05); c = c * (1 - left[..., None]) + np.float32((0.66, 0.655, 0.63)) * (left * tone)[..., None]
    c = c * (1 - 0.7 * sand[..., None]) + np.float32((0.30, 0.17, 0.09)) * 0.7 * sand[..., None]; marks, chips = np.zeros((n, n), np.float32), np.zeros((n, n), np.float32)
    for _ in range(60): o = r.uniform(0, n, 2); w = r.normal(0, 1, 2) * [240, 90]; m = o + w / 2 + r.normal(0, 40, 2); cv2.polylines(marks, [np.int32([(1 - t) ** 2 * o + 2 * t * (1 - t) * m + t * t * (o + w) for t in np.linspace(0, 1, 16)])], False, float(r.uniform(0.2, 0.9)), int(r.integers(1, 5)), cv2.LINE_AA)
    for _ in range(170): o = r.uniform(0, n, 2); w = r.uniform(2, 9) ; cv2.fillPoly(chips, [np.int32(o + w * np.stack([np.cos(k), np.sin(k)], 1) * r.uniform(0.4, 1.0, (6, 1))) for k in [np.sort(r.uniform(0, 2 * np.pi, 6))]], float(r.uniform(0.4, 1)), cv2.LINE_AA)
    c += (0.06 * marks * strand)[..., None]; c = c * (1 - chips[..., None]) + chips[..., None] * np.float32((0.52, 0.45, 0.36)); seam = np.minimum(y, 1 - y) * 2.4; strip = np.clip((0.020 - seam) / 0.001, 0, 1); lip = np.exp(-((seam - 0.0215) / 0.0014) ** 2); own = np.float32((0.60, 0.595, 0.575) if paint else (0.050, 0.050, 0.052)) * (1 + 0.10 * mid + 0.05 * fine)[..., None]; c = c * (1 - strip[..., None]) + own * strip[..., None]; c *= 1 - 0.85 * lip[..., None]; down = np.minimum(np.minimum(x, 1 - x), np.abs(y - 0.5)) * 2.4
    joint = np.exp(-(down / 0.0025) ** 2) * (1 - strip); c *= 1 - 0.8 * joint[..., None]; screws = np.hypot((np.mod(x * 8, 1) - 0.5) / 8 * 2.4, seam) < 0.006; c[screws] = (0.30, 0.29, 0.28)
    h = 5.0 * strand + 0.8 * sand * (1 + 0.3 * fine) + 2.5 * chips - 3.0 * joint; h = h * (1 - strip) + strip * (7.0 + 0.2 * mid) + 1.5 * screws; h = cv2.GaussianBlur(h, (0, 0), 0.8); return painted(c, np.clip(0.62 + 0.25 * sand - 0.16 * bare - 0.12 * strip, 0.3, 1), relief(h, 0.85))


SOIL = (1.25, 0.98, 0.86)
EYE = np.array([0.741, 1.096, -0.682])
def polar(az, el, far): a, e = np.radians([az, el]); return EYE + far * np.array([np.sin(a) * np.cos(e), np.sin(e), -np.cos(a) * np.cos(e)])


def pebble(r, k=3, cuts=5, deep=(0.72, 0.95)):
    """A clod: a ball of 20 * 4^k triangles knocked out of round and broken along `cuts` planes, `deep` of its half from its middle."""
    g = (1 + 5 ** 0.5) / 2; v = np.array([(-1, g, 0), (1, g, 0), (-1, -g, 0), (1, -g, 0), (0, -1, g), (0, 1, g), (0, -1, -g), (0, 1, -g), (g, 0, -1), (g, 0, 1), (-g, 0, -1), (-g, 0, 1)], float); t = np.array([(0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11), (1, 5, 9), (5, 11, 4), (11, 10, 2), (10, 7, 6), (7, 1, 8), (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8), (3, 8, 9), (4, 9, 5), (2, 4, 11), (6, 2, 10), (8, 6, 7), (9, 8, 1)])
    for _ in range(k):
        e = np.sort(np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]]), 1); u, i = np.unique(e, axis=0, return_inverse=True); i = i.reshape(3, -1) + len(v); v = np.concatenate([v, v[u].mean(1)]); t = np.concatenate([np.stack(q, 1) for q in ((t[:, 0], i[0], i[2]), (t[:, 1], i[1], i[0]), (t[:, 2], i[2], i[1]), (i[0], i[1], i[2]))])
    v /= np.linalg.norm(v, axis=1, keepdims=True); out = np.ones(len(v))
    for size, much, count in ((1.0, 0.30, 9), (0.45, 0.12, 30), (0.2, 0.05, 90)): c = r.normal(size=(count, 3)); c /= np.linalg.norm(c, axis=1, keepdims=True); out += much * (np.exp(-((v[:, None] - c) ** 2).sum(-1) / size ** 2) * r.normal(size=count)).sum(1)
    # Broken along planes, as dry earth breaks.
    for _ in range(cuts): w = r.normal(size=3); w /= np.linalg.norm(w); out = np.minimum(out, r.uniform(*deep) / np.maximum(v @ w, 0.05))
    v = v * out[:, None] * r.uniform(0.6, 1.0, 3); n = np.zeros_like(v); f = np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]]); [np.add.at(n, t[:, j], f) for j in range(3)]; return v, n / np.linalg.norm(n, axis=1, keepdims=True), t


def clod(r, kind, spot, size, e=0.05):
    """One of `pebble`'s, `size` metres, on ground that `spot(a, b)` gives about it, as its slope lies."""
    a, b = spot(e, 0) - spot(-e, 0), spot(0, e) - spot(0, -e); up = unit_(np.cross(a, b)); up = up * np.sign(up[1]); flat = r.uniform(0.5, 0.9); u = unit_(np.cross(up, r.normal(size=3))); m = np.stack([u, up, np.cross(u, up)], 1) @ turn(0, *r.normal(0, 14, 2)); v = kind[0] * [1, flat, 1] * size; n = kind[1] / [1, flat, 1]; n /= np.linalg.norm(n, axis=1, keepdims=True)
    return v @ m.T + spot(0, 0) + up * 0.50 * flat * size, n @ m.T, kind[2], (kind[0][:, [0, 2]] * size + r.uniform(0, 2, 2)) / 2.07


def joined(many):
    at = np.cumsum([0] + [len(q[0]) for q in many]); return tuple(np.concatenate(k) for k in ([q[0] for q in many], [q[1] for q in many], [q[2] + a for q, a in zip(many, at)], [q[3] for q in many]))


def takeoff():
    """What stands about the one who sits at the foot of the ramp: about his own place, for his bike faces -z. The ramp goes up behind him, mats lie before it, a bank of
    earth beside them carries another ramp, and a banner hangs between."""
    p = Parts(); deck, line, side, metal = lattice(), lattice(True, 81), plain((0.016, 0.016, 0.018), 0.7, dust=0.05), plain((0.03, 0.03, 0.032), 0.5, 0.6, 0.35, 5); q = Parts(); 
    def face(x, line_):
        def lay(sweep, s):
            for lo, hi, w in ((-2.4, -0.42, deck), (-0.42, 0.42, line), (0.42, 2.4, deck)) if line_ else ((-2.4, 2.4, deck),): u = np.linspace(lo, hi, 9); q.add(w, sheet(sweep(u), np.stack(np.broadcast_arrays(u / 2.4, -s[:, None] / 2.4), -1)))
        return lay
    for x in (0.0, 4.8): quarter(q, face(x, x == 0), side, metal, x - 2.4, x + 2.4, (1 / 6.2, 0.0), 9.3)
    m = turn(-109); foot = EYE * [1, 0, 1] + m @ np.array([-0.69, 0, -0.32])
    for ps in q.of.values():
        for v, n, uv, t, w in ps: s = v @ m.T + foot; p.of.setdefault(id(w), []).append((s, n @ m.T, uv, t, w))
    # The line and the mats run on over level ground.
    for lo, hi, w in ((-2.4, -0.42, deck), (-0.42, 0.42, line), (0.42, 7.2, deck)):
        g = np.stack(np.meshgrid(np.linspace(lo, hi, 9), np.linspace(0, 6.2, 9)), -1); v = np.stack([g[..., 0], 0 * g[..., 0], g[..., 1]], -1) @ m.T + foot; p.add(w, sheet(v, g / 2.4, flip=True))
    bank(p); r = np.random.default_rng(77)
    # The other ramp, up on the bank, and a string of lamps along its edge.
    a, b, c, d = polar(-179, 3.0, 6.8), polar(-161.5, 5.0, 8.4), polar(-151.5, 33, 13.5), polar(-164, 33, 12.0); t, u = np.meshgrid(np.linspace(0, 1, 40), np.linspace(0, 1, 40), indexing='ij'); bow = -0.9 * np.sin(np.pi * t)[..., None] * unit_(np.cross(b - a, d - a)); g = (a + (b - a) * u[..., None]) * (1 - t[..., None]) + (d + (c - d) * u[..., None]) * t[..., None] + bow; uv = np.stack([u * np.linalg.norm(b - a), -t * np.linalg.norm(d - a)], -1) / 2.4; flat = tread(); s = sheet(g, uv); s = s if s[1].mean(0) @ (EYE - a) > 0 else sheet(g, uv, flip=True); p.add(flat, s)
    edge = g[:, -1] + 0.03 * unit_(EYE - b); lamps = plain((0.62, 0.70, 0.64), 0.35, dust=0.02); cord = plain((0.03, 0.20, 0.10), 0.5, dust=0.05); p.add(cord, pipe(edge, 0.012, 8)); [p.add(lamps, pipe([k - [0, 0.02, 0], k + [0, 0.02, 0]], 0.020, 10)) for k in np.stack([np.interp(np.linspace(0, 1, 110), np.linspace(0, 1, 40), edge[:, i]) for i in range(3)], 1)]
    # Cloth hung from above, drawn into folds from its eyelets.
    a, b = polar(-161.5, 3, 8.6), polar(-133, 3, 8.6); up = np.array([0, 6.2, 0]); u, v = np.meshgrid(np.linspace(0, 1, 260), np.linspace(0, 1, 320)); out = unit_(np.cross(b - a, up)); out = out * np.sign(out @ (EYE - a)); f = lambda s_, k: map_coordinates(gaussian_filter(np.random.default_rng(k).normal(size=(64, 64)), 1.2, mode='wrap') * 4, [(v * s_[0]) % 64, (u * s_[1]) % 64], order=3, mode='grid-wrap')
    fold = 0.055 * np.sin(2 * np.pi * (u * 5.5 + 0.35 * f((3, 3), 1))) * (0.35 + 0.65 * v) + 0.045 * f((7, 9), 2) + 0.016 * f((16, 30), 3); g = a + (b - a) * u[..., None] + up * v[..., None] + out * fold[..., None]; art = cv2.cvtColor(cv2.imread(f'{DECALS}/banner.png'), cv2.COLOR_BGR2RGB).astype(np.float32) / 255; art = cv2.resize(art, (2048, 2048)) ** 2.2; uv = np.stack([0.04 + 0.92 * u, 1.02 - 0.95 * v], -1)
    s = sheet(g, uv); s = s if s[1].mean(0) @ out > 0 else sheet(g, uv, flip=True); p.add(painted(art, np.full((64, 64), 0.5, np.float32)), s); p.write('takeoff')


def unit_(v): return np.asarray(v, float) / np.linalg.norm(v)
def unit_rows(v): return v / np.linalg.norm(v, axis=1, keepdims=True)


def bank(p):
    """The heap of earth: its foot runs off from beside the lens; pushed up and trodden smooth, with a crust that broke into plates and clods, which lie in bands and at its foot."""
    m = turn(-109); way, out = m @ np.array([0, 0, -1.0]), m @ np.array([-1.0, 0, 0]); o = EYE * [1, 0, 1] + out * 3.09; t = np.concatenate([np.arange(-3.0, 6.5, 0.011), 6.5 * 1.0045 ** np.arange(1, 110)]); s = np.arange(-0.5, 4.6, 0.012); S, T = np.meshgrid(s, t); r = np.random.default_rng(61)
    f = lambda size, k, a, b: field(k)(a, b, size); picture = lambda wide, a, b: cv2.remap(cv2.GaussianBlur(cv2.imread(f'{TEXTURES}/dirt_floor/disp.jpg', 0).astype(np.float32) / 255, (0, 0), 2), np.float32(np.mod(a / wide, 1) * 4095), np.float32(np.mod(-b / wide, 1) * 4095), cv2.INTER_LINEAR)
    # Where the crust has come off: long patches across the slope, a hand deep at their upper edge.
    broken = lambda S, T: np.clip((f(0.6, 11, S * 1.5 + 0.35 * T, T * 0.55) + 0.35 * f(0.22, 12, S, T) + 0.12 * f(0.05, 13, S, T) + 0.05) * 5, 0, 1)
    def height(S, T):
        x = S - 0.07 * f(1.3, 1, S, T) - 0.02 * f(0.30, 2, S, T); low = 6.2 * (1 - np.cos(np.clip((T - 0.32) / 6.2, 0, 1.2))); high = 0.80 + 0.34 * np.minimum(T, 6) + 0.07 * f(2.6, 3, S, T); rise = np.clip((T + 3.0) / 3.4, 0, 1); high = np.maximum(high * rise, low + 0.3); k = np.clip(x / 1.15, 0, 5); h = low + (high - low) * (1 - np.exp(-1.6 * k - 0.6 * k * k)) + 0.05 * np.clip(x - 1.6, 0, 3); on = np.clip(x / 0.25, 0, 1)
        return h + on * (0.035 * f(0.55, 5, S, T) + 0.014 * f(0.16, 6, S, T) - broken(S, T) * (0.045 + 0.022 * f(0.09, 7, S, T) + 0.012 * f(0.035, 8, S, T))) - 0.02
    h = height(S, T); rock = picture(2.07, S, T) - 0.5; on = np.clip((S + 0.05) / 0.25, 0, 1); g = o + way * T[..., None] + out * S[..., None] + np.array([0, 1.0, 0]) * h[..., None]; g[..., 1] += 0.030 * rock * on; uv = np.stack([S, -T], -1) / 2.07; q = sheet(g, uv, flip=True); q = q if q[1][:, 1].mean() > 0 else sheet(g, uv)
    earth, damp = surface(TEXTURES, 'dirt_floor', 4096, SOIL), surface(TEXTURES, 'dirt_floor', 4096, tuple(0.66 * k for k in SOIL)); off = broken(S, T).reshape(-1)[q[2]].mean(1) > 0.5; many = []
    for m_, k in ((earth, ~off), (damp, off)): used, index = np.unique(q[2][k], return_inverse=True); p.add(m_, (q[0][used], q[1][used], index.reshape(-1, 3), q[3][used]))
    kinds = [pebble(r, 3 if k < 8 else 1) for k in range(24)]
    while len(many) < 14000:
        k = len(many); size = min(0.0055 * (1 - r.uniform()) ** -0.66, 0.085); a = -1.5 + r.uniform() ** 1.4 * 10; b = r.normal(0.03, 0.10) if k % 5 < 1 else r.uniform(0.05, 2.4) if k % 25 < 24 else -abs(r.normal(0, 0.40))
        if b > 0.12 and broken(np.array([[b]]), np.array([[a]]))[0, 0] < r.uniform(0.05, 0.6) and size > 0.006: continue
        # Plates of crust, thin and lying as the slope does; crumbs any way they fell.
        kind = kinds[r.integers(8)] if size > 0.022 else kinds[8 + r.integers(16)]; spot = lambda da, db: o + way * (a + da) + out * (b + db) + [0, max(float(height(np.array([[b + db]]), np.array([[a + da]]))[0, 0]), 0.0), 0]; many.append(clod(r, kind, spot, size))
    p.add(earth, joined(many))


def mound(x, z):
    """The bank of earth that runs off the landing's foot, without what lies on it: its top falls towards +z and its side, as loose earth lies, to the lower ramp."""
    back = z - 0.23 * np.clip(-8.7 - x, 0, 8); top = np.interp(back, [-16, -13, -5, -3.76, -3.06, -2.19, -1.3, -0.57, 0.03, 1.2, 2.6], [0, 2.2, 2.32, 2.06, 1.86, 1.6, 1.23, 0.92, 0.67, 0.22, 0]) * np.clip((x + 27) / 5, 0, 1)
    s = np.linspace(-0.3, LOWER['long'], 200); y, d, _ = along(LOWER['bend'], s, LOWER['z']); ramp = np.interp(-z, -d, y - 0.05) * (z < LOWER['z']); foot = np.minimum(np.where(x < LOWER['left'], ramp, np.where(z > LOWER['z'] + 0.36, 0, -0.1)), top); side = top - 0.64 * (x + 8.75 + 0.10 * np.sin(1.3 * z) + 0.05 * np.sin(4.1 * z + 1)); k = 0.12
    # The lower of the top and the side, rounded where they meet, then the higher of that and what the side runs out on.
    a = np.clip(0.5 + 0.5 * (side - top) / k, 0, 1); h = side * (1 - a) + top * a - k * a * (1 - a); a = np.clip(0.5 + 0.5 * (h - foot) / k, 0, 1); return foot * (1 - a) + h * a + k * a * (1 - a)


# The lot's earth, trodden and dug up, by the names of the materials that draw it (materials/), metres to a tile; and the sides of `heap`'s finer sheet: left, right, back and front.
TRODDEN, LOOSE, TILE = {'name': 'lot_earth'}, {'name': 'lot_earth_loose'}, 4.0
# Dug from below, the bank is a yellower earth than the lot, which wheels and water have darkened.
DUG = [{**m, 'factor': (1.20, 1.13, 1.20)} for m in (TRODDEN, LOOSE)]; DRIVEN = [{**m, 'factor': (0.62, 0.68, 0.95)} for m in (TRODDEN, LOOSE)]
HEAP = (-21.6, -3.5, -6.6, 8.4)


def inside(x, z):
    """Metres in from the rim of `heap`'s sheet, below 0 outside; along the mats it has none, for they lie on it."""
    return np.where(x > HEAP[1], HEAP[1] - x, np.minimum.reduce([x - HEAP[0], z - HEAP[2], HEAP[3] - z, np.hypot(HEAP[1] - x, np.maximum(4.5 - z, 0))]))


def ground():
    """The height of the lot by place, without `mound`: uneven, level about the ramps, driven over. All that lies on the lot stands on the two together."""
    n = 1100; size = 110.0; c = (np.arange(n) / (n - 1) - 0.5) * size; x, z = np.meshgrid(c - 2, c + 8); r = lambda s, *k: lumps(n, s, *k)
    h = 0.12 * r(1, (5, 1), (11, 0.5)) + 0.014 * r(2, (40, 1), (90, 0.7)) + 0.007 * r(3, (260, 1), (420, 0.8)); h *= np.clip(np.hypot(np.clip(np.abs(x + 7.5) - 13, 0, 99), np.clip(np.abs(z + 2) - 10, 0, 99)) / 8, 0.12, 1)
    h += 1.1 * np.exp(-((x - 30) / 9) ** 2 - ((z + 30) / 4) ** 2) + 1.3 * np.exp(-((x - 44) / 5) ** 2 - ((z + 22) / 6) ** 2)
    # Wheels have gone up to the ramp, and round it: few and shallow, or low sun makes corduroy of them.
    rng = np.random.default_rng(8)
    for k in range(9):
        x0, bend, off = rng.normal(0, 4.5), rng.normal(0, 0.012), rng.normal(0, 0.25); path = x0 * np.clip(z / 26, 0, 1.6) + bend * z ** 2 * 0.3 + off; w = rng.uniform(0.05, 0.08); d = (x - path) / w; h += (-0.006 * np.exp(-d ** 2) + 0.002 * np.exp(-((np.abs(d) - 1.9) / 0.7) ** 2)) * np.clip((z - 0.5) / 4, 0, 1)
    h *= np.clip((size / 2 - np.maximum(np.abs(x + 2), np.abs(z - 8))) / 6, 0, 1); at = lambda q, order: lambda a, b: map_coordinates(q, [(b - z[0, 0]) / size * (n - 1), (a - x[0, 0]) / size * (n - 1)], order=order, mode='nearest')
    return x, z, h, at


def broken_up(x, z, size, seed):
    """A crust in pieces about `size` metres wide: how far each point is from its piece's border, a number of the piece's own, 0 to 1, and the way from its middle."""
    r = np.random.default_rng(seed); at, own = r.uniform(0.08, 0.92, (64, 64, 2)), r.uniform(0, 1, (64, 64)); i, j = np.floor(x / size).astype(int), np.floor(z / size).astype(int); best, second = (np.full(x.shape, 9e9) for _ in range(2)); who, dx, dz = (np.zeros(x.shape) for _ in range(3))
    for a in (-1, 0, 1):
        for b in (-1, 0, 1):
            m, n = (i + a) % 64, (j + b) % 64; u, v = x - (i + a + at[m, n, 0]) * size, z - (j + b + at[m, n, 1]) * size; d = np.hypot(u, v); near = d < best
            second = np.where(near, best, np.minimum(second, d)); best = np.where(near, d, best); who, dx, dz = np.where(near, own[m, n], who), np.where(near, u, dx), np.where(near, v, dz)
    return (second - best) / 2, who, dx, dz


def crumbled(p, x, z):
    """The bank near by over a grid of places: a blade pressed its top flat, and there it is drawn into streaks; along its edge the crust cracks into plates and breaks off in ledges; its side slid as fine
    earth, smooth but for what stuck; and what broke off lies as rubble at the foot and in front. Its heights, and how thick rubble lies."""
    F, step = {}, np.maximum(np.gradient(x, axis=1), np.gradient(z, axis=0))
    def f(size, k, a, b): F.setdefault(k, field(k)); return F[k](a, b, size) * np.minimum(size / (2 * step), 1) ** 2  # finer than the sheet can carry, it would only be jags
    unit = lambda v: np.clip(v, 0, 1); front = LOWER['z'] + 0.38; lx, lz, lh, at = ground(); even = at(lh, 3)
    e = x + 8.75 + 0.30 * f(1.5, 21, x, z) + 0.10 * f(0.35, 40, x, z)  # metres down from its top's edge
    wx, wz = x + 0.05 * f(0.13, 33, x, z) + 0.012 * f(0.03, 41, x, z), z + 0.05 * f(0.13, 34, x, z) + 0.012 * f(0.03, 42, x, z)
    # Where its crust is broken, where it slid, and where rubble lies: at the foot in front, below the ledges, and in a few heaps.
    ahead = unit((z + 1.9) / 1.5); crust = np.exp(-((e - 0.10) / 0.40) ** 2) * unit(0.75 + 0.5 * f(1.1, 22, x, z)) + 0.8 * unit(1.6 * f(0.8, 23, x, z) - 0.5) * (e > 0) * unit(2.0 - e)
    torn = e + 0.05 * f(0.14, 27, x, z) + 0.02 * f(0.045, 44, x, z); rubble = unit(np.exp(-((e - 0.32) / 0.42) ** 2) * unit(0.35 + 1.1 * f(0.62, 24, x, z)) + ahead * unit((e + 0.45) / 0.5) * unit(0.75 + 0.55 * f(0.7, 25, x, z)) + unit(1.5 * f(0.5, 56, x, z) - 0.7) * unit((e - 0.2) / 0.3) + 0.8 * unit((e - 1.75 - 0.3 * f(0.5, 57, x, z)) / 0.3))
    def chunks(size, seed, high, lean, deep, wide):
        gap, own, dx, dz = broken_up(wx, wz, size, seed); return high * (own - 0.5) + lean * ((own * 7 % 1 - 0.5) * dx + (own * 13 % 1 - 0.5) * dz) - deep * np.exp(-(gap / wide) ** 2), gap
    plates, gap = chunks(0.24, 35, 0.050, 0.22, 0.050, 0.012); pieces = plates + chunks(0.085, 36, 0.018, 0.10, 0.010, 0.008)[0]; rough = chunks(0.13, 37, 0.034, 0.55, 0.016, 0.010)[0] + chunks(0.055, 38, 0.020, 0.6, 0.010, 0.007)[0]
    tall = 0.30; t = (torn + 0.16 * f(0.55, 26, x, z)) / tall; t = t - np.floor(t); ledge = 0.55 * tall * (np.clip((1 - t) / 0.28, 0, 1) ** 0.7 - (1 - t)) * unit(1.4 * f(0.95, 28, x * 0.6, z) + 0.15) * unit((e + 0.1) / 0.3) * unit((2.3 - e) / 0.5) * (1 - 0.6 * ahead)
    lump = lambda size, k: np.clip(f(size, k, x + 0.3 * f(size * 2, k + 9, x, z) * size, z) + 0.15, 0, 9) ** 0.7
    heaps = (1 - 0.87 * ahead) * (0.105 * lump(0.40, 51) + 0.080 * lump(0.18, 52)) + (1 - 0.90 * ahead) * (0.040 * lump(0.085, 53) + 0.026 * lump(0.045, 54)) + (1 - 0.7 * ahead) * 0.007 * f(0.024, 55, x, z) - 0.055; crumbly = unit(0.5 + 1.2 * f(0.55, 45, x, z)); slid = crumbly * (rough + 0.024 * f(0.16, 46, x, z) + 0.010 * f(0.07, 47, x, z) + 0.006 * f(0.032, 48, x, z)) + 0.012 * f(0.42, 29, x * 0.5, z) + 0.005 * f(0.11, 30, x * 0.6, z) + 0.0030 * f(0.035, 31, x, z) + 0.012 * f(0.6, 32, x, z); drawn = 0.018 * f(0.30, 37, x, z * 0.10) + 0.006 * f(0.07, 38, x, z * 0.12) + 0.002 * f(0.03, 39, x, z * 0.3)
    # Where the edge gave way it left a small cliff, and the side has slumped in hollows.
    slump = 0.105 * f(0.85, 58, x, z) + 0.060 * f(0.36, 59, x, z) - 0.22 * unit((torn - 0.12) / 0.10) * np.exp(-np.maximum(torn - 0.2, 0) / 0.45) * unit(1.6 * f(0.75, 60, x * 0.6, z) + 0.1)
    side = unit((e + 0.05) / 0.25); own_ = side * (1 - 0.94 * ahead) * slump + rubble * heaps + (1 - rubble) * (unit(crust) * pieces + (1 - 0.7 * unit(crust)) * (side * slid + (1 - side) * drawn) + ledge); on = unit(np.maximum(LOWER['left'] - 0.02 - x, z - front) / 0.25); rim = unit(inside(x, z) / 1.8); rim = rim * rim * (3 - 2 * rim)
    bare = (x < LOWER['left'] + 0.02) | (z > front); h = mound(x, z) + even(x, z) + np.where(bare, own_ * (0.25 + 0.75 * on) * rim, -0.03); print('heap', x.shape, h.min(), h.max()); keep = (x < LOWER['left'] + 0.10) | (z > front)
    v, n, t, _ = sheet(np.stack([x, h, z], -1), np.stack([x, z], -1) / TILE, flip=True); t = t[(keep.reshape(-1)[t]).all(1)]; of = lambda q: q.reshape(-1)[t].mean(1); dug = (1 - 0.62 * ahead) * rubble * rim + 0.35 * unit(crust) * (gap < 0.03) * rim; dug = of(dug + 0.12 * f(0.12, 43, x, z) * (dug > 0.05)) > 0.42; down = of(e) > 0.12
    # Most of the side has crumbled; where it held together it is as smooth as the top.
    dug |= down & (of(crumbly + 0.25 * f(0.09, 49, x, z)) > 0.55)
    for m_, k in ((DUG[0], ~dug), (DUG[1], dug)): used, index = np.unique(t[k], return_inverse=True); p.add(m_, (v[used], n[used], index.reshape(-1, 3), v[used][:, (0, 2)] / TILE))
    return h, unit(rubble + 0.30 * unit(crust) * side) * rim * bare


def heap():
    """That bank: fine near by, with clods strewn over it, and coarser farther off. Cells stay square everywhere: long thin ones turn to splinters when they are thinned out for the distance."""
    p = Parts(); lines = lambda a, b, s: np.linspace(a, b, int((b - a) / s) + 1); front = LOWER['z'] + 0.38
    for a, b in ((lines(HEAP[0], -10.58, 0.05), lines(HEAP[2], HEAP[3], 0.05)), (lines(-10.6, HEAP[1], 0.05), lines(2.38, HEAP[3], 0.05))): crumbled(p, *np.meshgrid(a, b))
    x, z = np.meshgrid(lines(-10.6, HEAP[1], 0.0105), lines(HEAP[2], 2.4, 0.0115)); h, lies = crumbled(p, x, z)
    r = np.random.default_rng(62); squat = lambda q, by: (q[0] * [1, by, 1], unit_rows(q[1] / [1, by, 1]), q[2]); kinds = [squat(pebble(r, 2, 11, (0.45, 0.85)), r.uniform(0.35, 0.8)) for k in range(16)] + [pebble(r, 1, 8, (0.5, 0.85)) for k in range(20)]; many = []
    near_ = lambda a, b: (np.interp(b, z[:, 0], np.arange(len(z))), np.interp(a, x[0], np.arange(x.shape[1]))); look = lambda q, a, b: float(map_coordinates(q, [[k] for k in near_(a, b)], order=1, mode='nearest')[0])
    while len(many) < 12000:
        near = r.uniform() < 0.6; a, b = r.uniform(-8.6 if near else -10.5, HEAP[1]), r.uniform(-1.6 if near else -6.4, 2.3); size = min(0.0085 * (1 - r.uniform()) ** -0.46, 0.13 if b < -1.2 else 0.085); q = look(lies, a, b)
        if b > -1.0 and r.uniform() < (0.97 if size < 0.022 else 0.94): continue  # in front lies powder with single clods: low sun makes gravel of many small ones
        if r.uniform() > (q ** 1.5 if size > 0.018 else 0.02 + 0.98 * q ** 1.3) or (a > LOWER['left'] - 0.4 * size and b < front + 0.05) or a > EDGES[0] - size: continue
        spot = lambda da, db: np.array([a + da, look(h, a + da, b + db) - 0.2 * size, b + db]); many.append(clod(r, kinds[r.integers(16) if size > 0.028 else 16 + r.integers(20)], spot, size))
    p.add(DUG[1], joined(many)); p.write('heap')



BANNER = []


def country():
    """3 km from above: roads in a grid, plots of dry grass, crops and earth, and roofs among trees on some."""
    n = 4096; r = np.random.default_rng(31); m = n / 3000; tone = lumps(n, 32, (6, 1), (30, 0.7), (200, 0.5)); grain = lumps(n, 33, (700, 1), (1500, 1)); c = np.zeros((n, n, 3), np.float32) + np.float32((0.22, 0.155, 0.095))
    for x in range(0, 3000, 125):
        for z in range(0, 3000, 95):
            a, b = (int(x * m), int(z * m)), (int((x + 125) * m), int((z + 95) * m)); kind = r.uniform(); cv2.rectangle(c, a, b, [float(v) for v in r.uniform(0.8, 1.2) * np.array([(0.22, 0.155, 0.095), (0.13, 0.125, 0.060), (0.27, 0.195, 0.12)][r.integers(3)])], -1)
            if kind < 0.45: continue
            for _ in range(int(60 * kind)):
                p = np.array([x + r.uniform(8, 117), z + r.uniform(8, 87)]); q = r.uniform(5, 9, 2) if kind < 0.9 else r.uniform(12, 32, 2); v = r.choice([0.09, 0.2, 0.36, 0.5])
                if r.uniform() < 0.5: cv2.circle(c, tuple(int(k * m) for k in p), int(r.uniform(2, 5) * m), (0.035, 0.050, 0.020), -1)
                else: cv2.rectangle(c, tuple(int(k * m) for k in p - q), tuple(int(k * m) for k in p + q), (v, v * 0.95, v * 0.88), -1)
    for x in range(0, 3000, 125): cv2.line(c, (int(x * m), 0), (int(x * m), n), (0.13, 0.13, 0.13), int(9 * m))
    for z in range(0, 3000, 95): cv2.line(c, (0, int(z * m)), (n, int(z * m)), (0.12, 0.12, 0.12), int(7 * m))
    return painted(c * (1 + 0.12 * tone + 0.10 * grain)[..., None], np.full((64, 64), 0.9, np.float32))


# The middle of the ground that shows what wheels leave, and how deep they went.
TRACKED, SUNK = (0.8, 9.0), 1.0


def tracks(height, tone, half=13.0, step=0.02):
    """The ground 26 m about, near the ramp's foot, fine enough for what wheels leave: ruts with the prints of knobs in them and rims thrown
    up beside. `height` and `tone` give the lot's own by place. As a mesh with what each triangle is, and which of the lot's triangles it replaces."""
    n = int(2 * half / step) + 1; mid = np.array(TRACKED); c = np.arange(n) * step - half; x, z = np.meshgrid(c + mid[0], c + mid[1]); h = height(x, z).astype(np.float32); r = np.random.default_rng(21); cut = np.zeros((n, n), np.float32); rim = np.zeros((n, n), np.float32)
    def roll(points, wide, deep, pitch):
        d = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(points, axis=0), axis=1))]); s = np.arange(0, d[-1], 0.012); p = np.stack([np.interp(s, d, points[:, i]) for i in (0, 1)], 1); way = np.gradient(p, axis=0); way /= np.linalg.norm(way, axis=1, keepdims=True) + 1e-9; side = np.stack([-way[:, 1], way[:, 0]], 1); keep = deep * np.clip(1.0 + 0.5 * np.interp(s / 0.9, np.arange(80), r.normal(size=80)), 0.1, 1.7)
        for e in np.arange(-wide * 1.7, wide * 1.7, 0.010):
            q = np.round((p + e * side - mid + half) / step).astype(int); ok = ((q >= 0) & (q < n)).all(1); q = q[ok]; inner = abs(e) < wide
            if inner: knob = (np.mod(s[ok] / pitch + (0.5 if e > 0 else 0), 1) < 0.55) if abs(e) > 0.25 * wide else (np.mod(s[ok] / pitch + 0.25, 1) < 0.5); np.maximum.at(cut, (q[:, 1], q[:, 0]), keep[ok] * (0.62 + 0.38 * knob))
            else: np.maximum.at(rim, (q[:, 1], q[:, 0]), 0.55 * keep[ok] * np.exp(-((abs(e) - 1.25 * wide) / (0.25 * wide)) ** 2))
    u = np.linspace(0, 1, 60)[:, None]
    if SUNK > 1:
        for k in range(26):
            # Off the bank's foot and out over the lot, or round in wide bends, by bikes and by cars.
            a = np.array([r.uniform(-18, -8), r.uniform(-2, 5)]) if k % 3 else mid + r.uniform(-half, half, 2); w = r.uniform(-0.3, 2.4) if k % 3 else r.uniform(0, 6.3); b = a + r.uniform(12, 26) * np.array([np.cos(w), np.sin(w)]); m = (a + b) / 2 + r.normal(0, 3.0, 2); line = (1 - u) ** 2 * a + 2 * u * (1 - u) * m + u * u * b
            way = np.gradient(line, axis=0); way /= np.linalg.norm(way, axis=1, keepdims=True) + 1e-9; off = np.stack([-way[:, 1], way[:, 0]], 1)
            for s in ((-0.8, 0.8) if k % 2 else (0,)): roll(line + s * off, 0.12 if k % 2 else 0.055, r.uniform(0.003, 0.006), 0.095 if k % 2 else 0.055)
    for _ in range(4):
        # On to the ramp, or off it to either side; few and shallow, as in `ground`.
        a = np.array([r.normal(0, 3.2), 24.0]); b = np.array([r.normal(0, 0.75), r.uniform(-0.6, 0.4)]); m = (a + b) / 2 + [r.normal(0, 1.2), 0]; roll((1 - u) ** 2 * a + 2 * u * (1 - u) * m + u * u * b, r.uniform(0.042, 0.055), r.uniform(0.0008, 0.0025), 0.055)
    for _ in range(5): a, m, b = (np.array(k) + r.normal(0, 1.5, 2) for k in ((-14.0, 12.0), (1.0, r.uniform(3.5, 12)), (15.0, r.uniform(4, 20)))); roll((1 - u) ** 2 * a + 2 * u * (1 - u) * m + u * u * b, r.uniform(0.042, 0.055), r.uniform(0.0008, 0.0025), 0.055)
    for _ in range(2):
        a, m, b = np.array([r.uniform(-14, 14), 23.0]), np.array([r.uniform(-6, 8), 12.0]), np.array([15.0, r.uniform(0, 14)]); line = (1 - u) ** 2 * a + 2 * u * (1 - u) * m + u * u * b; way = np.gradient(line, axis=0); way /= np.linalg.norm(way, axis=1, keepdims=True); off = np.stack([-way[:, 1], way[:, 0]], 1)
        for s in (-0.85, 0.85): roll(line + s * off, 0.13, r.uniform(0.002, 0.005), 0.095)
    edge = np.clip((half - np.maximum(np.abs(x - mid[0]), np.abs(z - mid[1]))) / 1.0, 0, 1); cut, rim = cv2.GaussianBlur(cut, (0, 0), 0.6), cv2.GaussianBlur(rim, (0, 0), 0.9); clods = lumps(n, 41, (300, 1), (620, 0.8)); loose = np.clip(lumps(n, 42, (9, 1), (40, 0.6)) - 0.2, 0, 1)
    h += edge * (rim * (1 - np.clip(cut / 0.006, 0, 1)) * (1 + 0.35 * clods) - cut + 0.0014 * clods * (0.4 + loose) + 0.010 * np.clip(lumps(n, 43, (170, 1), (330, 0.5)) - 1.4, 0, 1.2)) + 0.002 * edge
    v, nn, t, w = sheet(np.stack([x, h, z], -1), np.stack([x, z], -1) / TILE, flip=True); f = lambda a: a.reshape(-1)[t].mean(1); kind = np.where(((f(tone(x, z)) > -0.30) & (f(rim) < 0.10)) | (f(cut) > 0.006), 1, 0)  # low sun makes gravel of loose earth: it lies only where wheels threw it
    return (v, nn, t, w, kind), lambda p: (np.abs(p[..., [0, 2]] - mid) < half - 0.05).all((1, 2))


def lot(name='lot'):
    """The ground 110 m about, banked up to the landing and driven over."""
    x, z, h, at = ground(); n, size = len(x), x[0, -1] - x[0, 0]; r = lambda s, *k: lumps(n, s, *k); rng = np.random.default_rng(8); bank = mound(x, z); h = h + bank
    # Nothing of it comes through the mats, the ramps or the finer heap.
    for x0, x1, z0, z1, deep in ((EDGES[0] - 0.1, EDGES[1] + 0.1, -12.0, 4.6, 0.06), (LOWER['left'] - 0.1, LOWER['right'], -10.5, -0.9, 0.06)): h = np.where((x > x0) & (x < x1) & (z > z0) & (z < z1), np.minimum(h, -deep), h)
    h -= 0.25 * np.clip((inside(x, z) - 0.3) / 0.5, 0, 1); q = Parts(); v, nn, t, w = sheet(np.stack([x, h, z], -1), np.stack([x, z], -1) / TILE, flip=True)
    # Lanes that all drive on; what no wheel has pressed is loose.
    lanes = np.zeros((n, n), np.float32); px = lambda a, b: (int((a + 2 + size / 2) / size * n), int((b - 8 + size / 2) / size * n))
    for k in range(46):
        a = rng.uniform(0, np.pi); c0 = np.array([rng.normal(2, 9), rng.normal(14, 14)]); bend = rng.normal(0, 0.018); pts = [c0 + d * np.array([np.cos(a), np.sin(a)]) + bend * d * d * np.array([-np.sin(a), np.cos(a)]) for d in np.linspace(-60, 60, 60)]
        for off in (-0.8, 0.8): cv2.polylines(lanes, [np.int32([px(*(g + off * np.array([-np.sin(a), np.cos(a)]))) for g in pts])], False, 1.0, int(rng.integers(3, 6)), cv2.LINE_AA)
    lanes = cv2.GaussianBlur(lanes, (0, 0), 1.2) + 0.20 * r(9, (14, 1), (50, 0.8)) + 0.16 * r(10, (200, 1), (420, 1)); pressed = lanes.reshape(-1)[t].mean(1) > 0.0
    fine, hole = tracks(at(h, 3), at(lanes, 1))
    clear = ~hole(v[t]); t, pressed = t[clear], pressed[clear]
    for m_, k in ((DRIVEN[1], ~pressed), (DRIVEN[0], pressed)): used, index = np.unique(t[k], return_inverse=True); q.add(m_, (v[used], nn[used], index.reshape(-1, 3), w[used]))
    v, nn, t, w, kind = fine
    for m_, k in ((DRIVEN[1], kind == 0), (DRIVEN[0], kind == 1)): used, index = np.unique(t[k], return_inverse=True); q.add(m_, (v[used], nn[used], index.reshape(-1, 3), w[used]))
    q.write(name)


def clutter():
    """What a day of jumping leaves about: cones, drums, tyres, cases, a generator, barriers, a table under a tent, and cable."""
    p = Parts(); r = np.random.default_rng(51); orange, white, black, blue, steel, red = (plain(*a) for a in (((0.50, 0.075, 0.008), 0.55), ((0.62, 0.62, 0.59), 0.55), ((0.018, 0.018, 0.02), 0.75), ((0.015, 0.05, 0.16), 0.45), ((0.33, 0.33, 0.34), 0.4, 0.8), ((0.33, 0.014, 0.012), 0.4))); wood = plain((0.26, 0.17, 0.095), 0.85)
    def at(m, shape, o, yaw): v, n, t = shape[:3]; k = turn(yaw); p.add(m, (v @ k.T + o, n @ k.T, t))
    for x, z in [(8, 14), (-7.5, 15.5), (10.5, 3), (13, -5), (-19, 6)]: o = np.array([x, 0.0, z]); at(black, box((0, 0.02, 0), (0.36, 0.04, 0.36)), o, r.uniform(0, 90)); a = [(0, 0.03 + 0.07 * k, 0) for k in range(10)]; w = np.linspace(0.13, 0.030, 10); at(orange, pipe(a[:5], w[:5], 24), o, 0); at(white, pipe(a[4:7], w[4:7] + 0.001, 24), o, 0); at(orange, pipe(a[6:], w[6:], 24), o, 0)
    for k, (x, z) in enumerate([(9.5, -8), (10.2, -8.3), (9.9, -7.4), (18, -14), (-17.5, -3), (-17.1, -3.7)]): ys = np.array([0, 0.02, 0.29, 0.30, 0.32, 0.59, 0.60, 0.62, 0.87, 0.89]); p.add((blue, red, black)[k % 3], pipe([(x, y, z) for y in ys], [0.28, 0.292, 0.290, 0.300, 0.290, 0.290, 0.300, 0.290, 0.292, 0.28], 32))
    ring = lambda c, a_, b_: (lambda q: sheet(np.stack([np.stack([(a_ + b_ * np.cos(v)) * np.cos(q), 0.10 * np.sin(v) + 0 * q, (a_ + b_ * np.cos(v)) * np.sin(q)], -1) + c for v in np.linspace(0, 2 * np.pi, 13)], 1)))(np.linspace(0, 2 * np.pi, 33))
    for x, z, m in ((12.5, -10.5, 5), (13.3, -10.2, 3), (4.6, -3.0, 2), (-3.6, -9.5, 4)):
        for k in range(m): p.add(black, ring(np.array([x + r.normal(0, 0.03), 0.10 + 0.2 * k, z + r.normal(0, 0.03)]), 0.26, 0.085))
    for x, z, yaw, size, m in ((14.0, -6.0, 12, (1.2, 0.62, 0.6), black), (14.2, -7.0, 8, (0.8, 0.5, 0.5), steel), (15.5, -6.4, -20, (0.6, 0.35, 0.4), red), (13.9, -6.0, 15, (0.7, 0.35, 0.45), blue), (17.0, -9.0, 30, (1.2, 0.14, 1.0), wood), (17.0, -9.0, 32, (1.2, 0.14, 1.0), wood), (-16.0, -8.0, 0, (1.3, 0.8, 0.8), steel)):
        y = 0.62 if m is blue else 0.14 * (r.uniform() > 0.5) if m is wood else 0.0; at(m, box((0, size[1] / 2 + y, 0), size), np.array([x, 0, z]), yaw)
        if m in (black, steel): [at(steel, box((sx * (size[0] / 2 - 0.02), size[1] / 2, sz * (size[2] / 2 - 0.02)), (0.05, size[1] + 0.01, 0.05)), np.array([x, 0, z]), yaw) for sx in (-1, 1) for sz in (-1, 1)]
    # A generator on its trailer, its exhaust up; barriers in a line; a table under a tent.
    g = np.array([20.0, 0, -7.0]); at(orange, box((0, 1.0, 0), (1.15, 1.0, 2.1)), g, 25); at(black, box((0, 1.05, 1.06), (0.8, 0.6, 0.03)), g, 25); at(steel, box((0, 0.45, 0), (1.1, 0.10, 2.9)), g, 25); at(black, pipe([(0.3, 1.5, 0.6), (0.3, 1.85, 0.6)], 0.045, 12), g, 25)
    for s in (-1, 1): at(black, pipe([(s * 0.62 - 0.1, 0.33, 0), (s * 0.62 + 0.1, 0.33, 0)], 0.33, 24), g, 25)
    for k in range(8):
        x, z, yaw = 24.0 + 0.1 * r.normal(), -20 + 2.15 * k, 90 + 3 * r.normal(); o = np.array([x, 0, z]); prof = [(-0.30, 0), (-0.30, 0.22), (-0.13, 0.42), (-0.09, 0.88), (0.09, 0.88), (0.13, 0.42), (0.30, 0.22), (0.30, 0)]
        q = np.stack([np.stack([np.full(8, a), [y for _, y in prof], [w for w, _ in prof]], -1) for a in (-1.0, 1.0)], 1); v, n, t = sheet(q); f = np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]]); f /= np.linalg.norm(f, axis=1, keepdims=True); at((orange, white)[k % 2], (v[t].reshape(-1, 3), np.repeat(f, 3, 0), np.arange(3 * len(t)).reshape(-1, 3)), o, yaw); [at((orange, white)[k % 2], box((e * 0.99, 0.32, 0), (0.02, 0.6, 0.24)), o, yaw) for e in (-1, 1)]
    c = np.array([16.5, 0, -2.5]); at(white, box((0, 0.74, 0), (1.8, 0.04, 0.75)), c, 5); [at(steel, pipe([(a, 0, b), (a, 0.74, b)], 0.014, 8), c, 5) for a in (-0.8, 0.8) for b in (-0.3, 0.3)]; at(blue, box((0.4, 0.93, 0), (0.55, 0.34, 0.36)), c, 9); at(red, box((-0.5, 0.86, 0.1), (0.4, 0.20, 0.25)), c, -6)
    top = c + [0, 3.3, 0]; base = [c + [a, 2.25, b] for a, b in ((-1.5, -1.5), (1.5, -1.5), (1.5, 1.5), (-1.5, 1.5))]
    for i in range(4):
        a, b = base[i], base[(i + 1) % 4]; f = sheet(np.array([[a * (1 - u) + b * u + (top - (a * (1 - u) + b * u)) * v - [0, 0.18 * v * (1 - v) * 4 * 0.5, 0] for u in np.linspace(0, 1, 7)] for v in np.linspace(0, 1, 9)]), flip=True); p.add(black, f); p.add(black, sheet(np.array([[a * (1 - u) + b * u - [0, 0.22 * v, 0] for u in (0, 0.5, 1)] for v in (0, 0.5, 1)]))); p.add(black, sheet(np.array([[a * (1 - u) + b * u - [0, 0.22 * v, 0] for u in (0, 0.5, 1)] for v in (0, 0.5, 1)]), flip=True)); p.add(steel, pipe([a * [1, 0, 1], a], 0.02, 8))
    w = np.linspace(0, 1, 60); p.add(black, pipe(np.stack([20 - 3.4 * w + 0.4 * np.sin(9 * w), 0.03 + 0 * w, -7 + 4.4 * w + 0.5 * np.sin(7 * w)], 1), 0.012, 6)); p.write('clutter')


def lid():
    """A closed helmet with its chin bar and the camera on top, in his bike's frame, for the shadow of the one who looks (`night_shade` has a bare head)."""
    p = Parts(); a, b = np.meshgrid(np.linspace(0, 2 * np.pi, 33), np.linspace(0, np.pi, 17)); black = plain((0.02, 0.02, 0.022), 0.4)
    for (x, y, z), (rx, ry, rz) in (((0, 1.75, 0.07), (0.158, 0.185, 0.175)), ((0, 1.66, -0.07), (0.105, 0.085, 0.10))): p.add(black, sheet(np.stack([x + rx * np.sin(b) * np.cos(a), y + ry * np.cos(b), z + rz * np.sin(b) * np.sin(a)], -1)))
    p.add(black, box((0, 1.965, 0.03), (0.07, 0.055, 0.045))); p.write('night_lid')


def crane():
    p = Parts(); red, steel, black, white = plain((0.14, 0.001, 0.008), 0.35, dust=0.02), plain((0.028, 0.036, 0.055), 0.7, 0.0, 0.02), plain((0.003, 0.004, 0.010), 0.9, dust=0.0), plain((0.7, 0.7, 0.68), 0.5, dust=0.05)
    foot, tip, top = np.array([10.6, 2.0, -35.0]), np.array([-6.4, 24.9, -20.2]), np.array([-7.75, 21.3, -19.75]); way = tip - foot; far = np.linalg.norm(way); way /= far
    m = np.stack([np.cross(way, np.cross(way, [0, 1, 0])), way, np.cross(way, [0, 1, 0])], 1); m /= np.linalg.norm(m, axis=0)
    for a, b, w in ((0, 0.40, 0.62), (0.38, 0.72, 0.50), (0.70, 1.0, 0.38)): p.add(steel, box(foot + way * far * (a + b) / 2, (w, far * (b - a), w * 0.8), m)); p.add(black, box(foot + way * far * b, (w * 1.12, 0.10, w * 0.9), m))
    # A short red arm down from its tip to a cage with rails, in which one stands.
    knee = tip + [-0.9, -0.9, 0.15]; p.add(red, box(tip, (0.5, 0.7, 0.45), m)); p.add(red, pipe([tip, knee, top + [0.2, 0.9, 0]], 0.13, 10)); p.add(black, pipe([tip + [0.05, -0.2, 0.18], knee + [0.1, -0.2, 0.18], top + [0.3, 0.8, 0.1]], 0.03, 6))
    k = turn(28, 0, 12); o = top; cage = lambda q: np.asarray(q, float) @ k.T + o; v, n, t = box((0, -0.55, 0), (2.0, 0.10, 0.95)); p.add(red, (v @ k.T + o, n @ k.T, t)); v, n, t = box((0.45, 0.35, -0.42), (0.55, 0.34, 0.20)); p.add(black, (v @ k.T + o, n @ k.T, t))
    for y in (-0.35, 0.0, 0.30, 0.62): p.add(red, pipe([cage((a, y, b)) for a, b in ((-1, -0.47), (1, -0.47), (1, 0.47), (-1, 0.47), (-1, -0.47))], 0.028 if y > 0.5 else 0.02, 8))
    for a in (-1, -0.33, 0.33, 1):
        for b in (-0.47, 0.47): p.add(red, pipe([cage((a, -0.55, b)), cage((a, 0.62, b))], 0.026, 8))
    p.add(red, box((10.6, 1.35, -35.8), (2.4, 1.2, 5.2)))
    for x in (9.4, 11.8):
        for z in (-33.6, -38.0): p.add(black, pipe([(x - 0.24, 0.72, z), (x - 0.2, 0.72, z), (x + 0.2, 0.72, z), (x + 0.24, 0.72, z)], [0.60, 0.72, 0.72, 0.60], 28))
    # The measure hangs by the cage: a flat board, a white mark and the feet every ten of them, on a cord.
    o = np.array([-9.0, 0, -19.36]); way = turn(-26)
    for k in range(6):
        low = 0.3048 * (10 * k + 45); high = low + 3.02 if k < 5 else 0.3048 * 96.5; art = np.zeros((1024, 256, 3), np.float32) + np.float32((0.003, 0.004, 0.010)); rows = 1024 / 3.02; y = (high - 0.3048 * (10 * k + 50)) * rows if k < 5 else 1e4; words = str(10 * k + 50); size = 100; wide = cv2.getTextSize(words, cv2.FONT_HERSHEY_DUPLEX, size / 21.0, 17)[0][0]; text(art, words, (128 - wide / 2, y - 10), size, (0.85, 0.85, 0.82)); cv2.rectangle(art, (24, int(min(y, 9999))), (232, int(min(y, 9999)) + 14), (0.85, 0.85, 0.82), -1); lean = lambda y: np.array([0.028 * (y - 13), 0, -0.02 * (y - 13)])
        v = [o + lean(y_) + [0, y_, 0] + way @ np.array([x, 0, 0.03]) for x, y_ in ((-0.31, low), (0.31, low), (0.31, high), (-0.31, high))]; q = quad(*v); share = (high - low) / 3.02; q[3][:, 1] *= share; p.add(painted(cv2.resize(art, (1024, 1024), interpolation=cv2.INTER_LINEAR), np.full((64, 64), 0.95, np.float32)), q)
        mid = o + lean((low + high) / 2) + [0, (low + high) / 2, 0]; p.add(black, box(mid, (0.62, high - low, 0.05), way))
    p.add(steel, pipe([o + [0, 13.75, 0], o + [-0.35, 9.0, 0.1]], 0.008, 6)); p.write('crane')


def car(name, colour, kind):
    """What is parked: a saloon, a van, or a trailer with a truck before it. Its nose along -z."""
    p = Parts(); paint, glass, tyre, lamp = plain(colour, 0.28, dust=0.12, seed=4), plain((0.01, 0.011, 0.013), 0.08, dust=0.04), plain((0.02, 0.02, 0.02), 0.8), plain((0.5, 0.03, 0.02), 0.3)
    def hull(rows, m):
        g = []
        for z, w, low, high, power in rows: a = np.linspace(0, 2 * np.pi, 33); c, s = np.cos(a), np.sin(a); g.append(np.stack([w * np.sign(c) * np.abs(c) ** (2 / power), (low + high) / 2 + (high - low) / 2 * np.sign(s) * np.abs(s) ** (2 / power), np.full(33, z)], -1))
        g = [np.concatenate([g[0] * [0, 0, 1] + [0, (rows[0][2] + rows[0][3]) / 2, 0]]).reshape(33, 3)] + g + [g[-1] * [0, 0, 1] + [0, (rows[-1][2] + rows[-1][3]) / 2, 0]]; p.add(m, sheet(g, flip=True))
    if kind == 'car':
        hull([(-2.25, 0.62, 0.35, 0.70, 4), (-2.1, 0.84, 0.28, 0.80, 5), (-1.2, 0.90, 0.25, 0.92, 6), (0.0, 0.91, 0.25, 0.98, 6), (1.4, 0.90, 0.25, 1.0, 6), (2.1, 0.85, 0.32, 0.98, 5), (2.25, 0.70, 0.45, 0.85, 4)], paint); hull([(-1.05, 0.70, 0.9, 0.98, 3), (-0.35, 0.68, 0.9, 1.42, 4), (0.9, 0.68, 0.9, 1.46, 4), (1.75, 0.68, 0.9, 1.02, 3)], glass); hull([(-0.30, 0.62, 1.38, 1.455, 4), (0.85, 0.62, 1.40, 1.49, 4)], paint); wheels = [(-1.4, 0.33), (1.4, 0.33)]; wide = 0.80
    elif kind == 'van':
        hull([(-2.7, 0.75, 0.5, 1.1, 5), (-2.45, 0.96, 0.4, 1.35, 6), (-1.7, 1.0, 0.35, 2.3, 7), (2.6, 1.0, 0.35, 2.4, 9), (2.7, 0.95, 0.5, 2.3, 8)], paint); p.add(glass, box((0, 1.72, -2.02), (1.75, 0.75, 0.75), turn(0, -30))); wheels = [(-1.7, 0.36), (1.7, 0.36)]; wide = 0.88
    else:
        p.add(paint, box((0, 2.45, 2.2), (2.5, 2.9, 12.5))); p.add(glass, box((0, 0.95, 2.2), (0.9, 0.12, 12.3))); hull([(-7.6, 1.05, 0.6, 1.9, 7), (-7.2, 1.2, 0.5, 3.0, 9), (-5.3, 1.2, 0.5, 3.4, 9), (-5.2, 1.1, 0.6, 3.3, 9)], paint); p.add(glass, box((0, 2.35, -7.35), (2.1, 0.85, 0.3), turn(0, -12))); wheels = [(-6.6, 0.5), (-3.6, 0.5), (6.0, 0.5), (7.3, 0.5)]; wide = 1.05
    hub = plain((0.3, 0.3, 0.31), 0.4, 0.8)
    for z, r in wheels:
        for s in (-1, 1): p.add(tyre, pipe([(s * wide - 0.12, r, z), (s * wide + 0.12, r, z)], r, 22)); p.add(hub, pipe([(s * wide - 0.125, r, z), (s * wide + 0.125, r, z)], r * 0.6, 16))
    p.write(name)


def spoil(p, material, at, half, high, yaw, rough, seed, ruts=0.0):
    """A heap of tipped earth: `half` its length and its width, sides as steep as loose earth lies, uneven by `rough` hands, and drawn by a blade and wheels along x into `ruts`, metres deep."""
    u, v = np.meshgrid(np.linspace(-1.15, 1.15, 260), np.linspace(-1.15, 1.15, 1100 if ruts else 200)); f = field(seed); k = turn(yaw); x, z = u * half[0], v * half[1]
    h = high * np.clip(1.1 - np.sqrt(np.maximum(u * u + v * v + 0.10 * f(x, z, 2.2), 0.01)), -0.3, 1) + rough * (0.06 * f(x, z, 0.5) + 0.03 * f(x + 40, z, 0.17)) + ruts * (f(x * 0.10 + 0.4 * z, z + 0.15 * f(x, z, 3.0), 0.55) + 0.5 * f(x * 0.12, z + 0.1 * x, 0.19)); g = np.stack([x, h, z], -1) @ k.T + at; p.add(material, sheet(g, g[..., (0, 2)] / TILE, flip=True))


def horizon():
    """What the lot lies in: 1.5 km of country up to low hills, wires on their poles behind the bank, long low buildings, a mast; and to the right heaps of earth, a shed and tents."""
    p = Parts(); wood, pale, roof, steel = plain((0.09, 0.065, 0.045), 0.9), plain((0.52, 0.42, 0.30), 0.8, dust=0.1), plain((0.05, 0.05, 0.055), 0.7, dust=0.1), plain((0.30, 0.30, 0.30), 0.5, 0.5, 0.1); way = np.array([-0.415, 0, -0.910]); a = np.array([-85.0, -0.4, -7.0]) - 24 * way; out = np.array([-way[2], 0, way[0]])
    posts = [a + way * 76 * k for k in range(-3, 6)]
    for q in posts: p.add(wood, pipe([q, q + [0, 13.4, 0]], [0.17, 0.11], 10)); p.add(wood, pipe([q + out * -1.1 + [0, 12.6, 0], q + out * 1.1 + [0, 12.6, 0]], 0.06, 6))
    for o, high in ((-1.0, 12.8), (1.0, 12.8), (0.1, 11.2), (0.1, 9.6)):
        for q, r in zip(posts, posts[1:]): s = np.linspace(0, 1, 13)[:, None]; p.add(steel, pipe(q + out * o + (r - q) * s + [0, 1, 0] * (high - 5.0 * s * (1 - s)), 0.016, 5))
    for x, z, w, d, high, yaw in ((-215, -96, 90, 14, 4.2, 66), (-238, 18, 56, 16, 5.0, 84), (165, -118, 70, 18, 7.5, -52), (190, -38, 44, 16, 6.0, -80)):
        k = turn(yaw)
        for m, at, size in ((pale, (0, high / 2 - 0.4, 0), (w, high, d)), (roof, (0, high - 0.2, 0), (w + 1.6, 0.5, d + 1.6))): v, n, t = box(at, size); p.add(m, (v @ k.T + [x, 0, z], n @ k.T, t), 4)
    gravel, red, cloth = plain((0.190, 0.120, 0.090), 0.95), plain((0.33, 0.014, 0.012), 0.5), plain((0.65, 0.65, 0.62), 0.7, dust=0.08)
    for m, at, half, high, yaw, rough, ruts in ((LOOSE, (12.6, -0.10, -1.0), (6.4, 11.0), 0.16, 0, 0.12, 0.030), (TRODDEN, (20.0, -0.16, -18.0), (12.0, 7.0), 0.14, 0, 0.12, 0.030), (LOOSE, (12.8, -0.15, -11.0), (4.2, 1.6), 0.8, 35, 1, 0), (gravel, (31.0, -0.2, -23.0), (9.5, 6.0), 1.45, 30, 0.3, 0)): spoil(p, m, at, half, high, yaw, rough, 70 + int(at[0]), ruts)
    for x, z, w, high, m in ((86, -112, 22, 2.7, pale), (101, -104, 3.4, 1.9, red), (104, -101, 2.6, 2.2, red)): v, n, t = box((0, high / 2 - 0.4, 0), (w, high, 4)); k = turn(-40); p.add(m, (v @ k.T + [x, 0, z], n @ k.T, t), 4)
    for x, z in ((97, -100), (92, -90)):
        top, base = np.array([x, 3.1, z]), [np.array([x + a, 1.7, z + b]) for a, b in ((-2.4, -2.4), (2.4, -2.4), (2.4, 2.4), (-2.4, 2.4))]
        for q, r in zip(base, base[1:] + base[:1]): n = np.cross(top - q, r - q); p.add(cloth, (np.array([q, top, r]), np.tile(n / np.linalg.norm(n), (3, 1)), np.array([[0, 1, 2]]))); p.add(steel, pipe([q * [1, 0, 1], q], 0.03, 6))
    p.add(steel, pipe([(-82.0, -0.4, -21.0), (-82.0, 8.6, -21.0)], [0.10, 0.06], 10))
    far_country(p); p.write('horizon')


def far_country(p):
    m = 260; c = np.linspace(-1, 1, m); c = np.sign(c) * np.abs(c) ** 2 * 1500; x, z = np.meshgrid(c, c); away = np.hypot(x, z); far = -0.25 + 0.0 * x; hills = lumps(m, 12, (5, 1), (11, 0.5), (24, 0.25)); far += np.clip((away - 700) / 700, 0, 1) ** 1.4 * (4 + 7 * hills)
    scrub = country(); near = away.reshape(-1); v, nn, t, w = sheet(np.stack([x, far, z], -1), np.stack([x, z], -1) / TILE, flip=True); w = np.where(near[:, None] < 150, w, w * TILE / 3000 + 0.5); k = near[t].mean(1) < 150; blue = near[t].mean(1) > 620  # shortcut: their paint stands for the air before them, until a shot goes there
    for m_, ts in ((TRODDEN, t[k]), (scrub, t[~k & ~blue]), (plain((0.30, 0.34, 0.48), 0.95), t[blue])): used, index = np.unique(ts, return_inverse=True); p.add(m_, (v[used], nn[used], index.reshape(-1, 3), w[used]))


def stands():
    """Buildings behind the lot, flat roofed, a fence with banners, lamps on tall posts and tents."""
    p = Parts(); grey, dark, glass, steel = plain((0.32, 0.31, 0.30), 0.7, dust=0.1), plain((0.06, 0.065, 0.075), 0.6, dust=0.1), plain((0.02, 0.03, 0.04), 0.1, dust=0.05), plain((0.35, 0.35, 0.36), 0.4, 0.8, 0.1); white, gold = plain((0.65, 0.65, 0.62), 0.7, dust=0.08), plain((0.5, 0.33, 0.03), 0.7); r = np.random.default_rng(2)
    x = 70.0
    for w, h, d, c in ((34, 9, 16, grey), (22, 12, 18, dark), (40, 8, 14, white), (18, 10, 20, grey), (46, 7, 15, dark)):
        p.add(c, box((x + 8 * r.normal(), h / 2, -75 + w / 2 + r.uniform(-60, 60)), (d, h, w)), 4); x += 13
    for k in range(5):
        z0 = -80 + 34 * k; p.add(grey if k % 2 else dark, box((92, 5 + k % 3, z0), (18, 10 + 2 * (k % 3), 28)), 4)
        for i in range(9): p.add(glass, box((82.9, 6.4, z0 - 12 + 3 * i), (0.1, 2.2, 2.4)))
        p.add(steel, box((82, 9.6, z0), (3.0, 0.25, 27)))
    for k in range(60):
        z = -70 + 2.5 * k; p.add(steel, pipe([(52, -0.2, z), (52, 1.15, z)], 0.02, 6)); p.add(BANNER[k % 3], quad((51.96, 0.12, z + 2.45), (51.96, 0.12, z), (51.96, 1.05, z), (51.96, 1.05, z + 2.45))[0:4])
        x = -80 + 2.5 * k; p.add(steel, pipe([(x, -0.2, -62), (x, 1.15, -62)], 0.02, 6)); p.add(BANNER[(k + 1) % 3], quad((x, 0.12, -61.96), (x + 2.45, 0.12, -61.96), (x + 2.45, 1.05, -61.96), (x, 1.05, -61.96)))
    for x, z in ((60, -40), (60, 20), (-55, -70), (20, -75), (62, 70)):
        p.add(steel, pipe([(x, -0.3, z), (x, 21, z)], [0.18, 0.10], 12)); p.add(steel, box((x, 21, z), (0.3, 0.12, 2.6)))
        for s in (-1, 0, 1): p.add(dark, box((x, 20.8, z + s), (0.7, 0.2, 0.5)))
    for k in range(9):
        c = np.array([58 + 3.4 * (k % 2), 0, -30 + 6.5 * k]); top = c + [0, 3.4, 0]; base = [c + [a, 2.3, b] for a, b in ((-1.6, -1.6), (1.6, -1.6), (1.6, 1.6), (-1.6, 1.6))]; m = (white, gold, dark)[k % 3]
        for i in range(4):
            a, b = base[i], base[(i + 1) % 4]; n = np.cross(top - a, b - a); n /= np.linalg.norm(n); p.add(m, (np.array([a, top, b]), np.tile(n, (3, 1)), np.array([[0, 1, 2]])))
            p.add(steel, pipe([a * [1, 0, 1], a], 0.02, 6))
    p.write('stands')


# The same lot by daylight as two pictures from 28 m to its left and two from its foot have it at once: smaller than the one above, which only had to hold from the foot. Its own models, `yard_…`.
YARD = dict(left=-2.62, right=3.73, bend=(0.1424, -0.0020), long=13.56, z=0.76); YARD_LOWER = dict(left=-6.02, right=-3.11, bend=(0.1325, 0.0038), long=9.75, z=-1.07)
YARD_LANDING = dict(at=(-13.51, -12.21), yaw=6.42, wide=11.70, high=12.63, lean=30.2, low=3.0)
MATTED = {'name': 'ramp_mat', 'factor': (1.9, 1.75, 1.55)}


def yard_ramps(name='yard_ramps', dim=1.0):
    """`dim`: the mats' colour less that much, for a low sun straight on them, in which their strands no longer shine."""
    p = Parts(); mat = {**MATTED, 'factor': tuple(k * dim for k in MATTED['factor'])}; side, metal, steel = plain((0.016, 0.016, 0.018), 0.7, dust=0.05), plain((0.03, 0.03, 0.032), 0.5, 0.6, 0.35, 5), plain((0.10, 0.10, 0.095), 0.7, dust=0.3)
    for k in (YARD, YARD_LOWER):
        wide = k['right'] - k['left']; share = wide / MAT[0] if k is YARD else 0.40
        def face(sweep, s, k=k, wide=wide):
            # Clear of the tile's own white line, which lies in its left half.
            u = np.linspace(-wide / 2, wide / 2, 12); p.add(mat, sheet(sweep(u), np.stack([np.broadcast_to(0.47 + 0.53 * (u[None] / wide + 0.5) * (1.0 if k is YARD else 0.46), (len(s), 12)), np.broadcast_to(-s[:, None] / 12.0, (len(s), 12))], -1)))
            # Where one course of sheets meets the next, earth has settled.
            for a in (3.0, 6.1, 7.3, 10.6): y, d, e = along(k['bend'], np.array([a, a + 0.05]), k['z']); up = 0.004 * np.array([0, np.cos(e[0]), np.sin(e[0])]); (a < k['long']) and p.add(steel, quad(*(np.array([x, y[i], d[i]]) + up for x, i in ((k['left'], 0), (k['right'], 0), (k['right'], 1), (k['left'], 1))))[:3])
        quarter(p, face, side, metal, k['left'], k['right'], k['bend'], k['long'], k['z'])
    # A white line up its middle.
    s = np.linspace(0.2, YARD['long'], 60); y, d, e = along(YARD['bend'], s, YARD['z']); lift = 0.012 * np.stack([0 * s, np.cos(e), np.sin(e)], 1); c = np.stack([0 * s + 0.66, y, d], 1) + lift; g = np.stack([c - [0.24, 0, 0], c + [0.24, 0, 0]], 1); p.add(plain((0.62, 0.62, 0.60), 0.6, dust=0.15), (lambda q: q if q[1][:, 1].mean() > 0 else sheet(g, flip=True))(sheet(g)))
    s = np.array([YARD['long'] - 0.85, YARD['long'] - 0.15]); y, d, e = along(YARD['bend'], s, YARD['z']); up = 0.02 * np.array([0, np.cos(e[0]), np.sin(e[0])]); p.add(board(['BAGEL'], back=(0.6, 0.6, 0.58), ink=(0.02, 0.02, 0.02), h=434, w=1024, size=165), quad(*(np.array([x, y[i], d[i]]) + up for x, i in ((1.95, 0), (3.60, 0), (3.60, 1), (1.95, 1)))))
    # The landing: its top a narrow deck that bends over into the slope, its foot under the earth; cloth down both its sides.
    L = YARD_LANDING; m = turn(L['yaw']); w, h, lean, low = L['wide'], L['high'], np.radians(L['lean']), L['low']; lay = lambda m_, shape: p.add(m_, (shape[0] @ m.T + [L['at'][0], 0, L['at'][1]], shape[1] @ m.T, *shape[2:]))
    s = np.linspace(0, (h - low) / np.cos(lean), 120); fall = np.radians(90) - lean; a = fall * np.clip((s + 0.25) / 1.25, 0, 1) ** 0.8; step = np.diff(s, prepend=0); y, z = h - np.cumsum(np.sin(a) * step), np.cumsum(np.cos(a) * step); far = s[-1]; z -= np.interp(h - 2.0, y[::-1], z[::-1]) - 2.0 * np.tan(lean)
    normal = np.stack([0 * a, np.cos(a), np.sin(a)], 1); on = lambda x, d, lift=0.0: np.array([x, np.interp(d, s, y), np.interp(d, s, z)]) + lift * np.array([np.interp(d, s, normal[:, i]) for i in range(3)])
    strip = lambda x0, x1, d0, d1, lift, n=24: sheet([[on(x, d, lift) for x in np.linspace(x0, x1, 8)] for d in np.linspace(d0, d1, n)], [[((x - x0) / (x1 - x0), (d - d0) / (d1 - d0)) for x in np.linspace(x0, x1, 8)] for d in np.linspace(d0, d1, n)], flip=True)
    lay(mat, (lambda q: (*q[:3], q[3] * [0.86, far / 12.0] + [0.47, 0]))(strip(-w / 2, w / 2, 0, far, 0, 90))); back = z[0]
    lay(side, box((0, (h + low) / 2, back - 0.05), (w, h - low, 0.06))); lay(side, box((0, h - 0.04, back + 0.2), (w, 0.06, 0.5)))
    inner = {**MATTED, 'factor': (2.3, 2.15, 1.95)} if dim == 1 else mat; lay(inner, (lambda q: (*q[:3], q[3] * [0.5, 0.66] + [0.48, 0.2]))(strip(-0.54 * w / 2, 0.66 * w / 2, 1.55, min(9.49, far), 0.012))); dark = plain((0.02, 0.02, 0.02), 0.6)
    for x0, x1, d0, d1 in ((-0.545, -0.535, 1.55, 9.49), (0.655, 0.665, 1.55, 9.49), (-0.54, 0.66, 9.46, 9.52), (-0.54, 0.66, 1.52, 1.58)): lay(dark, strip(x0 * w / 2, x1 * w / 2, d0, d1, 0.016)[:3])
    lay(plain((0.012, 0.012, 0.013), 0.6, dust=0.05), strip(-0.62 * w / 2, 0.95 * w / 2, 0.45, 1.40, 0.02)[:3])
    for k in range(3): x = (-0.58 + 0.51 * k) * w / 2; lay(BANNER[0], strip(x, x + 0.46 * w / 2, 0.52, 1.33, 0.03))
    for d, k in ((2.15, 1), (3.55, 3)): lay(BANNER[k], strip(-0.95 * w / 2, -0.42 * w / 2, d, d + 0.95, 0.02))
    rubber = plain((0.015, 0.014, 0.014), 0.6, dust=0.15); r = np.random.default_rng(14)
    for k in range(9): x, d, wide, tall, a_ = r.uniform(-1.5, 2.2), r.uniform(6.5, 9.3), r.uniform(1.2, 2.4), r.uniform(0.7, 1.4), np.linspace(0.1, r.uniform(1.8, 2.9), 26); q = np.array([on(x + wide * np.cos(c), d - tall * np.sin(c), 0.018 + 0.0006 * k) for c in a_]); lay(rubber, (lambda o: (o[0], np.tile(normal[-1], (len(o[0]), 1)), o[2]))((lambda g: sheet(g))(np.stack([q - [0.03, 0, 0], q + [0.03, 0, 0]], 1))))
    # The cloth: navy, our own words, laced along the slope; the same from either side.
    n = 2048; foot = low + 0.1; art = np.zeros((n, n, 3), np.float32) + np.float32((0.014, 0.024, 0.060)); deep = np.interp(foot, y[::-1], z[::-1]) - back; pale, gold = (0.42, 0.44, 0.48), (0.55, 0.36, 0.05); px = lambda a, b: (int(a / deep * n), int((h - b) / (h - foot) * n))
    cv2.ellipse(art, px(0.62, h - 1.75), (100, 170), 0, -30, 285, gold, 50, cv2.LINE_AA)
    for k, (words, size) in enumerate((('BAGEL', 150), ('NO ENGINE', 128), ('BUT OURS', 140), ('HIGH AIR', 150), ('BY HAND', 150))): x_, y_ = px(0.25, h - 4.0 - 1.05 * k); q = np.zeros((300, 2048, 3), np.float32); text(q, words, (10, 220), size, (1, 1, 1), 0.0); q = cv2.resize(q[:, :1400], (int(1400 * 0.45), 260))[..., :1]; x1 = min(n, x_ + q.shape[1]); art[y_ - 200:y_ + 60, x_:x1] = art[y_ - 200:y_ + 60, x_:x1] * (1 - q[:, :x1 - x_]) + np.float32(pale) * q[:, :x1 - x_]
    dust = np.clip(0.02 + 0.010 * lumps(n, 9, (5, 1), (40, 0.5), (300, 0.5)), 0, 0.8)[..., None]; cloth = painted(art * (1 - dust) + np.float32(EARTH) * dust, np.full((64, 64), 0.55, np.float32), relief(lumps(n, 11, (4, 1), (9, 0.7), (30, 0.2)), 14.0)); f = field(33)
    for k in (-1, 1):
        c, b = np.meshgrid(np.linspace(0, 1, 90), np.linspace(0, 1, 90)); y_ = h - 0.03 - (h - foot) * b; edge_ = np.interp(y_, y[::-1], z[::-1]); z_ = back + (edge_ - back) * c; loose = 4 * b * (1 - b) * np.minimum(1, 4 * c * (1 - c)); g = np.stack([k * (w / 2 + 0.02 + 0.04 * loose + 0.03 * loose * f(b * 4 + 2 * c, c * 5, 0.9)), y_, z_], -1); q = sheet(g, np.stack([(z_ - back) / deep, b], -1)); lay(cloth, q if (q[1][:, 0].mean() > 0) == (k > 0) else sheet(g, np.stack([(z_ - back) / deep, b], -1), flip=True))
        # Under it what it stands on.
        for a_ in np.arange(0.1, deep + 1.4, 0.9): lay(metal, pipe([(k * (w / 2 - 0.15), 1.0, back + a_), (k * (w / 2 - 0.15), foot + 0.5, back + a_)], 0.03, 8)); lay(metal, pipe([(k * (w / 2 - 0.15), 1.6, back + a_), (k * (w / 2 - 0.15), foot, back + a_ + 0.9)], 0.02, 6))
        for y_ in (1.9, 2.6): lay(metal, pipe([(k * (w / 2 - 0.15), y_, back), (k * (w / 2 - 0.15), y_, back + deep + 1.4)], 0.022, 6))
    p.write(name)


def yard_bank():
    """The earth against the landing's foot: driven smooth down its front, broken off in clods along its left; and a low ridge that a blade left beyond it."""
    p = Parts(); x, z = np.meshgrid(np.arange(-28, -4.4, 0.035), np.arange(-15, 6.5, 0.035)); f = lambda size, k, a=x, b=z: field(k)(a, b, size); u = z + 7.3 - 0.11 * (x + 13.5); front = np.interp(u, (-0.4, 0.3, 1.5, 3, 5, 7, 8.5, 10.5), (3.85, 3.78, 3.25, 2.45, 1.45, 0.58, 0.10, -0.25)) + 0.10 * f(2.6, 3) + 0.05 * f(1.1, 4)
    fold = -19.35 - 0.24 * np.clip(u, 0, 8) + 0.30 * f(1.6, 5) + 0.12 * f(0.5, 6); left = front + 0.10 - 0.86 * np.maximum(fold - x, 0) ** 1.05; right = 3.9 - 1.35 * np.maximum(x + 8.35 - 0.10 * np.clip(u, 0, 8), 0) - 0.02 * np.clip(u, 0, 8); behind = 3.8 - 0.8 * np.maximum(-u - 1.2, 0)
    low = lambda a, b, k: (lambda t_: b * (1 - t_) + a * t_ - k * t_ * (1 - t_))(np.clip(0.5 + 0.5 * (b - a) / k, 0, 1)); h = low(low(low(front, left, 0.45), right, 0.3), behind, 0.4); rough = np.clip((fold + 0.25 - x) / 0.5, 0, 1) * np.clip((h + 0.1) / 0.3, 0, 1)
    # Clods and slides down the left, tyres' and the blade's streaks down the front.
    wx, wz = x + 0.10 * f(0.3, 7), z + 0.10 * f(0.3, 8); gap, own, dx, dz = broken_up(wx, wz, 0.42, 9); gap2, own2, dx2, dz2 = broken_up(wx, wz, 0.17, 10); h += rough * (0.17 * (own - 0.4) + 0.35 * ((own * 7 % 1 - 0.5) * dx + (own * 13 % 1 - 0.5) * dz) + 0.07 * (own2 - 0.5) + 0.10 * f(0.9, 11) - 0.05 * np.exp(-(gap / 0.02) ** 2)) + 0.03 * np.exp(-((x - fold) / 0.35) ** 2) * (1 + f(0.35, 12))
    # Wheels have come down it, in pairs that fan out.
    ruts = 0 * x; r = np.random.default_rng(63)
    for k in range(11):
        mid, fan, w = r.uniform(-18.4, -9.6), r.normal(0, 0.16), r.uniform(0.07, 0.13)
        for off in (0, 1.6) if k % 2 else (0,): d = (x - mid - off - (fan + 0.012 * u) * np.maximum(u, 0) - 0.05 * f(1.5, 30 + k)) / w; ruts += np.clip(1 + 0.7 * f(1.2, 50 + k), 0.1, 1.6) * (0.012 * np.exp(-((np.abs(d) - 1.9) / 0.7) ** 2) - 0.032 * np.exp(-d ** 4))
    on = (1 - rough) * np.clip((h + 0.05) / 0.3, 0, 1); h += on * (0.030 * field(13)(x * 1.0, z * 0.25, 0.9) + 0.010 * field(14)(x, z * 0.2, 0.16) + 0.010 * f(0.15, 15) + ruts)
    ridge = 1.15 * np.exp(-((z + 17.5 + 0.35 * (x + 26) + 0.5 * f(2.2, 16)) / 1.3) ** 2) * np.clip((x + 38) / 3, 0, 1); lies = np.clip(rough * (0.35 + 0.65 * np.clip(f(0.8, 17) + 0.6, 0, 1)), 0, 1)
    v, n, t, w_ = sheet(np.stack([x, h - 0.04, z], -1), np.stack([x, z], -1) / TILE, flip=True); keep = (h.reshape(-1)[t] > -0.3).any(1); loose = (rough.reshape(-1)[t].mean(1) + 0.3 * f(0.25, 18).reshape(-1)[t].mean(1)) > 0.5
    for m_, k in ((YARD_EARTH[0], keep & ~loose), (YARD_EARTH[1], keep & loose)): used, index = np.unique(t[k], return_inverse=True); p.add(m_, (v[used], n[used], index.reshape(-1, 3), w_[used]))
    # The ridge on its own coarser sheet, farther back.
    X, Z = np.meshgrid(np.arange(-46, -21, 0.07), np.arange(-26, -10, 0.07)); g = lambda size, k: field(k)(X, Z, size); line = -18.2 + 0.10 * (X + 26) + 0.7 * g(3.0, 16); H = 1.05 * np.exp(-((Z - line) / 1.25) ** 2) * np.clip((X + 45) / 5, 0, 1) * np.clip((-21.5 - X) / 1.5, 0, 1) * (1 + 0.25 * g(1.8, 19)) + 0.05 * g(0.35, 20) * np.exp(-((Z - line) / 1.6) ** 2) - 0.06; p.add(YARD_EARTH[1], sheet(np.stack([X, H, Z], -1), np.stack([X, Z], -1) / TILE, flip=True))
    r = np.random.default_rng(62); squat = lambda q, by: (q[0] * [1, by, 1], unit_rows(q[1] / [1, by, 1]), q[2]); kinds = [squat(pebble(r, 2, 11, (0.45, 0.85)), r.uniform(0.45, 0.9)) for k in range(16)] + [pebble(r, 1, 8, (0.5, 0.85)) for k in range(20)]; many = []; at = lambda q, a, b: q[int(np.clip((b + 15) / 0.035, 0, x.shape[0] - 1)), int(np.clip((a + 28) / 0.035, 0, x.shape[1] - 1))]
    while len(many) < 15000:
        a, b = r.uniform(-25.5, -18.2), r.uniform(-13, 2.5); size = min(0.020 * (1 - r.uniform()) ** -0.52, 0.19)
        if r.uniform() > at(lies, a, b) ** 1.2 + 0.03 * (at(h, a, b) < 0.4) * (size < 0.06): continue
        many.append(clod(r, kinds[r.integers(16) if size > 0.07 else 16 + r.integers(20)], lambda da, db: np.array([a + da, max(at(h, a + da, b + db), 0) - 0.2 * size, b + db]), size))
    p.add(YARD_EARTH[1], joined(many)); p.write('yard_bank')


# By day the lot is an orange earth, and drier.
YARD_EARTH = [{**m, 'factor': f} for m, f in ((TRODDEN, (1.00, 0.95, 0.92)), (LOOSE, (0.80, 0.74, 0.74)))]


def yard_lot():
    """The same ground without the banks, with a paved way past the landing and its white edge."""
    global DRIVEN, EDGES, LOWER, mound, inside, TRACKED, SUNK; kept = DRIVEN, EDGES, LOWER, mound, inside, TRACKED, SUNK; DRIVEN, EDGES, LOWER, mound, inside, TRACKED, SUNK = YARD_EARTH, (YARD['left'], YARD['right']), YARD_LOWER, lambda x, z: 0 * x, lambda x, z: 0 * x, (-14.0, 3.0), 2.0
    try: lot('yard_lot')
    finally: DRIVEN, EDGES, LOWER, mound, inside, TRACKED, SUNK = kept


def yard_crane():
    p = Parts(); red, steel, black, white = plain((0.42, 0.010, 0.014), 0.35, dust=0.06), plain((0.020, 0.022, 0.028), 0.6, 0.0, 0.02), plain((0.010, 0.010, 0.012), 0.8, dust=0.0), plain((0.7, 0.7, 0.68), 0.5, dust=0.05)
    foot, tip, top = np.array([11.35, 1.5, -15.3]), np.array([-4.5, 26.1, -15.2]), np.array([-7.4, 24.9, -15.1]); way = tip - foot; far = np.linalg.norm(way); way /= far; m = np.stack([np.cross(way, np.cross(way, [0, 1, 0])), way, np.cross(way, [0, 1, 0])], 1); m /= np.linalg.norm(m, axis=0)
    for a, b, w, c in ((0, 0.36, 0.62, red), (0.33, 0.68, 0.48, steel), (0.66, 1.0, 0.36, steel)): p.add(c, box(foot + way * far * (a + b) / 2, (w, far * (b - a), w * 0.8), m)); p.add(black, box(foot + way * far * b, (w * 1.12, 0.10, w * 0.9), m))
    p.add(white, box(foot + way * far * 0.20 + m @ [0, 0, 0.26], (0.3, 2.2, 0.02), m)); p.add(red, pipe([tip, tip + [-0.9, -0.5, 0], top + [0.9, -0.3, 0]], 0.13, 10)); p.add(red, box((top + [0, -0.75, 0]), (2.2, 0.12, 0.95)))
    for y in (-0.5, -0.1, 0.35): p.add(red, pipe([top + k for k in ((-1.1, y, -0.47), (1.1, y, -0.47), (1.1, y, 0.47), (-1.1, y, 0.47), (-1.1, y, -0.47))], 0.028, 8))
    for a in (-1.1, -0.37, 0.37, 1.1):
        for b in (-0.47, 0.47): p.add(red, pipe([top + (a, -0.75, b), top + (a, 0.35, b)], 0.026, 8))
    p.add(red, box((12.4, 1.25, -15.4), (4.6, 1.3, 2.3))); p.add(black, box((13.4, 2.1, -15.4), (1.8, 0.5, 2.0)))
    for a in (10.9, 13.9):
        for b in (-14.2, -16.6): p.add(black, pipe([(a, 0.62, b - 0.24), (a, 0.62, b - 0.2), (a, 0.62, b + 0.2), (a, 0.62, b + 0.24)], [0.50, 0.62, 0.62, 0.50], 28))
    # The measure: a white mark and its feet every ten of them.
    o = lambda y: np.array([-5.93 - 0.014 * (y - 15), y, -14.96 - 0.0 * y]); way = turn(46)
    for k in range(7):
        low = 0.3048 * (10 * k + 45); high = low + 3.02 if k < 6 else 33.8; art = np.zeros((1024, 256, 3), np.float32) + np.float32((0.006, 0.006, 0.008)); rows = 1024 / 3.02; y = int((high - 0.3048 * (10 * k + 50)) * rows); words = str(10 * k + 50); wide = cv2.getTextSize(words, cv2.FONT_HERSHEY_DUPLEX, 90 / 21.0, 17)[0][0]; text(art, words, (128 - wide / 2, y - 10), 90, (0.85, 0.85, 0.82)); cv2.rectangle(art, (24, y), (232, y + 14), (0.85, 0.85, 0.82), -1)
        q = quad(*(o(b) + way @ np.array([a, 0, 0.03]) for a, b in ((-0.31, low), (0.31, low), (0.31, high), (-0.31, high)))); q[3][:, 1] *= (high - low) / 3.02; p.add(painted(cv2.resize(art, (1024, 1024)), np.full((64, 64), 0.6, np.float32)), q); p.add(black, box(o((low + high) / 2), (0.62, high - low, 0.05), way))
    p.write('yard_crane')


def yard_town():
    """What stands round it, each where the pictures have it: a fence hung with our own banners, big shops and one still being built, tents, a mast with lamps; to the left a digger, trailers, a hydrant and a box."""
    p = Parts(); r = np.random.default_rng(5); C = lambda c, rough=0.6, **k: plain(c, rough, dust=k.pop('dust', 0.1), **k); black, steel, wood = C((0.015, 0.015, 0.017)), plain((0.30, 0.30, 0.30), 0.45, 0.7, 0.1), C((0.24, 0.17, 0.10), 0.9); yellow, orange, pale, green = C((0.62, 0.38, 0.02), 0.45), C((0.55, 0.085, 0.015), 0.5), C((0.62, 0.62, 0.60), 0.6), C((0.02, 0.09, 0.05), 0.7)
    def at(m, shape, o, yaw=0.0): k = turn(yaw); p.add(m, (shape[0] @ k.T + o, shape[1] @ k.T, *shape[2:]))
    def fence(points, n0=0):
        for i, (a, b) in enumerate(zip(points, points[1:])):
            a, b = np.array([a[0], 0, a[1]]), np.array([b[0], 0, b[1]]); up = np.array([0, 1.0, 0]); inset = (b - a) * 0.03
            for q in (a, b): p.add(wood, box(q + up * 0.66, (0.09, 1.34, 0.09)))
            out = np.cross(b - a, up); out /= np.linalg.norm(out); out *= 0.05 * np.sign(out @ (np.array([-28.0, 0, 8.6]) - a)); bow = lambda s, y: a + inset + (b - a - 2 * inset) * s + up * (0.22 + 1.0 * y - 0.10 * np.sin(np.pi * s) * y) + out * (1 + 1.5 * np.sin(np.pi * s))
            for side in (1, -1): g = np.array([[bow(s if side > 0 else 1 - s, y) for s in np.linspace(0, 1, 9)] for y in (1, 0.5, 0)]); q = sheet(g, [[(s, 1 - y) for s in np.linspace(0, 1, 9)] for y in (1, 0.5, 0)]); q = q if q[1].mean(0) @ out * side > 0 else (q[0], -q[1], q[2][:, ::-1], q[3]); q[3][:, 0] = q[3][:, 0] if (b - a) @ np.cross(up, out) > 0 else 1 - q[3][:, 0]; p.add(BANNER[(i + n0) % 4], q)
    line = [(11.1 + (39.4 - 11.1) * k / 8, 10.9 - 3.1 * k / 8) for k in range(8, 0, -1)] + [(11.1 + 0.02 * k, 10.9 + 3.42 * k) for k in range(0, 16)]; fence(line); fence([(40.0 + 9.0 * k / 7, 9.7 + 21.2 * k / 7) for k in range(-1, 14)], 2)
    # By its way round from the eye and how high it stands to it: how the pictures give what is far.
    eye = np.array([-28.18, 0, 8.57]); there = lambda az, far: eye + far * np.array([np.sin(np.radians(az)), 0, -np.cos(np.radians(az))]); tall = lambda el, far: 4.78 + far * np.tan(np.radians(el))
    def house(m, az0, az1, el, far, deep=18.0, low=-0.3, face=None):
        a, b = there(az0, far), there(az1, far / max(np.cos(np.radians(az1 - az0)), 0.5) if face else far); way = b - a; w = np.linalg.norm(way); h = tall(el, far); k = np.stack([way / w, [0, 1, 0], np.cross(way / w, [0, 1, 0])], 1); k = k * [1, 1, 1]; o = (a + b) / 2 + k[:, 2] * (deep / 2) * np.sign(k[:, 2] @ (a - eye)); v, n, t = box((0, (h + low) / 2, 0), (w, h - low, deep)); p.add(m, (v @ k.T + o, n @ k.T, t), 4.0); return a, way / w, w, h, -k[:, 2] * np.sign(k[:, 2] @ (a - eye))
    white, grey, navy, blue, brown = C((0.50, 0.52, 0.54)), C((0.24, 0.25, 0.26)), C((0.035, 0.06, 0.13)), C((0.05, 0.14, 0.34)), C((0.10, 0.075, 0.06)); glass = plain((0.02, 0.03, 0.04), 0.1, dust=0.05)
    for m_, az0, az1, el, far, deep in ((white, 87.8, 91.6, 1.45, 150, 30), (white, 91.6, 94.4, 1.55, 146, 30), (grey, 94.4, 97.5, 2.6, 132, 24), (brown, 97.5, 103.4, 2.4, 128, 26), (white, 103.4, 107.4, 1.55, 138, 24), (blue, 107.4, 111.6, 1.7, 130, 22), (navy, 111.6, 116.5, 1.95, 120, 22), (grey, 116.5, 124, 2.4, 116, 24), (white, 124, 140, 2.0, 112, 24)):
        a, way, w, h, out = house(m_, az0, az1, el, far, deep); up = np.array([0, 1.0, 0]); put = lambda m, s0, s1, y0, y1, o=0.1: (lambda q: p.add(m, q if q[1][0] @ out > 0 else (q[0], -q[1], q[2][:, ::-1]), 3.0))(quad(*(a + way * s + up * y + out * o for s, y in ((s0, y0), (s1, y0), (s1, y1), (s0, y1))))[:3])
        put(black, 0, w, h - 0.35, h, 0.12); put(C((0.35, 0.36, 0.37)), 0, w, 0, 0.8, 0.12)
        for k in range(int(w / 6)): put(glass, 1.0 + 6 * k, 5.0 + 6 * k, 0.9, min(3.6, 0.6 * h), 0.14)
        if w > 14: s0 = r.uniform(0.2, 0.5) * w; put((navy, white, brown)[int(az0) % 3], s0, s0 + 0.28 * w, 1.0, h - 0.7, 0.3)
    # The one being built: steel up to its roof, scaffolds before it, and stairs of pipes on top.
    for az, el, n in ((94.7, 3.1, 4), (96.0, 2.4, 6), (99.5, 2.0, 5), (102.3, 2.2, 4)):
        o = there(az, 122); h = tall(el, 122); k = turn(az - 90)
        for i in range(n):
            for z_ in (0, 1.4): q = o + k @ np.array([0, 0, 2.2 * i]) + k @ np.array([z_, 0, 0]); p.add(steel, pipe([q, q + [0, h, 0]], 0.05, 6))
        for y in np.arange(1.9, h, 1.9): q = [o + k @ np.array([z_, 0, s]) + [0, y, 0] for z_, s in ((0, 0), (0, 2.2 * (n - 1)), (1.4, 2.2 * (n - 1)), (1.4, 0))]; p.add(steel, pipe(q + q[:1], 0.045, 6)); p.add(wood, box((q[0] + q[2]) / 2 + [0, 0.05, 0], (1.4, 0.05, 2.2 * (n - 1)), k))
    a = there(98.8, 126); k = turn(8); [p.add(steel, pipe([a + k @ np.array([0, 0, 1.6 * i]) + [0, 9, 0], a + k @ np.array([0, 0, 1.6 * i]) + [0, 13.3, 0]], 0.06, 6)) for i in range(7)]; p.add(grey, box(a + [0, 13.2, 5], (5, 0.35, 11), k))
    # Tents, white and one yellow.
    for az, far, w, el, m_ in ((104.6, 92, 9, -0.55, pale), (107.0, 88, 9, -0.45, pale), (108.7, 74, 8, -0.75, yellow), (111.6, 82, 11, -0.25, pale), (114.6, 80, 11, -0.2, pale), (118.0, 76, 11, 0.0, pale), (122.0, 72, 11, 0.1, yellow), (126.0, 70, 11, 0.1, pale)):
        o = there(az, far); h = tall(el, far); base = [o + [a, h - 1.3, b] for a, b in ((-w / 2, -w / 2), (w / 2, -w / 2), (w / 2, w / 2), (-w / 2, w / 2))]; peak = o + [0, h, 0]
        for q, s in zip(base, base[1:] + base[:1]):
            for flip in (False, True): p.add(m_, sheet(np.array([[q * (1 - u) + s * u + (peak - q * (1 - u) - s * u) * v_ - [0, 0.35 * np.sin(np.pi * v_), 0] for u in np.linspace(0, 1, 5)] for v_ in np.linspace(0, 1, 7)]), flip=flip))
            p.add(steel, pipe([q * [1, 0, 1], q], 0.05, 6)); p.add(m_, sheet(np.array([[q * (1 - u) + s * u - [0, 0.4 * v_, 0] for u in (0, 1)] for v_ in (0, 1)]))); p.add(m_, sheet(np.array([[q * (1 - u) + s * u - [0, 0.4 * v_, 0] for u in (0, 1)] for v_ in (0, 1)]), flip=True))
    for k in range(6): o = there(92.3 + 0.55 * k, 150); p.add((C((0.55, 0.56, 0.58)), C((0.06, 0.16, 0.40)))[k % 2], box(o + [0, 1.25, 0], (1.2, 2.5, 1.2)))
    # Masts with lamps.
    for x, z, h in ((100.6, 51.3, 39.4), (70, 95, 36), (190, -30, 30)): p.add(steel, pipe([(x, -0.3, z), (x, h, z)], [0.42, 0.20], 14)); p.add(steel, box((x, h, z), (0.4, 0.3, 4.2))); [p.add(pale, box((x - 0.3, h + 0.3, z + s), (0.5, 0.8, 0.9), turn(0, 0, 25))) for s in (-1.6, -0.5, 0.6, 1.7)]; p.add(steel, box((x, 0.55 * h, z), (0.3, 0.3, 2.4)))
    # To the left: a tall lamp on its trailer, a digger, bins, a box, posts, a hydrant.
    o = np.array([-29.9, 0, -58.9]); p.add(steel, pipe([o, o + [0, 5.2, 0]], [0.09, 0.05], 8)); p.add(pale, box(o + [0, 5.3, 0], (1.4, 0.5, 0.3))); p.add(pale, box(o + [0.6, 0.75, 0], (2.4, 0.9, 1.4))); [p.add(black, pipe([o + (0.6, 0.35, s - 0.1), o + (0.6, 0.35, s + 0.1)], 0.35, 16)) for s in (-0.8, 0.8)]
    o = np.array([-20.5, 0, -88.0]); p.add(orange, box(o + [0, 2.0, 0], (3.2, 1.9, 2.6))); p.add(black, box(o + [0, 0.5, 0], (4.2, 1.0, 3.0))); p.add(glass, box(o + [1.3, 3.0, 0.7], (1.4, 1.4, 1.2))); p.add(orange, pipe([o + [1.5, 2.2, 0], o + [4.6, 5.4, 0], o + [8.4, 4.9, 0]], [0.45, 0.42, 0.30], 8)); p.add(orange, pipe([o + [8.4, 5.6, 0], o + [10.4, 1.8, 0]], 0.28, 8)); p.add(black, box(o + [10.0, 1.2, 0], (1.4, 1.2, 1.2)))
    for x, z, m_, size in ((-26.5, -80, green, (3.2, 1.6, 2)), (-23.4, -78, green, (3.2, 1.8, 2)), (-29.5, -76, wood, (2.6, 1.0, 2)), (-13.0, -72, wood, (3.0, 0.9, 1.6)), (-16.0, -83, C((0.5, 0.42, 0.05)), (2.4, 1.2, 1.6)), (-4.5, -86, black, (13, 3.3, 2.8)), (11.5, -92, black, (11, 3.1, 2.8)), (3.0, -95, pale, (9, 3.0, 2.6)), (-31.5, -70, pale, (1.6, 1.2, 1.2))): p.add(m_, box((x, size[1] / 2, z), size, turn(8 * r.normal())))
    p.add(C((0.45, 0.47, 0.49), 0.5), box((-34.65, 0.84, -30.2), (2.05, 1.68, 1.0), turn(-6))); p.add(C((0.30, 0.31, 0.32), 0.5), box((-34.65, 1.70, -30.2), (2.15, 0.06, 1.1), turn(-6)))
    for x, z, h, m_ in ((-37.0, -29.5, 1.1, yellow), (-36.6, -31.0, 1.2, wood), (-36.0, -31.6, 1.3, wood), (-31.8, -33.3, 1.0, pale), (-30.2, -38.0, 1.5, pale), (-32.9, -26.0, 1.0, pale)): p.add(m_, pipe([(x, -0.1, z), (x, h, z)], 0.09 if m_ is yellow else 0.035, 10))
    o = np.array([-27.6, 0, -9.6]); p.add(yellow, pipe([o + [0, y, 0] for y in (0, 0.04, 0.05, 0.10, 0.11, 0.55, 0.56, 0.61, 0.62, 0.70, 0.78, 0.83, 0.84, 0.90)], [0.17, 0.17, 0.125, 0.12, 0.105, 0.105, 0.145, 0.145, 0.125, 0.115, 0.08, 0.045, 0.03, 0.03], 24)); [p.add(yellow, pipe([o + [0, 0.45, 0], o + d], [0.065, 0.075], 14)) for d in (np.array([0.20, 0.45, 0]), np.array([-0.20, 0.45, 0]), np.array([0, 0.45, 0.21]))]
    # A mark of paint along the way that runs past the landing.
    s = np.linspace(0, 1, 40)[:, None]; p.add(C((0.55, 0.52, 0.48), 0.7), (lambda q: (q[0], np.tile([0, 1.0, 0], (len(q[0]), 1)), q[2]))(sheet(np.stack([np.array([-46, 0.05, -14.0]) * (1 - s) + np.array([6, 0.05, -40.0]) * s + [0, 0, d] for d in (-0.07, 0.07)], 1), flip=True)))
    # Cones, and a small loader beyond the take-off.
    for x, z in ((-5.2, 6.3), (-4.2, 6.7)): o = np.array([x, 0, z]); p.add(black, box(o + [0, 0.02, 0], (0.36, 0.04, 0.36))); q = [o + [0, 0.03 + 0.092 * k, 0] for k in range(10)]; w = np.linspace(0.14, 0.03, 10); p.add(orange, pipe(q, w, 24)); p.add(pale, pipe(q[5:7], w[5:7] + 0.002, 24)); p.add(pale, pipe(q[7:9], w[7:9] + 0.002, 24))
    o = np.array([27.8, 0, -15.3]); p.add(black, box(o + [0, 0.9, 0], (2.4, 1.2, 1.6))); p.add(yellow, box(o + [-0.2, 1.0, 0.85], (1.5, 0.5, 0.1))); p.add(black, box(o + [0.1, 1.9, 0], (1.1, 0.9, 1.2))); [p.add(black, pipe([o + (a, 0.42, b - 0.15), o + (a, 0.42, b + 0.15)], 0.42, 18)) for a in (-0.7, 0.7) for b in (-0.85, 0.85)]; p.add(black, box(o + [-1.7, 0.4, 0], (0.8, 0.7, 1.8)))
    far_country(p); long = C((0.42, 0.45, 0.50))
    for az0, az1, el, far in ((-3.5, 9, 0.02, 700), (10, 20, 0.12, 620), (56, 63, 0.25, 520), (64.5, 68, 0.35, 420), (79, 87, -0.15, 420)): house(long if az0 < 60 else pale, az0, az1, el, far, 30)
    # A range of hills, blue with the air before them.
    q = np.linspace(55, 125, 220); high = np.clip(0.38 + 0.30 * lumps(220, 77, (7, 1), (19, 0.6), (45, 0.3))[0], 0.02, 2) * np.interp(q, (55, 74, 79, 88, 100, 125), (0.15, 0.3, 1.0, 1.0, 0.4, 0.2)); g = np.stack([np.stack([there(a, 1450) + [0, y, 0] for a, y in zip(q, np.where(k, tall(high, 1450), -5.0))]) for k in (1, 0)], 0); hill = plain((0.16, 0.20, 0.30), 0.95); p.add(hill, sheet(g)); p.add(hill, sheet(g, flip=True)); p.write('yard_town')


if __name__ == '__main__':
    BANNER += [board([w], ink=i, w=2048, h=512, size=min(250, 2300 / len(w))) for w, i in (('BAGEL HIGH AIR', (0.62, 0.40, 0.05)), ('BAGEL', (0.72, 0.72, 0.70)), ('NO ENGINE BUT OURS', (0.10, 0.45, 0.42)), ('BUILT BY HAND', (0.72, 0.72, 0.70)))]
    want = sys.argv[3:]; jobs = dict(yard_ramps=yard_ramps, yard_ramps_dim=lambda: yard_ramps('yard_ramps_dim', 0.28), yard_bank=yard_bank, yard_lot=yard_lot, yard_crane=yard_crane, yard_town=yard_town, clutter=clutter, takeoff=takeoff, heap=heap, ramps=ramps, horizon=horizon, lot=lot, crane=crane, lid=lid, stands=stands, cars=lambda: [car(*a) for a in (('car_white', (0.6, 0.6, 0.58), 'car'), ('car_dark', (0.02, 0.022, 0.03), 'car'), ('car_red', (0.3, 0.015, 0.012), 'car'), ('van', (0.62, 0.62, 0.6), 'van'), ('truck', (0.5, 0.5, 0.5), 'truck'), ('truck_dark', (0.03, 0.035, 0.05), 'truck'))])
    for k in want or jobs: jobs[k]()
