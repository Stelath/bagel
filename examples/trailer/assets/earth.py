"""earth.py HEIGHTS TEXTURES OUT_FOLDER [NAME…]: dirt that people ride on, each shot's piece of it about its own origin and looking along -z,
in a country of hills (`hills`, and where it lies for each piece in PIECES), and earth.bin: for each piece in order its size, how many plants,
384 x 384 heights and for each plant which one, x, y, z, size and turn. HEIGHTS is 6 km of relief as a square of numpy floats, north first.
TEXTURES also holds the folders that `material 1024 TEXTURES/NAME` of tools/material writes for its recipes."""
import functools
import sys
import cv2
import numpy as np
from scipy.ndimage import gaussian_filter, grey_erosion, map_coordinates
import glb
import lot
import rock
from lot import Parts, field, lumps, painted, relief, sheet
from rock import Recipe
from sculpt import text

HEIGHTS, TEXTURES, OUT = sys.argv[1:4]
lot.OUT = OUT
DEM = np.load(HEIGHTS); ACROSS = 6000.0
# One for each name, as `Parts` tells materials apart by which object they are.
recipe = functools.cache(lambda name: {'name': name})
PLANTS = ['karoo_l', 'karoo_m', 'karoo_s', 'oak', 'tree', 'bush_a', 'bush_c', 'grass_large_b', 'grass_mid_a', 'hay_d', 'hay_e', 'rock_a', 'rock_b', 'stone', 'flower_c', 'van', 'truck', 'car_white', 'car_dark', 'pebble_a', 'pebble_b', 'pebble_c', 'lucida_a', 'lucida_b', 'lucida_c', 'lucida_e', 'mustard_a', 'mustard_b', 'gambel_a', 'gambel_b', 'dry_a', 'dry_b', 'straw_a', 'straw_b', 'low_a', 'low_b']
smooth = lambda a, b, x: (lambda t: t * t * (3 - 2 * t))(np.clip((x - a) / (b - a), 0, 1))


def country(x, z):
    d = ACROSS / len(DEM); return map_coordinates(DEM, [(np.asarray(z) + ACROSS / 2) / d - 0.5, (np.asarray(x) + ACROSS / 2) / d - 0.5], order=3, mode='nearest')


class Piece:
    """`at` is where its origin lies in the country and `azimuth` the way its -z looks there, degrees from north to the east; `high` how far its ground is raised."""
    def __init__(s, at, azimuth, high=0.0): s.at, s.a = at, np.radians(azimuth); s.zero = float(country([at[0]], [at[1]])[0]) + high; s.high = high
    def around(s, x, z): c, n = np.cos(s.a), np.sin(s.a); return country(s.at[0] + x * c - z * n, s.at[1] + x * n + z * c) - s.zero


def grid(size, n, x0=0.0, z0=0.0, tight=1.0):
    """Points over a square, closer together about its middle."""
    c = np.linspace(-1, 1, n); c = np.sign(c) * np.abs(c) ** tight * size / 2; return np.meshgrid(c + x0, c + z0)


def cover(parts, x, y, z, bare, earth, green, field=None, tile=2.0):
    """The ground as a sheet, `earth` where `bare` is above 0 and `green` elsewhere; above 2 it is `field`, one picture over 440 m."""
    v, n, t, uv = sheet(np.stack([x, y, z], -1), np.stack([x, z], -1) / tile, flip=True); b = np.asarray(bare).reshape(-1)[t].mean(1)
    for m, k, w in ((earth, (b > 0) & (b <= 2), uv), (green, b <= 0, uv), (field, b > 2, v[:, [0, 2]] / 440 + 0.5)):
        if k.any(): used, index = np.unique(t[k], return_inverse=True); parts.add(m, (v[used], n[used], index.reshape(-1, 3), w[used]))


def arena():
    """440 m of field that machines have shaped: tan where it is dry, darker where it was turned, and lanes and circles driven into it."""
    n = 4096; m = n / 440; r = np.random.default_rng(12); broad = lumps(n, 13, (7, 1), (17, 0.7), (45, 0.5)); fine = lumps(n, 14, (300, 1), (1100, 1), (1900, 0.7)); lines = np.zeros((n, n), np.float32); at = lambda q: tuple(int(k) for k in (np.asarray(q) + 220) * m)
    for _ in range(420):
        c0 = np.array([r.normal(0, 70), r.normal(-95, 45)]); a = r.normal(0.25, 0.35); bend = r.normal(0, 0.006); w = int(r.integers(2, 9)); far = r.uniform(15, 70); u = np.array([np.cos(a), np.sin(a)]); side = u[::-1] * [-1, 1]
        for off in (0, r.uniform(0.6, 2.2)): cv2.polylines(lines, [np.int32([at(c0 + d * u + (bend * d * d + off) * side) for d in np.linspace(-far, far, 40)])], False, float(r.uniform(-1, 1)), w, cv2.LINE_AA)
    for _ in range(26): cv2.circle(lines, at((r.normal(0, 70), r.normal(-90, 45))), int(r.uniform(4, 14) * m), float(r.uniform(-0.8, 0.8)), int(r.integers(2, 10)), cv2.LINE_AA)
    lines = cv2.GaussianBlur(lines, (0, 0), 1.3); turned_over = np.clip(0.9 * broad - 0.05, 0, 1)[..., None]; c = np.float32((0.37, 0.27, 0.175)) * (1 - turned_over) + np.float32((0.115, 0.082, 0.062)) * turned_over
    far = -(np.arange(n) / m - 220)[:, None]; near = smooth(48, 24, far + 7 * lumps(n, 15, (15, 1), (60, 0.5)))[..., None]; c = c * (1 - near) + np.float32((0.27, 0.095, 0.035)) * near
    return painted(c * np.clip(1 + 0.50 * lines + 0.10 * fine, 0.4, 1.7)[..., None], np.full((64, 64), 0.9, np.float32), relief(0.5 * lines + 0.05 * fine, 0.8))


def scattered(rng, n, area, height, where, kinds, size, sink=0.05):
    """Up to `n` of `kinds` over `area` (x0, x1, z0, z1), as likely as `where(x, z)` says."""
    x, z = rng.uniform(area[0], area[1], n), rng.uniform(area[2], area[3], n); k = rng.uniform(size=n) < where(x, z); x, z = x[k], z[k]; s = rng.uniform(*size, len(x))
    return np.stack([rng.choice([PLANTS.index(q) for q in kinds], len(x)).astype(float), x, height(x, z) - sink * s, z, s, rng.uniform(0, 360, len(x))], 1)


N1, N2, N3, N4 = field(1), field(2), field(3), field(4)
ruts = lambda x, z, at, wide=0.07, deep=0.03: -deep * np.exp(-((x - at) / wide) ** 2) + 0.5 * deep * np.exp(-((np.abs(x - at) - 1.9 * wide) / (0.7 * wide)) ** 2)


def clods(x, z, much): return much * (0.6 * np.abs(N1(x, z, 0.55)) + 0.4 * np.abs(N2(x, z, 0.21)) + 0.25 * np.abs(N3(x, z, 0.09)))


