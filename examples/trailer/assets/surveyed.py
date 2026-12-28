"""surveyed.py LAND SCANS OUT_FOLDER [NAME…]: real ground to fly over, from a survey, scans of rock from the air and measured colours: a road cut into a
mountainside (`fly_near`, `fly_road`), the hill about it (`fly_hill`), the valley (`fly_far`) and the land beyond (`fly_beyond`).

LAND has, about one middle, north first: s3.npy, 2048 m of heights at 0.5 m; s1.npy, 8192 m at 2 m; s2.npy, 65.5 km at 32 m; c1.npy and c2.npy, what the
ground reflects of red, green and blue and how green it is, over the squares of s1 and s2; lines_local.json, roads and streams in metres east and south of the
middle; and pose.json, how the shot's metres lie in it: `at` (east, south, up from the ground there) and `turn` (yaw, pitch, roll in degrees). SCANS has
aerial_rocks_02 (50 m) and aerial_rocks_04 (80 m) of Poly Haven, CC0, _Diffuse.jpg and _Displacement.png, and folders of its asphalt_01, asphalt_02 and rock_face_03.

The survey gives every form over a metre or so, the scans what is smaller, and the measured colour what each place comes to on average: the scans only say
where in it rock lies and where heath, and how light each stone is beside the next."""
import json
import sys
from concurrent.futures import ProcessPoolExecutor
from functools import lru_cache
import cv2
import numpy as np
from scipy.ndimage import gaussian_filter, gaussian_filter1d, map_coordinates
import glb
import lot
from alps import maps
from lot import Parts, field, lumps, rock, sheet, tilted
from sculpt import surface

LAND, SCANS, OUT = sys.argv[1:4]
lot.OUT = OUT
smooth = lambda a, b, x: (lambda t: t * t * (3 - 2 * t))(np.clip((x - a) / (b - a), 0, 1))
N1, N2, N3, N4 = (field(k) for k in (31, 32, 33, 34))
F = np.float32
POSE = json.load(open(f'{LAND}/pose.json')); M = lot.turn(*POSE['turn']); LINES = json.load(open(f'{LAND}/lines_local.json'))
SUN = (191.5, 30.7)  # as the shot has it: degrees right of -z, and up


@lru_cache(None)
def land(name): return np.load(f'{LAND}/{name}.npy').astype(F)


def high(e, s, order=1):
    """The survey's height at metres east and south of its middle, from the finest square there."""
    out = np.zeros(np.shape(e), F); left = np.ones(np.shape(e), bool)
    for name, half, d in (('s3', 1018, 0.5), ('s1', 4080, 2.0), ('s2', 32700, 32.0)):
        m = left & (np.abs(e) < half) & (np.abs(s) < half); n = len(land(name))
        if m.any(): out[m] = map_coordinates(land(name), [s[m] / d + n / 2 - 0.5, e[m] / d + n / 2 - 0.5], order=order, mode='nearest')
        left &= ~m
    return out


AT = np.array([POSE['at'][0], 0, POSE['at'][1]]); AT[1] = float(high(np.array([AT[0]]), np.array([AT[2]]))[0]) + POSE['at'][2]
ours = lambda e, y, s: (np.stack([e, y, s], -1) - AT) @ M


def there(x, z, y=0.0):
    """Metres east and south, and height, of a place of the shot's."""
    q = np.stack(np.broadcast_arrays(x, y, z), -1) @ M.T + AT; return q[..., 0], q[..., 2], q[..., 1]


def rise(x, z):
    """How high the ground stands over the shot's own level, which leans as the road does."""
    y = np.zeros(np.broadcast(x, z).shape)
    for _ in range(5): e, s, h = there(x, z, y); y = y + high(e, s) - h
    return y


# That ground as heights over the shot's level, half a metre apart.
X0, X1, Z0, Z1, D = -640, 400, -800, 300, 0.5


@lru_cache(None)
def heights():
    z, x = np.meshgrid(np.arange(Z0, Z1, D), np.arange(X0, X1, D), indexing='ij'); return rise(x, z).astype(F)


def on(a, x, z, order=1): return map_coordinates(a, np.broadcast_arrays((np.asarray(z) - Z0) / D, (np.asarray(x) - X0) / D), order=order, mode='nearest')


HALF, PACE, DASH = 2.1, 6.0, 2.9  # half the tarmac's width, from one dash of its lines to the next, and how long each is, metres
# Where it is wider, in a bend: z, how much wider to each side, and how far its middle lies right of the mapped line.
BEND = np.array([(44, 0, 0), (50, 0.22, -0.05), (55, 0.58, 0.19), (60, 1.16, 0.63), (65, 1.55, 1.09), (70, 1.71, 1.51), (75, 1.82, 1.82), (80, 1.95, 2.08), (92, 1.6, 1.2), (106, 0, 0)])


def half(z): return HALF + np.interp(z, BEND[:, 0], BEND[:, 1])


@lru_cache(None)
def middle():
    """The road's middle and level every half metre along z: where the ground lies flattest across, near where the map has the road."""
    h = heights(); z = np.arange(Z0, Z1, D); gx = np.abs(np.gradient(gaussian_filter(h, 0.7), D, axis=1)); best = None
    for kind, p in LINES['roads']:
        p = np.array(p); q = ours(p[:, 0], high(p[:, 0], p[:, 1]), p[:, 1]); near = np.abs(q[:, 0]) + 0.3 * np.abs(q[:, 2])
        if kind in ('primary', 'secondary') and (best is None or near.min() < best[0]): best = (near.min(), q)
    # Only as far as it goes one way: beyond that it winds, and passes the same z again.
    q = best[1]; i = int((np.abs(q[:, 0]) + 0.3 * np.abs(q[:, 2])).argmin()); way = np.sign(np.diff(q[:, 2])); turns = np.flatnonzero(way != way[i]); q = q[max(turns[turns < i], default=-1) + 1:min(turns[turns > i], default=len(way)) + 1]; o = np.argsort(q[:, 2]); guess = np.interp(z, q[o, 2], q[o, 0]); off = np.arange(-3, 3.01, 0.25); wide = np.arange(-2, 2.01, 0.5)
    cost = np.stack([sum(on(gx, guess + a + w, z) for w in wide) + 0.12 * abs(a) for a in off]); x = gaussian_filter1d(guess + off[cost.argmin(0)], 14)
    return z, x, gaussian_filter1d(on(gaussian_filter(h, 1.0), x, z), 12)


