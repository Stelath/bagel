"""fjord.py HEIGHTS_FOLDER MADE OUT_FOLDER [NAME…]: a road along the side of a deep valley (`pass_near`, `pass_road`, `pass_mid` about the origin, which
lies on the road and looks along it down -z), the valley (`pass_valley`) and the land round it (`pass_far`), a summit to stand on (`crag`, `summit`, `summit_mid`),
a bay in a wall of rock to fall into (`gorge`) and still water (`fjord_water`); and fjord.bin: where the road runs, where plants grow beside it, and
where the summit lies; and another road to fly along (`fly_near`, `fly_road`, `fly_hill`, `fly_far`, `fly_horn`). HEIGHTS_FOLDER has p1.npy, 6144 m of relief at 2 m, p2.npy, 65.5 km at 32 m about the same middle, and p3.npy, 768 m at 0.5 m about
the origin: squares of numpy floats, north first. East and west are changed over in it.
MADE has the recipe slab_gneiss of examples/materials, as `material 2048 FOLDER` of tools/material writes it; the other materials are named only, and the build puts them in."""
import sys
from functools import lru_cache
from concurrent.futures import ProcessPoolExecutor
import cv2
import numpy as np
from scipy.ndimage import gaussian_filter, label, map_coordinates
from scipy.spatial import cKDTree
import glb
import lot
from alps import maps
from laden import nets
from lot import Parts, box, field, lumps, relief, sheet, rock, tilted
from sculpt import Block

HEIGHTS, MADE, OUT = sys.argv[1:4]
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


# What the ground is made of: a recipe of examples/materials, which the build puts in by its name, how light it is laid, and the metres one tile covers.
KINDS = dict(slabs=('cliff_rock', 1.3, 12.0), heath=('heath_rust', 1.3, 3.6), meadow=('heath_green', 1.5, 3.6), stone=('cliff_rock_mossy', 1.3, 4.0), turf=('heath_green', 1.5, 2.4), gravel=('river_gravel', 1.0, 2.0), tarmac=('worn_asphalt', 1.4, 3.0), concrete=('hewn_granite', 0.8, 1.7), crag=('lichen_rock', 1.2, 1.5),
             fly_rock=('lichen_rock', 1.3, 1.5), gneiss=('slab_gneiss', 1.1, 8.0), grass=('green_sward', 2.2, 5.0), rubble=('river_gravel', 1.0, 5.0), heath_rust=('heath_rust', 1.5, 2.4), heath_green=('heath_green', 1.6, 2.4)); TILE = {k: v[2] for k, v in KINDS.items()}


@lru_cache(None)
def KIND(name): what, light, _ = KINDS[name]; return {'name': what, 'factor': (light,) * 3}


def cover(parts, x, y, z, kinds, keep=None):
    """The ground as a sheet; `kinds(m, n)` names by number, for the middles of its triangles, the stuff of each; `keep(m)` which stay."""
    v, n, t, _ = sheet(np.stack([x, y, z], -1), np.stack([x, z], -1), flip=True); clad(parts, v, n, t if keep is None else t[keep(v[t].mean(1))], kinds)


def clad(parts, v, n, t, kinds):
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


def put(parts, name, mesh, at, yaw, lean=(0, 0)): v, n, t = mesh; parts.add(KIND(name), (tilted(v, yaw, lean) + at, tilted(n, yaw), t), TILE[name] * 0.6)


def road():
    """The tarmac with its worn lines, a kerb of stone towards the valley with slabs set on end behind it, and blocks that lie about."""
    p = Parts(); z = np.linspace(-368, 368, 7361); across = np.concatenate([np.linspace(-1, 1, 41)]); zz, a = np.meshgrid(z, across, indexing='ij'); edge = HALF + 0.05 * N3(zz, a * 3, 0.9) + 0.03 * N4(zz, a * 3, 0.22); x = np.interp(zz, Z, X) + a * edge; y = np.interp(zz, Z, Y) + 0.035 * (1 - a ** 2) + 0.006 * N2(x, zz, 1.7) - 0.05 * smooth(0.97, 1, np.abs(a)); far = np.abs(zz)
    v, n, t, uv = sheet(np.stack([x, y, zz], -1), np.stack([x, zz], -1) / TILE['tarmac'], flip=True); p.add(KIND('tarmac'), (v, n, t, uv)); paint = lot.plain((0.50, 0.49, 0.44), 0.7, dust=0.10)
    for side in (-1, 1):
        zz, w = np.meshgrid(np.linspace(-366, 366, 14641), np.linspace(-0.055, 0.055, 6), indexing='ij'); mid = side * (HALF - 0.26); x = np.interp(zz, Z, X) + mid + w; a = (mid + w) / HALF; v, n, t = sheet(np.stack([x, np.interp(zz, Z, Y) + 0.035 * (1 - a ** 2) + 0.006 * N2(x, zz, 1.7) + 0.0045, zz], -1), flip=True)[:3]; m = v[t].mean(1)
        lit = np.mod(m[:, 2] + 1.5 * side, 4.5) < 3.2; worn = N3(m[:, 0], m[:, 2], 0.06) + 0.8 * N4(m[:, 0], m[:, 2], 0.021) + 0.6 * N2(m[:, 0], m[:, 2], 0.9) > -1.15; t = t[lit & worn]; p.add(paint, (v, n, t))
    # The kerb, cast in lengths, some of them out of line.
    r = np.random.default_rng(3); kerb = KIND('concrete')
    for k, z0 in enumerate(np.arange(-364, 362, 4.0)):
        if r.uniform() < 0.04: continue
        z = z0 + np.linspace(0.02, 3.98, 60); prof = np.array([(-0.25, -0.35), (-0.24, 0.20), (-0.21, 0.245), (0.0, 0.26), (0.21, 0.245), (0.25, 0.20), (0.26, -0.35)]); s = HALF + 0.42 + r.normal(0, 0.03); lean = r.normal(0, 0.02); q = np.stack([np.stack([np.interp(z, Z, X) + s + a + lean * b, np.interp(z, Z, Y) + b + 0.004 * N3(z, 0 * z + a * 9, 0.23) + 0.004 * N4(z, 0 * z + b * 9, 0.09), z], -1) for a, b in prof], 0)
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


def painted_land(h, d, seed, walls=1.0, green=1.0):
    """What the land looks like from afar, 0.5 km and more: rock where it is steep, heath, scree, meadows and woods lower down, water where it is level."""
    n = len(h); g = lambda s: gaussian_filter(h, s); gy, gx = np.gradient(gaussian_filter(h, 1.0), d); steep = np.hypot(gx, gy); hollow = g(24 / d if d < 8 else 2) - g(4 / d if d < 8 else 0.8); r = np.random.default_rng(seed); q = lambda *k: lumps(n, seed + 1, *k); fine = gaussian_filter(r.normal(size=(n, n)).astype(np.float32), 0.7); fine /= fine.std(); high = h - LEVEL
    a, b = q((40, 1), (90, 0.8), (200, 0.6)), lumps(n, seed + 2, (15, 1), (45, 0.7), (400, 0.6)); bands = np.sin(h / 6.5 + 1.2 * a) + 0.6 * np.sin(h / 2.3 + 2 * b); stone = np.float32((0.135, 0.124, 0.108)) * np.exp(0.22 * a + 0.10 * bands + 0.16 * fine)[..., None]; stone = stone * (1 + np.clip(b, -1, 1)[..., None] * np.float32((0.10, 0.0, -0.10)))
    heath = np.float32((0.100, 0.088, 0.034)) * np.exp(0.20 * b + 0.14 * fine)[..., None] * (1 + np.clip(a, -1.4, 1.4)[..., None] * np.float32((0.22, 0.0, -0.10))); meadow = green * np.float32((0.060, 0.092, 0.024)) * np.exp(0.14 * a + 0.12 * fine)[..., None]; wood = green * np.float32((0.030, 0.042, 0.018)) * np.exp(0.35 * fine)[..., None]
    low = smooth(-150, -400, high + 60 * a); c = heath * (1 - low[..., None]) + meadow * low[..., None]; w = (smooth(-200, -420, high + 90 * b) * smooth(1.05, 0.75, steep) * smooth(-0.3, 0.4, a + 0.4 * b))[..., None]; c = c * (1 - w) + wood * w
    rocky = smooth(0.52, 1.10, steep + 0.16 * a + 0.08 * fine + 0.16 * smooth(-100, 500, high))[..., None]; c = c * (1 - rocky) + stone * rocky; scree = (smooth(0.5, 0.75, steep) * smooth(0.95, 0.8, steep) * smooth(0.6, 2.5, hollow))[..., None]; c = c * (1 - 0.7 * scree) + 0.7 * scree * np.float32((0.20, 0.19, 0.175)); snow = (smooth(800, 1100, high + 90 * b) * smooth(0.75, 0.5, steep) * smooth(0.8, 2.6, hollow))[..., None]; c = c * (1 - snow) + 0.75 * snow
    if d < 8:
        # Walls: pale buttresses between black wet gullies, which run down them, for so fine a pattern on the map is drawn out by their steepness.
        gullies = lumps(n, seed + 3, *((round(n * d / m), a) for m, a in ((24, 1), (9, 0.8), (4.5, 0.6)))); wall = smooth(0.85, 1.5, steep); c = c * np.exp(walls * ((0.30 * rocky[..., 0] + 0.75 * wall) * gullies - 0.30 * wall))[..., None]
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
    """What the crag stands on: the survey's summit drawn up under it, broken into blocks."""
    sx, sz, sy = standing(); y = relief_at(x + sx, z + sz, False) - sy - 8.0; r = np.hypot(x, z + 1.5) * (1 + 0.20 * N1(x, z, 6)); foot = -3.2 - 0.95 * np.maximum(r - 3.0, 0) ** 1.05 - 3.0 * smooth(5.0, 3.5, r); k = 2.0; w = np.clip(0.5 + 0.5 * (foot - y) / k, 0, 1); y = y * (1 - w) + foot * w + k * w * (1 - w)
    a, _ = facets(x, z, 2.6, 11, 2.0, 0.3); big, _ = facets(x, z, 8, 14, 1.6, 0.3); y = y + smooth(3, 6, r) * (0.5 * a + 1.1 * big) + 0.6 * N2(x, z, 14) * smooth(6, 20, r)
    if fine: b, _ = facets(x, z, 0.95, 12, 1.8, 0.45); c, _ = facets(x, z, 0.30, 13, 1.7, 0.3); y = y + 0.20 * b + 0.055 * c + 0.018 * N3(x, z, 0.16)
    return y, 0.55 + N1(x, z, 7) + 0.5 * N2(x, z, 2.1), r


