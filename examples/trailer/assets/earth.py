"""earth.py HEIGHTS TEXTURES OUT_FOLDER [NAME…]: dirt that people ride on, each shot's piece of it about its own origin and looking along -z,
in a country of hills (`hills`, and where it lies for each piece in PIECES), and earth.bin: for each piece in order its size, how many plants,
384 x 384 heights and for each plant which one, x, y, z, size and turn. HEIGHTS is 6 km of relief as a square of numpy floats, north first."""
import sys
import cv2
import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates
import glb
import lot
from lot import Parts, lumps, relief, sheet
from sculpt import surface

HEIGHTS, TEXTURES, OUT = sys.argv[1:4]
lot.OUT = OUT
DEM = np.load(HEIGHTS); ACROSS = 6000.0
PLANTS = ['karoo_l', 'karoo_m', 'karoo_s', 'oak', 'tree', 'bush_a', 'bush_c', 'grass_large_b', 'grass_mid_a', 'hay_d', 'hay_e', 'rock_a', 'rock_b', 'stone', 'flower_c']
smooth = lambda a, b, x: (lambda t: t * t * (3 - 2 * t))(np.clip((x - a) / (b - a), 0, 1))


def field(seed):
    """Smooth noise anywhere on the plane, about -1 to 1: f(x, z, size)."""
    a = np.random.default_rng(seed).normal(size=(64, 64)).astype(np.float32); a = gaussian_filter(a, 0.6, mode='wrap'); a /= 1.6 * a.std()
    return lambda x, z, size: map_coordinates(a, [np.asarray(z) / size + 17.3 * seed, np.asarray(x) / size + 7.7 * seed], order=3, mode='grid-wrap')


def country(x, z):
    d = ACROSS / len(DEM); return map_coordinates(DEM, [(np.asarray(z) + ACROSS / 2) / d - 0.5, (np.asarray(x) + ACROSS / 2) / d - 0.5], order=3, mode='nearest')


class Piece:
    """`at` is where its origin lies in the country and `azimuth` the way its -z looks there, degrees from north to the east; `high` how far its ground is raised."""
    def __init__(s, at, azimuth, high=0.0): s.at, s.a = at, np.radians(azimuth); s.zero = float(country([at[0]], [at[1]])[0]) + high; s.high = high
    def around(s, x, z): c, n = np.cos(s.a), np.sin(s.a); return country(s.at[0] + x * c - z * n, s.at[1] + x * n + z * c) - s.zero


def grid(size, n, x0=0.0, z0=0.0, tight=1.0):
    """Points over a square, closer together about its middle."""
    c = np.linspace(-1, 1, n); c = np.sign(c) * np.abs(c) ** tight * size / 2; return np.meshgrid(c + x0, c + z0)


def cover(parts, x, y, z, bare, earth, green, tile=2.0):
    """The ground as a sheet, `earth` where `bare` is above 0 and `green` elsewhere."""
    v, n, t, uv = sheet(np.stack([x, y, z], -1), np.stack([x, z], -1) / tile, flip=True); b = np.asarray(bare).reshape(-1)[t].mean(1) > 0
    for m, k in ((earth, b), (green, ~b)):
        if k.any(): used, index = np.unique(t[k], return_inverse=True); parts.add(m, (v[used], n[used], index.reshape(-1, 3), uv[used]))


def scattered(rng, n, area, height, where, kinds, size, sink=0.05):
    """Up to `n` of `kinds` over `area` (x0, x1, z0, z1), as likely as `where(x, z)` says."""
    x, z = rng.uniform(area[0], area[1], n), rng.uniform(area[2], area[3], n); k = rng.uniform(size=n) < where(x, z); x, z = x[k], z[k]; s = rng.uniform(*size, len(x))
    return np.stack([rng.choice([PLANTS.index(q) for q in kinds], len(x)).astype(float), x, height(x, z) - sink * s, z, s, rng.uniform(0, 360, len(x))], 1)


N1, N2, N3, N4 = field(1), field(2), field(3), field(4)
ruts = lambda x, z, at, wide=0.07, deep=0.03: -deep * np.exp(-((x - at) / wide) ** 2) + 0.5 * deep * np.exp(-((np.abs(x - at) - 1.9 * wide) / (0.7 * wide)) ** 2)


def clods(x, z, much): return much * (0.6 * np.abs(N1(x, z, 0.55)) + 0.4 * np.abs(N2(x, z, 0.21)) + 0.25 * np.abs(N3(x, z, 0.09)))