def jump():
    """A lane of dirt up the side of a green hill to a lip, a gap, and the country beyond."""
    p = Piece((840, -600), 320, 2.0)
    def valley(x, z):
        b = p.around(x, z); f = -24 + 1.5 * N1(x, z, 70); w = smooth(250, 190, np.hypot(x, z)); return b * (1 - w) + (f + 4 * np.logaddexp(0, (b - f) / 4)) * w, smooth(5, 1.5, b - f) * w
    way = lambda x, z: np.minimum(np.minimum(np.abs(N2(x, z, 46) + 0.25 * N3(x, z, 15)) - 0.11, np.abs(N4(x, z, 37) + 0.2 * N1(x, z, 13)) - 0.10), (np.abs(z + 84 + 0.28 * x + 5 * N1(x, z, 40)) - 4.0) / 40) - 0.03 * N1(x, z, 9)
    def shape(x, z):
        base, flat = valley(x, z); lane = 5.2 + 0.9 * N1(x * 0 + 3, z, 9) + 4.5 * smooth(-26, -38, z); d = np.abs(x) - lane
        rise = np.interp(z, [-60, -31, -24.6, -23.4, -10, 4, 30], [1.0, 2.0, 3.2, 8.6, 3.4, 0.4, -1.0]); rise = rise + 0.0 * x
        soft = gaussian_filter(rise, 2) if np.ndim(rise) == 2 and min(rise.shape) > 9 else rise
        h = soft - 1.6; side = smooth(0, 9, d); tilt = np.where(x > 0, 0.55 * np.clip(d, 0, 9), -0.62 * np.clip(d, 0, 14)); h = h + tilt
        away = smooth(18, 74, np.hypot(x, z + 14) - 6); h = h * (1 - away) + base * away
        bare = np.maximum(1.0 - 1.6 * smooth(-0.6, 0.8, d + 0.9 * N2(x, z, 2.7)), np.where((flat > 0.5) & (way(x, z) < 0), 1.0, -1.0) * (away > 0.6))
        track = sum(ruts(x, z, a + 0.6 * N4(x * 0, z, 14 + k), 0.11, 0.014) for k, a in enumerate((-2.6, -1.0, 0.8, 1.9, 3.1))) * smooth(0.5, -0.5, d)
        return h + track + 0.10 * N2(x, z, 2.2) * side + 0.05 * N1(x, z, 1.1) + clods(x, z, 0.05 + 0.10 * smooth(-1.5, 0, d) * smooth(3, 0, d)), bare
    grows = lambda x, z: smooth(5.9, 7.0, np.abs(x) - 4.5 * smooth(-26, -38, z)) * (0.75 + 0.25 * np.sign(x)) * (np.hypot(x, z + 14) < 62)
    slopes = lambda x, z: (np.hypot(x, z + 14) > 45) * np.where(valley(x, z)[1] > 0.4, 0.16 * (way(x, z) > 0.10), 0.75 * smooth(-0.5, 0.4, N1(x, z, 24)))
    r = np.random.default_rng(1); h = lambda x, z: shape(x, z)[0]
    cars = np.stack(np.meshgrid(np.arange(-8, 74, 4.4), [-128.0, -141.0]), -1).reshape(-1, 2); cars += r.normal(size=cars.shape) * [0.4, 0.7]
    parked = np.stack([r.choice([PLANTS.index(q) for q in ('van', 'van', 'van', 'truck', 'car_white', 'car_dark', 'car_dark')], len(cars)).astype(float), cars[:, 0], h(cars[:, 0], cars[:, 1]), cars[:, 1], np.ones(len(cars)), r.normal(0, 5, len(cars))], 1)
    return p, shape, 520, [parked, beyond(r, p, 26000, 520, 750), scattered(r, 9000, (-24, 24, -62, 12), h, lambda x, z: 0.95 * (shape(x, z)[1] < 0.1), ['hay_e', 'grass_large_b', 'grass_mid_a', 'hay_e'], (0.8, 1.7)), scattered(r, 7000, (-190, 190, -250, 60), h, slopes, ['karoo_l', 'oak', 'oak', 'tree'], (0.9, 1.7)), scattered(r, 6500, (-60, 60, -76, 40), h, grows, ['karoo_l', 'karoo_m', 'oak', 'oak', 'karoo_m'], (0.7, 1.4)), scattered(r, 1800, (-40, 40, -60, 30), h, lambda x, z: 0.7 * (np.abs(x) > 6.0 + 4.5 * smooth(-26, -38, z)), ['karoo_s', 'bush_a', 'bush_c', 'hay_e'], (0.5, 1.2)), scattered(r, 700, (-9, 9, -40, 20), h, lambda x, z: 0.8, ['pebble_a', 'pebble_b', 'pebble_c'], (0.3, 1.1), 0.02)]


hump_look, hump_sun, LIP = (0, 2), (39, 37), -11.0
ramp = lambda z: np.interp(-z, [-60, 0, 1.5, 4, 6.5, 9, 11], [-3, -0.4, 0, 0.8, 2.0, 3.5, 5.0])
side_way = lambda z: 2 * np.interp(-z / 2, [-30, 0, 6, 10, 13, 16, 19, 22, 24, 28, 45, 70, 110], [-12, -7.6, -6.6, -5.2, -3.8, -3.7, -3.2, -2.6, -1.9, -0.9, -0.4, 1.5, 9])


def hump_path(t):
    """Where he is `t` frames in: how far along and where his eye is, as `bikeRidge` in dirt.zig has it."""
    z = -1 - 0.5 * t; u = t - 18; return z, (-0.3 + 0.03 * max(LIP - z, 0), 5.95 + 0.345 * u - 0.0045 * u * u if u > 0 else float(ramp(z)) + 1.6, z)


def hump():
    """A jump on a ridge: a lip of loose earth, a gap, and the heap he comes down on; a trodden way round both on their left with a verge that falls off into the valley, scrub on the right."""
    p = Piece((318, -180), 4, 0.6); most = lambda a, b, k: (a + b + np.sqrt((a - b) ** 2 + k * k)) / 2; least = lambda a, b, k: -most(-a, -b, k)
    def parts(x, z):
        # Laid out at half its size.
        x, z = x / 2, z / 2; way = sum(np.interp(d - z, [-30, 0, 10, 14, 18, 21.5, 24, 30, 45, 70, 110], [-1.5, -0.3, 0.3, 1.0, 2.2, 3.4, 4.0, 3.9, 3.2, 2.6, 1.6]) for d in np.linspace(-1.5, 1.5, 7)) / 7; c = side_way(2 * z) / 2 + 0.15 * N1(x * 0 + 5, z, 3); out = c - 1.05 - x
        rise = np.interp(-z, [-30, 0, 6, 14, 20, 40, 110], [0, 1.2, 2.3, 3.2, 4.0, 4.0, 3]) + 0.20 * np.clip(x - 4.5, 0, 16); right = smooth(2.2, 6.2, x - 0.5 * N2(x * 0 + 2, z, 5)); land = way * (1 - right) + rise * right - 0.42 * np.clip(out, 0, 7) - 0.62 * np.clip(out - 7, 0, 60)
        a = np.minimum(np.where(2 * z > LIP, ramp(2 * z) / 2, 2.5 - 0.95 * (LIP / 2 - z)), 2.5 + 0.15 * np.clip(x, 0, 2) - 0.85 * np.clip(np.abs(x + 0.15) - 0.75, 0, 20)); d = np.hypot(x - 1.0 - 0.12 * N3(x, z, 2.0), np.maximum(z + 18.9, 0)) - 2.0 - 1.2 * smooth(-21, -26, z)
        b = np.interp(-z, [16, 19, 24, 30, 45, 60, 63, 66, 68], [4.55, 4.65, 4.20, 3.8, 3.1, 3.0, 4.2, 5.2, 3.0]) * np.ones_like(d) - 0.98 * (np.logaddexp(0, (d + 0.25) / 0.28) * 0.28) - 6 * smooth(-66, -70, z); return 2 * land, 2 * a, 2 * b, 2 * out, 2 * (x - c)
    def shape(x, z, fine=False):
        x, z = np.broadcast_arrays(np.asarray(x, float), np.asarray(z, float)); base = p.around(x, z); land, a, b, out, t = parts(x, z); heap = most(a, b, 0.12); h = most(land, heap, 0.30); away = smooth(24, 70, np.hypot(x * 1.2, np.minimum(z + 60, 0) * 0.7 + np.maximum(z, 0)) - 4); loose = smooth(-0.15, 0.25, heap - land); trod = smooth(2.1, 1.6, np.abs(t)) * (1 - loose)
        h = h * (1 - away) + base * away; bare = np.where(out > 0.15 + 0.5 * N2(x, z, 1.3) + 0.2 * N3(x, z, 0.35), -1.0, 1.0); bare = np.where((x > 7.0 + 1.2 * N2(x, z, 3.1) + 7.0 * smooth(-24, -14, z)) & (loose < 0.4) | (away > 0.35), -1.0, bare)
        track = sum(ruts(x, z, side_way(z) + k + 0.20 * N4(x * 0, z, 14 + i), 0.11, 0.016 + 0.010 * np.clip(N1(x, z, 4 + i), -1, 1)) for i, k in enumerate((-1.1, -0.85, -0.1, 0.75, 1.0))) * trod; h = h + track + 0.05 * N1(x, z, 1.7) * (1 - 0.7 * trod) + 0.08 * N2(x, z, 2.6) * (bare < 0)
        # Rills down the loose slopes, and what rolled down them.
        return h + loose * (0.09 * N1(x, z, 1.4) + 0.06 * np.abs(N2(x, z, 0.5))) * (1 - 0.8 * smooth(1.6, 1.1, np.abs(x + 0.3)) * (z > LIP + 0.4)), bare
    shape.parts = parts; r = np.random.default_rng(2); h = lambda x, z: shape(x, z)[0]
    # His eye clears the ground all the way.
    q = np.array([hump_path(t)[1] for t in range(77)]); assert (q[:, 1] - h(q[:, 0], q[:, 2])).min() > 1.2
    grassy = lambda x, z: shape(x, z)[1] < 0; off = lambda x, z: side_way(z) - 2.1 - x
    # Scrub so close that no ground shows, each bush as far from the next as it is wide; where it stands by the rider it was picked.
    spots = []
    for x, z in np.stack([3 + 70 * r.uniform(size=9000) ** 1.4, r.uniform(-120, 6, 9000)], 1):
        if x < 8.3 + 0.8 * np.sin(z / 2) + 7.5 * smooth(-24, -14, z) or z < -112 and x < 18: continue
        if all((x - a) ** 2 + (z - b) ** 2 > (1.45 + 0.03 * x) ** 2 for a, b in spots): spots.append((x, z))
    x, z = np.array(spots).T; k = r.choice([PLANTS.index(q) for q in ('lucida_a', 'lucida_a', 'lucida_b', 'lucida_b', 'lucida_c', 'karoo_l')], len(x)); wood = np.stack([k.astype(float), x, h(x, z) - 0.25, z, r.uniform(1.5, 2.5, len(x)), r.uniform(0, 360, len(x))], 1)
    verge = lambda x, z: grassy(x, z) & (off(x, z) > -0.4); bloom = lambda x, z: verge(x, z) * smooth(14, 6, off(x, z)) * (0.35 + 0.65 * smooth(-0.6, 0.6, N1(x, z, 6)))
    return p, shape, 260, [beyond(r, p, 20000, 260, 650), wood, scattered(r, 36000, (-32, 18, -90, 4), h, lambda x, z: verge(x, z) * smooth(20, 10, off(x, z)) * 0.85 + 0.9 * (grassy(x, z) & (x > 0)), ['hay_e', 'hay_d', 'hay_e', 'hay_d', 'grass_mid_a'], (1.4, 2.8)),
        scattered(r, 26000, (-28, 2, -100, 4), h, bloom, ['mustard_a', 'mustard_b'], (1.1, 1.8)), scattered(r, 700, (6, 17, -34, 2), h, lambda x, z: 0.8 * grassy(x, z), ['karoo_s', 'lucida_c', 'lucida_e'], (0.4, 0.8)), scattered(r, 1300, (-60, -12, -110, 8), h, lambda x, z: smooth(9, 14, off(x, z) + 2.5 * N2(x, z, 7)) * 0.75, ['karoo_m', 'karoo_s', 'lucida_c', 'lucida_e', 'karoo_l'], (0.7, 1.5)), scattered(r, 3000, (-125, 125, -128, 60), h, lambda x, z: (np.hypot(x + 4, 0.5 * (z + 50)) > 46) * np.where(x > 0, 0.85, 0.3 * smooth(-0.8, 0.5, N1(x, z, 26))), ['karoo_l', 'oak', 'karoo_m'], (0.8, 1.6))]