def mid(z): return np.interp(z, *middle()[:2]) + np.interp(z, BEND[:, 0], BEND[:, 2])
def level(z): return np.interp(z, middle()[0], middle()[2])


@lru_cache(None)
def bed():
    """The ground without what is under a metre, which the scans give, and flat where the road runs."""
    b = gaussian_filter(heights(), 1.3); z, x = np.meshgrid(np.arange(Z0, Z1, D), np.arange(X0, X1, D), indexing='ij'); off = np.abs(x - mid(z)) - half(z); w = smooth(1.6, 0.4, off); return (b * (1 - w) + (level(z) - 0.10) * w).astype(F)


# Beside the road the ground is laid out by the way one walks on it, so that a picture on a steep face is not drawn out.
S0, S1, ZA, ZB, DS = -130, 130, -244, 100, 0.25


@lru_cache(None)
def across():
    """x by z (rows, half a metre) and by metres walked from the road's middle, to the left below 0."""
    zz = np.arange(ZA, ZB, D); t = np.arange(0, 131, 0.25); s = np.arange(S0, S1, DS); out = np.empty((len(zz), len(s)))
    b = gaussian_filter(bed(), 1.0)
    for side in (-1, 1):
        x = mid(zz)[:, None] + side * t; y = on(b, x, zz[:, None]); long = np.r_['1', np.zeros((len(zz), 1)), np.cumsum(np.hypot(np.diff(y, axis=1), 0.25), 1)]; long = gaussian_filter1d(long, 8, axis=0); m = s * side >= 0
        for i in range(len(zz)): out[i, m] = np.interp(np.abs(s[m]), long[i], x[i])
    return out.astype(F)


def walked(a, s, z): return map_coordinates(a, np.broadcast_arrays((np.asarray(z) - ZA) / D, (np.asarray(s) - S0) / DS), order=1, mode='nearest')


# How wide and how tall each scan is, metres. The cliffs' height is the one that gives the slopes of their own normals.
SCANNED = dict(aerial_rocks_02=(50.0, 3.4), aerial_rocks_04=(80.0, 5.8), marble_cliff_02=(6.8, 0.29), marble_cliff_06=(8.14, 0.48))


@lru_cache(None)
def scan(name, n):
    """A square of ground from the air at `n` samples a side: its colour beside its own mean, height in metres less what is over 3 m wide, how much is green, and what lies open to the sky."""
    size, tall = SCANNED[name]; shrink = lambda a: cv2.resize(a, (n, n), interpolation=cv2.INTER_AREA)
    c = shrink(cv2.imread(f'{SCANS}/{name}_Diffuse.jpg')[..., ::-1]).astype(F) / 255; c = np.where(c < 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4).astype(F)
    h = cv2.imread(f'{SCANS}/{name}_Displacement.png', -1); h = shrink((h if h.ndim == 2 else h[..., 0]).astype(F) / 65535 * tall); d = size / n; wide = lambda a, m: gaussian_filter(a, m / d, mode='wrap')
    green = smooth(0.55, 0.80, wide(1 - c.min(-1) / np.maximum(c.max(-1), 1e-3), 0.05)); light = c.mean(-1); light = light / np.maximum(wide(light, 2.0), 1e-3)
    return size, light.astype(F), (h - wide(h, 3.0)).astype(F), green.astype(F), smooth(-0.35, 0.10, h - wide(h, 0.35)).astype(F)


def taken(name, s, z, d, turn, shift, flip=False, big=1.0):
    """That scan where `s` and `z` are, its own upright laid up the slope, `big` times its size."""
    s, z, d = s / big, z / big, d / big; size = SCANNED[name][0]; n = int(2 ** np.clip(round(np.log2(size / d)), 5, 12)); of = scan(name, n)[1:]; c, k = np.cos(turn), np.sin(turn); u, v = c * z - k * s, k * z + c * s
    u, v = (((-u if flip else u) + shift[0]) / size * n % n).astype(F), ((v + shift[1]) / size * n % n).astype(F); return np.stack([cv2.remap(a, u, v, cv2.INTER_LINEAR, borderMode=cv2.BORDER_WRAP) * w for a, w in zip(of, (1, big, 1, 1))])


def laid(a, b, w):
    """`b` over `a` where `w` is over a half: along the line between them the higher one shows."""
    return a + (b - a) * np.clip((w - 0.5) * 5 + (b[1] - a[1]) * 1.2 + 0.5, 0, 1)


ROCK = F((0.122, 0.105, 0.090)); LICHEN = F((0.150, 0.150, 0.078)); GRAVEL = F((0.185, 0.172, 0.160))
# What grows there, from heather in the shade over rust and straw to green.
GROWS = np.array([(0.030, 0.021, 0.013), (0.066, 0.036, 0.013), (0.098, 0.062, 0.019), (0.068, 0.062, 0.018), (0.052, 0.066, 0.017), (0.040, 0.056, 0.016)])


def broken(s, z, d):
    """Layered rock as frost leaves it, from pieces of a hand's width to blocks of three metres, its layers all running one way: light beside its own mean, height in metres, nothing, what lies open to the sky."""
    a = laid(taken('marble_cliff_02', s, z, d, 1.44, (0, 0), big=1.6), taken('marble_cliff_02', s, z, d, 1.25, (2.9, 4.7), big=2.3), 0.5 + 0.8 * N1(s, z, 9.1) + 0.5 * N2(s, z, 3.3))
    return laid(a, taken('marble_cliff_06', s, z, d, 1.6, (1, 2), big=2.1), 0.35 + 0.8 * N2(s, z, 14) + 0.5 * N3(s, z, 4.1))


def bare(greenness):
    """How much of the ground is bare rock, from how green the satellite has it: a line fitted where both are known (43 squares of 12 m, r -0.79; 27 others kept back, -0.63)."""
    return np.clip(1.20 - 1.67 * greenness, 0.02, 0.95)


@lru_cache(None)
def spread():
    """What `patches` comes to over 200 m of ground, in order: where to cut it for any share."""
    g = np.arange(-100, 100, 0.25); s, z = (a.astype(F) for a in np.meshgrid(g, g)); return np.sort(patches(s, z, 0.25)[2].ravel())[::64]