def broken(b, size, seed, lean=0.9):
    """For each place in a block of space the height of the piece of rock it lies in, pieces about `size` metres (x, y, z), each cut off flat: about -1 to 1."""
    r = np.random.default_rng(seed); size = np.array(size, float); low = b.low - 2 * size; n = np.ceil((np.array(b.shape[::-1]) * b.d + 4 * size) / size).astype(int); at = np.stack(np.meshgrid(*(np.arange(k) for k in n), indexing='ij'), -1).reshape(-1, 3) + r.uniform(0.05, 0.95, (n.prod(), 3)); up, tip = r.uniform(-1, 1, len(at)), r.uniform(-1, 1, (len(at), 3)); tree = cKDTree(at); out = np.empty(b.shape, np.float32)
    for k in range(b.shape[0]):
        y, x = np.meshgrid(b.y.ravel(), b.x.ravel(), indexing='ij'); q = (np.stack([x, y, np.full_like(x, b.z[k, 0, 0])], -1) - low) / size; i = tree.query(q, workers=-1)[1]; out[k] = 0.5 * up[i] + lean * ((q - at[i]) * tip[i]).sum(-1)
    return out


def crag():
    """Dark rock that stands up behind one who is on a ledge of it, his feet at (0, -1.15, 1.65); it falls away on all sides."""
    b = Block((-6.0, -6.6, -7.0), (6.4, 1.7, 5.2), 0.042)
    tower = b.cut([((0, 0, 0.75), (0.05, 0.12, 1)), ((-2.2, 0.3, -1), (-1, 0.16, 0.12)), ((1.35, 0.55, -1), (1, 0.62, 0.15)), ((-0.6, 0.38, -1.5), (0.13, 1, 0.04)), ((0, 0, -6.6), (0, 0.3, -1))], 0.15)
    ledge = b.cut([((0, -1.12, 1.6), (0.05, 1, 0.05)), ((0, -1.2, 2.25), (0.1, 0.3, 1)), ((-1.5, -1.6, 1), (-1, 0.25, 0.1)), ((1.5, -1.6, 1), (1, 0.6, 0.2))], 0.05)
    body = b.cut([((0, -1.75, 2.2), (0.05, 0.62, 0.8)), ((-2.9, -2.2, 0), (-1, 0.32, 0.2)), ((2.2, -1.5, 0), (0.85, 0.62, 0.2)), ((0, 0, -6.8), (0, 0.3, -1))], 0.2)
    off = 0.48 * broken(b, (1.0, 1.7, 0.9), 1, 0.45) + 0.17 * broken(b, (0.36, 0.60, 0.32), 2, 0.5) + 0.06 * broken(b, (0.13, 0.20, 0.12), 3, 0.6) + 0.10 * b.noise(1.1, 4, 2) + 0.012 * b.noise(0.09, 5, 1); calm = 1 - 0.75 * np.exp(-(b.x ** 2 + (b.y + 1.15) ** 2 + (b.z - 1.65) ** 2) / 0.5)
    f = np.pad((np.maximum.reduce([tower, ledge, body]) + off * calm)[1:-1, 1:-1, 1:-1], 1, constant_values=-1).astype(np.float32); own, _ = label(f > 0)
    # No pieces hang in the air.
    f[(own != np.bincount(own[own > 0]).argmax()) & (f > 0)] = -0.01; v, n, t = nets(f, b.low, b.d); p = Parts()
    clad(p, v, n, t, lambda m, n: (('crag', 'stone', 'turf'), np.where((n[:, 1] > 0.72) & (N4(m[:, 0], m[:, 2], 0.5) + N3(m[:, 0], m[:, 2], 1.7) > 0.35), 2, np.where(N3(m[:, 0], m[:, 1] + m[:, 2], 0.8) > 0.75, 1, 0)))); p.write('crag')


def summit():
    p = Parts(); w = np.linspace(-1, 1, 1100); w = (0.35 * w + 0.65 * w ** 3) * 34; x, z = np.meshgrid(w, w); y = peak(x, z)[0]
    def kinds(m, n): b = peak(m[:, 0], m[:, 2], False)[1]; return ('crag', 'stone', 'heath'), np.where((n[:, 1] > 0.80) & (b < 0.25 + 0.4 * N4(m[:, 0], m[:, 2], 0.3)), 2, np.where(b > 0.2 + 0.3 * N4(m[:, 0], m[:, 2], 0.5), 0, 1))
    cover(p, x, y, z, kinds); p.write('summit')
    mid('summit_mid', 0, 0, lambda x, z: peak(x, z, False), 600.0, 1100, lambda x, z: np.maximum(np.abs(x), np.abs(z)) < 33.5, True)


# The bay: where its wall runs as seen from above, from its left outer corner round the back and out along its right side; the eye is at the origin and looks out along -z.
PLAN = np.array([(-75, -62), (-32, -52), (-17, -34), (-13.5, -16), (-12.5, 0), (-9.5, 11), (0, 15.5), (9.5, 11), (13.5, 1), (15.5, -12), (21, -27), (42, -46), (80, -66), (140, -92), (220, -120)], float)
def plan():
    """That line every 5 cm, evened out, and the way its rock faces."""
    from scipy.interpolate import CubicSpline
    s = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(PLAN, axis=0), axis=1))]); q = CubicSpline(s, PLAN)(np.arange(0, s[-1], 0.02)); far = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(q, axis=0), axis=1))]); a = np.arange(0, far[-1], 0.05); p = np.stack([np.interp(a, far, q[:, k]) for k in (0, 1)], 1); d = np.gradient(p, axis=0); d /= np.linalg.norm(d, axis=1, keepdims=True); return a, p, np.stack([d[:, 1], -d[:, 0]], 1)
ALONG, AT, FACES = plan(); BACK = ALONG[np.argmax(AT[:, 1])]
OUTLOOK = (1352.0, 649.0, -55.0, 96.2)  # where in the land it stands, how high, and turned how far (`gorgeDrop` of fjord.zig)