def loose_earth(out, shape):
    """`hump` within reach of the lens: its relief from its recipes' own heights, a hair over a centimetre apart, one stuff for what was heaped up, one for what is ridden
    on and one between, and the clods that rolled down."""
    x, z = np.meshgrid(np.arange(-17, 13.5, 0.026), np.arange(0.5, -58, -0.026)); lay = gaussian_filter(shape(x[::8, ::8], z[::8, ::8])[0], 1.5); h, bare = shape(x, z); land, a, b, _, t = shape.parts(x, z); heap = np.maximum(a, b) - land
    # As far down each slope as its foot is from its top, not as the crow flies, so that nothing is drawn out.
    along = np.gradient(lay, axis=0) / (8 * 0.026); along = np.concatenate([np.zeros((1, along.shape[1])), np.cumsum(np.hypot(1, along)[1:] * 8 * 0.026, axis=0)]); along = cv2.resize(gaussian_filter(along, (0, 3)).astype(np.float32), x.shape[::-1], interpolation=cv2.INTER_LINEAR)
    high = lambda name, tall: 0.5 + Recipe(f'{TEXTURES}/{name}').out(x / 2, along / 2) / tall
    e = 0.34 * N3(x, z * 0.5, 0.8) + 0.12 * N4(x, z * 0.5, 0.16); crumb, stony, trod = high('brown_heap', 0.105), high('brown_bank', 0.085), high('brown_way', 0.045)
    # Where one stuff goes over into the next, the higher crumbs of each show first.
    down = smooth(2.4, 0.6, np.abs(x - 1.0) + 1.6 * e) * smooth(-32.5, -35, z) * 0.55; ridden = np.maximum.reduce([smooth(2.1, 1.3, np.abs(t) + e) * smooth(0.25, -0.05, heap), 0.52 * smooth(1.7, 0.8, np.abs(x + 0.3) + 2 * e) * (a > b) * smooth(LIP + 0.2, LIP + 0.9, z), down])
    on_heap = np.clip(smooth(-0.25, 0.25, heap + e) + 0.7 * (crumb - stony), 0, 1); ridden = smooth(0.30, 0.70, ridden + 0.5 * (trod - np.where(on_heap > 0.5, crumb, stony)) + 0.12 * N2(x, z, 0.06) + 0.30 * N4(x, z * 0.12, 0.13) * (z > LIP))
    h = h + (0.105 * (crumb - 0.5) * on_heap + 0.085 * (stony - 0.5) * (1 - on_heap)) * (1 - ridden) + (0.045 * (trod - 0.5) + (0.020 * N4(x, z * 0.08, 0.10) + 0.035 * N3(x, z * 0.10, 0.38)) * ((z > LIP) + 0.8 * (z < -32.5) * (heap > 0.05))) * ridden; v, n, f, _ = sheet(np.stack([x, h, z], -1), np.stack([x, along], -1)); assert n[:, 1].mean() > 0
    stuffs = [(recipe('brown_heap'), (on_heap > 0.5) & (ridden < 0.5)), (recipe('brown_bank'), (on_heap <= 0.5) & (ridden < 0.5)), (recipe('brown_way'), ridden >= 0.5)]; place = np.stack([x, along], -1).reshape(-1, 2); c = f[:, 0]
    for m, where in stuffs: k = where.reshape(-1)[c] & (bare.reshape(-1)[c] > 0); used, index = np.unique(f[k], return_inverse=True); out.of.setdefault(id(m), []); out.add(m, (v[used], n[used], index.reshape(-1, 3), place[used] / 2))
    r = np.random.default_rng(62); kinds = [lot.pebble(r, 2 if k < 6 else 1) for k in range(22)]; many = []; m = stuffs[0][0]
    while len(many) < 42000:
        px, pz = r.uniform(-16.8, 13.3), -57 * r.uniform() ** 1.2; i, j = int((0.5 - pz) / 0.026), int((px + 17) / 0.026)
        if bare[i, j] < 0 or ridden[i, j] > r.uniform(0.02, 1.4): continue
        size = min(0.013 * (1 - r.uniform()) ** -0.60, 0.05 if ridden[i, j] > 0.5 or pz > LIP and abs(px + 0.3) < 1.7 else 0.19); k = kinds[r.integers(6) if size > 0.045 else 6 + r.integers(16)]
        # The big ones lie at the foot.
        if size > 0.05 and heap[i, j] > r.uniform(0, 2.4): continue
        q, _ = np.linalg.qr(r.normal(size=(3, 3))); many.append((k[0] * size @ q.T + [px, h[i, j] + 0.35 * size, pz], k[1] @ q.T * np.sign(np.linalg.det(q)), k[2] if np.linalg.det(q) > 0 else k[2][:, ::-1], (k[0][:, [0, 2]] * size + r.uniform(0, 2, 2)) / 1.9))
        if np.linalg.det(q) < 0: many[-1] = (many[-1][0], k[1] @ q.T, *many[-1][2:])
    at = np.cumsum([0] + [len(q[0]) for q in many]); out.add(m, (np.concatenate([q[0] for q in many]), np.concatenate([q[1] for q in many]), np.concatenate([q[2] + a for q, a in zip(many, at)]), np.concatenate([q[3] for q in many])))


