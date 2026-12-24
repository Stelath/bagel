"""fjord.py HEIGHTS_FOLDER TEXTURES OUT_FOLDER [NAME…]: a road along the side of a deep valley (`pass_near`, `pass_road`, `pass_mid` about the origin, which
lies on the road and looks along it down -z), the valley (`pass_valley`) and the land round it (`pass_far`), a summit to stand on (`summit`, `summit_mid`),
two walls of rock with a gap between them (`gorge`) and still water (`fjord_water`); and fjord.bin: where the road runs, where plants grow beside it, and
where the summit lies. HEIGHTS_FOLDER has p1.npy, 6144 m of relief at 2 m, p2.npy, 65.5 km at 32 m about the same middle, and p3.npy, 768 m at 0.5 m about
the origin: squares of numpy floats, north first. East and west are changed over in it."""
import sys
import cv2
import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates
import glb
import lot
from alps import maps
from lot import Parts, box, field, lumps, relief, sheet
from sculpt import surface

HEIGHTS, TEXTURES, OUT = sys.argv[1:4]
lot.OUT = OUT
smooth = lambda a, b, x: (lambda t: t * t * (3 - 2 * t))(np.clip((x - a) / (b - a), 0, 1))
WIDE, NEAR, FAR = (np.load(f'{HEIGHTS}/p{k}.npy').astype(np.float32) for k in (1, 3, 2))
ROW, COLUMN, LEVEL = 1540.5, 2171.0, 1920.08; TURN = np.radians(6.2); CO, SI = np.cos(TURN), np.sin(TURN)
N1, N2, N3, N4 = (field(k) for k in (31, 32, 33, 34))


def lie(x, z): return x * CO + z * SI, z * CO - x * SI
def relief_at(x, z, near=True):
    """The survey's height at a place of ours."""
    u, v = lie(x, z); h = map_coordinates(WIDE, [ROW + v / 2, COLUMN - u / 2], order=3, mode='nearest')
    if near:
        inside = np.maximum(np.abs(u), np.abs(v)); w = smooth(375, 330, inside)
        if (w > 0).any(): h = h * (1 - w) + w * map_coordinates(NEAR, [768 + v * 2, 768 - u * 2], order=3, mode='nearest')
    return h - LEVEL


def followed():
    """The road's middle and level every metre along z, from where the ground is flat across: x(z) and y(z), and where it goes on at both ends."""
    gy, gx = np.gradient(WIDE, 2.0); steep = np.hypot(gx, gy); ends = []
    for way, count in ((-1, 560), (1, 330)):
        r, c = 1540, 2171; out = []
        for _ in range(count):
            r += way; k = np.arange(c - 6, c + 7); q = np.exp(-25 * (steep[r, k] + 0.004 * np.abs(k - c))); c = int(round((q * k).sum() / q.sum())); out.append((r, (q * k).sum() / q.sum()))
        ends.append(out)
    p = np.array(ends[0][::-1] + [(1540, 2171)] + ends[1], float); u, v = -(p[:, 1] - COLUMN) * 2, (p[:, 0] - ROW) * 2; x, z = u * CO - v * SI, v * CO + u * SI
    y = map_coordinates(WIDE, [p[:, 0], p[:, 1]], order=1) - LEVEL; q = np.arange(-370, 371.0); o = np.argsort(z); f = lambda a, s: gaussian_filter(np.interp(q, z[o], a[o]), s, mode='nearest')
    return q, f(x, 7), f(y, 12), np.stack([x, z], 1)
Z, X, Y, LINE = followed()


def facets(x, z, cell, seed, stretch=1.0, turn=0.0):
    """Broken rock: blocks about `cell` metres wide, each a plane of its own height and lean, -1 to 1 or so; and how near a crack is, 1 on it."""
    r = np.random.default_rng(seed); k = 128; jx, jy, lx, ly, up = (r.uniform(-1, 1, (k, k)).astype(np.float32) for _ in range(5)); c, s = np.cos(turn), np.sin(turn); a, b = (c * x + s * z) / cell, (c * z - s * x) / cell * stretch
    fa, fb = np.floor(a), np.floor(b); best, second, out = np.full(np.shape(a), 9.0), np.full(np.shape(a), 9.0), np.zeros(np.shape(a))
    for ob in (-1, 0, 1):
        for oa in (-1, 0, 1):
            i, j = (fa + oa).astype(int) % k, (fb + ob).astype(int) % k; da, db = a - (fa + oa + 0.5 + 0.45 * jx[j, i]), b - (fb + ob + 0.5 + 0.45 * jy[j, i]); d = np.hypot(da, db); near = d < best
            second = np.where(near, best, np.minimum(second, d)); best = np.where(near, d, best); out = np.where(near, 0.5 * up[j, i] + 0.9 * (lx[j, i] * da + ly[j, i] * db), out)
    return out, smooth(0.12, 0.0, second - best)


HALF = 3.35  # the tarmac's, metres