def patches(s, z, d):
    """The ground at a metre and more: slabs and hollows from two scans from the air. Light, height, how readily something grows, what lies open."""
    pick = N1(s, z, 21) + 0.5 * N2(s, z, 6.5); a = laid(taken('aerial_rocks_02', s, z, d, 0.12, (3, 11)), taken('aerial_rocks_02', s, z, d, -0.10, (29, 37), True), 0.5 + pick)
    b = laid(taken('aerial_rocks_04', s, z, d, 1.45, (0, 0)), taken('aerial_rocks_04', s, z, d, 1.7, (41, 23), True), 0.5 - pick); q = laid(b, a, smooth(-0.6, 0.6, N3(s, z, 17) + 0.5 * N4(s, z, 4.7)))
    q[2] += 0.45 * N2(s, z, 3.1) + 0.30 * N1(s, z, 8.3) + 0.14 * N4(s, z, 0.7) - 0.5 * q[1]; return q


def blasted(y, z, steep):
    """A road's cut `y` metres over it, which the survey has as a slope: how much of one it is, how far each block stands out, metres, where its ledges are, and how much
    further up the rock its upright faces reach than the slope does, metres."""
    dice = lambda i, j: np.modf(np.abs(np.sin(i * 12.9898 + j * 78.233) * 43758.5453))[0].astype(F)
    w = smooth(28, 38, steep) * smooth(4.8, 3.2, y + 0.5 * N2(z, y, 4.3)) * smooth(0.1, 0.5, y) * smooth(-1.2, -0.2, N1(z, y, 9)); tall = 1.5
    # Joints lean, wander and stand from under a metre to four apart.
    across_ = z / 2.1 + 0.22 * y + 0.9 * N1(z, y, 5.7) + 0.4 * N3(z, y, 1.7); column = np.floor(across_); k = y / tall * (0.75 + 0.5 * dice(column, 3)) + dice(column, 0) + 0.22 * N2(z, y, 1.9) + 0.08 * N4(z, y, 0.5); step = np.floor(k); f = k - step
    turned_ = (across_ - column - 0.5) * (dice(column, step + 7) - 0.5); rise = smooth(0.34, 0.66, f) - f
    return w, w * (0.68 * tall * rise + 0.45 * (dice(column, step) - 0.5) + 0.5 * turned_), smooth(0.70, 0.84, f) + smooth(0.24, 0.12, f), 0.6 * w * tall * rise


def dressed(s, z, d, steep, hollow, seen, verge, over=None):
    """Rock and heath `d` metres a sample: height over the bed in metres, colour, and how much grows there. `steep` in degrees, `hollow` above 0 where water
    gathers, `seen` the measured colour, `verge` above 0 where grass is kept short of the road and below 0 where stones were tipped, `over` how high over
    the road where the road was cut into the hill."""
    light, h, green, open_ = patches(s, z, d); blocks, out, ledge, more = (0, 0, 0, 0) if over is None else blasted(over, z, steep); rock_light, rock_h, _, rock_open = broken(s - more, z, d); share = bare(seen[..., 3]); lie = green - 0.35 * (smooth(26, 56, steep) - smooth(26, 56, cv2.GaussianBlur(steep, (0, 0), 6 / d))) + 0.25 * np.clip(hollow, -1, 1)
    cut = np.interp(share, np.linspace(0, 1, len(spread())), spread()); green = smooth(-0.16, 0.16, lie - cut + 1.5 * np.maximum(verge, 0) - 1.6 * np.maximum(-verge, 0) - blocks * (0.9 - 0.75 * ledge))
    tuft = 0.055 * N3(s, z, 0.42) + 0.035 * N4(s, z, 0.17) + 0.02 * N1(s, z, 0.071); stones = np.maximum(-verge, 0)
    up = 1.35 * (h * (1 - 0.65 * green) + rock_h * (1 - green) ** 2) * (1 - 0.3 * blocks) + out * (1 - np.minimum(np.maximum(verge, 0), 1) * 0.8) + green * (0.05 + tuft) + stones * (0.10 * np.abs(N3(s, z, 0.31)) + 0.05 * np.abs(N4(s, z, 0.12)))
    q = np.clip(2.0 + 0.95 * N1(s, z, 7.3) + 0.8 * N2(s, z, 2.2) + 0.55 * N3(s, z, 0.61) + 0.3 * N4(s, z, 0.16) + 1.5 * np.maximum(verge, 0) + 1.6 * (seen[..., 3] - 0.56), 0, len(GROWS) - 1); grows = np.stack([np.interp(q, np.arange(len(GROWS)), GROWS[:, k]) for k in range(3)], -1)
    tone = N1(s, z, 5.1) + 0.7 * N2(s, z, 1.3); light, open_ = light ** 0.4 * (1 - green) * rock_light + light * green, rock_open * (1 - green) + open_ * green; rock = ROCK * np.exp(0.16 * tone)[..., None] * (1 + 0.07 * N3(s, z, 3.7)[..., None] * F((1, 0, 0.6))); crust = smooth(0.25, 1.0, N4(s, z, 1.9) + 0.6 * N2(s, z, 0.33))[..., None] * 0.55; rock = rock * (1 - crust) + LICHEN * crust; tipped = np.minimum(stones, 1)[..., None]; rock = rock * (1 - tipped) + GRAVEL * tipped
    c = rock * (np.clip(light, 0.2, 3.0) ** 0.95)[..., None] * (1 - green[..., None]) + grows * (np.clip(light, 0.3, 2.2) ** 0.8 * np.exp(0.18 * N1(s, z, 0.05)))[..., None] * green[..., None]; c = c * (0.35 + 0.65 * open_)[..., None]
    wide = 9 / d; mean = np.stack([cv2.GaussianBlur(c[..., k].astype(F), (0, 0), wide) for k in range(3)], -1) if wide > 1 else c; off = np.clip(1.15 * seen[..., :3] / np.maximum(mean, 1e-3), 0.4, 2.5); level_ = off.mean(-1, keepdims=True); c = c * (level_ ** 0.6 * (off / level_) ** 0.2) ** (1 - np.minimum(np.abs(verge), 1))[..., None]
    return up.astype(F), np.clip(c, 0.004, 0.8).astype(F), green


def measured(x, z, y):
    """What the ground there reflects, without snow and cloud, and how green it is."""
    e, s, _ = there(x, z, y); c1 = land('c1'); n = len(c1); at = [s / (8192 / n) + n / 2 - 0.5, e / (8192 / n) + n / 2 - 0.5]; return np.stack([map_coordinates(c1[..., k], at, order=1, mode='nearest') for k in range(4)], -1).astype(F)