def mustard():
    """Two tufts of a tall weed in yellow flower: `mustard_a`, `mustard_b`."""
    green, leaf, gold = lot.plain((0.27, 0.235, 0.045), 0.6, dust=0.05), lot.plain((0.12, 0.13, 0.040), 0.65, dust=0.05), lot.plain((0.90, 0.68, 0.020), 0.55, dust=0.0)
    for name, seed, stems in (('a', 5, 7), ('b', 6, 11)):
        r = np.random.default_rng(seed); out = Parts()
        def blade(at, way, up, long, wide, m):
            # A petal or a leaf, seen from either side.
            w = np.cross(way, up); w /= np.linalg.norm(w); p = np.stack([at + way * long * u + w * wide * v * np.sin(np.pi * min(u * 0.9 + 0.08, 1)) + up * long * 0.25 * (u - u * u) for u in np.linspace(0, 1, 4) for v in (-0.5, 0.5)]).reshape(4, 2, 3)
            for flip in (False, True): out.add(m, sheet(p, flip=flip), 0.3)
        for _ in range(stems):
            a, lean = r.uniform(0, 2 * np.pi), r.uniform(0.05, 0.30); foot = np.array([np.cos(a), 0, np.sin(a)]) * r.uniform(0, 0.10); tall = r.uniform(0.42, 0.85); t = np.linspace(0, 1, 7)[:, None]; path = foot + np.array([np.cos(a) * lean, 1, np.sin(a) * lean]) * tall * t + np.array([np.cos(a), 0, np.sin(a)]) * 0.10 * t ** 2; out.add(green, lot.pipe(path, np.linspace(0.0035, 0.0012, 7), 5), 0.3); tips = [path[-1]]
            for _ in range(r.integers(3, 6)):
                k = r.integers(3, 6); b = r.uniform(0, 2 * np.pi); tip = path[k] + np.array([np.cos(b) * 0.4, 1, np.sin(b) * 0.4]) * r.uniform(0.06, 0.20); out.add(green, lot.pipe([path[k], (path[k] + tip) / 2 + [np.cos(b) * 0.01, 0, np.sin(b) * 0.01], tip], 0.0013, 4), 0.3); tips.append(tip)
            for tip in tips:
                for _ in range(r.integers(15, 25)):
                    c = tip + r.normal(size=3) * [0.028, 0.040, 0.028]; b = r.uniform(0, 1.57); up = np.array([r.normal() * 0.4, 1, r.normal() * 0.4]); up /= np.linalg.norm(up)
                    for q in range(4): way = np.cross(up, [np.cos(b + q * 1.571), 0.01, np.sin(b + q * 1.571)]); blade(c, way / np.linalg.norm(way), up, 0.019, 0.019, gold)
            for _ in range(3): k = r.integers(0, 3); b = r.uniform(0, 2 * np.pi); way = np.array([np.cos(b), r.uniform(0.1, 0.9), np.sin(b)]); way /= np.linalg.norm(way); blade(path[k], way, np.cross(np.cross(way, [0, 1.0, 0]), way) + 1e-3, r.uniform(0.05, 0.11), 0.018, leaf)
        out.write(f'mustard_{name}')


def edge():
    """The broken lip of a red bank high over a field that machines have shaped for riding."""
    p = Piece((-1520, -470), 262, 21.0)
    def shape(x, z):
        far = -z; lip = 2.1 + 0.45 * N1(x, z * 0, 2.1) - 0.38 * np.clip(x, 0, 9) + 0.55 * np.clip(-x - 1.2, 0, 6); d = far - lip
        near = -1.72 + 0.42 * np.clip(x - 0.45, 0, 8) + 0.55 * np.clip(x - 0.85, 0, 1.6) + 0.10 * N2(x, z, 1.6) - 0.05 * far - 0.30 * np.clip(far - 0.6, 0, 3) + (0.16 * np.abs(N1(x, z, 0.42)) + 0.10 * np.abs(N3(x, z, 0.17))) * smooth(0.6, 1.3, x); fall = near - 1.9 * np.clip(d, 0, 14) * smooth(0, 0.9, d) + 0.35 * N1(x, z, 2.7) * smooth(0, 1, d) * smooth(14, 6, d) + 0.12 * np.abs(N2(x * 2.2, z, 1.3)) * smooth(-0.6, 0.4, d)
        base = p.around(x, z); flat = -21.6 + 0.02 * (far - 100); inside = smooth(15, 26, far) * smooth(215, 170, np.hypot(x * 0.8, far - 20))
        waves = 1.5 * np.maximum(0, np.sin((far + 0.25 * x) / 6.4 + 2.2 * N3(x, z, 60))) ** 2 * smooth(0.1, 0.7, N4(x, z, 55)) + 2.4 * np.maximum(0, N1(x, z, 26)) ** 1.5
        field_ = (flat + waves) * inside + base * (1 - inside); h = np.where(d < 0, near, np.maximum(fall, field_)); behind = smooth(6, 30, z); h = h * (1 - behind) + (base + 0) * behind
        bare = np.maximum(smooth(0.5, 0.6, inside) * 2 - 1, 1 - 2 * smooth(19, 24, d) * (inside < 0.05) * (far > 0))
        return h + clods(x, z, 0.055 * smooth(20, 8, far)), np.where((inside > 0.52) & (field_ > near - 1.9 * np.clip(d, 0, 14)), 3.0, np.minimum(bare, 1))
    r = np.random.default_rng(3); h = lambda x, z: shape(x, z)[0]; lipz = lambda x: 2.1 - 0.38 * np.clip(x, 0, 9) + 0.55 * np.clip(-x - 1.2, 0, 6)
    return p, shape, 440, [scattered(r, 420, (-5, 6, -5, 1), h, lambda x, z: 0.9 * (np.abs(-z - lipz(x)) < 1.0) * ((x < -1.0) | (x > 2.0)), ['karoo_s', 'bush_a', 'bush_c'], (0.22, 0.50)), scattered(r, 1600, (-6, 7, -6, 1), h, lambda x, z: 0.8 * (np.abs(-z - lipz(x)) < 1.3) * ((x < -0.8) | (x > 1.7)), ['hay_e', 'hay_d', 'grass_large_b'], (0.6, 1.3)), scattered(r, 700, (-4, 5, -4, 1), h, lambda x, z: 0.8, ['pebble_a', 'pebble_b', 'pebble_c'], (0.2, 0.9), 0.02),
        scattered(r, 1500, (-210, 210, -215, -20), h, lambda x, z: 0.8 * (np.hypot(x * 0.8, -z - 20) > 175) + 0.6 * (np.hypot(x + 60, z + 35) < 30), ['karoo_l', 'karoo_m', 'oak'], (0.8, 1.5))]


way = lambda z: 0.7 * np.sin(z / 7.5)


def trail():
    """A stony red path down through scrub oaks, as seen by one who looks back up it."""
    p = Piece((420, -760), 20, 0.5)
    def shape(x, z):
        mid = way(z); d = np.abs(x - mid) - np.where(x > mid, 0.55, 1.05); base = p.around(x, z); up = -1.0 + 0.10 * -z * (z < 0) + 0.12 * -z * (z >= 0)
        h = up + np.where(x > mid, -0.32 * np.clip(d - 0.3, 0, 5), 0.07 * np.clip(d - 0.1, 0, 5)) - 0.10 * smooth(0.5, -0.5, d); away = smooth(14, 45, np.hypot(x, z)); h = h * (1 - away) + base * away
        return h + 0.09 * N1(x, z, 1.4) * smooth(-0.2, 0.8, d) + clods(x, z, 0.004 + 0.035 * smooth(-0.1, 0.8, d)), 1.0 - 1.4 * smooth(1.2, 3.5, d + N2(x, z, 1.5))
    r = np.random.default_rng(4); h = lambda x, z: shape(x, z)[0]; off = lambda x, z: np.abs(x - way(z))
    # In the picture thickets stand on the right down to the edge of the path, and on the left dry grass comes first; small oaks behind both.
    side = lambda x, z: x - way(z)
    # These stand at the edge of the path, the sun behind them, so that their shade lies across it for the second half of the ride: side, z, size.
    near = np.array([(-3.3, -2.6, 0.90), (-2.3, -0.8, 0.85), (-2.7, 1.0, 1.0), (-2.4, 2.6, 1.05), (-3.0, 4.4, 1.0), (2.4, 1.6, 0.95)]); nx, nz = way(near[:, 1]) + near[:, 0], near[:, 1]
    oaks = np.stack([[PLANTS.index('gambel_' + 'ab'[i % 2]) for i in range(len(near))], nx, h(nx, nz) - 0.05 * near[:, 2], nz, near[:, 2], 67.0 * np.arange(len(near))], 1)
    return p, shape, 90, [oaks, scattered(r, 1500, (-24, 24, -34, 24), h, lambda x, z: np.where(side(x, z) > 0, 0.20 * smooth(3.0, 4.0, side(x, z)), 0.22 * smooth(-3.0, -4.2, side(x, z))) + 0.42 * smooth(5.0, 8.0, np.abs(side(x, z))), ['gambel_a', 'gambel_b'], (0.62, 1.10)),
        scattered(r, 1500, (0, 11, -32, 20), h, lambda x, z: smooth(1.6, 2.1, side(x, z)) * smooth(4.2, 2.8, side(x, z)) * 0.45, ['low_a', 'low_b'], (0.28, 0.58)), scattered(r, 1200, (1, 13, -32, 20), h, lambda x, z: smooth(2.7, 3.4, side(x, z)) * 0.07, ['low_a', 'low_b'], (0.35, 0.75)), scattered(r, 700, (-12, 0, -32, 20), h, lambda x, z: smooth(-2.9, -3.8, side(x, z)) * 0.07, ['low_a', 'low_b'], (0.25, 0.50)),
        scattered(r, 9000, (-9, 3, -28, 20), h, lambda x, z: smooth(-1.45, -2.2, side(x, z)) * (0.35 + 0.65 * smooth(-0.5, 0.3, N1(x, z, 1.6))), ['straw_a', 'straw_b', 'straw_a', 'straw_b', 'hay_e'], (0.5, 1.15)), scattered(r, 1400, (-1, 4, -28, 20), h, lambda x, z: smooth(0.95, 1.4, side(x, z)) * 0.5, ['straw_a', 'straw_b'], (0.4, 0.9)),
        scattered(r, 120, (-6, 0, -26, 18), h, lambda x, z: smooth(-1.8, -2.5, side(x, z)) * 0.8, ['dry_a', 'dry_b', 'low_a'], (0.45, 0.9)),
        # Broken bits of its stone: small ones all over it, more and larger ones where no tyre comes.
        scattered(r, 9000, (-3.5, 3.5, -24, 16), h, lambda x, z: 0.22 + 0.75 * smooth(0.40, 0.95, off(x, z)), ['pebble_a', 'pebble_b', 'pebble_c'], (0.14, 0.50), -0.055), scattered(r, 2600, (-3.5, 3.5, -24, 16), h, lambda x, z: 0.07 + 0.70 * smooth(0.45, 1.0, off(x, z)), ['pebble_a', 'pebble_b', 'pebble_c'], (0.5, 1.9), -0.02)]