def jump():
    """A lane of dirt up the side of a green hill to a lip, a gap, and the country beyond."""
    p = Piece((-1080, -560), 330, 2.0)
    def shape(x, z):
        base = p.around(x, z); lane = 5.2 + 0.9 * N1(x * 0 + 3, z, 9); d = np.abs(x) - lane
        rise = np.interp(z, [-60, -31, -24.6, -23.4, -10, 4, 30], [1.0, 2.0, 3.2, 8.6, 3.4, 0.4, -1.0]); rise = rise + 0.0 * x
        soft = gaussian_filter(rise, 2) if np.ndim(rise) == 2 and min(rise.shape) > 9 else rise
        h = soft - 1.6; side = smooth(0, 9, d); tilt = np.where(x > 0, 0.55 * np.clip(d, 0, 9), -0.62 * np.clip(d, 0, 14)); h = h + tilt
        away = smooth(14, 60, np.hypot(x, z + 14) - 6); h = h * (1 - away) + base * away
        bare = 1.0 - 1.6 * smooth(-0.6, 0.8, d + 0.9 * N2(x, z, 2.7)) + 0.5 * (N3(x, z, 6) > 0.75)
        track = sum(ruts(x, z, a + 0.6 * N4(x * 0, z, 14 + k), 0.08, 0.035) for k, a in enumerate((-3.1, -2.2, -1.0, -0.3, 0.8, 1.9, 2.6, 3.7))) * smooth(0.5, -0.5, d)
        return h + track + 0.10 * N2(x, z, 2.2) * side + 0.05 * N1(x, z, 1.1) + clods(x, z, 0.05 + 0.10 * smooth(-1.5, 0, d) * smooth(3, 0, d)), bare
    grows = lambda x, z: smooth(6.4, 8.5, np.abs(x)) * (0.55 + 0.45 * np.sign(x)) * (np.hypot(x, z + 14) < 90)
    r = np.random.default_rng(1); h = lambda x, z: shape(x, z)[0]
    return p, shape, 150, [scattered(r, 900, (-60, 60, -80, 40), h, grows, ['karoo_l', 'karoo_m', 'karoo_s', 'oak'], (0.7, 1.25)), scattered(r, 1800, (-40, 40, -60, 30), h, lambda x, z: 0.7 * (np.abs(x) > 6.0), ['karoo_s', 'bush_a', 'bush_c', 'hay_e'], (0.5, 1.2)), scattered(r, 700, (-9, 9, -40, 20), h, lambda x, z: 0.8, ['rock_a', 'rock_b', 'stone'], (0.3, 1.1), 0.02)]


def hump():
    """A ridge with a dirt jump on it, a bank of dark earth past that and brush on its right."""
    p = Piece((318, -180), 4, 0.6)
    def shape(x, z):
        base = p.around(x, z); lane = 2.3 + 0.4 * N1(x * 0 + 5, z, 5); rise = np.interp(z, [-90, -44, -30, -26, -20.5, -17, -13.2, -12.4, -6.5, 0, 14], [-3.0, -1.2, 0.8, 1.9, 0.0, 1.5, 3.0, 3.05, 0.35, -0.2, -1.0]) + 0.0 * x
        d = np.abs(x - 0.4 * np.sin(z / 9)) - lane; h = rise - 1.0 + np.where(x > 0, 0.42 * np.clip(d, 0, 4), -0.45 * np.clip(d, 0, 12)); away = smooth(9, 45, np.hypot(x, z + 16) - 8); h = h * (1 - away) + base * away
        bare = 1.0 - 1.7 * smooth(0.2, 1.8, d + 0.8 * N2(x, z, 1.9)); track = sum(ruts(x, z, a + 0.3 * N4(x * 0, z, 11 + k), 0.045, 0.02) for k, a in enumerate((-1.1, -0.4, 0.1, 0.7, 1.3))) * smooth(0.3, -0.5, d)
        return h + track + 0.07 * N2(x, z, 1.7) + 0.03 * N1(x, z, 0.8) + clods(x, z, 0.03 + 0.12 * smooth(-1.0, 0.2, d) * smooth(3, 0.5, d)), bare
    r = np.random.default_rng(2); h = lambda x, z: shape(x, z)[0]
    return p, shape, 130, [scattered(r, 800, (-1, 50, -70, 25), h, lambda x, z: smooth(4.4, 6.5, x) * 0.8, ['karoo_l', 'karoo_m', 'karoo_s'], (0.5, 1.0)), scattered(r, 500, (-60, -3, -70, 25), h, lambda x, z: smooth(9, 22, -x) * 0.35, ['karoo_l', 'karoo_m', 'karoo_s'], (0.5, 1.0)), scattered(r, 9000, (-16, 14, -50, 8), h, lambda x, z: 0.95 * (np.abs(x) > 3.4 + 0.5 * N2(x, z, 1.9)) * (np.hypot(x, z) > 1.5), ['hay_e', 'hay_d', 'grass_large_b', 'hay_e'], (0.9, 1.9)), scattered(r, 1100, (-5, 7, -40, 5), h, lambda x, z: 0.9, ['rock_a', 'rock_b', 'stone'], (0.2, 0.9), 0.02)]