NEAR = [(s, -72 + 40.96 * k, 40.96) for k in range(4) for s in (-40.96, 0)] + [(s, z, 81.92) for s, z in ((-122.88, -72), (-122.88, 9.92), (40.96, -72), (40.96, 9.92), (-81.92, -235.84), (0, -235.84), (-81.92, -153.92), (0, -153.92))]


def stood(s, z):
    """The ground at `s` metres walked from the road and `z`, and its up."""
    x = walked(across(), s, z); y = on(bed(), x, z, 1); b = gaussian_filter(heights(), 1.6); e = 0.3; gx, gz = (on(b, x + e, z) - on(b, x - e, z)) / 2 / e, (on(b, x, z + e) - on(b, x, z - e)) / 2 / e; n = np.stack([-gx, np.ones_like(gx), -gz], -1); return np.stack([x, y, z], -1), n / np.linalg.norm(n, axis=-1, keepdims=True)


def planted(k, d, shape, colour, green):
    """Real plants on one square by the road, thinner with every metre from it: place, size, turn (x, y, z, w) and kind: 0 olive heath, 1 rusty, 2 shoots of birch, which stand behind the kerb."""
    s0, z0, size = NEAR[k]; r = np.random.default_rng(40 + k); g = np.arange(0.2, size, 0.42); s, z = (a.ravel() + r.uniform(-0.2, 0.2, a.size) for a in np.meshgrid(s0 + g, z0 + g)); off = np.abs(s) - half(z); few = int(size / 0.6); a = r.uniform(size=(2, few)); up = z0 + a[1] * size
    s, z, kind = np.r_[s, half(up) + np.where(up < 8, 0.6 + 1.9 * a[0], 3.6 + 4 * a[0])], np.r_[z, up], np.r_[np.zeros(s.size), np.full(few, 2.0)]; at = [(z - z0) / d - 0.5, (s - s0) / d - 0.5]; seen = lambda m: map_coordinates(cv2.GaussianBlur(m, (0, 0), 0.12 / d), at, order=1, mode='nearest')
    p, n = stood(s, z); p = p + n * seen(shape)[:, None]; alive = seen(green); red = seen(colour[..., 0]) / seen(colour[..., 1]); lot = r.uniform(size=s.size); kind = np.where((kind == 0) & (red > 1.28), 1.0, kind)
    keep = np.where(kind == 2, (s > 0) & (n[:, 1] > 0.45) & (lot < np.where(z < 8, 0.8, 0.45)), (alive > 0.5) & (n[:, 1] > 0.55) & (lot < smooth(34, 3, np.abs(s))) & (np.abs(s) > half(z) + 0.25)) & (z > -120); p, n, kind = p[keep], n[keep], kind[keep]
    # Turned at random about its own up, and that laid along the slope; a shoot stands straighter than its slope.
    n = np.where(kind[:, None] == 2, n * 0.25 + F((0, 1, 0)) * 0.75, n); n /= np.linalg.norm(n, axis=1, keepdims=True); h = r.uniform(0, np.pi, len(p)); lay = np.stack([n[:, 2], 0 * h, -n[:, 0], 1 + n[:, 1]], -1); lay /= np.linalg.norm(lay, axis=1, keepdims=True); a, b, c, w = lay.T; q = np.stack([a * np.cos(h) - c * np.sin(h), w * np.sin(h), c * np.cos(h) + a * np.sin(h), w * np.cos(h)], -1)
    return np.concatenate([p - [0, 0.03, 0], np.where(kind == 2, r.uniform(0.5, 1.15, len(p)), r.uniform(0.7, 1.2, len(p)))[:, None], q, kind[:, None]], 1).astype('<f4')


def near_tile(k):
    """One square of the ground beside the road, 4096 samples of colour a side."""
    s0, z0, size = NEAR[k]; n = 4096; d = size / n; few = 512; c = (np.arange(few) + 0.5) * size / few; s, z = np.meshgrid(s0 + c, z0 + c); x = walked(across(), s, z); y = on(bed(), x, z)
    b = gaussian_filter(heights(), 1.6); gz, gx = np.gradient(b, D); up = M[1]; nx, ny, nz = -on(gx, x, z), 1, -on(gz, x, z); steep = np.degrees(np.arccos(np.clip((nx * up[0] + ny * up[1] + nz * up[2]) / np.sqrt(nx * nx + 1 + nz * nz), -1, 1)))
    hollow = on(gaussian_filter(heights(), 8) - b, x, z) / 0.5; seen = measured(x, z, y); large = lambda a: cv2.resize(a.astype(F), (n, n), interpolation=cv2.INTER_CUBIC)
    c = (np.arange(n) + 0.5) * d; ss, zz = (a.astype(F) for a in np.meshgrid(s0 + c, z0 + c)); off = np.abs(ss) - half(zz).astype(F); rag = 0.35 * N4(ss, zz, 1.3) + 0.2 * N3(ss, zz, 0.4)
    tip = smooth(-6, 6, zz) * smooth(62, 46, zz); verge = np.where(ss < 0, 1.2 * smooth(1.7, 0.9, off + rag), -1.1 * tip * smooth(3.8, 2.6, off + 1.6 * rag) + 0.9 * (1 - tip) * smooth(2.4, 1.2, off + rag)); h, colour, green = dressed(ss, zz, d, large(steep), large(hollow), np.stack([large(seen[..., i]) for i in range(4)], -1), verge, large(y - level(z)) if s0 == -40.96 else None)
    h = h * smooth(0.05, 1.3, off); fine = lambda a, b, d: np.linspace(a, b, int(round((b - a) / d)) + 1)
    if size < 50: a, r = (fine(s0, -14, 0.10)[:-1], fine(-14, 0, 0.05)) if s0 < 0 else (fine(0, 10, 0.06)[:-1], fine(10, size, 0.12)); cols, rows = np.r_[a, r], fine(z0, z0 + size, 0.06)
    else: cols = rows = None; cols, rows = fine(s0, s0 + size, 0.16), fine(z0, z0 + size, 0.16)
    # The mesh carries what its cells can; the picture of slopes the rest.
    cell = np.clip(0.06 / d if size < 50 else 0.16 / d, 1, None); shape = gaussian_filter(h, 0.55 * cell); sm, zm = np.meshgrid(cols, rows); px = lambda a: map_coordinates(a, [(zm - z0) / d - 0.5, (sm - s0) / d - 0.5], order=1, mode='nearest')
    base, nn = stood(sm, zm)
    v, nn, t, uv = sheet(base + nn * px(shape)[..., None], np.stack([(sm - s0) / size, (zm - z0) / size], -1), flip=True); on_road = (np.abs(v[t][:, :, 0].mean(1) - mid(v[t][:, :, 2].mean(1))) < half(v[t][:, :, 2].mean(1)) - 0.5) if s0 in (-40.96, 0, -81.92) else np.zeros(len(t), bool)
    print('near', k, 'steep %.0f' % np.median(steep), 'bare %.2f, asked %.2f' % (1 - green.mean(), bare(seen[..., 3]).mean()), 'colour', np.round(colour.mean((0, 1)), 3), 'measured', np.round(np.median(seen, (0, 1)), 3), flush=True)
    return v, nn, uv, t[~on_road], maps(h, d, shape, np.zeros_like(h), colour), planted(k, d, shape, colour, green) if size < 50 else np.zeros((0, 9), '<f4')