def ground(x, z, fine=True):
    """The slope the road is cut into, with the rock that stands out of it: heights, how much each place is bare rock (above 0), and metres right of the road's middle."""
    s = x - np.interp(z, Z, X); level = np.interp(z, Z, Y); y = relief_at(x, z); off = np.abs(s) - HALF; ends = smooth(368, 330, np.abs(z)); road = smooth(5.5, 0.4, off) * ends
    # It climbs less steeply beside the road than the survey has it, so that one sees over its shoulder.
    y = y + (level - y) * (0.55 * smooth(55, 4, -s) * (s < 0)) * ends
    rough = N1(x, z, 31) + 0.6 * N2(x, z, 11) + 0.35 * N3(x, z, 4.2); a, crack_a = facets(x, z, 8.5, 1, 2.1, 0.35); b, crack_b = facets(x, z, 2.9, 2, 1.8, 0.5); bare = rough + 0.8 * a - 0.10 + 0.9 * smooth(6, 1, off) * (s < 0) * smooth(0.4, 1.4, off)
    m = smooth(-0.35, 0.5, bare); up = m * (1.25 * a + 0.55 * b + 0.45 - 0.5 * crack_a - 0.16 * crack_b) + 0.45 * N2(x, z, 9)
    if fine: c, crack_c = facets(x, z, 0.85, 3, 1.6, 0.2); d, _ = facets(x, z, 0.27, 4, 1.4, 0.8); up = up + m * (0.17 * c + 0.05 * d - 0.05 * crack_c) + (1 - m) * (0.07 * N3(x, z, 1.1) + 0.05 * N4(x, z, 0.35))
    y = y + up * smooth(0.6, 5.0, off) + 0.03 * N4(x, z, 0.5) * smooth(0.0, 0.5, off) + 0.015 * N3(x, z, 0.12) * fine * smooth(0, 0.4, off)
    # Beside the tarmac: a gutter against the hill, a shoulder of gravel towards the valley.
    y = y * (1 - road) + (level - 0.05 - 0.16 * smooth(0.0, 0.5, off) * smooth(1.4, 0.7, off) * (s < 0)) * road
    return y, np.where(off < 0.9, 2.0, bare), s


def grey(level, contrast):
    """A picture's own light and dark about `level`, all but without colour, and without what is large in it, which would show from afar how it repeats."""
    def dye(c): g = c.mean(-1); g = (g / gaussian_filter(g, len(g) / 40, mode='wrap'))[..., None]; return level * (g / g.mean()) ** contrast * np.float32((1.0, 0.985, 0.955))
    return dye


class Kinds:
    """What the ground is made of; the first two are pictures from the air, 50 and 80 m across."""
    def __init__(k): k.of = {}
    def __call__(k, name):
        if name not in k.of: k.of[name] = dict(slabs=lambda: surface(TEXTURES, 'aerial_rocks_02', 4096, (0.95, 0.96, 1.02)), meadow=lambda: surface(TEXTURES, 'aerial_rocks_04', 4096, (0.62, 1.12, 0.40)), heath=lambda: surface(TEXTURES, 'aerial_rocks_04', 4096, (1.02, 1.04, 0.66)), stone=lambda: surface(TEXTURES, 'mossy_rock', 2048, (0.95, 0.92, 0.92)), turf=lambda: surface(TEXTURES, 'leafy_grass', 2048, (0.72, 0.70, 0.30)), gravel=lambda: surface(TEXTURES, 'rocky_trail_02', 2048, (1, 1, 1), dye=grey(0.13, 1.1)), tarmac=lambda: surface(TEXTURES, 'asphalt_01', 2048, dye=grey(0.18, 2.4)), concrete=lambda: surface(TEXTURES, 'asphalt_01', 2048, dye=grey(0.30, 0.9)), crag=lambda: surface(TEXTURES, 'lichen_rock', 4096, (1.0, 1.0, 0.98)))[name]()
        return k.of[name]
KIND = Kinds(); TILE = dict(slabs=50, heath=80, meadow=80, stone=3.0, turf=2.0, gravel=2.2, tarmac=2.08, concrete=1.6, crag=2.4)


def cover(parts, x, y, z, kinds, keep=None):
    """The ground as a sheet; `kinds(m)` names by number, for the middles of its triangles, the stuff of each; `keep(m)` which stay."""
    v, n, t, _ = sheet(np.stack([x, y, z], -1), np.stack([x, z], -1), flip=True)
    if keep is not None: t = t[keep(v[t].mean(1))]
    names, k = kinds(v[t].mean(1), n[t].mean(1))
    # Laid on from above, or from the side that a steep place faces.
    side = (np.abs(n[t].mean(1)) * [1, 1.3, 1]).argmax(1)
    for i, name in enumerate(names):
        for a, of in enumerate(((2, 1), (0, 2), (0, 1))):
            if (m := (k == i) & (side == a)).any(): used, index = np.unique(t[m], return_inverse=True); parts.add(KIND(name), (v[used], n[used], index.reshape(-1, 3), v[used][:, of] * [1, 1 if a == 1 else -1] / TILE[name]))