def ridge_way(z):
    """Where the middle of `ochre`'s way is, as `ochreRidge` in dirt.zig has it: it swings to the left behind the lip."""
    back = np.maximum(-10 - np.asarray(z, float), 0); return 1.5 * np.sin(np.asarray(z) / 9) - np.where(back < 12, 0.0105 * back ** 2, 0.0105 * 144 + 0.252 * (back - 12))


def crest(x, z, d):
    """Where rock is left standing on the ridge's right, 0 to 1."""
    return smooth(2.6, 1.4, np.abs(d - 4.2 - 0.5 * N4(x, z, 1.7))) * smooth(-0.55, -0.1, N3(x * 0, z, 7)) * smooth(9, 13, -z)


def ledges(shape, aside, d=0.05):
    """The hard beds of `ochre`'s hill where they stand out of its earth, on the left of the way and on the crest: its blocks, a mesh by recipe, and `low(x, z)`, how high the earth may lie there so that it does not cover them."""
    n = 120; z, x = (a.astype(np.float32) for a in np.meshgrid(-50 + d * np.arange(9 * n), -22 + d * np.arange(6 * n), indexing='ij')); ground = shape(x, z)[0].astype(np.float32); dip = lambda x, z: 0.10 * x - 0.05 * z; thick = 0.46; read = lambda a, x, z: map_coordinates(a, [(z + 50) / d, (x + 22) / d], order=1, mode='nearest')

    def about(xc, zc):
        # A block's top is the top of a bed, and which beds are hard goes by their height.
        far = aside(zc) - xc; at = (read(ground, xc, zc) + 0.12 - dip(xc, zc)) / thick; bed = np.ceil(at); hard = N2(bed * 3.7, 0 * bed, 1.0) + 0.9 * N3(xc, zc, 5.5) + 0.35 * N4(xc, zc, 1.9); edge = (np.abs(xc + 7) < 14.5) & (np.abs(zc + 23) < 26.5)
        return xc, zc, bed * thick + dip(xc, zc), edge & ((far > 2.0) & (hard > 0.15) | (crest(xc, zc, -far) > 0.35))
    b = rock.Blocks(x, z, d, ground, z + 0.3 * N1(x, z, 3.0) + 0.05 * N2(x, z, 0.6), x + 0.25 * N3(x, z, 2.6) + 0.04 * N4(x, z, 0.5), (2.3, 1.2), 4, np.random.default_rng(9), about, lambda x, z: 0.01 + 0.07 * np.clip(N1(x, z, 2.0), 0, 2), keeps=(0.0, 0.10), tilt=0.02, back=(0.25, 0.12), rise=0.03)
    rough = lambda p: 0.10 * rock.facets(p, (1.1, 0.42, 1.0), 1) + 0.035 * rock.facets(p, (0.32, 0.13, 0.30), 2); cut = lambda i, j: tuple(np.s_[max(k * n - 1, 0):(k + 1) * n + 1] for k in (i, j)); p, m, t = rock.welded([b.solid(cut(i, j), rough) for i in range(9) for j in range(6) if b.broke[b.one[cut(i, j)]].any()])
    t = t[b.broke[b.block(p[t].mean(1) - 0.10 * m[t].mean(1))]]; used, t = np.unique(t, return_inverse=True); p, m, t = p[used], m[used], t.reshape(-1, 3); print('ledges', int(b.broke.sum()), 'of', len(b.broke), 'blocks', len(t), 'triangles')
    under = np.where(b.broke[b.one], grey_erosion(b.own, size=(5, 5)) - 0.07, ground); under = np.minimum(ground, under); inside = lambda x, z: (np.abs(x + 7) < 14.9) & (np.abs(z + 23) < 26.9)
    return rock.clad(p, m, t, b.block, [Recipe(f'{TEXTURES}/{k}') for k in ('ochre_ledge', 'ochre_bank')], np.zeros(len(b.broke), int), 0.0, 0.8, tops=1), lambda x, z, y: np.where(inside(x, z), np.minimum(y, read(under, x, z)), y)


def beak(out, stuff):
    """What wind has left of a bed on the crest where `ochre`'s way ends: broken blocks, and over them a slab that juts out to the right."""
    r = np.random.default_rng(17)
    for at, half, yaw, tilt in (((-0.3, 0.1, -27.6), (2.3, 1.7, 1.8), 10, 3), ((1.3, -0.2, -28.6), (2.2, 1.5, 1.9), 40, -4), ((-0.5, 0.95, -27.4), (1.9, 1.0, 1.5), -8, 6), ((-0.1, 1.45, -27.3), (1.9, 0.85, 1.3), 14, 11), ((0.75, 1.95, -27.1), (2.4, 0.60, 0.95), 4, 24)):
        v, n, t = lot.pebble(r, 4, 18, (0.50, 0.86))[:3]; turn = lot.turn(yaw, 0, -tilt); half = np.array(half) * 0.85; n = n / half; n /= np.linalg.norm(n, axis=1, keepdims=True); out.of.setdefault(id(stuff), []); out.add(stuff, ((v * half) @ turn.T + at, n @ turn.T, t), 3.0)