def near():
    with ProcessPoolExecutor(8) as pool: tiles = list(pool.map(near_tile, range(len(NEAR))))
    glb.write(f'{OUT}/fly_near.glb', [q[:5] for q in tiles]); print('fly_near', sum(len(q[3]) for q in tiles), 'triangles')
    plants = np.concatenate([q[5] for q in tiles]); plants.tofile(f'{OUT}/heath.bin'); print(len(plants), 'plants', np.bincount(plants[:, 8].astype(int)))


def beside(x, z, e=0.0):
    """Whether `near` lies there, `e` metres and more within its rim."""
    s = np.where(x > mid(z), 1, -1); a = across(); edge = lambda q: walked(a, np.full(np.shape(z), q), z)
    return ((z > -72 + e) & (z < 91.84 - e) & (x > edge(-122.88) + e) & (x < edge(122.88) - e)) | ((z > -235.84 + e) & (z <= -72 + e) & (x > edge(-81.92) + e) & (x < edge(81.92) - e))


def hill():
    """The mountainside about it, a kilometre square."""
    n, x0, z0 = 4096, -630.0, -780.0; size = 1024.0; d = size / n; few = 1024; c = (np.arange(few) + 0.5) * size / few; x, z = np.meshgrid(x0 + c, z0 + c); b = gaussian_filter(heights(), 1.6); gz, gx = np.gradient(b, D); up = M[1]; nx, nz = -on(gx, x, z), -on(gz, x, z)
    steep = np.degrees(np.arccos(np.clip((nx * up[0] + up[1] + nz * up[2]) / np.sqrt(nx * nx + 1 + nz * nz), -1, 1))); hollow = on(gaussian_filter(heights(), 8) - b, x, z) / 0.5; seen = measured(x, z, on(heights(), x, z)); large = lambda a: cv2.resize(a.astype(F), (n, n), interpolation=cv2.INTER_CUBIC)
    c = (np.arange(n) + 0.5) * d; xx, zz = (a.astype(F) for a in np.meshgrid(x0 + c, z0 + c)); h, colour, _ = dressed(xx, zz, d, large(steep), large(hollow), np.stack([large(seen[..., i]) for i in range(4)], -1), np.zeros_like(xx)); colour = lined(colour, x0, z0, d)
    h = h * smooth(0, 3, np.abs(xx - mid(zz)) - half(zz) - 1); shape = gaussian_filter(h, 1.5); g = np.arange(0, size + 0.1, 0.8); xm, zm = np.meshgrid(x0 + g, z0 + g); y = on(heights(), xm, zm) + map_coordinates(shape, [(zm - z0) / d - 0.5, (xm - x0) / d - 0.5], order=1, mode='nearest'); y = y - 0.4 * beside(xm, zm, 0.5) - 0.6 * (np.abs(xm - mid(zm)) < half(zm) + 0.6)
    v, nn, t, uv = sheet(np.stack([xm, y, zm], -1), np.stack([(xm - x0) / size, (zm - z0) / size], -1), flip=True); q = v[t].mean(1); t = t[~beside(q[:, 0], q[:, 2], 1.5)]
    glb.write(f'{OUT}/fly_hill.glb', [(v, nn, uv, t, maps(h, d, shape, np.zeros_like(h), colour))]); print('fly_hill', len(t), 'triangles', 'colour', np.round(colour.mean((0, 1)), 3))


def lined(colour, x0, z0, d, plan=None):
    """Roads as the map has them, but the one the shot is on, drawn into a picture of the ground, and streams, white where they fall. `plan` turns metres east and south into the picture's own."""
    n = len(colour); fine = colour.copy()
    for what, many in (('water', LINES['water']), ('roads', LINES['roads'])):
        for kind, p in many:
            p = np.array(p); a = np.r_[0, np.cumsum(np.hypot(*np.diff(p, axis=0).T))]; t = np.arange(0, a[-1], 2.0)
            if len(t) < 2: continue
            e, s = np.interp(t, a, p[:, 0]), np.interp(t, a, p[:, 1]); h = high(e, s); q = ours(e, h, s) if plan is None else plan(e, h, s); at = ((q[:, [0, 2]] - [x0, z0]) / d * 16).astype(np.int32)
            if (at < -n * 16).all() or (at > n * 32).all() or not ((at > 0) & (at < n * 16)).all(1).any(): continue
            if what == 'roads':
                if kind not in ('primary', 'secondary', 'tertiary', 'unclassified', 'service'): continue
                cv2.polylines(fine, [at], False, (0.155, 0.150, 0.142), max(1, round((4.6 if kind == 'primary' else 3) / d)), cv2.LINE_AA, 4)
            else:
                fall = np.clip(-np.gradient(gaussian_filter1d(h, 2), 2.0), 0, 3); big = 3.6 if kind == 'river' else 1.6
                for i in range(len(t) - 1): w = float(smooth(0.25, 1.1, fall[i])); cv2.polylines(fine, [at[i:i + 2]], False, tuple(float(q) for q in F((0.05, 0.055, 0.05)) * (1 - w) + 0.72 * w), max(1, round(big / d)), cv2.LINE_AA, 4)
    return fine


def seen_from(eyes, p, d):
    """Which places of the ground (rows, columns, 3), about `d` metres apart, some eye sees past the rest of the survey."""
    out = np.zeros(p.shape[:2], bool)
    for e in eyes:
        q = p - e; far = np.linalg.norm(q, axis=-1); hid = np.zeros(p.shape[:2], bool)
        for t in 1 - np.geomspace(0.004, 0.97, 60): m = e + q * t; hid |= (m[..., 1] + 3 + 0.004 * far) < high(m[..., 0], m[..., 2])
        out |= ~hid
    return out