def edge():
    """The broken lip of a red bank high over a field that machines have shaped for riding."""
    p = Piece((-1520, -470), 262, 21.0)
    def shape(x, z):
        far = -z; lip = 1.35 + 0.45 * N1(x, z * 0, 2.1) - 0.38 * np.clip(x, 0, 9) + 0.55 * np.clip(-x - 1.2, 0, 6); d = far - lip
        near = -1.72 + 0.32 * np.clip(x - 0.5, 0, 8) + 0.10 * N2(x, z, 1.6) - 0.05 * far; fall = near - 1.9 * np.clip(d, 0, 11) * smooth(0, 0.9, d) + 0.35 * N1(x, z, 2.7) * smooth(0, 1, d) * smooth(14, 6, d) + 0.12 * np.abs(N2(x * 2.2, z, 1.3)) * smooth(-0.6, 0.4, d)
        base = p.around(x, z); flat = -21.6 + 0.02 * (far - 100); inside = smooth(15, 26, far) * smooth(215, 170, np.hypot(x * 0.8, far - 20))
        waves = 1.1 * np.maximum(0, np.sin((far + 0.25 * x) / 6.4 + 2.2 * N3(x, z, 60))) ** 2 * smooth(0.1, 0.7, N4(x, z, 55)) + 2.4 * np.maximum(0, N1(x, z, 26)) ** 1.5 + 0.18 * np.sin((x * np.cos(N2(x, z, 90) * 2) + far * np.sin(N2(x, z, 90) * 2)) / 0.75)
        field_ = (flat + waves) * inside + base * (1 - inside); h = np.where(d < 0, near, np.maximum(fall, field_)); behind = smooth(6, 30, z); h = h * (1 - behind) + (base + 0) * behind
        bare = np.maximum(smooth(0.5, 0.6, inside) * 2 - 1, 1 - 2 * smooth(9, 12, d) * (far > 0)) - 1.2 * smooth(0.3, 0.7, N3(x, z, 8)) * (d > 9) * (inside < 0.75)
        return h + clods(x, z, 0.055 * smooth(20, 8, far)), bare
    r = np.random.default_rng(3); h = lambda x, z: shape(x, z)[0]; lipz = lambda x: 1.35 - 0.38 * np.clip(x, 0, 9) + 0.55 * np.clip(-x - 1.2, 0, 6)
    return p, shape, 440, [scattered(r, 420, (-5, 6, -5, 1), h, lambda x, z: 0.9 * (np.abs(-z - lipz(x)) < 1.0) * ((x < -1.0) | (x > 2.0)), ['karoo_s', 'bush_a', 'bush_c'], (0.22, 0.50)), scattered(r, 1600, (-6, 7, -6, 1), h, lambda x, z: 0.8 * (np.abs(-z - lipz(x)) < 1.3) * ((x < -0.8) | (x > 1.7)), ['hay_e', 'hay_d', 'grass_large_b'], (0.6, 1.3)), scattered(r, 700, (-4, 5, -4, 1), h, lambda x, z: 0.8, ['rock_a', 'rock_b', 'stone'], (0.12, 0.6), 0.02),
        scattered(r, 1500, (-210, 210, -215, -20), h, lambda x, z: 0.8 * (np.hypot(x * 0.8, -z - 20) > 175) + 0.6 * (np.hypot(x + 60, z + 35) < 30), ['karoo_l', 'karoo_m', 'oak'], (0.8, 1.5))]