def ochre():
    """A back of ochre earth along the foot of a hill whose hard beds stand out of it, broad on its right at first and then washed out to a knife; a mountain stands ahead on its left."""
    p = Piece((-920, -1280), 60, 0.0)
    aside = ridge_way
    def shape(x, z):
        d = x - aside(z); u = -d - 1.0 - 0.5 * N1(x, z, 6); gully = np.abs(N2(x * 0.25, z, 3.4)); w = np.clip(u, 0, 60)
        # Slopes of earth: what stands out of them in ledges is `ledges`'.
        high = 3 + 15 * smooth(-32, -2, z); wall = high * np.tanh((0.62 * w + 0.030 * w ** 1.6) / high) + (0.9 * N3(x, z, 13) + 0.45 * N4(x, z, 4.5)) * smooth(1, 9, w) + 1.4 * gully * smooth(1.5, 6, w) - 0.25 * np.abs(N1(x * 0.35, z, 1.3)) * smooth(1, 3, w)
        side = 1 + 14 * smooth(-46, -36, z); e = d - 1.3 - 0.6 * N1(x, z, 2.7) - 0.25 * N2(x, z, 0.8); worn = 0.3 + 0.7 * smooth(side - 1, side + 4, d)
        # At first it climbs on his right too, past his eye, scraped in long bands beside the way; later it falls off there.
        early = smooth(-46, -36, z); bands = 0.16 * N2(x * 1.0, z * 0.10, 0.85) + 0.07 * N3(x, z * 0.08, 0.30)
        drop = (0.24 * early - 0.10 * (1 - early)) * np.clip(e, 0, side) + bands * smooth(0.2, 1.2, e) * smooth(16, 9, e) * early - 0.55 * np.clip(e - side, 0, 14) - (1.5 * np.abs(N2(x * 0.3, z, 3.1)) * smooth(1.4, 6, d) + 0.5 * np.abs(N4(x * 0.4, z, 1.1)) * smooth(1.6, 4, d)) * worn; knobs = (1.3 + 1.6 * smooth(-17, -22, z)) * crest(x, z, d)
        # Behind the lip rain has cut the earth beside the way down to a trough full of furrows, before it climbs on.
        cut = smooth(-9, -15, z) * early * smooth(8.5, 5.0, d); rim = d - 0.35 * N1(x, z, 1.5) - 0.16 * N2(x, z, 0.45); drop = drop - cut * (1.1 * smooth(1.2, 3.0, rim) + (0.9 * np.abs(N2(x * 0.35, z, 2.3)) + 0.45 * np.abs(N4(x * 0.45, z, 0.8))) * smooth(1.1, 2.4, rim))
        h = -1.45 + 0.02 * -z * smooth(20, -10, z) + wall + drop + knobs; far = np.hypot(x, z)
        # A lip built for jumping, 1.6 m high: 40 frames in the air at the reel's pace.
        h = h + 1.6 * np.clip((-0.6 - z) / 3.6, 0, 1) ** 2 * smooth(-4.95, -4.25, z) * smooth(2.7, 0.45, np.abs(d) + 0.30 * N3(x, z, 0.8) + 0.10 * N4(x, z, 0.25))
        h = h + 3 * N1(x, z, 45) * smooth(50, 120, far); away = smooth(45, 130, far); h = h * (1 - away) + (p.around(x, z) - 60) * away
        return h + 0.05 * N2(x, z, 1.1) + sum(ruts(x, z, aside(z) + k + 0.16 * N4(x * 0, z, 9 + i), 0.075, deep) for i, (k, deep) in enumerate(((0, 0.045), (-0.42, 0.028), (0.36, 0.032), (0.74, 0.020), (-0.85, 0.018)))) + clods(x, z, 0.004 + 0.045 * smooth(0.7, 1.8, np.abs(d))), 1 - 2 * smooth(0.6, 1.2, np.abs(d) + 0.3 * N2(x, z, 0.9))
    r = np.random.default_rng(5); h = lambda x, z: shape(x, z)[0]; off = lambda x, z: np.abs(x - aside(z))
    side = lambda x, z: x - aside(z); tufts = lambda x, z: smooth(-0.2, 0.5, N1(x, z, 3.5))
    return p, shape, 420, [scattered(r, 5200, (-26, 24, -80, 12), h, lambda x, z: 0.30 * (side(x, z) > 1.7) * (0.3 + tufts(x, z)) + 0.60 * (side(x, z) < -2.2) * (0.2 + tufts(x, z)), ['dry_a', 'dry_b', 'straw_b', 'straw_a', 'dry_a'], (0.35, 1.0)),
        # Grass stands along the edge of the way, where no wheel comes and some water runs off.
        scattered(r, 5200, (-13, 4, -42, 6), h, lambda x, z: smooth(-0.95, -1.4, side(x, z)) * (0.10 + 0.75 * smooth(0.0, 0.7, N2(x, z, 1.7))), ['straw_a', 'straw_b', 'hay_e', 'straw_b'], (0.40, 1.0)), scattered(r, 1500, (0, 16, -42, 6), h, lambda x, z: smooth(1.7, 2.6, side(x, z)) * 0.6 * smooth(0.1, 0.8, N2(x, z, 1.9)), ['straw_a', 'straw_b', 'hay_e'], (0.35, 0.8)), beyond(r, p, 12000, 420, 900, kinds=('dry_a', 'dry_b')),
        scattered(r, 5200, (-14, 14, -60, 10), h, lambda x, z: 0.08 + 0.8 * (off(x, z) > 0.9), ['pebble_a', 'pebble_b', 'pebble_c'], (0.12, 0.7), -0.02), scattered(r, 900, (-14, 14, -60, 10), h, lambda x, z: 0.7 * (off(x, z) > 1.0), ['pebble_a', 'pebble_b', 'pebble_c'], (0.7, 2.4), 0.02)]


def turned_over(out, of, to, where):
    """Gives `to` those triangles of the materials `of` whose middle is where `where(x, z)` is above 0."""
    for m in of:
        kept = []
        for v, n, uv, t, _ in out.of.get(id(m), []):
            c = v[t].mean(1); k = where(c[:, 0], c[:, 2]) > 0
            for on, stuff in ((k, to), (~k, m)):
                if not on.any(): continue
                used, index = np.unique(t[on], return_inverse=True); part = (v[used], n[used], uv[used], index.reshape(-1, 3), stuff)
                if stuff is m: kept.append(part)
                else: out.of.setdefault(id(to), []).append(part)
        if id(m) in out.of: out.of[id(m)] = kept


def mesa():
    """The mountain ahead of `ochre`: how high its edge stands from where he rides, by degrees to the right, as measured in the picture; a steep face with gullies under a band of cliff, grown over with grey brush."""
    far, foot, deep = 1500.0, 780.0, 60.0; a = np.linspace(-100, 24, 1100); s_ = np.linspace(0, 1, 420); a_, s = np.meshgrid(a, s_)
    top = np.interp(a_, [-100, -75, -53, -42, -30, -16, -7, -2, 3, 6, 10, 24], [19.5, 20.5, 20, 19, 18.3, 16.2, 14.6, 13, 9.5, 6.8, 3.5, -1.5]); w = np.radians(a_); across = w * far
    top = top + 0.35 * N1(across, 0 * across, 160) + 0.15 * N2(across, 0 * across, 45); high = np.tan(np.radians(top)) * far; gully = np.abs(N3(across + 90 * N1(across, s * 700, 420), s * 160, 95)) + 0.45 * np.abs(N4(across, s * 260, 34)) + 0.22 * np.abs(N2(across, s * 180, 14))
    cliff = smooth(0.80, 0.86, s) * 0.5 + 0.5 * smooth(0.92, 0.97, s); y = -deep + (high + deep) * (0.80 * np.clip(s / 0.84, 0, 1) ** 1.25 + 0.20 * cliff); r = foot + (far - foot) * (0.93 * np.clip(s / 0.84, 0, 1) + 0.07 * smooth(0.84, 1, s)) - 105 * gully * smooth(0, 0.25, s) * smooth(1.02, 0.7, s) + 9 * N2(across, s * 700, 24)
    p = np.stack([r * np.sin(w), y, -r * np.cos(w)], -1); back = p[-1:] * [1.5, 1, 1.5] - [0, 260, 0]; p = np.concatenate([p, back]); n = k = 2048
    u, v = np.meshgrid(np.linspace(-100, 24, n), np.linspace(0, 1, k)); x = np.radians(u) * far; q = v * 760; g = np.abs(N3(x + 90 * N1(x, q * 0.92, 420), q * 0.21, 95)) + 0.45 * np.abs(N4(x, q * 0.34, 34)) + 0.40 * np.abs(N2(x, q * 0.24, 14)); r_ = np.random.default_rng(31)
    spots = gaussian_filter(r_.normal(size=(k, n)).astype(np.float32), (3.4, 0.9)); spots /= spots.std(); broad = N1(x, q, 150) + 0.6 * N2(x, q, 48); brush = np.clip(0.50 + 0.42 * spots + 0.28 * broad - 0.38 * (g - 0.55), 0, 1) * smooth(0.99, 0.80, v); beds = N4(x * 0.02, q + 5 * N2(x, q, 90), 9)
    rock = np.float32((0.165, 0.138, 0.090)) * (1 + 0.16 * beds + 0.08 * spots)[..., None]; earth = np.float32((0.128, 0.112, 0.068)) * (1 + 0.10 * spots + 0.10 * broad)[..., None]; stone = smooth(0.79, 0.84, v)[..., None]; c = earth * (1 - stone) + rock * stone; c = np.float32((2.0, 1.9, 1.62)) * c * (0.30 + 0.70 * smooth(0, 0.62, g))[..., None]; c = c * (1 - brush[..., None]) + np.float32((0.098, 0.096, 0.042)) * ((1 + 0.20 * np.clip(spots, -1.5, 1.5)) * (0.45 + 0.55 * smooth(0, 0.62, g)))[..., None] * brush[..., None]
    m = {'color': glb.png(glb.srgb(np.clip(c, 0.01, 1))), 'normal': relief(0.35 * spots * (0.4 + brush) + 0.5 * beds * stone[..., 0], 0.5), 'roughness': 0.95, 'metallic': 0}; rows = np.concatenate([s_, [1.0]]); uv = np.stack([np.broadcast_to((a + 100) / 124, p.shape[:2]), np.broadcast_to(rows[:, None], p.shape[:2])], -1)
    out = Parts(); shape = sheet(p, uv); face = (shape[1] * -shape[0]).sum(-1).mean() > 0; out.add(m, shape if face else sheet(p, uv, flip=True)); out.write('mesa')