# Where the camera goes, in the shot's metres.
EYES = [(0.2, 16.1, 87.5), (-0.4, 7.2, 41.6), (-0.4, 2.4, 0), (1.3, 2.0, -47), (0, 40, 0)]


def picture(n, d, name, detail):
    """The colour of a square of the survey from above, `n` samples `d` metres apart, with what is finer than was measured taken from the scans."""
    c = (np.arange(n) - n / 2 + 0.5) * d; e, s = (a.astype(F) for a in np.meshgrid(c, c)); c1 = land(name); k = len(c1); of = dict(c1=8192, c2=65536)[name] / k; at = [(s / of + k / 2 - 0.5).astype(F), (e / of + k / 2 - 0.5).astype(F)]; m = np.stack([cv2.remap(c1[..., i], at[1], at[0], cv2.INTER_CUBIC, borderMode=cv2.BORDER_REPLICATE) for i in range(4)], -1)
    h = high(e, s); gy, gx = np.gradient(gaussian_filter(h, max(1, 2 / d)), d); steep = np.hypot(gx, gy); colour = np.maximum(m[..., :3], 0.006) * 1.2
    if detail:
        light, up, green, open_ = laid(taken('aerial_rocks_04', s, e, d, 0.3, (0, 0)), taken('aerial_rocks_02', s, e, d, 1.1, (9, 9)), smooth(0.5, 1.1, steep)); wood = smooth(0.66, 0.78, m[..., 3]) * smooth(1.2, 0.8, steep); crowns = lumps(n, 5, (int(n * d / 9), 1), (int(n * d / 5), 0.8)); wall = smooth(0.9, 1.6, steep); down = lumps(n, 6, (int(n * d / 22), 1), (int(n * d / 9), 0.8), (int(n * d / 5), 0.5))
        colour = colour * (np.clip(light, 0.3, 2.5) ** (0.75 * (1 - wood)) * np.exp(0.38 * wood * crowns - 0.05 + 0.38 * wall * down))[..., None]
    return e, s, h, colour.astype(F)


TOP = 1850.0


def wall(axis, reach, d):
    """The survey's steep faces that look east or west (`axis` 0) or north or south (1), drawn from the side, since from above a cliff has no room for its picture:
    colour, and height over the face in metres, `d` a sample, along from `-2048 * d` and down from `TOP`."""
    a, y = (q.astype(F) for q in np.meshgrid((np.arange(4096) - 2047.5) * d, TOP - (np.arange(2048) + 0.5) * d))
    # shortcut: one colour for all such faces, the measured brightness in the rock's own hue; hang the measured colour itself on them when a cliff of two colours is wanted
    g = 8.0; c = np.arange(-reach, reach, g); e, s = np.meshgrid(c, c); gs, ge = np.gradient(gaussian_filter(high(e, s), 1), g); m = (np.hypot(ge, gs) > 1.2) & ((np.abs(ge) > np.abs(gs)) == (axis == 0)); c1 = land('c1'); k = len(c1)
    seen = np.mean([np.median(map_coordinates(c1[..., i], [s[m] / (8192 / k) + k / 2 - 0.5, e[m] / (8192 / k) + k / 2 - 0.5], order=1)) for i in range(3)]); pick = N1(a, y, 310) + 0.6 * N2(a, y, 120)
    light, up, _, open_ = laid(laid(taken('marble_cliff_02', a, y, d, 1.44, (0, 0), big=13.0), taken('marble_cliff_02', a, y, d, 1.75, (2.9, 4.7), big=21.0), 0.5 + pick), taken('marble_cliff_06', a, y, d, 1.57, (1, 2), big=17.0), 0.35 - 0.8 * N3(a, y, 170))
    return np.clip(ROCK * 1.3 * seen / ROCK.mean() * (np.clip(light, 0.2, 2.5) ** 0.9 * (0.35 + 0.65 * open_) * np.exp(0.22 * N4(a, y, 60) - 0.2 * np.abs(N1(a, y, 23))))[..., None], 0.004, 0.8).astype(F), up.astype(F)


def far():
    """The valley, 3.6 km of it at 2.4 m, then 8 km."""
    eyes = np.array([there(np.array(x), np.array(z), np.array(y)) for x, y, z in EYES])[:, [0, 2, 1]]; parts = []
    for n, d, step, half in ((4096, 0.9, 2.4, 1830), (4096, 2.0, 8.0, 4080)):
        e, s, h, colour = picture(n, d, 'c1', d < 1.5); colour = lined(colour, -n * d / 2, -n * d / 2, d, lambda e, y, s: np.stack([e, y, s], -1)); g = np.arange(-half, half + 0.1, step); em, sm = np.meshgrid(g, g); hm = high(em, sm)
        look = seen_from(eyes, np.stack([em, hm, sm], -1)[::2, ::2], step * 2); look = cv2.dilate(look.astype(np.uint8), np.ones((5, 5))); look = cv2.resize(look, em.shape[::-1], interpolation=cv2.INTER_NEAREST) > 0
        inner = (np.maximum(np.abs(em), np.abs(sm)) < 1800) if d > 1.5 else np.zeros(em.shape, bool); q = ours(em, hm, sm); mine = (q[..., 0] > -626) & (q[..., 0] < 390) & (q[..., 2] > -776) & (q[..., 2] < 240); q = q - 0.5 * inner[..., None] * M[1]
        v, nn, t, uv = sheet(q, np.stack([(em / d + n / 2) / n, (sm / d + n / 2) / n], -1), flip=True); keep = (look & ~mine & ~inner).reshape(-1); t = t[keep[t].any(1)]; print('far', d, 'seen %.2f' % look.mean(), len(t), 'triangles', flush=True)
        def add(t, uv, pictures): used, index = np.unique(t, return_inverse=True); parts.append((v[used], nn[used], uv[used], index.reshape(-1, 3), pictures))
        # shortcut: cliffs further off than 1.8 km keep their picture from above; give them walls too when a shot comes near them
        if d < 1.5:
            gs, ge = np.gradient(gaussian_filter(hm, 1.5), step); lean, east = np.hypot(ge, gs).reshape(-1)[t].mean(1) > 1.2, (np.abs(ge) > np.abs(gs)).reshape(-1)[t].mean(1) > 0.5
            for axis, mine, along in ((0, lean & east, sm), (1, lean & ~east, em)):
                c, up = wall(axis, half, d); add(t[mine], np.stack([along / d / 4096 + 0.5, (TOP - hm) / d / 2048], -1).reshape(-1, 2), maps(up, d, np.zeros_like(up), np.zeros_like(up), c)); print('  faces', 'east' if axis == 0 else 'south', mine.sum(), 'colour', np.round(np.median(c, (0, 1)), 3), flush=True)
            t = t[~lean]
        add(t, uv, maps(h, d, gaussian_filter(h, 1.0), np.zeros_like(h), np.clip(colour, 0.004, 0.8)))
    glb.write(f'{OUT}/fly_far.glb', parts)