def trail():
    """A stony red path down through scrub oaks, as seen by one who looks back up it."""
    p = Piece((420, -760), 20, 0.5)
    def shape(x, z):
        mid = 0.7 * np.sin(z / 7.5); d = np.abs(x - mid) - 0.55; base = p.around(x, z); up = -1.0 + 0.10 * -z * (z < 0) + 0.12 * -z * (z >= 0)
        h = up + np.where(x > mid, -0.32 * np.clip(d - 0.3, 0, 5), 0.42 * np.clip(d - 0.1, 0, 5)) - 0.10 * smooth(0.5, -0.5, d); away = smooth(14, 45, np.hypot(x, z)); h = h * (1 - away) + base * away
        return h + 0.09 * N1(x, z, 1.4) * smooth(-0.2, 0.8, d) + clods(x, z, 0.02 + 0.08 * smooth(-0.1, 0.8, d)), 1.0 - 1.4 * smooth(1.2, 3.5, d + N2(x, z, 1.5))
    r = np.random.default_rng(4); h = lambda x, z: shape(x, z)[0]; off = lambda x, z: np.abs(x - 0.7 * np.sin(z / 7.5))
    return p, shape, 90, [scattered(r, 520, (-24, 24, -34, 24), h, lambda x, z: smooth(2.1, 3.2, off(x, z)) * 0.8, ['oak', 'karoo_l', 'karoo_m', 'karoo_s', 'oak'], (0.65, 1.1)), scattered(r, 2600, (-8, 8, -26, 20), h, lambda x, z: smooth(1.0, 1.7, off(x, z)) * 0.8, ['hay_e', 'hay_d', 'grass_mid_a', 'bush_c'], (0.4, 1.0)), scattered(r, 2600, (-4, 4, -24, 18), h, lambda x, z: 0.12 + 0.85 * smooth(0.35, 0.9, off(x, z)), ['rock_a', 'rock_b', 'stone'], (0.10, 0.75), 0.02)]


def ochre():
    """A knife of ochre earth along the foot of a cliff in layers, washed out on its right."""
    p = Piece((-2500, 60), 200, 0.0)
    aside = lambda z: 1.5 * np.sin(z / 9)
    def shape(x, z):
        d = x - aside(z); u = -d - 1.0 - 0.5 * N1(x, z, 6); gully = np.abs(N2(x * 0.25, z, 3.4)); w = np.clip(u, 0, 60)
        raw = 0.62 * w + 0.030 * w ** 1.6 + 1.3 * N3(x, z, 13) * smooth(1, 9, w) + 0.9 * gully * smooth(1.5, 6, w); k = raw / 1.25 + 0.5 * N4(x, z, 21); stairs = np.floor(k) + smooth(0.62, 0.98, k - np.floor(k))
        wall = raw * (1 - 0.75 * smooth(2, 6, w)) + (stairs - 0.5 * N4(x, z, 21)) * 1.25 * 0.75 * smooth(2, 6, w)
        drop = -1.25 * np.clip(d - 1.1 - 0.3 * N1(x, z, 3), 0, 26) - 0.6 * np.abs(N2(x * 0.3, z, 2.6)) * smooth(1.2, 4, d); knobs = 2.6 * np.exp(-((x - aside(z) - 3.4) / 1.5) ** 2) * smooth(0.35, 0.9, N3(x * 0, z, 7)) * smooth(8, 16, -z)
        h = -1.45 + 0.17 * -z * smooth(20, -10, z) + wall + drop + knobs; far = np.hypot(x, z)
        h = h + 75 * smooth(70, 230, -x + 0.35 * -z) + 6 * N1(x, z, 45) * smooth(50, 120, far)
        return h + 0.05 * N2(x, z, 1.1) + ruts(x, z, aside(z), 0.07, 0.03) + clods(x, z, 0.03 + 0.05 * smooth(0.6, 1.5, np.abs(d))), 1.0 + 0 * x
    r = np.random.default_rng(5); h = lambda x, z: shape(x, z)[0]; off = lambda x, z: np.abs(x - aside(z))
    return p, shape, 420, [scattered(r, 1500, (-26, 22, -80, 12), h, lambda x, z: 0.35 * (off(x, z) > 1.6), ['hay_d', 'hay_e', 'bush_a', 'bush_c'], (0.5, 1.3)), scattered(r, 2600, (-14, 14, -60, 10), h, lambda x, z: 0.15 + 0.8 * (off(x, z) > 0.8), ['stone', 'rock_a', 'stone'], (0.2, 1.6), 0.03)]


PIECES = dict(jump=jump, hump=hump, edge=edge, trail=trail, ochre=ochre)