PIECES = dict(jump=jump, hump=hump, edge=edge, trail=trail, ochre=ochre)


@functools.cache
def growth():
    """Over the country, 4096 to the side: how much brush there is, how bare it is, and the noise both came of."""
    n = 4096; h = cv2.resize(DEM, (n, n), interpolation=cv2.INTER_CUBIC); gy, gx = np.gradient(gaussian_filter(h, 3), ACROSS / n); steep = np.hypot(gx, gy); hollow = gaussian_filter(h, 28) - gaussian_filter(h, 6)
    r = np.random.default_rng(6); spots = gaussian_filter(r.normal(size=(n, n)).astype(np.float32), 0.8); spots /= spots.std(); broad = lumps(n, 7, (40, 1), (110, 0.7), (300, 0.5), (900, 0.5))
    want = 0.9 * np.clip(hollow / 6, -1, 1.6) + 1.4 * np.clip(-gy, -0.6, 0.6) + 0.55 * broad - 0.25 - 1.5 * (steep < 0.06); brush = np.clip((0.5 * spots + 1.3 * want) * 0.75 + 0.05, 0, 1); bare = np.clip((steep - 0.70) * 2 + 0.35 * broad + 0.15 * spots - 0.2, 0, 1) * (1 - brush); return brush, bare, broad, spots


def beyond(rng, p, n, size, far, wide=62, kinds=('karoo_l', 'oak', 'karoo_m', 'oak')):
    """Up to `n` bushes where the country about a piece has brush, `far` metres out before the camera; the hills' own picture of them does for the rest."""
    r, a = np.sqrt(rng.uniform((size * 0.46) ** 2, far ** 2, n)), np.radians(rng.uniform(-wide, wide, n)); x, z = r * np.sin(a), -r * np.cos(a); c, q = np.cos(p.a), np.sin(p.a); d = ACROSS / 4096
    k = rng.uniform(size=n) < 0.9 * map_coordinates(growth()[0], [(p.at[1] + x * q + z * c + ACROSS / 2) / d - 0.5, (p.at[0] + x * c - z * q + ACROSS / 2) / d - 0.5], order=1, mode='nearest') + 0.03; x, z = x[k], z[k]; m = len(x)
    return np.stack([rng.choice([PLANTS.index(q) for q in kinds], m).astype(float), x, p.around(x, z) - 0.3, z, rng.uniform(1.0, 2.4, m), rng.uniform(0, 360, m)], 1)


def stony_way(out, shape, way, names, soils, wide=4.4, left=0):
    """What is ridden and the broken earth beside it within reach of the lens, 18 mm apart, with the relief of their recipes (`names`); where one goes over into the other the higher crumbs of each show. `soils`: the materials of `cover`, where the third, if any, is what lies where `shape` says it is not bare. It is `left` metres broader on its left."""
    x, z = np.meshgrid(np.arange(-wide, wide, 0.018), np.arange(-16, 10, 0.018)); h, bare = shape(x, z); x_ = x - way(z); rode, broke = (Recipe(f'{TEXTURES}/{k}') for k in names); a, b = (q.out(x_ / q.size, z / q.size) for q in (rode, broke))
    k = smooth(0.30, 1.05, np.maximum(x_, -x_ - left) + 0.17 * N3(x, z, 0.8) + 0.11 * N4(x, z, 0.2) + 0.08 * N2(x, z, 0.07)) + 14 * (b - a); k = smooth(0.35, 0.65, k); h = h + a * (1 - k) + b * k; v, n, t, uv = sheet(np.stack([x, h, z], -1), np.stack([x_, z], -1) / 2, flip=True); k = k.reshape(-1)[t].mean(1); earthy = (bare.reshape(-1)[t].mean(1) > 0) | (len(soils) < 3)
    for m, on in zip(soils, (earthy & (k < 0.5), earthy & (k >= 0.5), ~earthy)):
        if on.any(): used, index = np.unique(t[on], return_inverse=True); out.of.setdefault(id(m), []); out.add(m, (v[used], n[used], index.reshape(-1, 3), uv[used]))


def hills(dry=False):
    """The country: grass on its slopes, dark brush in its gullies and on its shaded sides, bare where it is steep; `dry` with the grass gone to straw and single shrubs in it."""
    n = 4096; d = ACROSS / n; brush, bare, broad, spots = growth()
    grass, dark = (np.float32(q) for q in (((0.225, 0.168, 0.072), (0.036, 0.044, 0.020)) if dry else ((0.150, 0.138, 0.056), (0.060, 0.072, 0.028)))); grass = grass + (np.float32((0.060, 0.030, 0.016)) if dry else np.float32((0.045, 0.026, 0.014))) * np.clip(broad + 0.6 * spots, -2, 2.5)[..., None]; c = grass * (1 - brush[..., None]) + dark * (0.75 + 0.30 * np.clip(spots, -1.5, 2))[..., None] * brush[..., None]; c = c * (1 - bare[..., None]) + np.float32((0.20, 0.135, 0.085)) * (1 + 0.15 * np.clip(spots, -2, 2))[..., None] * bare[..., None]
    if dry: shrub = cv2.GaussianBlur((np.random.default_rng(8).uniform(size=(n, n)) < 0.05 + 0.10 * brush).astype(np.float32), (0, 0), 0.55)[..., None]; c = c * (1 - 0.35 * np.clip(-spots, 0, 1.5))[..., None]; c = c * (1 - shrub) + dark * 1.1 * shrub
    m = {'color': glb.png(glb.srgb(c)), 'normal': relief(0.35 * spots * (0.4 + brush), 0.35), 'roughness': 0.95, 'metallic': 0}
    k = 1200; c = (np.arange(k) / (k - 1) - 0.5) * ACROSS; x, z = np.meshgrid(c, c); y = country(x, z) 
    # Out of the way of the pieces that lie on it.
    for name, f in PIECES.items(): p, _, size, _ = f(); q = np.hypot(x - p.at[0], z - p.at[1]); y -= 7 * smooth(size * 0.48, size * 0.44, q) + 40 * smooth(size * 0.42, size * 0.34, q)
    out = Parts(); out.add(m, sheet(np.stack([x, y, z], -1), np.stack([x, z], -1) / ACROSS + 0.5, flip=True)); u, v = np.meshgrid(*[np.sign(q) * np.abs(q) ** 2 * 60000 for q in [np.linspace(-1, 1, 240)] * 2]); far = np.maximum(np.abs(u), np.abs(v))
    # Hills without end past it, so that no edge shows.
    w = float(np.median(DEM)) - 90 - 400 * smooth(ACROSS * 0.49, ACROSS * 0.40, far) + 130 * N1(u, v, 5200) + 60 * N2(u, v, 1700); out.add(m, sheet(np.stack([u, w, v], -1), np.stack([u, v], -1) / ACROSS + 0.5, flip=True)); out.write('hills_dry' if dry else 'hills')


def pebbles():
    """Three broken stones about 10 cm across, of the earth they lie in."""
    m = {'name': 'stony_trail'}
    for i, name in enumerate('abc'):
        r = np.random.default_rng(40 + i); u, v = np.meshgrid(np.linspace(0, 2 * np.pi, 49), np.linspace(0, np.pi, 25)); d = np.stack([np.cos(u) * np.sin(v), np.cos(v), np.sin(u) * np.sin(v)], -1)
        # What planes about it leave of a ball.
        w = r.normal(size=(14, 3)); w /= np.linalg.norm(w, axis=1, keepdims=True); far = np.minimum(1.0, (r.uniform(0.55, 0.95, 14) / np.maximum(d @ w.T, 1e-3)).min(-1)); a, n, t = sheet(d * far[..., None] * [0.055, 0.030, 0.042], flip=False)[:3]
        if (n * a).sum() < 0: n, t = -n, t[:, ::-1]
        out = Parts(); out.add(m, (a, n, t), 0.5); out.write(f'pebble_{name}')