def wall(a, v, fine):
    """How far the rock at `a` metres along the bay and height `v` stands out of its plan, and how wet, how brown and how grown over it is. Slabs peel off it along joints
    that lean, in steps with sharp edges; a gully runs down its back between two faces that swell towards one. What broke lies in fields, the rest is smooth."""
    c, s = np.cos(0.45), np.sin(0.45); p, q = c * a + s * v, c * v - s * a  # across the grain of the rock, and along it
    big = 1.6 * N1(a, v * 0.6, 38) + 0.5 * N2(a, v * 0.4, 15) + 2.4 * np.exp(-((a - BACK + 12) / 8) ** 2) + 1.6 * np.exp(-((a - BACK - 12) / 8) ** 2); f1, e1 = facets(p, q, 13.0, 71, 0.42); f2, e2 = facets(p, q, 5.2, 72, 0.35, 0.1); f3, e3 = facets(p, q, 1.7, 73, 0.40, 0.2); rough = smooth(0.5, 1.3, N2(a, v, 9) + 0.6 * N3(a, v, 4))
    far = a - BACK - 1.6 * N3(v, 0 * v, 17) - 0.5 * N4(v, 0 * v, 4.5); wide = 1.1 + 0.7 * N2(v, 0 * v, 12); gully = np.exp(-np.abs(far / wide) ** 1.6); second = np.exp(-(np.abs(a - BACK - 13 - 0.25 * v * 0.3 - 1.2 * N4(v, 0 * v, 9)) / 0.35) ** 1.5) * smooth(-75, -30, v)
    h = big + 0.62 * f1 + (0.10 + 0.40 * rough) * f2 + rough * 0.16 * f3 - 3.2 * gully - 0.5 * second; up = v + 4 * N2(a, 0 * a, 12)
    # Ledges where a slab has gone: it juts above, and water comes out below.
    h = h + 0.8 * smooth(0.25, 0.35, N3(q * 0.35, p, 14)) - 0.35 * smooth(0.45, 0.5, N4(p, q * 0.3, 5))
    if fine: f4, e4 = facets(p, q, 0.55, 74, 0.45, 0.3); f5, _ = facets(p, q, 0.17, 75, 0.5, 0.4); h = h + 0.10 * rough * f4 + 0.026 * rough * f5 + 0.022 * N1(p, q * 0.05, 0.30) + 0.010 * N2(p, q * 0.06, 0.09) + 0.012 * N3(a, v, 0.16) - 0.05 * e3 * rough - 0.07 * e2 * (0.1 + rough) - 0.10 * smooth(0.5, 1.0, e1)
    wet = np.clip(smooth(0.75, 1.5, N1(a, v * 0.035, 1.5) + 0.8 * N2(a, v * 0.05, 0.5) + 0.7 * N3(a, v, 21) + 1.6 * np.exp(-(far / 3.2) ** 2)), 0, 1); brown = smooth(0.4, 1.2, N4(p, q * 0.25, 7) + 0.5 * N1(a, v, 23) + 0.7 * smooth(BACK + 8, BACK + 20, a)); grown = np.clip(smooth(1.3, 1.9, N2(a, v, 2.6) + 0.6 * N3(a, v, 0.8) + 0.7 * rough + 1.6 * np.exp(-(far / 5) ** 2) * smooth(-20, -60, v) + 1.1 * smooth(BACK + 45, BACK + 75, a) * smooth(-10, -70, v)), 0, 1)
    return h, wet, brown, grown


def lean(a, v):
    """How far the bay's wall stands back from its plan at that height: a little less further down."""
    return (0.01 + 0.035 * smooth(BACK - 30, BACK - 5, a) * smooth(BACK + 30, BACK + 5, a)) * v + 0.05 * np.minimum(v + 12, 0) * smooth(BACK + 14, BACK + 45, a)


def place(a, h): return np.stack([np.interp(a, ALONG, AT[:, k]) + h * np.interp(a, ALONG, FACES[:, k]) for k in (0, 1)], -1)