def beyond():
    """The mountains round it, 65 km."""
    n, d = 4096, 16.0; e, s, h, colour = picture(n, d, 'c2', False); w = np.linspace(-1, 1, 1000); g = np.sign(w) * 32600 * (0.12 * np.abs(w) + 0.88 * np.abs(w) ** 2.2); em, sm = np.meshgrid(g, g); hm = high(em, sm); fall = (em ** 2 + sm ** 2) / 1.48e7; q = ours(em, hm - fall, sm)
    v, nn, t, uv = sheet(q, np.stack([(em / d + n / 2) / n, (sm / d + n / 2) / n], -1), flip=True); m = np.maximum(np.abs(em), np.abs(sm)).reshape(-1); t = t[m[t].max(1) > 4060]; glb.write(f'{OUT}/fly_beyond.glb', [(v, nn, uv, t, maps(h, d, gaussian_filter(h, 1.2), np.zeros_like(h), np.clip(colour, 0.004, 0.8)))]); print('fly_beyond', len(t), 'triangles')


@lru_cache(1)
def stones(k):
    """The tarmac's scan without its cracks: each is covered by a clean piece of the same scan, from where the shifted scan has the fewest."""
    maps = [cv2.resize(cv2.imread(f'{SCANS}/asphalt_02/{f}.jpg')[..., ::-1], (k, k), interpolation=cv2.INTER_AREA).astype(F) for f in ('color', 'normal', 'arm')]; px = k / 3.0
    g = maps[0].mean(-1); low = gaussian_filter(g, 0.006 * px, mode='wrap') / gaussian_filter(g, 0.12 * px, mode='wrap')
    _, one, size, _ = cv2.connectedComponentsWithStats((gaussian_filter((low < 0.80).astype(F), 0.004 * px, mode='wrap') > 0.3).astype(np.uint8)); bad = (np.hypot(size[:, 2], size[:, 3]) > 0.07 * px) & (np.arange(len(size)) > 0); bad = gaussian_filter(bad[one].astype(F), 0.02 * px, mode='wrap') > 0.02
    small = bad[::8, ::8]; F0 = np.fft.rfft2(small); both = np.fft.irfft2(F0 * np.conj(F0), small.shape); far = np.add.outer(*[np.minimum(np.arange(n), n - np.arange(n)) ** 2 for n in small.shape]) > (0.3 * px / 8) ** 2
    for _ in range(3):
        if not bad.any(): break
        at = np.unravel_index(np.argmin(np.where(far, both, np.inf)), both.shape); by = (at[0] * 8, at[1] * 8); w = gaussian_filter((gaussian_filter(bad.astype(F), 0.015 * px, mode='wrap') > 0.05).astype(F), 0.012 * px, mode='wrap')[..., None]
        maps = [m * (1 - w) + np.roll(m, by, (0, 1)) * w for m in maps]; bad &= np.roll(bad, by, (0, 1)); far[at] = False
    return maps


def tarmac(seed, lines=True):
    """One dash of the road from above, worn: it starts and ends alike whatever the seed, so that one goes on in any other."""
    w, n = 2048, 4096; k = 1464; stone, bump, arm = stones(k); s, z = (a.astype(F) for a in np.meshgrid((np.arange(w) + 0.5) / w * 2 * HALF - HALF, (np.arange(n) + 0.5) / n * PACE))
    at = (((s / 3.0 + 0.31 * seed) * k % k).astype(F), ((z / PACE * 2 * k) % k).astype(F)); lay = lambda a: cv2.remap(a, *at, cv2.INTER_LINEAR, borderMode=cv2.BORDER_WRAP); c = (stone / 255.0) ** 2.2; hue = c / c.mean((0, 1)); arm = lay(arm)
    # Its stones, light and dark, without the blotches by which one would see it repeat.
    g = c.mean(-1).astype(F); g = lay(g / gaussian_filter(g, 0.12 * k / 3, mode='wrap')) ** 1.15; g /= g.mean(); hue = lay((hue / hue.mean(-1, keepdims=True)).astype(F))
    here = np.sin(np.pi * z / PACE) ** 0.5; o = 37.0 * seed; wheel = np.exp(-((np.abs(s) - 0.78) / 0.30) ** 2); wear = 0.06 * wheel + here * (0.05 * N1(s, z + o, 1.3) + 0.04 * N2(s, z + o, 0.31)); colour = 0.165 * (g * np.exp(wear))[..., None] * F((1.03, 1.0, 0.975)) * hue
    # Cracks that wander along it, and dust and earth at its sides.
    r = np.random.default_rng(seed); crack = np.zeros((n, w), F)
    for i in range(5): m = int(r.uniform(20, 70)); path = np.cumsum(np.stack([r.normal(0, 0.018, m), np.full(m, 0.04) if i % 3 else r.normal(0, 0.01, m)], -1)[:, ::1 if i % 3 else -1], 0) + [r.uniform(-HALF, HALF), r.uniform(0.5, 3)]; cv2.polylines(crack, [((path + [HALF, 0]) / [2 * HALF, PACE] * [w, n]).astype(np.int32)], False, float(r.uniform(0.3, 0.7)), int(r.integers(1, 4)), cv2.LINE_AA)
    colour *= (1 - 0.75 * crack * smooth(0.02, 0.12, z) * smooth(PACE, PACE - 0.12, z))[..., None]; rag = 0.05 * N3(s, z + o, 0.23) * here; dust = lines * smooth(0.34, 0.02, HALF + s + rag)[..., None] * 0.55 + lines * smooth(0.16, 0.03, HALF - s + rag)[..., None] * 0.75; colour = colour * (1 - dust) + dust * F((0.115, 0.095, 0.070)) * (0.6 + 0.4 * g)[..., None]
    # The lines, half a metre in, worn where the stones stand up; where each begins along the tile, as the film has them.
    line = lambda at, z0: smooth(0.056, 0.050, np.abs(s - at)) * smooth(z0 - 0.015, z0 + 0.015, z) * smooth(z0 + DASH + 0.015, z0 + DASH - 0.015, z); m = np.maximum(line(HALF - 0.51, 2.91), line(0.51 - HALF, 1.38)) * lines; m = m * np.clip(1.05 + 0.35 * N4(s, z + o, 0.07) - 0.45 * np.maximum(1 - g, 0) - 1.2 * crack, 0, 0.95); colour = colour * (1 - m[..., None]) + m[..., None] * F((0.50, 0.49, 0.455)) * (0.75 + 0.25 * np.clip(g, 0, 1.5))[..., None]
    arm[..., 1] = np.clip(arm[..., 1] * (1 - 0.06 * wheel) * (1 - 0.18 * m) + 30 * dust[..., 0], 0, 255); arm[..., 2] = 0; return {'color': glb.png(glb.srgb(colour)), 'normal': glb.png(np.clip(lay(bump), 0, 255).astype(np.uint8)), 'rough': glb.png(arm.astype(np.uint8))}