def hills():
    """The country: grass on its slopes, dark brush in its gullies and on its shaded sides, bare where it is steep; brush stands out in its relief."""
    n = 4096; h = cv2.resize(DEM, (n, n), interpolation=cv2.INTER_CUBIC); d = ACROSS / n; gy, gx = np.gradient(gaussian_filter(h, 3), d); steep = np.hypot(gx, gy); hollow = gaussian_filter(h, 28) - gaussian_filter(h, 6)
    r = np.random.default_rng(6); spots = gaussian_filter(r.normal(size=(n, n)).astype(np.float32), 1.5); spots /= spots.std(); broad = lumps(n, 7, (40, 1), (110, 0.7), (300, 0.5))
    want = 0.9 * np.clip(hollow / 6, -1, 1.6) + 1.4 * np.clip(-gy, -0.6, 0.6) + 0.55 * broad - 0.25 - 1.5 * (steep < 0.06); brush = np.clip((spots + 1.5 * want) * 1.6 - 0.4, 0, 1); bare = np.clip((steep - 0.62) * 3 + 0.3 * broad - 0.2, 0, 1) * (1 - brush)
    grass = np.float32((0.165, 0.150, 0.050)) + np.float32((0.05, 0.02, 0.012)) * np.clip(broad, -1.5, 2)[..., None]; c = grass * (1 - brush[..., None]) + np.float32((0.040, 0.060, 0.020)) * (0.7 + 0.35 * np.clip(spots, -1, 2))[..., None] * brush[..., None]; c = c * (1 - bare[..., None]) + np.float32((0.27, 0.17, 0.10)) * bare[..., None]
    m = {'color': glb.png(glb.srgb(c)), 'normal': relief(brush * (1.4 + 0.5 * np.clip(spots, 0, 2)), 0.9), 'roughness': 0.95, 'metallic': 0}
    k = 1200; c = (np.arange(k) / (k - 1) - 0.5) * ACROSS; x, z = np.meshgrid(c, c); y = country(x, z) + 0.9 * map_coordinates(brush, [(z + ACROSS / 2) / d - 0.5, (x + ACROSS / 2) / d - 0.5], order=1, mode='nearest')
    # Out of the way of the pieces that lie on it.
    for name, f in PIECES.items(): p, _, size, _ = f(); q = np.hypot(x - p.at[0], z - p.at[1]); y -= (p.high * 0 + 7) * smooth(size * 0.48, size * 0.44, q)
    out = Parts(); out.add(m, sheet(np.stack([x, y, z], -1), np.stack([x, z], -1) / ACROSS + 0.5, flip=True)); out.write('hills')


def write(name):
    earth = dict(jump=('red_dirt_mud_01', (0.62, 0.72, 0.80)), hump=('rocky_trail_02', (0.95, 0.85, 0.75)), edge=('red_dirt_mud_01', (0.95, 0.82, 0.62)), trail=('rocky_trail_02', (1.25, 1.0, 0.8)), ochre=('sandstone_cracks', (0.72, 0.52, 0.28)))[name]
    p, shape, size, _ = PIECES[name](); near = {'edge': 34, 'trail': 40, 'ochre': 60}.get(name, 56); mid = {'jump': -12, 'hump': -14, 'ochre': -16, 'edge': -4}.get(name, -4)
    soil, green = surface(TEXTURES, earth[0], 4096, earth[1]), surface(TEXTURES, 'leafy_grass', 2048, (0.72, 0.85, 0.55)); out = Parts()
    x, z = grid(near, 900, 0, mid); y, bare = shape(x, z); cover(out, x, y, z, bare, soil, green)
    x, z = grid(size, 700, 0, 0, 1.25); y, bare = shape(x, z); inner = np.maximum(np.abs(x), np.abs(z - mid)) < near / 2 - 0.6; cover(out, x, y - 1.2 * inner, z, bare, soil, green); out.write(name)


if __name__ == '__main__':
    for name in sys.argv[4:] or [*PIECES, 'hills']: hills() if name == 'hills' else write(name)
    with open(f'{OUT}/earth.bin', 'wb') as f:
        for name, make in PIECES.items():
            p, shape, size, plants = make(); x, z = grid(120, 384); plants = np.concatenate(plants); np.float32([120, len(plants), p.at[0], p.zero, p.at[1], np.degrees(p.a)]).tofile(f); shape(x, z)[0].astype('<f4').tofile(f); plants.astype('<f4').tofile(f); print(name, len(plants), 'plants')