def picture(a0, a1, v0, v1, step, n):
    """Grey gneiss with its grain, black where water runs down it, brown in bands, flecked with pale lichen, green where plants hold; and the relief too small for the mesh."""
    # A recipe's 4 m of rock at this picture's own samples: picked out point by point it would be specks.
    many = max(int(round(4.0 * n / (a1 - a0))), 16); fit = lambda q: cv2.resize(q, (many, many), interpolation=cv2.INTER_AREA); read = lambda f, how: cv2.imread(f'{MADE}/slab_gneiss/{f}.png', how); stone = fit((cv2.cvtColor(read('color', 1), cv2.COLOR_BGR2RGB).astype(np.float32) / 255) ** 2.2)
    high = read('height', cv2.IMREAD_UNCHANGED).astype(np.float32) / 65535; high -= gaussian_filter(high, len(high) / 40, mode='wrap'); cavity = fit(np.clip(0.75 + 0.35 * high / high.std(), 0.1, 1)); rows = []
    for k in range(0, n, 512):
        v, a = np.meshgrid(np.linspace(v1, v0, n)[k:k + 512], np.linspace(a0, a1, n), indexing='ij'); h, wet, brown, grown = wall(a, v, True); c, s = np.cos(0.45), np.sin(0.45); u, w = c * a + s * v, c * v - s * a; at = lambda q, k: q[((w / 4.0 + 0.37 * k) % 1 * many).astype(int) % many, ((u / 4.0 + 0.61 * k) % 1 * many).astype(int) % many]; one = smooth(-0.3, 0.3, N3(a, v, 2.7) + 0.4 * N4(a, v, 0.6)); rocky = at(stone, 0) * one[..., None] + at(stone, 1) * (1 - one[..., None]); dark = at(cavity, 0) * one + at(cavity, 1) * (1 - one)
        bands = 0.16 * N1(u, w * 0.04, 1.1) + 0.12 * N2(u, w * 0.05, 0.28) + 0.20 * N3(a, v, 6) + 0.10 * N4(a, v, 0.9); fleck = smooth(1.05, 1.25, N1(a, v, 0.11) + 0.6 * N2(a, v, 1.9) + 0.3 * N4(a, v, 0.05)) * (1 - wet)
        q = rocky * np.exp(bands)[..., None] * (0.6 + 0.4 * dark)[..., None]; q = q * (1 - 0.34 * brown[..., None] * np.float32((0.10, 0.42, 0.68))); q = q * (1 - 0.80 * wet[..., None]); q = q * (1 - 0.4 * fleck[..., None]) + 0.4 * fleck[..., None] * np.float32((0.34, 0.34, 0.31)); m = grown[..., None]; q = q * (1 - 0.85 * m) + 0.85 * m * np.float32((0.060, 0.085, 0.018)) * (0.5 + 0.9 * dark)[..., None]
        rows.append((np.float32(q), np.float32(h + 0.02 * (dark - 0.6) + 0.10 * m[..., 0] * N4(a, v, 0.25)), np.float32(np.where(wet > 0.5, 0.42, 0.93))))
    q, h, r = (np.concatenate(z) for z in zip(*rows)); texel = (a1 - a0) / n; h = gaussian_filter(h, 1.0) - gaussian_filter(h, step / texel * 1.8); rough = np.zeros((n // 4, n // 4, 3), np.uint8); rough[..., 1] = cv2.resize(r, (n // 4, n // 4), interpolation=cv2.INTER_AREA) * 255
    return {'color': glb.png(glb.srgb(np.clip(q, 0.003, 1))), 'normal': relief(0.09 * np.tanh(h / 0.09), 0.5 / texel), 'rough': glb.png(rough)}


def gorge():
    """The bay's wall, a picture of its own for every 65 m or so of it near the eye, 1.6 cm a sample, which is what a wide lens tells apart 8 m off, and a coarser one for each part beyond."""
    p = Parts()
    b = BACK
    pieces = ((b - 66, b, -18, 30, 0.10, 4096), (b, b + 66, -18, 30, 0.10, 4096), (b - 66, b, -66, -18, 0.10, 4096), (b, b + 66, -66, -18, 0.10, 4096), (b - 66, b, -114, -66, 0.12, 4096), (b, b + 66, -114, -66, 0.12, 4096), (b - 66, b + 66, -345, -114, 0.4, 4096), (b + 66, ALONG[-1] - 1, -640, 30, 0.6, 4096), (1, b - 66, -345, 30, 0.4, 2048))
    with ProcessPoolExecutor(4) as pool: pictures = list(pool.map(picture, *zip(*pieces)))
    for (a0, a1, v0, v1, step, _), look in zip(pieces, pictures):
        a, v = np.meshgrid(np.linspace(a0, a1, int((a1 - a0) / step) + 1), np.linspace(v1, v0, int((v1 - v0) / step) + 1)); h = wall(a, v, False)[0]; h = gaussian_filter(h, 1.7) - lean(a, v); o = place(a, h); q = sheet(np.stack([o[..., 0], v, o[..., 1]], -1), np.stack([(a - a0) / (a1 - a0), (v1 - v) / (v1 - v0)], -1)); face = np.stack([np.interp(a, ALONG, FACES[:, k]) for k in (0, 1)], -1).reshape(-1, 2)
        if (q[1][:, [0, 2]] * face).sum(1).mean() < 0: q = (q[0], -q[1], q[2][:, ::-1], q[3])
        p.add(look, q)
    # Over the brink the ground goes on, mossy and nearly level.
    a = np.linspace(1, ALONG[-1] - 1, 1400); w = np.linspace(0, 1, 60)[:, None] ** 2 * 45; o = place(a + 0 * w, wall(a, 0 * a + 30, False)[0] - lean(a, 0 * a + 30) - w); y = 30 + 0.8 * N2(o[..., 0], o[..., 1], 9) * np.minimum(w, 1) + 0.10 * w; v, n, t, _ = sheet(np.stack([o[..., 0], y, o[..., 1]], -1), o)
    if n[:, 1].mean() < 0: n, t = -n, t[:, ::-1]
    clad(p, v, n, t, lambda m, n: (('heath',), np.zeros(len(m), int)))
    # The slope at its foot is the survey's own, sharper: slabs where it is steep, turf, and a stream of rubble out of the bay.
    c = np.linspace(-1, 1, 1300); x, z = np.meshgrid((0.3 * c + 0.7 * c ** 3) * 420 + 20, (0.3 * c + 0.7 * c ** 3) * 330 - 90); w = np.stack([x, 0 * x, z], -1) @ lot.turn(OUTLOOK[3]); y = relief_at(OUTLOOK[0] + w[..., 0], OUTLOOK[2] + w[..., 2], False) - OUTLOOK[1]
    stream = np.exp(-((x - 14 - 0.16 * (z + 20) + 7 * N1(z, 0 * z, 60)) / (5 + 0.05 * np.maximum(-z, 0))) ** 4) * smooth(-330, -200, z); a_, _ = facets(x, z, 26, 81, 1.8, 0.4); b_, _ = facets(x, z, 8, 82, 1.7, 0.6); d_, _ = facets(x, z, 2.6, 83, 1.5, 0.2); bare = smooth(-0.2, 0.5, N1(x, z, 45) + 0.7 * N2(x, z, 16) + 0.6 * a_)
    y = y + 1.2 + (1 - stream) * (bare * (5.0 * a_ + 2.2 * b_ + 0.6 * d_) + 1.5 * N3(x, z, 18) + 0.35 * N4(x, z, 4)) + stream * (0.5 * d_ - 2)
    def kinds(m, n): f = lambda q: map_coordinates(q, [np.interp(m[:, 2], z[:, 0], np.arange(len(c))), np.interp(m[:, 0], x[0], np.arange(len(c)))], order=1); return ('gneiss', 'grass', 'rubble'), np.where(f(stream) > 0.5, 2, np.where((f(bare) > 0.45 + 0.4 * N3(m[:, 0], m[:, 2], 5)) | (n[:, 1] < 0.52), 0, 1))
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


# The road one flies down in `wingsuit_road`, in metres of its own: straight, level, about (0, 0, 0); heights beside it by how far it still is (rows, z) and how far right of its middle (columns), as read off a film.
FLY_S = np.array([-147, -100, -60, -45, -28, -17, -12, -9, -7, -5.5, -4.5, -3.5, 3.1, 3.9, 4.6, 6, 8, 11, 17, 28, 45.0])
FLY_Z = np.array([-260, -130, -85, -30, -10, 10, 30, 55, 85, 125.0])
FLY_Y = np.array([(112, 86, 63, 52, 39, 26, 19, 14, 10, 6, 3, .2, 0, -.8, -1.2, -2, -3.2, -5.5, -10, -15, -22), (104, 76, 51, 42, 28, 17, 12, 9, 6.5, 4, 2, .2, 0, -.8, -1.2, -2, -3.2, -5.5, -10, -15, -22), (106, 70, 38, 29, 20, 12, 8.5, 6.5, 5, 3.5, 1.8, .2, 0, -.8, -1.2, -2.2, -3.4, -5.8, -11, -14.6, -22),
    (104, 62, 29, 21.6, 15.9, 9.4, 7, 5.5, 4.4, 3.3, 1.7, .2, 0, -.8, -1.2, -2.2, -3.4, -5.8, -11, -14.6, -22), (100, 58, 28.6, 20, 14.8, 10.2, 7.2, 5.1, 3.8, 2.5, 1.2, .1, 0, -.8, -1.2, -2.1, -3.3, -5.7, -10.6, -14.6, -21.5), (91, 53, 26.6, 20.2, 13.3, 9, 7.2, 5.3, 3.8, 1.9, .9, .1, 0, -.7, -1.1, -2, -3.2, -5.6, -9.3, -13, -20.5),
    (81, 48, 26, 19.9, 13, 8.4, 6.4, 5, 3.5, 1.6, .4, 0, 0, -.6, -1, -2, -3, -5.2, -7.6, -11.9, -20), (72, 44, 24.6, 19.2, 11.2, 6.8, 5.2, 3.6, 1.7, -.2, -.5, -.1, 0, -.6, -1, -1.9, -2.8, -4.3, -7.5, -10.5, -19.5), (65, 40, 20, 17, 11.2, 6, 4.4, 2.3, .2, -1.2, -1.2, -.1, 0, -.5, -.8, -1.3, -2.1, -3.9, -7.8, -12, -19.2), (65, 40, 20, 17, 11.2, 6, 4.4, 2.3, .2, -1.2, -1.2, -.1, 0, -.5, -.8, -1.3, -2.1, -3.9, -7.8, -12, -19.2)])
FLY_Y[:, 11:13] = np.minimum(FLY_Y[:, 11:13], 0)  # nothing stands above the road itself
FLY_AT, FLY_FROM, HORN = 210, np.array([-0.4, 0.0, 57.9]), (-326.0, -206.0); FLY_SUN, FLY_FAR = (194, 36), np.float32((0.28, 0.26, 0.24))
# The shade of a mountain that the survey has not got, as the road sees its edge in the film: degrees to the right, and up.
FLY_SHADE = np.array([(12, -40), (16, -26), (30, -20), (45, -17.5), (52, -11), (58, -6), (70, -4), (90, -3), (105, 4), (120, 12), (144, 25), (186, 25), (196, -40)])
def in_its_shade(q):
    d = q - np.array([0, 8.0, 60.0]); far = np.hypot(d[..., 0], d[..., 2]); a = np.degrees(np.arctan2(d[..., 0], -d[..., 2])) % 360; up = np.degrees(np.arctan2(d[..., 1], far)); return smooth(-0.7, 0.7, np.interp(a, *FLY_SHADE.T, left=-90, right=-90) - up + 0.9 * N1(q[..., 0], q[..., 2], 130) + 0.5 * N2(q[..., 0], q[..., 2], 45)) * smooth(150, 260, far)
def fly_mid(z): return 0.05 - 0.0385 * z


def fly_lay():
    """How those metres lie in the survey: the place there of FLY_FROM (row, column, height) and the turn from ours to its east, up and south."""
    u, v = lie(LINE[:, 0], LINE[:, 1]); r, c = ROW + v / 2, COLUMN - u / 2; k = FLY_AT; a = np.arctan2(c[k + 6] - c[k - 6], r[k - 6] - r[k + 6]) + np.radians(7.8); p, q = np.radians([3.2, -6.7]); s, o = np.sin, np.cos
    m = np.array([[o(a), 0, -s(a)], [0, 1, 0], [s(a), 0, o(a)]]) @ np.array([[1, 0, 0], [0, o(p), -s(p)], [0, s(p), o(p)]]) @ np.array([[o(q), -s(q), 0], [s(q), o(q), 0], [0, 0, 1]])
    return r[k], c[k], float(map_coordinates(WIDE, [[r[k]], [c[k]]], order=1)[0]), m


def fly_survey(x, z):
    r, c, h, m = fly_lay(); y = np.zeros(np.shape(x))
    for _ in range(4):
        q = np.stack([x - FLY_FROM[0], y, z - FLY_FROM[2]], -1) @ m.T; y = y + map_coordinates(WIDE, [r + q[..., 2] / 2, c + q[..., 0] / 2], order=1, mode='nearest') - h - q[..., 1]
    return y


def fly(x, z, fine=True):
    """Heights beside that road; how far bare rock stands above (below 0: lies under) the heath that fills its hollows; and metres right of its middle."""
    s = x - fly_mid(z); i = map_coordinates(FLY_Y, [np.interp(z, FLY_Z, np.arange(len(FLY_Z))), np.interp(s, FLY_S, np.arange(len(FLY_S)))], order=1, mode='nearest') + 0.27 * np.maximum(-147 - s, 0)
    # The land goes over into the survey; a horn of rock stands on the hill, and ahead the road goes over the brow.
    r = np.hypot(x - HORN[0], z - HORN[1]) * (1 + 0.16 * N1(x, z, 60)); slope = np.clip(1 - r / 175, 0, 1); two = [np.hypot(x - HORN[0] - a, 1.25 * (z - HORN[1])) * (1 + 0.20 * N1(x, z, 19) + 0.10 * N2(x, z, 7)) for a in (-15, 17)]; tooth = np.maximum(smooth(25, 11, two[0]), 0.88 * smooth(27, 9, two[1])); i = i + 78 * slope + 52 * tooth + 9 * slope * N2(x, z, 34) - 0.0016 * np.maximum(-235 - z, 0) ** 2 * smooth(-60, 0, s); w = np.maximum.reduce([smooth(45, 130, s), smooth(-300, -600, z), smooth(-420, -620, s), smooth(118, 165, z)])
    if (w > 0).any(): i = i * (1 - w) + w * fly_survey(x, z)
    off = np.maximum(-s - 3.35, (s - 4.0) * 1.0); a, ca = facets(x, z, 8.5, 1, 2.1, 0.35); b, cb = facets(x, z, 2.9, 2, 1.8, 0.5); cut = smooth(11, 5.5, -s) * (s < 0) * smooth(75, 35, z)
    bare = N1(x, z, 31) + 0.6 * N2(x, z, 11) + 0.35 * N3(x, z, 4.2) + 1.1 * cut + 0.35 * smooth(-60, -10, s) + 2.5 * tooth + 1.6 * slope + 0.6 * smooth(60, 160, -s) + 0.45 * smooth(-4, -9, s) - 0.55
    rock = 0.75 * bare + 0.95 * a + 0.50 * b - 0.35 * ca - 0.16 * cb; heath = 0.30 * N2(x, z, 9) + 0.10 * N3(x, z, 1.3); big = facets(x, z, 26, 5, 1.7, 0.2)[0] * 7 * np.maximum(tooth, 0.8 * slope) + facets(x, z, 9, 6, 2.2, 0.3)[0] * 3.5 * tooth
    if fine: c, cc = facets(x, z, 0.85, 3, 1.6, 0.2); d, _ = facets(x, z, 0.27, 4, 1.4, 0.8); rock = rock + 0.20 * c + 0.06 * d - 0.06 * cc; heath = heath + 0.10 * N4(x, z, 0.42) + 0.05 * N3(x, z, 0.17)
    beside = smooth(0.4, 2.6, off); return i + beside * np.maximum(rock, heath) + big + (0.03 * N4(x, z, 0.5) + 0.05 * N3(x, z, 0.21)) * smooth(0, 0.4, off) * (1 - beside) - 0.05 * (off < 0), np.where(off < 0.75, -9.0, rock - heath), s


def fly_kinds(m, n):
    """What each place of it is: rock, brown heath, green, gravel."""
    x, z = m[:, 0], m[:, 2]; _, b, s = fly(x, z); green = N3(x, z, 13) + 0.7 * N4(x, z, 3.1) + 0.9 * smooth(8, 4.5, -s) * (s < 0) + 0.5 * (s > 4) + 0.7 * smooth(60, 140, -s) + 0.45 * N4(x, z, 0.55) + 0.35 * N3(x, z, 0.19) > 0.35
    return ('fly_rock', 'heath_rust', 'heath_green', 'gravel'), np.where((s > 3.0) & (s < 5.6 + 0.8 * N4(x, z, 1.1)), 3, np.where((b > 0) | (n[:, 1] < 0.5), 0, np.where(green, 2, 1)))


def fly_near():
    c = lambda *ps: np.concatenate([np.linspace(a, b, int(round((b - a) / d)), endpoint=False) for a, b, d in ps]); s, z = np.meshgrid(c((-46, -22, 0.2), (-22, -12, 0.11), (-12, 8, 0.075), (8, 20, 0.12), (20, 34, 0.25)), c((-120, -50, 0.3), (-50, -15, 0.13), (-15, 60, 0.085), (60, 112, 0.13))); x = s + fly_mid(z); y = fly(x, z)[0]; p = Parts(); cover(p, x, y, z, fly_kinds)
    # Blocks that lie about, and the rubble the road was banked up with.
    r = np.random.default_rng(5); count = 0
    for many, low, high, spread, sizes in ((900, -40, -4.6, 11.0, (-0.9, 0.55)), (1700, 4.4, 9.5, 1.5, (-1.25, 0.45)), (350, 5.0, 34, 9.0, (-0.9, 0.5))):
        for k in range(many):
            zz = r.uniform(-118, 110) if r.uniform() < 0.4 else r.uniform(-25, 70); far = r.exponential(spread); s = low + far if low > 0 else high - far
            if not low <= s <= high: continue
            big = float(np.clip(r.lognormal(*sizes), 0.10, 1.9)); x = s + fly_mid(zz); y, b, _ = fly(np.array([x]), np.array([zz]))
            if low < 0 and b[0] < -0.5 and r.uniform() < 0.7: continue
            put(p, 'fly_rock', rock(big * r.uniform(0.6, 1.25, 3) * [1, 0.7, 1], 3000 + count, 14, 26 if big > 0.5 else 16), (x, float(y[0]) - 0.22 * big, zz), r.uniform(0, 6.3), r.normal(0, 0.28, 2)); count += 1
    # A row of big ones along the kerb over the valley.
    zz = 62.0
    while zz > -118:
        big = r.uniform(0.55, 1.25); zz -= 0.6 * big + abs(r.normal(0.5, 0.9)); x = 4.55 + 0.25 * big + r.normal(0, 0.12) + fly_mid(zz); y = float(fly(np.array([x]), np.array([zz]))[0][0]); put(p, 'fly_rock', rock(big * r.uniform(0.7, 1.2, 3) * [1, 0.75, 1.2], 9000 + count, 13, 34), (x, max(y, -0.55) - 0.12 * big, zz), r.uniform(0, 6.3), r.normal(0, 0.2, 2)); count += 1
    p.write('fly_near'); print(count, 'blocks')


def fly_heath():
    """Where real heath stands on the heath beside that road, thinner with every metre from it: place, size, turn (x, y, z, w) and whether it has gone to rust."""
    r = np.random.default_rng(23); s, z = (a.ravel() + r.uniform(-0.22, 0.22, a.size) for a in np.meshgrid(np.r_[np.arange(-34, -3.4, 0.5), np.arange(4.6, 26, 0.5)], np.arange(-112, 72, 0.5))); x = s + fly_mid(z); y = fly(x, z)[0]; d = 0.35
    n = np.stack([fly(x - d, z)[0] - fly(x + d, z)[0], np.full(x.size, 2 * d), fly(x, z - d)[0] - fly(x, z + d)[0]], -1); n /= np.linalg.norm(n, axis=1, keepdims=True); kind = fly_kinds(np.stack([x, y, z], -1), n)[1]
    keep = ((kind == 1) | (kind == 2)) & (n[:, 1] > 0.6) & (N2(x, z, 3.0) + 0.5 * N3(x, z, 1.1) > -0.45) & (r.uniform(size=x.size) < smooth(36, 8, np.abs(s))); x, y, z, n, kind = (a[keep] for a in (x, y, z, n, kind))
    # Turned at random about its own up, and that laid along the slope.
    h = r.uniform(0, np.pi, x.size); lay = np.stack([n[:, 2], 0 * h, -n[:, 0], 1 + n[:, 1]], -1); lay /= np.linalg.norm(lay, axis=1, keepdims=True); a, b, c, w = lay.T; q = np.stack([a * np.cos(h) - c * np.sin(h), w * np.sin(h), c * np.cos(h) + a * np.sin(h), w * np.cos(h)], -1)
    np.concatenate([np.stack([x, y - 0.03, z, r.uniform(0.8, 1.35, x.size)], -1), q, (kind == 1)[:, None]], 1).astype('<f4').tofile(f'{OUT}/heath.bin'); print(x.size, 'patches of heath')


def raised(p, n, up=23.7):
    """The flier's arms and wings lifted in a V from 20 cm beside his spine, as a glide has them, his legs left as they are; points and normals."""
    w = np.clip((p[:, 1] - 0.2) / 0.7, 0, 1); x = np.maximum(np.abs(p[:, 0]) - 0.2, 0); side = np.sign(p[:, 0]); a = np.radians(up) * w * w * (3 - 2 * w); full = a * np.clip(x / 0.05, 0, 1) * side
    return np.stack([p[:, 0] - side * x * (1 - np.cos(a)), p[:, 1], p[:, 2] + x * np.sin(a)], 1), np.stack([n[:, 0] * np.cos(full) - n[:, 2] * np.sin(full), n[:, 1], n[:, 0] * np.sin(full) + n[:, 2] * np.cos(full)], 1)


def fly_helmet(p, dark, words):
    """A light shell as climbers wear, steep at its sides, with slits by the temples, a pale rim and fine lines like a map's, and `words` on its brow; in the head's own metres,
    from between the eyes, x to his left, y back, z up. Returns what turns it into the frame of `suit_fly`, whose head is thrown back by 58 degrees."""
    import decal; from PIL import Image; from sculpt import smin
    middle, size, e = np.array([0, 0.080, 0.036]), np.array([0.111, 0.142, 0.119]), 2.5; b = Block((-0.125, -0.085, -0.060), (0.125, 0.250, 0.185), 0.0015); x, y, z = b.x, b.y, b.z
    dome = lambda o: (1 - (np.abs((x - middle[0]) / (size[0] + o)) ** e + np.abs((y - middle[1]) / (size[1] + o)) ** e + np.abs((z - middle[2]) / (size[2] + o)) ** e) ** (1 / e)) * size[0]
    rim = z - 0.036 + 0.050 * smooth(0.02, 0.15, y); c, s_ = np.cos(np.radians(32)), np.sin(np.radians(32)); slits = -1
    for at, high, long, wide in ((0.022, 0.056, 0.020, 0.0050), (0.082, 0.058, 0.024, 0.0055), (0.150, 0.062, 0.020, 0.0050), (0.115, 0.098, 0.018, 0.0045)):
        u, v = (y - at) * c + (z - high) * s_, (z - high) * c - (y - at) * s_; slits = np.maximum(slits, np.minimum(1 - np.sqrt((u / long) ** 4 + (v / (wide * (1 + 0.35 * u / long))) ** 4) ** 0.5, 60 * (np.abs(x) - 0.045)) * wide)
    # Its crown stands a millimetre proud of its sides, as they are moulded.
    own = dome(0.0) + 0.0011 * smooth(0.004, -0.004, np.abs(x) - 0.060 - 0.10 * (y - 0.05))
    solid = lambda f: nets(np.pad(np.broadcast_to(f, b.shape).astype(np.float32)[1:-1, 1:-1, 1:-1], 1, constant_values=-1), b.low, b.d)
    shell = solid(np.minimum(np.minimum(smin(own, -slits, 0.004), -dome(-0.011)), rim)); band = solid(np.minimum(np.minimum(dome(0.0016), -dome(-0.012)), np.minimum(rim + 0.0015, 0.0052 - rim))); foam = solid(np.minimum(np.minimum(dome(-0.010), -dome(-0.026)), rim - 0.003))
    # The shell's picture lies round it by the compass from its middle, and is made from the place each texel has on it.
    n = 2048; lon, lat = np.meshgrid((np.arange(2 * n) + 0.5) / (2 * n) * 2 * np.pi - np.pi, np.radians(90 - (np.arange(n) + 0.5) / n * 150)); way = np.stack([np.sin(lon) * np.cos(lat), -np.cos(lon) * np.cos(lat), np.sin(lat)], -1); at = way / (np.abs(way / size) ** e).sum(-1, keepdims=True) ** (1 / e) + middle
    lump = lambda metres, seed: (lambda g: map_coordinates(g / g.std(), np.moveaxis(at / metres * 4 + 200, -1, 0), order=1, mode='grid-wrap'))(gaussian_filter(np.random.default_rng(seed).normal(size=(64, 64, 64)), 2.0, mode='wrap')).astype(np.float32)
    height = 2.6 * lump(0.040, 3) + 0.7 * lump(0.017, 4); gy, gx = np.gradient(height); gx = gx / np.maximum(np.cos(lat), 0.05); line = np.clip(1.6 - np.abs(np.mod(height + 0.5, 1) - 0.5) / np.maximum(np.hypot(gx, gy), 1e-4), 0, 1)
    k = 12000; m = Image.new('RGB', (int(0.19 * k), int(0.07 * k))); decal.words(m, words, (m.width / 2, m.height / 2), 0.034 * k, (255, 255, 255), gap=0.02); m = np.asarray(m)[..., 0].astype(np.float32) / 255; edge = cv2.GaussianBlur(cv2.dilate(m, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (31, 31))), (0, 0), 1.5)
    u, v = (0.095 + at[..., 0]) * k, (0.035 - (at[..., 2] - 0.075)) * k; front = at[..., 1] < 0.05; ink, letters = (cv2.remap(q, u.astype(np.float32), v.astype(np.float32), cv2.INTER_AREA, borderValue=0) * front for q in (edge, m))
    grime = np.clip(0.5 + 0.35 * lump(0.05, 5) + 0.3 * lump(0.009, 6), 0, 1.5); marks = np.zeros((n, 2 * n), np.uint8); g = np.random.default_rng(7)
    for _ in range(420): a = g.uniform(0, 1, 2) * (2 * n, n); q = a + g.normal(size=2) * (34, 22); cv2.line(marks, tuple(int(i) for i in a), tuple(int(i) for i in q), int(g.uniform(30, 150)), 1, cv2.LINE_AA)
    marks = marks.astype(np.float32) / 255; colour = np.float32((0.010, 0.25, 0.155)) * (1 - 0.35 * line + 0.05 * lump(0.03, 8))[..., None]
    for mask, tone in ((ink, (0.010, 0.012, 0.014)), (letters, (0.60, 0.60, 0.59))): colour = colour * (1 - mask[..., None]) + np.float32(tone) * mask[..., None]
    colour = colour * (1 - 0.10 * grime - 0.25 * marks)[..., None] + np.float32((0.20, 0.17, 0.13)) * (0.05 * grime + 0.18 * marks)[..., None]; square = lambda a: cv2.resize(a.astype(np.float32), (2 * n, 2 * n)); paint = lot.painted(np.clip(square(colour), 0, 1), square(0.36 + 0.10 * grime + 0.2 * marks))
    c, s_ = np.cos(np.radians(58)), np.sin(np.radians(58)); M = np.array([[-1, 0, 0], [0, -s_, c], [0, c, s_]]); O = np.array([0, 1.677, -0.014])
    v, nn, t = shell; d = v - middle; uv = np.stack([(np.arctan2(d[:, 0], -d[:, 1]) + np.pi) / (2 * np.pi), (90 - np.degrees(np.arcsin(np.clip(d[:, 2] / np.linalg.norm(d, axis=1), -1, 1)))) / 150], 1)
    # What crosses the back's seam gets corners of its own there.
    over = np.ptp(uv[t][..., 0], axis=1) > 0.5; new = t[over].ravel(); more = uv[new] + np.stack([(uv[new, 0] < 0.5) * 1.0, 0 * new], 1); t = t.copy(); t[over] = len(v) + np.arange(len(new)).reshape(-1, 3); v, nn, uv = np.concatenate([v, v[new]]), np.concatenate([nn, nn[new]]), np.concatenate([uv, more])
    p.add(paint, (v @ M.T + O, nn @ M.T, t, uv)); p.add(lot.plain((0.62, 0.62, 0.60), 0.42, dust=0.10), (band[0] @ M.T + O, band[1] @ M.T, band[2])); p.add(dark, (foam[0] @ M.T + O, foam[1] @ M.T, foam[2])); return M, O


def fly_wing():
    """The flier's wings as the air fills them: from the shoulders out over arms and hands to a dark tip, down a nearly straight edge to the ankles, in the stance of `suit_fly`;
    cells sewn from front to back, creased where they are sewn. And the mount of a camera on his helmet."""
    from scipy.interpolate import PchipInterpolator as through
    p = Parts(); cloth, dark = lot.plain((0.002, 0.21, 0.42), 0.40, dust=0.02), lot.plain((0.012, 0.013, 0.016), 0.5, dust=0.0); n = 200; band, tip = (0.268, 0.312), 0.66; u, v = np.meshgrid(np.sort(np.r_[np.linspace(0, 1, 180), band, tip]), np.linspace(0, 1, n) ** 1.6); r = np.random.default_rng(8)
    # The front edge over the arm, the back edge from between the feet, which it covers, out and up to the tip, and how far his limbs lie from the plane of his chest.
    front, back = (lambda t, *q: np.stack([through(t, k)(u) for k in zip(*q)], -1) for _ in 'ab'); a = front((0, 0.25, 0.55, 0.8, 1), (0.0, 1.42), (0.29, 1.405), (0.52, 1.245), (0.69, 1.120), (0.80, 1.010)); b = back((0, 0.22, 0.40, 0.7, 1), (0.0, 0.06), (0.52, -0.04), (0.575, 0.17), (0.635, 0.52), (0.815, 0.90))
    along = b - a; chord = np.linalg.norm(along, axis=-1); d = v * chord; deep = through((0.1, 0.3, 0.5, 0.7, 0.9, 1.5), (0.125, 0.135, 0.13, 0.05, -0.012, -0.018))
    thick = through((0, 0.3, 0.55, 0.8, 1), (0.098, 0.090, 0.069, 0.038, 0.014))(u); nose = np.sqrt(np.clip(1 - (1 - np.clip(d / thick, 0, 1)) ** 2, 0, 1)); half = thick * nose * (0.16 + 0.84 * np.exp(-(np.maximum(d - thick, 0) / 0.26) ** 2)) * np.clip((chord - d) / 0.05, 0, 1) ** 0.5
    # Cells bulge between their seams; short creases run out from each seam and from the cap.
    cell = 9 * u; bulge = np.abs(np.sin(np.pi * cell)) ** 0.45 - 0.75; near = np.exp(-np.abs(np.mod(cell + 0.5, 1) - 0.5) / 0.16) + 1.6 * np.exp(-np.abs(u - 0.66) / 0.05) + 1.2 * np.exp(-np.abs(u - 0.29) / 0.05)
    noise = lambda y, x: (lambda g: g / g.std())(gaussian_filter(r.normal(size=u.shape), (y, x)))
    for k in (-1, 1):
        for face in (-1, 1):
            out = half + (0.0022 * bulge + 0.0024 * near * (1.3 * np.abs(noise(3.5, 16)) ** 0.7 - 1) + 0.0016 * noise(9, 9)) * np.clip(half / 0.02, 0, 1) * np.clip(d / 0.03, 0, 1); q = a + along * v[..., None]; g = np.stack([k * q[..., 0], q[..., 1], deep(q[..., 1]) + face * out], -1); w, nn, t = sheet(g, flip=k * face > 0)[:3]
            ink = u.ravel()[t].mean(1); ink = (ink > tip) | (ink > band[0]) & (ink < band[1])  # both along lines of the mesh
            for some, look in ((ink, dark), (~ink, cloth)): keep, at = np.unique(t[some], return_inverse=True); p.add(look, (*raised(w[keep], nn[keep]), at.reshape(-1, 3)))
    # The camera's mount stands on his helmet over the brow, which leans 40 degrees forward there.
    M, O = fly_helmet(p, dark, 'BAGEL'); head = lambda y, z: M @ (0, y, z) + O
    up, round_ = np.meshgrid(np.linspace(-np.pi / 2, np.pi / 2, 49), np.linspace(-np.pi, np.pi, 97), indexing='ij'); bent = lambda q, e: np.sign(q) * np.abs(q) ** e; way = lambda e: np.stack([bent(np.cos(up), e) * bent(np.cos(round_), e), bent(np.sin(up), e), bent(np.cos(up), e) * bent(np.sin(round_), e)], -1)
    for h, size in ((0.0, (0.0195, 0.006, 0.029)), (0.010, (0.0155, 0.011, 0.023)), (0.022, (0.009, 0.007, 0.014))):
        # A block with rounded edges, its normals those of its surface.
        turn = np.asarray(lot.turn(0, 18)); q = way(0.3) * size; n_ = way(1.7) / size; n_ = n_ / np.linalg.norm(n_, axis=-1, keepdims=True); v_, _, t_ = sheet(q)[:3]; t_ = t_[np.linalg.norm(np.cross(v_[t_[:, 1]] - v_[t_[:, 0]], v_[t_[:, 2]] - v_[t_[:, 0]]), axis=1) > 1e-12]
        if (np.cross(v_[t_[:, 1]] - v_[t_[:, 0]], v_[t_[:, 2]] - v_[t_[:, 0]]) * v_[t_].mean(1)).sum() < 0: t_ = t_[:, ::-1]
        p.add(dark, (v_ @ turn.T + head(-0.020 - 0.643 * h, 0.119 + 0.766 * h), n_.reshape(-1, 3) @ turn.T, t_))
    p.write('suit_wing')


def fly_road():
    """Its tarmac with worn lines, 3 m painted and 4 left out, and the kerb towards the valley."""
    z = np.concatenate([np.arange(-420, -40, 0.25), np.arange(-40, 122, 0.06)]); r = np.random.default_rng(3); p = Parts(); fall = lambda z: -0.0016 * np.maximum(-235 - z, 0) ** 2; zz, a = np.meshgrid(z, np.linspace(-3.05, 3.14, 41), indexing='ij'); edge = (np.abs(a) > 2.9) * (0.06 * N3(zz, a, 0.9) + 0.03 * N4(zz, a, 0.22)); level = lambda s, z: 0.02 * (1 - (s / 3.1) ** 2) + 0.006 * N2(s, z, 1.7) + fall(z)
    p.add(KIND('tarmac_dry'), sheet(np.stack([a + edge * (a < 0) + fly_mid(zz), level(a, zz) - 0.05 * (a < -3.0), zz], -1), np.stack([a, zz], -1) / TILE['tarmac'], flip=True)); paint = lot.plain((0.60, 0.59, 0.55), 0.7, dust=0.10)
    for side, shift in ((-1, 0.0), (1, 2.2)):
        q = np.concatenate([np.arange(-420, -40, 0.1), np.arange(-40, 120, 0.02)]); zz, w = np.meshgrid(q, np.linspace(-0.055, 0.055, 6), indexing='ij'); s = 2.47 * side + w; v, n, t = sheet(np.stack([s + fly_mid(zz), level(s, zz) + 0.004, zz], -1), flip=True)[:3]; m = v[t].mean(1)
        p.add(paint, (v, n, t[(np.mod(m[:, 2] + shift, 7.0) < 3.0) & (N3(m[:, 0], m[:, 2], 0.06) + 0.8 * N4(m[:, 0], m[:, 2], 0.021) + 0.6 * N2(m[:, 0], m[:, 2], 0.9) > -1.25)]))
    for z0 in np.arange(-300, 118, 4.0):
        z = z0 + np.linspace(0.02, 3.98, 50); prof = np.array([(-0.38, -0.3), (-0.375, 0.09), (-0.34, 0.13), (-0.1, 0.145), (0.2, 0.14), (0.35, 0.12), (0.385, 0.07), (0.39, -0.9)]); s = 3.52 + r.normal(0, 0.015); lean = r.normal(0, 0.015); q = np.stack([np.stack([fly_mid(z) + s + a + 0.012 * N3(z, 0 * z + a, 0.3), b + lean * a + fall(z) + 0.008 * N3(z, 0 * z + a * 9, 0.23), z], -1) for a, b in prof], 0); p.add(KIND('concrete'), sheet(q, flip=False)[:3], 1.7)
    p.write('fly_road')


def fly_hill():
    """The hill over that road with its horn, and the slope under it, as far as the survey is too coarse."""
    c = lambda *ps: np.concatenate([np.linspace(a, b, int(round((b - a) / d)), endpoint=False) for a, b, d in ps]); s, z = np.meshgrid(c((-640, -400, 3), (-400, -200, 1.1), (-200, -47, 0.5), (-47, 34, 0.5), (34, 60, 0.45), (60, 171, 1.8)), c((-640, -300, 3), (-300, -120, 0.6), (-120, 112, 0.5), (112, 172, 0.35))); x = s + fly_mid(z); inside = lambda x, z, e: (x - fly_mid(z) > -46 + e) & (x - fly_mid(z) < 34 - e) & (z > -120 + e) & (z < 112 - e)
    y = fly(x, z)[0] - 0.5 * inside(x, z, 0.2) - 0.3 * (np.abs(s) < 4.2); p = Parts(); cover(p, x, y, z, lambda m, n: fly_kinds(m, n), lambda m: ~inside(m[:, 0], m[:, 2], 2.0)); p.write('fly_hill')


def shaded(h, d, m):
    """What of ground `h`, `d` metres a sample, lies in the shade of other ground, 0 to 1: the engine's own shadows end a few hundred metres off. `m` turns it into the shot's axes."""
    a, e = np.radians(FLY_SUN); sun = np.array([np.sin(a) * np.cos(e), np.sin(e), -np.cos(a) * np.cos(e)]) @ m.T; way = sun[[0, 2]] / np.hypot(sun[0], sun[2]); rise = sun[1] / np.hypot(sun[0], sun[2]); over = np.full(h.shape, -99, np.float32)
    for far in np.arange(3 * d, 4200, 3 * d if d < 8 else d): over = np.maximum(over, cv2.warpAffine(h, np.float32([[1, 0, way[0] * far / d], [0, 1, way[1] * far / d]]), h.shape[::-1], flags=cv2.INTER_LINEAR | cv2.WARP_INVERSE_MAP, borderMode=cv2.BORDER_REPLICATE) - h - rise * far)
    return smooth(-2, 6, over)


def fly_far():
    """The survey as one sees it from there, near and far."""
    r0, c0, h0, m = fly_lay(); lay = lambda rows, cols, y: np.stack([cols * 2, y - h0, rows * 2], -1) @ m + FLY_FROM; hole = lambda q: (q[:, 0] - fly_mid(q[:, 2]) > -632) & (q[:, 0] - fly_mid(q[:, 2]) < 166) & (q[:, 2] > -632) & (q[:, 2] < 168); parts = Parts()
    n = len(WIDE); h = WIDE; colour, water = painted_land(h, 2.0, 41, green=2.6); k = 4096; colour = colour * FLY_FAR; rr, cc = np.meshgrid(np.arange(n), np.arange(n), indexing='ij'); gy, gx = np.gradient(gaussian_filter(h, 1.0), 2.0); colour = colour * (1 - 0.5 * smooth(0.9, 2.2, np.hypot(gx, gy)))[..., None]; dark = np.maximum(shaded(h, 2.0, m), in_its_shade(lay(rr - r0, cc - c0, h))); print('in shade', dark.mean()); colour = colour * (1 - dark[..., None] * np.float32((0.985, 0.98, 0.97))); stuff = maps(h, 2.0, gaussian_filter(h, 2.2), np.zeros((n, n), np.float32), np.clip(cv2.resize(colour.astype(np.float32), (k, k), interpolation=cv2.INTER_CUBIC), 0.002, 1)); rough = np.zeros((n, n, 3), np.uint8); rough[..., 1] = np.where(water, 12, 235); stuff['rough'] = glb.png(cv2.resize(rough, (2048, 2048), interpolation=cv2.INTER_AREA))
    w = np.linspace(-1, 1, 1500); w = (0.35 * w + 0.65 * w ** 3) * n; row, col = (np.unique(np.clip(q, 0, n - 1)) for q in (r0 + w, c0 + w)); cc, rr = np.meshgrid(col, row); y = map_coordinates(gaussian_filter(h, 0.6), [rr, cc], order=1); v, nn, t, uv = sheet(lay(rr - r0, cc - c0, y), np.stack([(cc + 0.5) / n, (rr + 0.5) / n], -1), flip=True); parts.add(stuff, (v, nn, t[~hole(v[t].mean(1))], uv)); assert nn[:, 1].mean() > 0.3
    n = len(FAR); d = 32.0; colour, _ = painted_land(FAR, d, 51); s = (n - 1) / 2; rr, cc = np.meshgrid(np.arange(n), np.arange(n), indexing='ij'); colour = colour * FLY_FAR * (1 - np.maximum(shaded(FAR, d, m), in_its_shade(lay((rr - s) * d / 2 + 1535.5 - r0, (cc - s) * d / 2 + 1535.5 - c0, FAR)))[..., None] * 0.92); w = np.linspace(-1, 1, 700); e = s + (0.3 * w + 0.7 * w ** 3) * s; cc, rr = np.meshgrid(e, e); inner = np.maximum(np.abs(cc - s), np.abs(rr - s)) * d; y = map_coordinates(FAR, [rr, cc], order=1) - 60 * smooth(3300, 2700, inner); v, nn, t, uv = sheet(lay((rr - s) * d / 2 + 1535.5 - r0, (cc - s) * d / 2 + 1535.5 - c0, y), np.stack([(cc + 0.5) / n, (rr + 0.5) / n], -1), flip=True)
    parts.add(maps(FAR, d, gaussian_filter(FAR, 1.5), np.zeros((n, n), np.float32), np.clip(colour, 0.002, 1).astype(np.float32)), (v, nn, t[inner.reshape(-1)[t].max(1) > 2950], uv)); parts.write('fly_far')


# That mountain, as the road sees its rim against the sky in the film: degrees to the right, and up. Its foot goes under the survey's ground.
FLY_HORN = np.array([(58, -8), (66, 4), (76, 13), (93, 15.3), (104, 16.2), (112, 15.1), (117, 18.2), (121.4, 25.2), (124.3, 26.7), (126, 29.2), (130, 31.4), (134.4, 33.6), (138, 34.6), (143.7, 34.1), (147.3, 31.8), (154, 29.1), (158.3, 25.9), (159.5, 24.1), (166.5, 22.2), (174.6, 19.3), (185, 15), (200, 9), (216, 2), (226, -10)])
def fly_horn():
    """The mountain beside the sun: a shelf over a cliff, and the horn that stands on it, all but its left end in its own shade; its foot runs out into the survey's ground."""
    n, d, far, shelf = 2048, 3000 / 2047, 1300.0, 15.0; x, z = np.meshgrid(np.arange(n) * d - 1100, np.arange(n) * d - 935); off = np.hypot(x, z + 35); a = np.degrees(np.arctan2(x, -z - 35)) % 360 + 1.2 * N1(x, z, 210) + 0.5 * N2(x, z, 60)
    rim = np.interp(a, *FLY_HORN.T); tan = lambda q: np.tan(np.radians(q)); t = (off - 420) / (far - 420); low = np.interp(t, (0, 0.3, 0.42, 0.8, 1), (-0.5, 0.05, 0.62, 0.85, 1)) * tan(np.minimum(rim, shelf)); high = np.interp(t, (0, 0.55, 0.72, 0.86, 1), (0, 0, 0.3, 0.55, 1)) * np.maximum(tan(rim) - tan(shelf), 0)
    h = np.where(off < far, off * (low + high), far * (low + high) - 0.8 * (off - far)) + 3; h = h + smooth(0.1, 0.4, t) * (9 * N1(x, z, 130) + 6 * np.abs(N2(x, z, 48)) + 3 * np.abs(N3(x, z, 17)) + 1.2 * N4(x, z, 6))
    # Its cliff stands in buttresses with gullies between them, longer down the slope than across, and those in blocks; the shelf above is smoother.
    across, down = np.radians(np.degrees(np.arctan2(x, -z - 35)) % 360) * 800 + 16 * N2(x, z, 90), off + 20 * N3(x, z, 90); rough = smooth(0.06, 0.22, t) * (1 - 0.75 * smooth(0.42, 0.52, t)); tone = 0
    for cell, seed, tall, long in ((130, 61, 55, 0.35), (52, 62, 28, 0.5), (21, 63, 15, 0.75), (9, 64, 6, 0.9)): b, crack = facets(across, down, cell, seed, long, 0.12); h = h + rough * tall * (b - 0.6 * crack); tone = tone + 0.45 * b - 0.55 * crack
    near = smooth(620, 1000, off + 60 * N1(x, z, 150)); h = (h * near + (fly_survey(x, z) - 6) * (1 - near)).astype(np.float32)
    # What turns away from the sun is dark by itself, so only the rest is painted as shade.
    east, up = np.radians(FLY_SUN); gz, gx = np.gradient(h, d); faces = (np.sin(up) - np.cos(up) * (gx * np.sin(east) - gz * np.cos(east))) / np.sqrt(1 + gx * gx + gz * gz)
    colour, _ = painted_land(h + LEVEL, d, 61, 0.35, 1.8); sunny = np.maximum(smooth(128, 104, a) * smooth(0.32, 0.45, t), smooth(0.12, -0.02, faces))[..., None]; shade = np.float32((0.075, 0.060, 0.035)) + smooth(0.30, 0.55, t)[..., None] * np.float32((0.17, 0.14, 0.065)); colour = colour * FLY_FAR * (shade + sunny * (1 - shade)) * np.exp(0.2 + (0.35 + 0.65 * rough) * tone)[..., None]; p = Parts(); k = np.arange(0, n, 2); at = np.ix_(k, k)
    v, nn, tri, uv = sheet(np.stack([x, h, z], -1)[at], np.stack([(np.meshgrid(k, k)[0] + 0.5) / n, (np.meshgrid(k, k)[1] + 0.5) / n], -1), flip=True); m = v[tri].mean(1); ok = (np.hypot(m[:, 0], m[:, 2] + 35) > 640) & (np.interp(np.degrees(np.arctan2(m[:, 0], -m[:, 2] - 35)) % 360, *FLY_HORN.T) > -7); assert nn[:, 1].mean() > 0.3
    p.add(maps(h, d, gaussian_filter(h, 2.0), np.zeros((n, n), np.float32), np.clip(colour, 0.002, 1).astype(np.float32)), (v, nn, tri[ok], uv)); p.write('fly_horn')


JOBS = dict(near=near, road=road, mid=lambda: mid('pass_mid', 0, 0, lambda x, z: (lambda y, b, s: (y - 1.5 * beside(x, z) - 0.25 * (np.abs(s) < HALF + 0.4), b))(*ground(x, z, False)), hole=beside), valley=valley, far=far, summit=summit, crag=crag, gorge=gorge, water=water, fly_near=fly_near, fly_road=fly_road, fly_hill=fly_hill, fly_far=fly_far, fly_horn=fly_horn, fly_heath=fly_heath, fly_wing=fly_wing)
if __name__ == '__main__':
    for name in sys.argv[4:] or JOBS: JOBS[name]()
    if not sys.argv[4:] or {'near', 'road'} & set(sys.argv[4:]):
        plants = grown(); at = lambda z: np.array([np.interp(z, Z, X), np.interp(z, Z, Y)])
        assert (np.abs(at(0)) < (1.5, 0.5)).all() and at(-100)[1] < at(100)[1], 'the road goes through the origin and falls away ahead'
        with open(f'{OUT}/fjord.bin', 'wb') as f: np.float32([len(plants), *standing()]).tofile(f); np.stack([X, Y], 1).astype('<f4').tofile(f); plants.astype('<f4').tofile(f)
        print(len(plants), 'plants', standing())