def props():
    """What stands by the jump of `hump`: a black cloth with our own mark between two canes, and a white tank in its cage."""
    n = 1024; v, u = np.mgrid[0:n, 0:n] / n; q = np.hypot((u - 0.5) * 1.6, v - 0.40); c = np.zeros((n, n, 3), np.float32) + np.float32((0.012, 0.012, 0.014)); ring = smooth(0.25, 0.24, q) * smooth(0.105, 0.115, q)
    c = c * (1 - ring[..., None]) + np.float32((0.62, 0.27, 0.06)) * (1 - 1.2 * np.abs(q - 0.18))[..., None] * ring[..., None]; r = np.random.default_rng(5)
    for _ in range(90): a, d = r.uniform(0, 2 * np.pi), r.uniform(0.135, 0.225); cv2.ellipse(c, (int(n * (0.5 + d * np.cos(a) / 1.6)), int(n * (0.40 + d * np.sin(a)))), (5, 10), float(r.uniform(0, 180)), 0, 360, (0.80, 0.70, 0.48), -1, cv2.LINE_AA)
    text(c, 'BAGEL', (n * 0.16, n * 0.88), n * 0.15, (0.62, 0.62, 0.60)); dust = np.clip(0.05 + 0.05 * lot.lumps(n, 9, (3, 1), (20, 0.5), (90, 0.4)), 0, 0.5)[..., None]; cloth = lot.painted(c * (1 - dust) + np.float32((0.16, 0.12, 0.08)) * dust, np.full((64, 64), 0.75, np.float32))
    u, v = np.meshgrid(np.linspace(-1, 1, 60), np.linspace(0, 1, 40)); z = 0.03 * np.sin(4 * u + 2 * v) * (1 - u * u) + 0.012 * np.sin(11 * u - 5 * v) * (1 - u * u); p = np.stack([0.46 * u, 1.75 - 0.58 * v - 0.03 * (1 - u * u) * (1 - v), z], -1); uv = np.stack([(u + 1) / 2, v], -1); cane = lot.plain((0.03, 0.03, 0.03), 0.5); out = Parts()
    front = sheet(p, uv, flip=True); out.add(cloth, front); out.add(cloth, (front[0] - front[1] * 0.002, -front[1], front[2][:, ::-1], np.stack([1 - front[3][:, 0], front[3][:, 1]], 1)))
    for s in (-1, 1): out.add(cane, lot.pipe([(0.465 * s, -0.4, 0), (0.465 * s, 1.80, 0)], 0.011, 10))
    out.write('banner'); out = Parts(); white, steel, wood = lot.plain((0.62, 0.62, 0.58), 0.35, dust=0.4), lot.plain((0.45, 0.45, 0.44), 0.4, 0.8), lot.plain((0.20, 0.15, 0.10), 0.85, dust=0.5)
    # Its sides bulge a little between the bars.
    e = np.linspace(-1, 1, 41); a, b = np.meshgrid(e, e)
    for axis, side in ((0, -1), (0, 1), (2, -1), (2, 1), (1, 1)):
        k = 0.97 + 0.03 * (1 - a ** 4) * (1 - b ** 4) + 0.008 * np.cos(a * 9) * (1 - a ** 4); q = np.stack([side * k, b, a], -1) if axis == 0 else np.stack([a, side * k, b], -1) if axis == 1 else np.stack([a, b, side * k], -1); m = sheet(q * [0.57, 0.48, 0.47] + [0, 0.66, 0])
        if (m[1] * (m[0] - [0, 0.66, 0])).sum() < 0: m = (m[0], -m[1], m[2][:, ::-1])
        out.add(white, m[:3])
    for y in np.linspace(0.20, 1.13, 6): out.add(steel, lot.pipe([(-0.60, y, -0.50), (0.60, y, -0.50), (0.60, y, 0.50), (-0.60, y, 0.50), (-0.60, y, -0.50)], 0.010, 8))
    for x, z in [(x, s * 0.50) for x in np.linspace(-0.60, 0.60, 8) for s in (-1, 1)] + [(s * 0.60, z) for z in np.linspace(-0.36, 0.36, 5) for s in (-1, 1)]: out.add(steel, lot.pipe([(x, 0.16, z), (x, 1.15, z)], 0.009, 8))
    for x in (-0.5, 0, 0.5): out.add(wood, lot.box((x, 0.08, 0), (0.12, 0.16, 1.0)))
    out.write('tank')


def write(name):
    named = dict(jump=('dun_earth', 'green_sward'), hump=('brown_bank', 'straw_sward'), edge=('red_earth', 'straw_sward'), trail=('stony_bank', 'straw_sward'), ochre=('ochre_way', 'ochre_bank'))[name]
    p, shape, size, _ = PIECES[name](); near = {'edge': 34, 'trail': 40, 'ochre': 60}.get(name, 56); mid = {'jump': -12, 'hump': -14, 'ochre': -16, 'edge': -4}.get(name, -4)
    soil, green = map(recipe, named); field_ = arena() if name == 'edge' else None; out = Parts(); out.of = {id(m): [] for m in (soil, green, field_) if m}
    # `loose_earth` or `stony_way` lies over it there.
    under = lambda x, y, z, bare: y - 0.5 * (np.abs(x + 1.75) < 15) * (np.abs(z + 28.75) < 29) * (bare > 0) * (name == 'hump') - 0.3 * (np.abs(x) < {'trail': 4.3, 'ochre': 5.9}.get(name, 0)) * (np.abs(z + 3) < 12.9)
    if name == 'hump': loose_earth(out, shape)
    if name == 'trail': stony_way(out, shape, way, ('stony_trail', 'stony_bank'), (Recipe(f'{TEXTURES}/stony_trail').material, soil, green), left=0.6)
    if name == 'ochre':
        way_ = ridge_way; stands, low = ledges(shape, way_); all_ = shape; shape = lambda x, z: (lambda y, bare: (low(x, z, y), bare))(*all_(x, z)); stony_way(out, shape, way_, named, (soil, green), 6.0)
        for v, m, uv, t, stuff in stands: stuff = green if stuff['name'] == 'ochre_bank' else stuff; out.of.setdefault(id(stuff), []); out.add(stuff, (v, m, t, uv))
        beak(out, next(q[4] for q in stands if q[4]['name'] == 'ochre_ledge'))
    x, z = grid(near, 900, 0, mid); y, bare = shape(x, z); y = under(x, y, z, bare); cover(out, x, y, z, bare, soil, green, field_)
    x, z = grid(size, 700, 0, 0, 1.25); y, bare = shape(x, z); inner = np.maximum(np.abs(x), np.abs(z - mid)) < near / 2 - 0.6; cover(out, x, under(x, y, z, bare) - 1.2 * inner, z, bare, soil, green, field_)
    if name == 'edge':
        # A line someone sprayed across the way to the lip.
        u, v = np.meshgrid(np.linspace(0, 1, 500), np.linspace(-1, 1, 36)); x = -0.30 + 0.98 * u; z = -1.42 - 0.16 * u + v * (0.032 + 0.010 * N1(x, 0 * x, 0.12)) * smooth(0, 0.05, u) * smooth(1, 0.95, u)
        paint, n, t = sheet(np.stack([x, shape(x, z)[0] + 0.006, z], -1), flip=True)[:3]; c = paint[t].mean(1); t = t[N1(c[:, 0], c[:, 2], 0.035) + 0.5 * N2(c[:, 0], c[:, 2], 0.011) > -0.55]; out.add(lot.plain((0.50, 0.035, 0.02), 0.85), (paint, n, t))
    if name == 'ochre': turned_over(out, (soil, green), recipe('ochre_dug'), lambda x, z: (lambda d: np.maximum.reduce([np.minimum(z + 21.5 + 1.8 * N1(x, z, 2.6), d + 1.0 + (1.8 + 0.6 * N1(x, z, 1.8)) * smooth(-12, -17, z)), np.minimum.reduce([-11.5 - z, d - 1.5 - 0.5 * N1(x, z, 2.0), 7.5 - d])]))(x - ridge_way(z)) + 0.22 * N2(x, z, 0.9) + 0.12 * N3(x, z, 0.24) + 0.08 * N4(x, z, 0.07))
    out.of = {k: v for k, v in out.of.items() if v}; out.write(name)


if __name__ == '__main__':
    for name in sys.argv[4:] or [*PIECES, 'hills', 'hills_dry', 'mesa', 'pebbles', 'mustard', 'props']: props() if name == 'props' else mesa() if name == 'mesa' else hills(True) if name == 'hills_dry' else hills() if name == 'hills' else pebbles() if name == 'pebbles' else mustard() if name == 'mustard' else write(name)
    with open(f'{OUT}/earth.bin', 'wb') as f:
        for name, make in PIECES.items():
            p, shape, size, plants = make(); x, z = grid(120, 384); plants = np.concatenate(plants); np.float32([120, len(plants), p.at[0], p.zero, p.at[1], np.degrees(p.a)]).tofile(f); shape(x, z)[0].astype('<f4').tofile(f); plants.astype('<f4').tofile(f); print(name, len(plants), 'plants')