def near():
    c = lambda a, b, step: np.linspace(a, b, int((b - a) / step) + 1); u = np.concatenate([c(-34, -12, 0.13)[:-1], c(-12, 9, 0.075)[:-1], c(9, 26, 0.13)]); x, z = np.meshgrid(u, c(-78, 96, 0.11)); x = x + np.interp(z, Z, X); y, bare, s = ground(x, z)
    def kinds(m, n):
        b, s = ground(m[:, 0], m[:, 2])[1:]; off = np.abs(s) - HALF; away = off + 1.6 * N3(m[:, 0], m[:, 2], 2.7) > 13; g = (off < 0.55 + 0.35 * N4(m[:, 0], m[:, 2], 0.6)); rock = (b > 0.05 + 0.5 * N4(m[:, 0], m[:, 2], 0.45)) | (n[:, 1] < 0.62)
        return ('slabs', 'heath', 'stone', 'turf', 'gravel'), np.where(g, 4, np.where(away, np.where(rock, 0, 1), np.where(rock, 2, 3)))
    p = Parts(); cover(p, x, y, z, kinds); p.write('pass_near')


def tilted(v, yaw, lean=(0, 0)):
    c, s = np.cos(yaw), np.sin(yaw); a, b = np.sin(lean[0]), np.sin(lean[1]); v = v @ np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]]).T; return v + np.stack([a * v[:, 1], 0 * v[:, 1], b * v[:, 1]], 1)