def grey(tone, own=0.35):
    """A scanned stone's light and dark about `tone`, with some of its own colour."""
    def dye(c): g = c.mean(-1, keepdims=True); hue = c / np.maximum(g, 1e-4); return F(tone) * (g / g.mean()) ** 0.85 * (1 - own + own * hue / hue.mean((0, 1)))
    return dye


def road():
    """The road with its lines, the kerb towards the valley, guard stones on that and the rubble it was banked up with, and blocks that lie on the hill."""
    p = Parts(); r = np.random.default_rng(3); tops = [tarmac(k) for k in range(3)]; bare = tarmac(3, False); crown = lambda s, z: level(z) + 0.035 * (1 - (s / half(z)) ** 2) + 0.006 * N2(s, z, 1.7)
    for k in range(-60, 17):
        z0 = 3.9 + PACE * (k - 1); q = z0 + np.linspace(0, PACE, 61 if -90 < z0 < 100 else 13); top = tops[r.integers(3)]; e = half(q)[:, None] - HALF
        # Where it is wider its sides keep their width, and bare tarmac lies between them.
        for low, high, stuff in ((-1, 0, top), (0, 1, top)) + (((None, None, bare),) if e.max() > 0 else ()):
            a = np.linspace(-1, 1, 29)[None] * e if low is None else np.linspace(low, high, 22)[None] * HALF + (low + high) * e; zz = np.broadcast_to(q[:, None], a.shape); u = a / 2 / HALF / 1.15 + 0.5 if low is None else np.broadcast_to(np.linspace(low, high, 22) / 2 + 0.5, a.shape)
            rim = np.abs(a) > half(zz) - 0.02; edge = (a < -half(zz) + 0.06) * (0.05 * N3(zz, 0 * zz, 0.9) + 0.03 * N4(zz, 0 * zz, 0.22)); p.add(stuff, sheet(np.stack([mid(zz) + a + edge, crown(a, zz) - 0.05 * rim, zz], -1), np.stack([u, (zz - z0) / PACE], -1), flip=True))
    kerb = surface(SCANS, 'asphalt_01', 2048, dye=grey((0.235, 0.225, 0.205), 0.0)); z = 98.0
    while z > -330:
        long = r.uniform(1.6, 3.8); q = np.linspace(z - long + 0.015, z, int(long / 0.05)); tall, s0, lean = r.normal(0.095, 0.018), half(q) + 0.21 + r.normal(0, 0.012), r.normal(0, 0.03); prof = np.array([(-0.20, -0.25), (-0.195, 0.70), (-0.17, 0.96), (-0.08, 1.0), (0.05, 1.0), (0.15, 0.97), (0.185, 0.70), (0.20, -4.0)]) * [1, tall]
        chip = lambda b, a: -0.03 * np.maximum(N3(q + 9 * a, 0 * q, 0.35) - 0.7, 0) * (b > 0.6 * tall); p.add(kerb, sheet(np.stack([np.stack([mid(q) + s0 + a + 0.010 * N3(q, 0 * q + a, 0.3), level(q) + b + lean * a + chip(b, a) + 0.007 * N4(q, 0 * q + 9 * a, 0.19), q], -1) for a, b in prof], 0), flip=False)[:3], 1.7); z -= long
    old, clean = surface(SCANS, 'rock_face_03', 2048, dye=grey((0.135, 0.128, 0.105))), surface(SCANS, 'rock_face_03', 2048, dye=grey((0.190, 0.178, 0.165), 0.25)); b = bed(); a = across(); count = 0
    def block(what, sides, s, z, sunk, n, lean, up=None):
        nonlocal count; count += 1; v, nn, t = rock(np.asarray(sides), 5000 + count, 13, n); yaw = r.uniform(0, 6.3); x = float(walked(a, s, z)); y = float(on(b, x, z)) if up is None else up; p.add(what, (tilted(v, yaw, r.normal(0, lean, 2)) + [x, y - sunk * sides[1], z], tilted(nn, yaw), t), 1.3)
    z = 6.0
    while z > -300:
        big = float(np.clip(r.lognormal(-0.28, 0.32), 0.40, 1.35)); block(old, big * r.uniform(0.75, 1.15, 3) * [1, 0.72, 0.9], half(z) + 0.42 + 0.22 * big + abs(r.normal(0, 0.12)), z, 0.12, 30, 0.12, float(level(z)) + 0.02); z -= big * 0.8 + r.gamma(2.0, 0.55)
    for many, low, high, spread, (m, e), z0, z1, what in ((2600, 2.75, 6.5, 1.1, (-1.75, 0.55), -40, 96, clean), (900, 2.75, 12, 3.0, (-1.3, 0.55), -120, 96, clean), (300, -46, -5, 13.0, (-0.75, 0.5), -120, 90, old), (70, -30, -4, 9.0, (-0.55, 0.45), -60, 80, clean)):
        for _ in range(many):
            s = low + r.exponential(spread) if low > 0 else high - r.exponential(spread)
            if low <= s <= high: big = float(np.clip(r.lognormal(m, e), 0.07, 1.5)); z = r.uniform(z0, z1); block(what, big * r.uniform(0.6, 1.25, 3) * [1, 0.66, 1], s + np.sign(low) * (half(z) - HALF), z, 0.22, 26 if big > 0.45 else 12, 0.3)
    p.write('fly_road'); print(count, 'stones')


JOBS = dict(near=near, road=road, hill=hill, far=far, beyond=beyond)
if __name__ == '__main__':
    for name in sys.argv[4:] or JOBS: JOBS[name]()