def rock(size, seed, planes=16, n=40):
    """A block broken out of a slab, `size` its three sides in metres, its foot at 0."""
    r = np.random.default_rng(seed); u, v = np.meshgrid(np.linspace(0, 2 * np.pi, n + 1), np.linspace(0, np.pi, n // 2 + 1)); d = np.stack([np.cos(u) * np.sin(v), np.cos(v), np.sin(u) * np.sin(v)], -1); w = np.concatenate([np.eye(3), -np.eye(3)]) + r.normal(0, 0.10, (6, 3)); w = np.concatenate([w, r.normal(size=(planes, 3))]); w /= np.linalg.norm(w, axis=1, keepdims=True)
    far = np.concatenate([r.uniform(0.42, 0.52, 6), r.uniform(0.55, 0.80, planes)]); q = (far / np.maximum(d @ w.T, 1e-3)).min(-1); q = q * (1 + 0.012 * np.sin(9 * u + r.uniform(0, 6)) * np.sin(7 * v)); a = d * q[..., None] * size; a[..., 1] += 0.45 * size[1]; a, n_, t = sheet(a)[:3]
    if (n_ * (a - a.mean(0))).sum() < 0: n_, t = -n_, t[:, ::-1]
    return a, n_, t


def put(parts, name, mesh, at, yaw, lean=(0, 0)): v, n, t = mesh; parts.add(KIND(name), (tilted(v, yaw, lean) + at, tilted(n, yaw), t), TILE[name] * 0.6)


def road():
    """The tarmac with its worn lines, a kerb of stone towards the valley with slabs set on end behind it, and blocks that lie about."""
    p = Parts(); z = np.linspace(-368, 368, 7361); across = np.concatenate([np.linspace(-1, 1, 41)]); zz, a = np.meshgrid(z, across, indexing='ij'); edge = HALF + 0.05 * N3(zz, a * 3, 0.9) + 0.03 * N4(zz, a * 3, 0.22); x = np.interp(zz, Z, X) + a * edge; y = np.interp(zz, Z, Y) + 0.035 * (1 - a ** 2) + 0.006 * N2(x, zz, 1.7) - 0.05 * smooth(0.97, 1, np.abs(a)); far = np.abs(zz)
    v, n, t, uv = sheet(np.stack([x, y, zz], -1), np.stack([x, zz], -1) / TILE['tarmac'], flip=True); p.add(KIND('tarmac'), (v, n, t, uv)); paint = lot.plain((0.50, 0.49, 0.44), 0.7, dust=0.10)
    for side in (-1, 1):
        zz, w = np.meshgrid(np.linspace(-366, 366, 14641), np.linspace(-0.055, 0.055, 6), indexing='ij'); mid = side * (HALF - 0.26); x = np.interp(zz, Z, X) + mid + w; a = (mid + w) / HALF; v, n, t = sheet(np.stack([x, np.interp(zz, Z, Y) + 0.035 * (1 - a ** 2) + 0.006 * N2(x, zz, 1.7) + 0.0045, zz], -1), flip=True)[:3]; m = v[t].mean(1)
        lit = np.mod(m[:, 2] + 1.5 * side, 6.0) < 3.0; worn = N3(m[:, 0], m[:, 2], 0.06) + 0.8 * N4(m[:, 0], m[:, 2], 0.021) + 0.6 * N2(m[:, 0], m[:, 2], 0.9) > -1.15; t = t[lit & worn]; p.add(paint, (v, n, t))
    # The kerb, cast in lengths, some of them out of line.
    r = np.random.default_rng(3); kerb = KIND('concrete')
    for k, z0 in enumerate(np.arange(-364, 362, 4.0)):
        if r.uniform() < 0.04: continue
        z = z0 + np.linspace(0.02, 3.98, 60); prof = np.array([(-0.21, -0.35), (-0.20, 0.26), (-0.17, 0.31), (0.0, 0.325), (0.17, 0.31), (0.21, 0.26), (0.22, -0.35)]); s = HALF + 0.72 + r.normal(0, 0.03); lean = r.normal(0, 0.02); q = np.stack([np.stack([np.interp(z, Z, X) + s + a + lean * b, np.interp(z, Z, Y) + b + 0.004 * N3(z, 0 * z + a * 9, 0.23) + 0.004 * N4(z, 0 * z + b * 9, 0.09), z], -1) for a, b in prof], 0)
        for m in (0, -1): q[:, m, 1] -= 0.01
        p.add(kerb, sheet(q, flip=False)[:3], 1.7)
        for m, way in ((0, 1), (-1, -1)): c = q[:, m]; p.add(kerb, (c, np.tile([0, 0, -1.0 * way], (7, 1)), np.array([(0, i, i + 1)[::way] for i in range(1, 6)])), 1.7)
    at = -362.0; k = 0
    while at < 362:
        long = r.uniform(0.7, 2.2); size = np.array([r.uniform(0.35, 0.6), r.uniform(0.75, 1.25), long]); q = np.interp(at, Z, X) + HALF + 1.35 + r.uniform(0, 0.25); put(p, 'stone', rock(size, 100 + k, 10), (q, np.interp(at, Z, Y) - 0.12, at), r.normal(0, 0.06), (r.normal(0, 0.10), r.normal(0, 0.04))); at += long * 0.5 + r.uniform(0.5, 1.0) + (r.uniform(1.0, 7.0) if r.uniform() < 0.6 else 0.3); k += 1
    # Loose blocks up the hill and down it.
    for k in range(420):
        z = r.uniform(-140, 120); s = r.choice([-1, 1], p=[0.6, 0.4]) * (HALF + 1.7 + r.exponential(9)); x = np.interp(z, Z, X) + s; big = np.clip(r.lognormal(-1.0, 0.6), 0.12, 2.4); y = float(ground(np.array([x]), np.array([z]))[0][0]); put(p, 'stone', rock(big * r.uniform(0.6, 1.2, 3) * [1, 0.75, 1], 900 + k, 14, 24), (x, y - 0.18 * big, z), r.uniform(0, 6.3), r.normal(0, 0.25, 2))
    p.write('pass_road')


def mid(name, x0, z0, heights, size=800.0, n=1250, hole=None, crag=False):
    c = np.linspace(-1, 1, n); c = (0.45 * c + 0.55 * c ** 3) * size / 2; x, z = np.meshgrid(c + x0, c + z0); y, bare = heights(x, z)[:2]
    def kinds(m, n_): b = heights(m[:, 0], m[:, 2])[1]; return ('slabs', 'heath'), np.where((b > 0.15 + 0.3 * N3(m[:, 0], m[:, 2], 3.1)) | (n_[:, 1] < (0.66 if not crag else 0.72)), 0, 1)
    p = Parts(); cover(p, x, y, z, kinds, hole and (lambda m: ~hole(m[:, 0], m[:, 2]))); p.write(name)


def beside(x, z): return (np.abs(x - np.interp(z, Z, X) + 4) < 28.5) & (z > -76) & (z < 94)


SUMMIT = (2288.0, 1320.0)  # row and column of p1.npy
def standing():
    """Where that lies in our metres, and how high."""
    u, v = -(SUMMIT[1] - COLUMN) * 2, (SUMMIT[0] - ROW) * 2; return u * CO - v * SI, v * CO + u * SI, float(WIDE[int(SUMMIT[0]) - 2:int(SUMMIT[0]) + 3, int(SUMMIT[1]) - 2:int(SUMMIT[1]) + 3].max() - LEVEL)


def painted_land(h, d, seed):
    """What the land looks like from afar, 0.5 km and more: rock where it is steep, heath, scree, meadows and woods lower down, water where it is level."""
    n = len(h); g = lambda s: gaussian_filter(h, s); gy, gx = np.gradient(gaussian_filter(h, 1.0), d); steep = np.hypot(gx, gy); hollow = g(24 / d if d < 8 else 2) - g(4 / d if d < 8 else 0.8); r = np.random.default_rng(seed); q = lambda *k: lumps(n, seed + 1, *k); fine = gaussian_filter(r.normal(size=(n, n)).astype(np.float32), 0.7); fine /= fine.std(); high = h - LEVEL
    a, b = q((40, 1), (90, 0.8), (200, 0.6)), lumps(n, seed + 2, (15, 1), (45, 0.7), (400, 0.6)); bands = np.sin(h / 6.5 + 1.2 * a) + 0.6 * np.sin(h / 2.3 + 2 * b); stone = np.float32((0.135, 0.124, 0.108)) * np.exp(0.22 * a + 0.10 * bands + 0.16 * fine)[..., None]; stone = stone * (1 + np.clip(b, -1, 1)[..., None] * np.float32((0.10, 0.0, -0.10)))
    heath = np.float32((0.100, 0.088, 0.034)) * np.exp(0.20 * b + 0.14 * fine)[..., None] * (1 + np.clip(a, -1.4, 1.4)[..., None] * np.float32((0.22, 0.0, -0.10))); meadow = np.float32((0.060, 0.092, 0.024)) * np.exp(0.14 * a + 0.12 * fine)[..., None]; wood = np.float32((0.018, 0.028, 0.012)) * np.exp(0.35 * fine)[..., None]
    low = smooth(-250, -480, high + 60 * a); c = heath * (1 - low[..., None]) + meadow * low[..., None]; w = (smooth(-330, -520, high + 90 * b) * smooth(0.9, 0.6, steep) * smooth(-0.3, 0.4, a + 0.4 * b))[..., None]; c = c * (1 - w) + wood * w
    rocky = smooth(0.52, 1.10, steep + 0.16 * a + 0.08 * fine + 0.16 * smooth(-100, 500, high))[..., None]; c = c * (1 - rocky) + stone * rocky; scree = (smooth(0.5, 0.75, steep) * smooth(0.95, 0.8, steep) * smooth(0.6, 2.5, hollow))[..., None]; c = c * (1 - 0.7 * scree) + 0.7 * scree * np.float32((0.20, 0.19, 0.175)); snow = (smooth(800, 1100, high + 90 * b) * smooth(0.75, 0.5, steep) * smooth(0.8, 2.6, hollow))[..., None]; c = c * (1 - snow) + 0.75 * snow
    flat = (gaussian_filter(steep, 1.5) < 0.004) & (d < 8); return np.where(flat[..., None], np.float32((0.010, 0.030, 0.038)), c), flat


def valley():
    """The survey's 6 km, less what is modelled nearer; the road goes on in it as a line."""
    n = len(WIDE); d = 2.0; at = (np.arange(n) - (n - 1) / 2) * d; h = WIDE; c, water = painted_land(h, d, 41); line = np.zeros((n, n), np.float32); u, v = lie(LINE[:, 0], LINE[:, 1]); cv2.polylines(line, [np.int32(np.stack([(COLUMN - u / 2) * 16, (ROW + v / 2) * 16], 1))], False, 1.0, 3, cv2.LINE_AA, 4)
    c = c * (1 - 0.85 * line[..., None]) + 0.85 * line[..., None] * 0.17; k = 4096; big = lambda a, f=cv2.INTER_CUBIC: cv2.resize(a, (k, k), interpolation=f); m = maps(h, d, gaussian_filter(h, 2.2), np.zeros((n, n), np.float32), np.clip(big(c.astype(np.float32)), 0.002, 1)); rough = np.zeros((n, n, 3), np.uint8); rough[..., 1] = np.where(water, 12, 235); m['rough'] = glb.png(cv2.resize(rough, (2048, 2048), interpolation=cv2.INTER_AREA)); m['normal'] = glb.png(cv2.resize(cv2.imdecode(np.frombuffer(m['normal'], np.uint8), 1)[..., ::-1], (k, k), interpolation=cv2.INTER_CUBIC))
    w = np.linspace(-1, 1, 1500); row, col = ROW + (0.35 * w + 0.65 * w ** 3) * 1536 * 1.02 + 0, COLUMN + (0.35 * w + 0.65 * w ** 3) * 1536 * 1.42; row, col = (np.unique(np.clip(q, 0, n - 1)) for q in (row, col)); cc, rr = np.meshgrid(col, row); y = map_coordinates(gaussian_filter(h, 0.6), [rr, cc], order=1) - LEVEL; u, v = -(cc - COLUMN) * 2, (rr - ROW) * 2; x, z = u * CO - v * SI, v * CO + u * SI
    p, nn, t, uv = sheet(np.stack([x, y, z], -1), np.stack([(cc + 0.5) / n, (rr + 0.5) / n], -1)); 
    if nn[:, 1].mean() < 0: nn, t = -nn, t[:, ::-1]
    s = standing(); q = p[t].mean(1); hole = ((np.abs(q[:, 0]) < 392) & (np.abs(q[:, 2]) < 392)) | ((np.abs(q[:, 0] - s[0]) < 292) & (np.abs(q[:, 2] - s[1]) < 292)); parts = Parts(); parts.add(m, (p, nn, t[~hole], uv)); parts.write('pass_valley')


def far():
    n = len(FAR); d = 32.0; c, _ = painted_land(FAR, d, 51); k = 700; w = np.linspace(-1, 1, k); s = (n - 1) / 2; e = s + (0.3 * w + 0.7 * w ** 3) * s; cc, rr = np.meshgrid(e, e); mr, mc = (ROW - 1535.5) * 2 / d, (COLUMN - 1535.5) * 2 / d; y = map_coordinates(FAR, [rr, cc], order=1) - LEVEL; u, v = -((cc - s) - mc) * d, ((rr - s) - mr) * d; x, z = u * CO - v * SI, v * CO + u * SI
    inner = np.maximum(np.abs(cc - s), np.abs(rr - s)) * d; y = y - 60 * smooth(3300, 2700, inner); p, nn, t, uv = sheet(np.stack([x, y, z], -1), np.stack([(cc + 0.5) / n, (rr + 0.5) / n], -1))
    if nn[:, 1].mean() < 0: nn, t = -nn, t[:, ::-1]
    keep = inner.reshape(-1)[t].max(1) > 2950; parts = Parts(); parts.add(maps(FAR, d, gaussian_filter(FAR, 1.5), np.zeros((n, n), np.float32), np.clip(c, 0.002, 1).astype(np.float32)), (p, nn, t[keep], uv)); floor = float(np.percentile(FAR, 25)) - LEVEL - 100
    parts.add({'factor': (0.05, 0.055, 0.035), 'roughness': 1, 'metallic': 0}, (np.float32([[-1, 0, -1], [1, 0, -1], [1, 0, 1], [-1, 0, 1]]) * 4e5 + np.float32([0, floor, 0]), np.float32([[0, 1, 0]] * 4), np.array([[0, 2, 1], [0, 3, 2]]), np.zeros((4, 2)))); parts.write('pass_far')


def peak(x, z, fine=True):
    """A tooth of rock, its top at the origin and 12 m high, on the survey's summit."""
    sx, sz, sy = standing(); y = relief_at(x + sx, z + sz, False) - sy; r = np.hypot(x * 0.95 + 0.15 * z, z * 0.72 + 0.8 * np.maximum(z, 0) * 0.6) * (1 + 0.20 * N1(x, z, 6)); tooth = -0.10 - 0.85 * np.maximum(r - 0.55, 0) ** 1.12 + 1.5 * smooth(0.8, 3, r) * smooth(8, 3, r) * (z < 0); y = y - 8.0; k = 2.0; w = np.clip(0.5 + 0.5 * (tooth - y) / k, 0, 1); y = y * (1 - w) + tooth * w + k * w * (1 - w)
    a, ca = facets(x, z, 2.6, 11, 2.4, 0.3); b, cb = facets(x, z, 0.95, 12, 2.0, 0.45); big, cc = facets(x, z, 8, 14, 1.6, 0.3)
    if np.ndim(x) == 2: a, ca, big, cc = (gaussian_filter(q, 1.6) for q in (a, ca, big, cc))
    m = smooth(0.5, 2.4, r); y = y + m * (0.55 * a - 0.25 * ca + 0.22 * b - 0.08 * cb) + 1.1 * big * smooth(3, 9, r) - 0.7 * cc * smooth(3, 9, r) + 0.6 * N2(x, z, 14) * smooth(6, 20, r)
    if fine and np.ndim(x) == 2: y = y * (1 - smooth(4, 6, r)) + gaussian_filter(y, 2.2) * smooth(4, 6, r)
    if fine: c, q = facets(x, z, 0.30, 13, 1.7, 0.3); y = y + 0.055 * c - 0.02 * q + 0.018 * N3(x, z, 0.16)
    return y, 0.55 + N1(x, z, 7) + 0.5 * N2(x, z, 2.1), r


def summit():
    p = Parts(); w = np.linspace(-1, 1, 1500); w = (0.35 * w + 0.65 * w ** 3) * 34; x, z = np.meshgrid(w, w); y = peak(x, z)[0]
    def kinds(m, n): b = peak(m[:, 0], m[:, 2], False)[1]; return ('crag', 'stone', 'heath'), np.where((n[:, 1] > 0.80) & (b < 0.25 + 0.4 * N4(m[:, 0], m[:, 2], 0.3)), 2, np.where(b > 0.2 + 0.3 * N4(m[:, 0], m[:, 2], 0.5), 0, 1))
    cover(p, x, y, z, kinds); p.write('summit')
    mid('summit_mid', 0, 0, lambda x, z: peak(x, z, False), 600.0, 1100, lambda x, z: np.maximum(np.abs(x), np.abs(z)) < 33.5, True)


def wall(u, v, side):
    """How far a wall of the gap stands off its plane at `u` metres along it (towards +z) and height `v`: blocks, ledges, overhangs, gutters."""
    k = 70 + 9 * side; big = 4.2 * N1(u, v * 0.55, 34 + k * 0) * 0.8 + 1.9 * N2(u, v * 0.6, 13); a, ca = facets(u, v, 9.0, k, 0.55, 0.15 * side); b, cb = facets(u, v, 3.1, k + 1, 0.7, 0.2); c, cc = facets(u, v, 1.0, k + 2, 0.8, 0.1); d, _ = facets(u, v, 0.33, k + 3, 0.8, 0.3)
    # Between blocks it steps, over half a metre at least, or the sheet's own cells would show there.
    if np.ndim(u) == 2: a, ca, b, cb, c, cc = (gaussian_filter(q, s) for q, s in ((a, 2.6), (ca, 2.0), (b, 1.8), (cb, 1.5), (c, 1.0), (cc, 1.0)))
    layers = 0.35 * np.sin(v / 1.9 + 0.9 * N1(u, v, 20)) + 0.12 * np.sin(v / 0.55 + 1.6 * N2(u, v, 9)); slab = 0.25 + 0.75 * smooth(0.2, 0.9, N2(u, v, 8) + 0.5 * N3(u, v, 3)); return big + 1.0 * a - 0.5 * ca + 0.20 * b * slab + (0.09 * c + 0.02 * d) * slab + 0.22 * layers + 0.03 * N3(u, v, 1.3) + 0.012 * N4(u, v, 0.4)


GAP = dict(near=-34.0, far=58.0, low=-330.0, high=62.0)
def gorge():
    """Two walls that face each other over the origin, about 28 m apart, the right one (+x) with a spur grown over with grass far below; each has one picture for
    80 m of it about the eye and another for what is below."""
    p = Parts(); read = lambda f: cv2.imread(f'{TEXTURES}/rock_face_03/{f}.jpg')[..., ::-1]; colour = ((read('color') / 255.0) ** 2.2).astype(np.float32); grey = colour.mean(2, keepdims=True) / colour.mean(); bump = cv2.cvtColor(read('arm')[..., ::-1], cv2.COLOR_BGR2GRAY)
    def picture(u0, u1, v0, v1, side, n=4096):
        """The wall's own colours over that part of it: grey gneiss in bands, dark where water runs down it, pale where it broke lately, green where plants hold."""
        s = lambda size: (np.linspace(v1, v0, n)[:, None] / size % 1 * 4096, np.linspace(u0, u1, n)[None] / size % 1 * 4096); (r, c) = s(7.3); t = grey[r.astype(int) % 4096, c.astype(int) % 4096]; m = n // 4; v, u = np.meshgrid(np.linspace(v1, v0, m), np.linspace(u0, u1, m), indexing='ij'); up = lambda a: cv2.resize(a.astype(np.float32), (n, n), interpolation=cv2.INTER_CUBIC)[..., None]
        streak = smooth(0.15, 1.1, N1(u, v * 0.06, 2.6) + 0.7 * N2(u, v * 0.10, 0.9) + 0.5 * N3(u, v, 30)); band = 0.5 * N2(u * 0.18, v, 4.5) + 0.35 * N3(u * 0.2, v, 1.3) + 0.35 * N1(u, v, 15); fresh = smooth(0.9, 1.4, N4(u, v, 7) + 0.4 * N3(u, v, 2)); grown = smooth(0.7, 1.5, N1(u * 0.6, v, 5) + 0.6 * N2(u, v, 1.4) + 0.5 * smooth(-30, -120, v))
        base = np.float32((0.215, 0.200, 0.185)) * np.exp(up(0.55 * band)); base = base * (1 + up(np.clip(N4(u, v, 11), -1, 1)) * np.float32((0.12, 0.0, -0.12))); base = base * (1 - 0.74 * up(streak)) * t ** 1.15; base = base * (1 - 0.45 * up(fresh)) + 0.45 * up(fresh) * np.float32((0.36, 0.325, 0.29)) * t; base = base * (1 - 0.6 * up(grown)) + 0.6 * up(grown) * np.float32((0.060, 0.074, 0.022)) * t ** 0.5; wet = up(streak)[..., 0]
        rough = np.zeros((n // 2, n // 2, 3), np.uint8); rough[..., 1] = np.clip(0.92 - 0.42 * cv2.resize(wet, (n // 2, n // 2)), 0.1, 1) * 255; b = bump[r.astype(int) % 4096, c.astype(int) % 4096].astype(np.float32) / 255; b = b - cv2.GaussianBlur(b, (0, 0), 40); return {'color': glb.png(glb.srgb(np.clip(base, 0.003, 1))), 'normal': relief(b, 14.0), 'rough': glb.png(rough)}
    for side in (-1, 1):
        for v0, v1, nv, nu in ((-34.0, GAP['high'], 900, 900), (GAP['low'], -33.9, 620, 420)):
            u, v = np.meshgrid(np.linspace(GAP['near'], GAP['far'], nu), np.linspace(v0, v1, nv)); base = 14.0 - 0.055 * np.minimum(v, 0) * (side < 0) + 0.05 * np.maximum(v, 0) + 15.0 * smooth(-3, -34, u) - 9.0 * smooth(16, 46, u) + (0.12 * np.minimum(v + 45, 0) * -1 if side > 0 else 0); x = side * (base - wall(u, v, side)); q = sheet(np.stack([x, v, u], -1), np.stack([(u - GAP['near']) / (GAP['far'] - GAP['near']), (v1 - v) / (v1 - v0)], -1), flip=side > 0)
            n_ = q[1]
            if (n_[:, 0] * -side).mean() < 0: q = (q[0], -n_, q[2][:, ::-1], q[3])
            p.add(picture(GAP['near'], GAP['far'], v0, v1, side), q)
        # Over the brink the ground goes on, level and mossy.
        u = np.linspace(GAP['near'], GAP['far'], 300); top = 14.0 + 0.05 * GAP['high'] + 15.0 * smooth(-3, -34, u) - 9.0 * smooth(16, 46, u) - wall(u, 0 * u + GAP['high'], side); w = np.linspace(0, 1, 60)[:, None] ** 2 * 40; x = side * (top + w); y = GAP['high'] + 0 * x + 0.8 * N2(x, u + 0 * x, 9) * np.minimum(w, 1) + 0.05 * w; cover(p, x, y, u + 0 * x, lambda m, n: (('heath',), np.zeros(len(m), int)))
    # The spur.
    w = np.linspace(-1, 1, 1100); w = 0.35 * w + 0.65 * w ** 3; u, v = np.meshgrid(w, w); x, z = 95 + 560 * u, -90 + 620 * v; near = np.hypot(x - 60, z + 60); y = -70 - 1.15 * np.abs(x - 75 - 0.30 * (z + 60) - 30 * N1(z, 0 * z, 140)) - 0.75 * np.maximum(-(z + 95), 0) - 0.3 * np.maximum(z + 40, 0) + 26 * N2(x, z, 120) + 11 * N1(x, z, 45) + 4 * N3(x, z, 16) + 1.6 * N2(x, z, 6) + 4.0 * facets(x, z, 15, 90, 1.7, 0.4)[0] + 1.2 * facets(x, z, 5, 91, 1.7, 0.4)[0]
    def kinds(m, n): return ('slabs', 'meadow'), np.where((n[:, 1] < 0.62 + 0.10 * N2(m[:, 0], m[:, 2], 25)) | (N2(m[:, 0], m[:, 2], 19) + 0.6 * N3(m[:, 0], m[:, 2], 6) > 0.45), 0, 1)
    cover(p, x, y, z, kinds); p.write('gorge')


def water():
    """24 km of still water, wind on it in patches."""
    n = 1024; h = lumps(n, 61, (2, 0.25), (5, 0.6), (13, 0.8)); p = Parts(); size = 12000.0; v = np.float32([[-1, 0, -1], [1, 0, -1], [1, 0, 1], [-1, 0, 1]]) * size; p.add({'factor': (0.006, 0.030, 0.034), 'roughness': 0.12, 'metallic': 0, 'normal': relief(h, 0.35), 'color': glb.png(np.full((64, 64, 3), 255, np.uint8))}, (v, np.float32([[0, 1, 0]] * 4), np.array([[0, 2, 1], [0, 3, 2]]), v[:, [0, 2]] / 45)); p.write('fjord_water')


PLANTS = ['grass_mid_a', 'grass_small_a', 'hay_b', 'hay_d', 'bush_a', 'bush_c', 'fern_b']
def grown():
    """Tufts and low bushes in the turf beside the road: which one, x, y, z, size and turn."""
    r = np.random.default_rng(17); out = []
    for count, size, ids in ((9000, 0.55, (0, 1, 2, 3)), (420, 0.7, (4, 5)), (260, 0.8, (6,))):
        z = r.uniform(-76, 92, count); s = r.choice([-1, 1], count, p=[0.62, 0.38]) * (HALF + 0.95 + r.exponential(5.5, count)); x = np.interp(z, Z, X) + s; y, bare, _ = ground(x, z); e = 0.2; slope = np.hypot(ground(x + e, z)[0] - y, ground(x, z + e)[0] - y) / e; k = (bare < 0.05) & (slope < 1.1) & ((s < 0) | (s > HALF + 1.9)); m = k.sum(); out.append(np.stack([r.choice(ids, m).astype(float), x[k], y[k] - 0.03, z[k], size * r.uniform(0.6, 1.4, m), r.uniform(0, 360, m)], 1))
    return np.concatenate(out)


JOBS = dict(near=near, road=road, mid=lambda: mid('pass_mid', 0, 0, lambda x, z: (lambda y, b, s: (y - 1.5 * beside(x, z) - 0.25 * (np.abs(s) < HALF + 0.4), b))(*ground(x, z, False)), hole=beside), valley=valley, far=far, summit=summit, gorge=gorge, water=water)
if __name__ == '__main__':
    for name in sys.argv[4:] or JOBS: JOBS[name]()
    if not sys.argv[4:] or {'near', 'road'} & set(sys.argv[4:]):
        plants = grown()
        with open(f'{OUT}/fjord.bin', 'wb') as f: np.float32([len(plants), *standing()]).tofile(f); np.stack([X, Y], 1).astype('<f4').tofile(f); plants.astype('<f4').tofile(f)
        print(len(plants), 'plants', standing())
