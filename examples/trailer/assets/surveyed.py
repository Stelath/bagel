"""surveyed.py LAND MADE OUT_FOLDER [NAME…]: real ground to fly over, from a survey, measured colours and materials of our own: a road cut into a
mountainside (`fly_near`, `fly_crags`, `fly_road`), the hill about it (`fly_hill`), the valley (`fly_far`) and the land beyond (`fly_beyond`).

LAND has, about one middle, north first: s3.npy, 2048 m of heights at 0.5 m; s1.npy, 8192 m at 2 m; s2.npy, 65.5 km at 32 m; c1.npy and c2.npy, what the
ground reflects of red, green and blue and how green it is, over the squares of s1 and s2; lines_local.json, roads and streams in metres east and south of the
middle; and pose.json, how the shot's metres lie in it: `at` (east, south, up from the ground there) and `turn` (yaw, pitch, roll in degrees). MADE has a folder
for each recipe of examples/materials used here (`ROCKS`, worn_asphalt), as `material 1024 FOLDER` of tools/material writes it. No scan has any part in it.

The survey gives every form over a metre or so, the recipes what is smaller, and the measured colour what each place comes to on average."""
import json
import sys
from concurrent.futures import ProcessPoolExecutor
from functools import lru_cache
import cv2
import numpy as np
from scipy.ndimage import gaussian_filter, gaussian_filter1d, grey_erosion, map_coordinates
import glb
import lot
from alps import maps
from lot import Parts, field, lumps, sheet
import rock

LAND, MADE, OUT = sys.argv[1:4]
lot.OUT = OUT
smooth = lambda a, b, x: (lambda t: t * t * (3 - 2 * t))(np.clip((x - a) / (b - a), 0, 1))
N1, N2, N3, N4 = (field(k) for k in (31, 32, 33, 34))
F = np.float32
POSE = json.load(open(f'{LAND}/pose.json')); M = lot.turn(*POSE['turn']); LINES = json.load(open(f'{LAND}/lines_local.json'))
SUN = (191.5, 30.7)  # as the shot has it: degrees right of -z, and up


# The satellite's red, green and blue as a camera takes them: its red lies where leaves swallow most, a camera's reaches into the green.
CAMERA = F(((0.62, 0.38, 0), (0.06, 0.90, 0.04), (0, 0.20, 0.80)))


@lru_cache(None)
def land(name):
    a = np.load(f'{LAND}/{name}.npy').astype(F)
    if name[0] == 'c': a[..., :3] = a[..., :3] @ CAMERA.T
    return a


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
    """The ground without what is under a metre, which the recipes give, and flat where the road runs."""
    b = gaussian_filter(heights(), 1.3); z, x = np.meshgrid(np.arange(Z0, Z1, D), np.arange(X0, X1, D), indexing='ij'); off = np.abs(x - mid(z)) - half(z); w = smooth(1.6, 0.4, off); return (b * (1 - w) + (level(z) - 0.10) * w).astype(F)


HEWN = (-50.0, 0.0, -112.0, 100.0, 0.05)  # x and z from and to, and how finely that part of the hill is cut up
STRIKE = 0.30  # how far the joints there run aslant to the road, radians
ROCKS = ('cliff_rock', 'cliff_rock_mossy', 'cliff_rock_dark')


class Hewn(rock.Blocks):
    """The hill left of the road as frost, ice and the road's builders broke it, where the survey has a slope of 30 degrees. `verge`: the level ground beside the road."""

    def __init__(self):
        x0, x1, z0, z1, d = HEWN; z, x = (a.astype(F) for a in np.meshgrid(np.arange(z0, z1, d), np.arange(x0, x1, d), indexing='ij')); ground_ = on(bed(), x, z).astype(F); edge = lambda x, z: mid(z) - half(z) - x; off = edge(x, z).astype(F); r = np.random.default_rng(21); c, k = np.cos(STRIKE), np.sin(STRIKE)

        def about(xc, zc):
            # Some of it lies under turf, unbroken, block by block; the cut itself, which ends at the bend, never.
            xc = xc - np.maximum(1.2 - edge(xc, zc), 0); offc = edge(xc, zc); return xc, zc, on(bed(), xc, zc), (N2(xc, zc, 13) + 0.45 * N1(xc, zc, 5) + 0.05 - 0.30 * smooth(8, 16, offc) + 1.5 * smooth(9, 4, offc) * smooth(-7, 7, zc) - 9 * (offc > 40) - 9 * (zc < -106) - 9 * (zc > 92)) > 0.15
        super().__init__(x, z, d, ground_, c * z + k * x + 0.6 * N3(x, z, 6.5) + 0.05 * N4(x, z, 0.9), c * x - k * z + 0.5 * N4(x, z, 7.5) + 0.05 * N3(x, z, 0.8), (5.0, 3.2), 3, r, about, lambda x, z: 0.02 + 0.14 * np.clip(N1(x, z, 3.0), 0, 2), breaks=4)
        # Along the road the cut's foot stands now nearer to it and now further; before it the verge is level.
        foot = np.repeat(r.uniform(0.35, 1.25, 160), r.integers(40, 130, 160))[:len(z)][:, None]; verge = np.minimum(ground_, level(z) + 0.05 + 0.15 * np.maximum(off, 0)).astype(F); to = (off - foot).astype(F); closer = np.abs(to) < np.where(to < 0, 99, self.wall); self.other = np.where(closer, np.where(to < 0, self.own, verge), self.other); self.wall = np.where(closer, np.abs(to), self.wall)
        self.next = np.where(closer, self.one, self.next); self.verge = to < 0; self.own = np.where(self.verge, verge, self.own); self.fill = np.where(self.verge, self.own - 0.1, self.filled(ground_)); q = np.abs(np.where(np.abs(self.wall) < d, self.own - self.other, 0))
        print('hewn', len(self.broke), 'blocks,', int(self.broke.sum()), 'broken, walls over half a metre: %.0f m2' % (q[q > 0.5].sum() * d / 2), 'mean change of height %.2f m' % (self.own - ground_)[self.broke[self.one]].mean(), flush=True)


@lru_cache(None)
def hewn(): return Hewn()


@lru_cache(None)
def raised():
    """What the blocks add to `bed`. The ground lies within their walls, not before them."""
    h, (x0, _, z0, _, d) = hewn(), HEWN; e = int(round(D / d)); i, j = int(round((z0 - Z0) / D)), int(round((x0 - X0) / D)); add = np.zeros_like(bed()); q = grey_erosion(h.own, size=(e + 7, e + 7))[::e, ::e]; q = q - bed()[i:i + q.shape[0], j:j + q.shape[1]]; add[i:i + q.shape[0], j:j + q.shape[1]] = q; return add


@lru_cache(None)
def lies():
    """The ground as it is built: `bed` with its blocks."""
    return bed() + raised()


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


def spread_out(a, r, wrap=False):
    """`a` blurred over `r` samples, `wrap` if it tiles; many of them on a smaller copy, which nobody can tell from it."""
    k = 2 ** max(0, int(np.log2(max(r, 1) / 8))); a = a.astype(F); n, m = a.shape; edge = cv2.BORDER_WRAP if wrap else cv2.BORDER_REFLECT_101
    few = cv2.resize(a, (m // k, n // k), interpolation=cv2.INTER_AREA); pad = min(int(4 * r / k) + 4, min(few.shape)); few = cv2.GaussianBlur(cv2.copyMakeBorder(few, *[pad] * 4, edge), (0, 0), r / k)[pad - 2:-pad + 2 or None, pad - 2:-pad + 2 or None]
    return cv2.resize(few, None, fx=k, fy=k, interpolation=cv2.INTER_CUBIC)[2 * k:-2 * k, 2 * k:-2 * k]


@lru_cache(None)
def about(name):
    with open(f'{MADE}/{name}/material.json') as f: return json.load(f)


def linear(path): c = cv2.imread(path)[..., ::-1].astype(F) / 255; return np.where(c < 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4).astype(F)


@lru_cache(None)
def tile(name, n):
    """A recipe's picture at `n` samples a side: its colour beside its own mean, height in metres less what is over 3 m wide, how much is green, and what lies open to the sky."""
    size, tall = about(name)['size'][0], about(name)['relief']; shrink = lambda a: cv2.resize(a, (n, n), interpolation=cv2.INTER_AREA)
    c = shrink(linear(f'{MADE}/{name}/color.png')); h = shrink(cv2.imread(f'{MADE}/{name}/height.png', -1).astype(F) / 65535 * tall); d = size / n; wide = lambda a, m: spread_out(a, m / d, True)
    green = smooth(0.55, 0.80, wide(1 - c.min(-1) / np.maximum(c.max(-1), 1e-3), 0.05)); light = c.mean(-1); light = light / np.maximum(wide(light, 2.0), 1e-3)
    return size, light.astype(F), (h - wide(h, 3.0)).astype(F), green.astype(F), smooth(-0.35, 0.10, h - wide(h, 0.35)).astype(F)


def taken(name, s, z, d, turn, shift, flip=False, big=1.0):
    """That picture where `s` and `z` are, its own upright laid up the slope, `big` times its size."""
    s, z, d = s / big, z / big, d / big; size = about(name)['size'][0]; n = int(2 ** np.clip(round(np.log2(size / d)), 5, 10)); of = tile(name, n)[1:]; c, k = np.cos(turn), np.sin(turn); u, v = c * z - k * s, k * z + c * s
    u, v = (((-u if flip else u) + shift[0]) / size * n % n).astype(F), ((v + shift[1]) / size * n % n).astype(F); return np.stack([cv2.remap(a, u, v, cv2.INTER_LINEAR, borderMode=cv2.BORDER_WRAP) * w for a, w in zip(of, (1, big, 1, 1))])


def laid(a, b, w):
    """`b` over `a` where `w` is over a half: along the line between them the higher one shows."""
    return a + (b - a) * np.clip((w - 0.5) * 5 + (b[1] - a[1]) * 1.2 + 0.5, 0, 1)


ROCK = F((0.158, 0.143, 0.133)); LICHEN = F((0.150, 0.150, 0.078)); GRAVEL = F((0.185, 0.172, 0.160))
# What grows there, from heather in the shade over rust and straw to green.
GROWS = np.array([(0.032, 0.026, 0.018), (0.071, 0.052, 0.027), (0.106, 0.082, 0.037), (0.100, 0.095, 0.042), (0.079, 0.089, 0.037), (0.050, 0.065, 0.028)])


def broken(s, z, d):
    """Layered rock as frost leaves it, from pieces of a hand's width to blocks of three metres, its layers all running one way: light beside its own mean, height in metres, nothing, what lies open to the sky."""
    a = laid(taken('cliff_rock', s, z, d, 1.44, (0, 0), big=1.6), taken('cliff_rock', s, z, d, 1.25, (2.9, 1.7), big=2.3), 0.5 + 0.8 * N1(s, z, 9.1) + 0.5 * N2(s, z, 3.3))
    return laid(a, taken('cliff_rock_mossy', s, z, d, 1.6, (1, 2), big=2.1), 0.35 + 0.8 * N2(s, z, 14) + 0.5 * N3(s, z, 4.1))


def bare(greenness):
    """How much of the ground is bare rock, from how green the satellite has it: a line fitted where both are known (43 squares of 12 m, r -0.79; 27 others kept back, -0.63)."""
    return np.clip(1.20 - 1.67 * greenness, 0.02, 0.95)


@lru_cache(None)
def spread():
    """What `patches` comes to over 200 m of ground, in order: where to cut it for any share."""
    g = np.arange(-100, 100, 0.25); s, z = (a.astype(F) for a in np.meshgrid(g, g)); return np.sort(patches(s, z, 0.25)[2].ravel())[::64]


def patches(s, z, d):
    """The ground at a metre and more: slabs and hollows, as rock broken along its joints has them at any size. Light, height, how readily something grows, what lies open."""
    pick = N1(s, z, 21) + 0.5 * N2(s, z, 6.5); a = laid(taken('cliff_rock_mossy', s, z, d, 1.7, (0.3, 1.1), big=8), taken('cliff_rock_mossy', s, z, d, 1.45, (2.9, 3.7), True, big=9), 0.5 + pick)
    b = laid(taken('cliff_rock', s, z, d, 1.45, (0, 0), big=11), taken('cliff_rock', s, z, d, 1.7, (1.4, 2.3), True, big=9), 0.5 - pick); q = laid(b, a, smooth(-0.6, 0.6, N3(s, z, 17) + 0.5 * N4(s, z, 4.7))); q[1] *= 0.12
    q[2] += 0.45 * N2(s, z, 3.1) + 0.30 * N1(s, z, 8.3) + 0.14 * N4(s, z, 0.7) - 0.5 * q[1]; return q


def hummocks(s, z):
    """How heath lies: cushions a metre or three across, about 0, with a spread of 1."""
    return 1.25 * N2(s, z, 1.6) + 0.95 * N1(s, z, 4.4)


def ledges(s, z):
    """How far bare ledges break through it, along the slope: right of the road below its shrubs, left of it past the bend. 0 to 1."""
    band = N1(s, 0.3 * z, 2.6) + 0.5 * N2(s, z, 1.7); return smooth(-0.1, 0.3, band) * smooth(6, 8, s) * smooth(24, 17, s) + 0.75 * smooth(0.1, 0.5, band) * smooth(-7, -10, s) * smooth(6, -6, z)


def dressed(s, z, d, steep, hollow, seen, verge, skin=0.0):
    """Rock and heath `d` metres a sample: height over the bed in metres, colour, and how much grows there. `steep` in degrees, `hollow` above 0 where water
    gathers, `seen` the measured colour, `verge` above 0 where grass is kept short of the road and below 0 where stones were tipped, `skin` where pieces
    are laid over its bare rock, which makes room for them."""
    light, h, green, open_ = patches(s, z, d); rock_light, rock_h, _, rock_open = broken(s, z, d); share = bare(seen[..., 3]); lie = green - 0.35 * (smooth(26, 56, steep) - smooth(26, 56, spread_out(steep, 6 / d))) + 0.25 * np.clip(hollow, -1, 1)
    cut = np.interp(share, np.linspace(0, 1, len(spread())), spread()); green = smooth(-0.16, 0.16, lie - cut + 1.5 * np.maximum(verge, 0) - 1.6 * np.maximum(-verge, 0) + 0.35 * smooth(2, 3, s) * smooth(11, 8, s) + 0.28 * smooth(-1.5, -3.5, s) * smooth(-40, -25, s) - 1.6 * ledges(s, z))
    cushions = np.clip(hummocks(s, z), -2, 2) * (1 - np.minimum(np.abs(verge), 1)); tuft = 0.13 * cushions + 0.055 * N3(s, z, 0.42) + 0.035 * N4(s, z, 0.17) + 0.02 * N1(s, z, 0.071); stones = np.maximum(-verge, 0)
    up = 1.35 * (h * (1 - 0.65 * green) + rock_h * (1 - green) ** 2) * (1 - 0.85 * skin) * (1 - np.minimum(stones, 1)) - DEEP * skin * spread_out(1 - green, 0.5 / d) + green * (0.05 + tuft) + stones * (0.10 * np.abs(N3(s, z, 0.31)) + 0.05 * np.abs(N4(s, z, 0.12)))
    q = np.clip(2.35 + 1.25 * N1(s, z, 7.3) + 1.0 * N2(s, z, 2.2) + 0.55 * N3(s, z, 0.61) + 0.3 * N4(s, z, 0.16) + 1.2 * np.maximum(verge, 0) + 0.7 * smooth(2, 6, s) + 0.6 * smooth(5, -10, z) * (s < 0) + 1.3 * smooth(-35, -70, s) * N2(s, z, 24) + 0.35 * cushions + 1.6 * (seen[..., 3] - 0.56), 0, len(GROWS) - 1); grows = np.stack([np.interp(q, np.arange(len(GROWS)), GROWS[:, k]) for k in range(3)], -1)
    tone = N1(s, z, 5.1) + 0.7 * N2(s, z, 1.3); light, open_ = light ** 0.4 * (1 - green) * rock_light + light * green, rock_open * (1 - green) + open_ * green; rock = ROCK * np.exp(0.16 * tone)[..., None] * (1 + 0.07 * N3(s, z, 3.7)[..., None] * F((1, 0, 0.6))); crust = smooth(0.25, 1.0, N4(s, z, 1.9) + 0.6 * N2(s, z, 0.33))[..., None] * 0.55; rock = rock * (1 - crust) + LICHEN * crust; tipped = np.minimum(stones, 1)[..., None]; rock = rock * (1 - tipped) + 0.62 * GRAVEL * tipped
    # Between the pieces lie earth and grit, no picture of rock.
    grit = np.maximum(0.9 * np.broadcast_to(skin, light.shape), 0.85 * tipped[..., 0])[..., None]; rock = rock * (1 - grit) + (F((0.082, 0.068, 0.050)) * (1 - tipped) + 0.55 * GRAVEL * tipped) * np.exp(0.45 * N3(s, z, 0.09) + 0.40 * N1(s, z, 0.031) + 0.25 * N2(s, z, 0.45))[..., None] * grit; light = light * (1 - grit[..., 0]) + grit[..., 0]
    c = rock * (np.clip(light, 0.2, 3.0) ** 0.95)[..., None] * (1 - green[..., None]) + grows * (np.clip(light, 0.3, 2.2) ** 0.8 * np.exp(0.40 * N1(s, z, 0.05) + 0.34 * N3(s, z, 0.13) + 0.22 * N2(s, z, 0.9)) * (1 - 0.6 * smooth(-0.3, -1.1, cushions)))[..., None] * green[..., None]; c = c * (0.35 + 0.65 * open_)[..., None]
    wide = 9 / d; mean = np.stack([spread_out(c[..., k], wide) for k in range(3)], -1) if wide > 1 else c; off = np.clip(1.15 * seen[..., :3] / np.maximum(mean, 1e-3), 0.4, 2.5); level_ = off.mean(-1, keepdims=True); c = c * (level_ ** 0.6 * (off / level_) ** 0.2) ** (1 - np.minimum(np.abs(verge), 1))[..., None]
    # As the film has it, the side below the road is a little lighter than the other.
    return up.astype(F), np.clip(c * ((1.04 + 0.16 * smooth(-4, 4, s)) * (1 - 0.35 * smooth(-22, -50, s)))[..., None], 0.004, 0.8).astype(F), green


def measured(x, z, y):
    """What the ground there reflects, without snow and cloud, and how green it is."""
    e, s, _ = there(x, z, y); c1 = land('c1'); n = len(c1); at = [s / (8192 / n) + n / 2 - 0.5, e / (8192 / n) + n / 2 - 0.5]; return np.stack([map_coordinates(c1[..., k], at, order=1, mode='nearest') for k in range(4)], -1).astype(F)


NEAR = [(s, -72 + 40.96 * k, 40.96) for k in range(4) for s in (-40.96, 0)] + [(s, z, 81.92) for s, z in ((-122.88, -72), (-122.88, 9.92), (40.96, -72), (40.96, 9.92), (-81.92, -235.84), (0, -235.84), (-81.92, -153.92), (0, -153.92))]


def stood(s, z):
    """The ground at `s` metres walked from the road and `z`, and its up."""
    x = walked(across(), s, z); y = on(lies(), x, z, 1); b = gaussian_filter(heights(), 1.6); e = 0.3; gx, gz = (on(b, x + e, z) - on(b, x - e, z)) / 2 / e, (on(b, x, z + e) - on(b, x, z - e)) / 2 / e; n = np.stack([-gx, np.ones_like(gx), -gz], -1); return np.stack([x, y, z], -1), n / np.linalg.norm(n, axis=-1, keepdims=True)


def planted(k, d, shape, colour, green):
    """Real plants on one square by the road, thinner with every metre from it: place, size, turn (x, y, z, w) and kind: 0 olive turf, 1 rusty, 2 shoots of birch, tall behind the kerb and low in the heath, 3 heather, in patches."""
    s0, z0, size = NEAR[k]; r = np.random.default_rng(40 + k); g = np.arange(0.15, size, 0.31); s, z = (a.ravel() + r.uniform(-0.15, 0.15, a.size) for a in np.meshgrid(s0 + g, z0 + g)); off = np.abs(s) - half(z); few = int(size / 0.3); a = r.uniform(size=(2, few)); up = z0 + a[1] * size
    # Bushes stand all along below the rubble, and close behind the kerb past the bend, as the film has them: many shoots about one foot each.
    b = np.random.default_rng(7); foot = np.repeat(np.concatenate([b.uniform((3.7, 6), (8.2, 70), (90, 2)), b.uniform((1.6, -62), (6.0, 2), (26, 2))]), 34, 0); foot = foot + b.normal(0, 0.42, foot.shape) * [1, 1.2]; foot[:, 0] += half(foot[:, 1]); foot = foot[(foot >= [s0, z0]).all(1) & (foot < [s0 + size, z0 + size]).all(1)]
    s, z, kind = np.r_[s, half(up) + np.where(up < 8, 0.6 + 1.9 * a[0], 3.6 + 4 * a[0]), foot[:, 0]], np.r_[z, up, foot[:, 1]], np.r_[np.zeros(s.size), np.full(few, 2.0), np.full(len(foot), 4.0)]; small = np.zeros(s.size, bool)
    # Close to the road one looks between the tufts, so low ones stand there too.
    g = np.arange(0.1, size, 0.2); x, y = (q.ravel() + r.uniform(-0.09, 0.09, q.size) for q in np.meshgrid(s0 + g, z0 + g)); m = (np.abs(x) > half(y) + 0.3) & (np.abs(x) < half(y) + 5.5); s, z, kind, small = np.r_[s, x[m]], np.r_[z, y[m]], np.r_[kind, np.zeros(m.sum())], np.r_[small, np.ones(m.sum(), bool)]; at = [(z - z0) / d - 0.5, (s - s0) / d - 0.5]; seen = lambda m: map_coordinates(cv2.GaussianBlur(m, (0, 0), 0.12 / d), at, order=1, mode='nearest')
    # A thick fringe hangs over both edges of the road, behind the kerb on the valley's side.
    edge = int(size / 0.055); u = r.uniform(size=(3, edge)); v = z0 + u[0] * size; side = np.where(u[1] < 0.5, -1, 1); w = side * (half(v) + np.where(side < 0, 0.03 + 0.55 * u[2] ** 2, 0.44 + 1.3 * u[2] ** 2)); mine = (w > s0) & (w < s0 + size)
    fringe = np.r_[np.zeros(s.size, bool), np.ones(mine.sum(), bool)]; s, z, kind = np.r_[s, w[mine]], np.r_[z, v[mine]], np.r_[kind, np.zeros(mine.sum())]; small = np.r_[small, np.zeros(mine.sum(), bool)]; at = [(z - z0) / d - 0.5, (s - s0) / d - 0.5]
    p, n = stood(s, z); p = p + n * seen(shape)[:, None]; alive = seen(green); red = seen(colour[..., 0]) / seen(colour[..., 1]); lot = r.uniform(size=s.size); cushion = hummocks(s.astype(F), z.astype(F)); between = (cushion < -0.5 - 0.6 * lot) & (kind < 2) & ~fringe & (np.abs(s) > 9 + 3 * lot);  # one looks into those by the road
    kind = np.where((kind == 0) & (red > 1.30), 1.0, kind); kind = np.where((kind < 2) & ~fringe & (np.abs(s) < 20) & (r.uniform(size=s.size) < (0.12 + 0.08 * (z < 0)) * smooth(-0.1, 0.8, N2(s, z, 3.1))), 3.0, kind)
    # Heath is a mosaic: without the dark of the heather between it grass is one even carpet.
    kind = np.where((kind < 2) & ~fringe & (N1(s, z, 2.1) + 0.7 * N4(s, z, 0.75) > 0.45), 5.0, kind)
    keep = np.where(kind == 4, (n[:, 1] > 0.3) & (N3(s, z, 3.4) > -0.4), np.where(kind == 2, (s > 0) & (n[:, 1] > 0.45) & (lot < np.where(z < 8, 0.2, 0.45) * smooth(-0.3, 0.5, N2(0.3 * s, z, 5.5))), (alive > np.where(fringe, 0.3, np.where(small, 0.22, 0.5))) & (n[:, 1] > np.where(s > 0, 0.36, 0.5)) & (lot < np.where(s > 0, smooth(60, 16, s), smooth(42, 6, -s))) & (fringe | (np.abs(s) > half(z) + 0.25)))) & (z > -120) & ~between; cushion = cushion[keep]; tall = np.clip(1 + 0.45 * N2(s, z, 2.6), 0.5, 1.5)[keep]; p, n, kind, fringe, small = p[keep], n[keep], kind[keep], fringe[keep], small[keep]
    # Turned at random about its own up, and that laid along the slope; a shoot stands straighter than its slope.
    n = np.where((kind[:, None] >= 2) & (kind[:, None] < 5), n * 0.25 + F((0, 1, 0)) * 0.75, n); n /= np.linalg.norm(n, axis=1, keepdims=True); h = r.uniform(0, np.pi, len(p)); lay = np.stack([n[:, 2], 0 * h, -n[:, 0], 1 + n[:, 1]], -1); lay /= np.linalg.norm(lay, axis=1, keepdims=True); a, b, c, w = lay.T; q = np.stack([a * np.cos(h) - c * np.sin(h), w * np.sin(h), c * np.cos(h) + a * np.sin(h), w * np.cos(h)], -1)
    return np.concatenate([p - [0, 0.03, 0], np.where(kind == 4, r.uniform(0.45, 1.0, len(p)) * tall, np.where(kind == 2, r.uniform(0.5, 1.15, len(p)), np.where(kind == 3, r.uniform(0.18, 0.45, len(p)), r.uniform(0.6, 1.05, len(p)) * (1 + 0.2 * np.clip(cushion, -1, 1.5)) * (1 + 0.25 * fringe) * (1 - 0.45 * small))))[:, None], q, np.where(kind == 5, 3, np.minimum(kind, 2))[:, None]], 1).astype('<f4')


DEEP = 0.35  # how far the bare ground gives way under a skin of rock, metres


def skinned(s, z):
    """Where near rock is a shape of its own and not only a picture."""
    return smooth(-108, -100, z) * smooth(84, 76, z) * smooth(-80, -74, s) * smooth(54, 48, s) * (1 - smooth(1, 3, s) * smooth(10, 8, s))


def ground(s0, z0, size, n):
    """A square of the ground beside the road by `n` samples a side: s, z, height over its bed, colour, how much grows there."""
    d = size / n; few = 512; c = (np.arange(few) + 0.5) * size / few; s, z = np.meshgrid(s0 + c, z0 + c); x = walked(across(), s, z); y = on(lies(), x, z)
    b = gaussian_filter(heights(), 1.6) + raised(); gz, gx = np.gradient(b, D); up = M[1]; nx, ny, nz = -on(gx, x, z), 1, -on(gz, x, z); steep = np.degrees(np.arccos(np.clip((nx * up[0] + ny * up[1] + nz * up[2]) / np.sqrt(nx * nx + 1 + nz * nz), -1, 1)))
    hollow = on(gaussian_filter(heights(), 8) + raised() - b, x, z) / 0.5; seen = measured(x, z, y); large = lambda a: cv2.resize(a.astype(F), (n, n), interpolation=cv2.INTER_CUBIC)
    # From above the road's cut takes no room; the film has it bare there.
    seen[..., 3] -= 0.12 * smooth(-60, -40, s) * smooth(-10, 5, z) * (s < 0)
    seen[..., 3] -= 0.34 * smooth(-15, -20, z) * smooth(-56, -48, z) * smooth(-30, -22, s) * (s < 0)
    c = (np.arange(n) + 0.5) * d; ss, zz = (a.astype(F) for a in np.meshgrid(s0 + c, z0 + c)); off = np.abs(ss) - half(zz).astype(F); rag = 0.35 * N4(ss, zz, 1.3) + 0.2 * N3(ss, zz, 0.4)
    tip = smooth(-6, 6, zz) * smooth(62, 46, zz); verge = np.where(ss < 0, 1.2 * smooth(1.7, 0.9, off + rag), -1.1 * tip * smooth(3.8, 2.6, off + 1.6 * rag) + 0.9 * (1 - tip) * smooth(2.4, 1.2, off + rag)); h, colour, green = dressed(ss, zz, d, large(steep), large(hollow), np.stack([large(seen[..., i]) for i in range(4)], -1), verge, skinned(ss, zz)); return steep, bare(seen[..., 3]).mean(), seen, off, verge, h, colour, green


def near_tile(k):
    """One square of the ground beside the road, a centimetre a sample of colour, and four further off."""
    s0, z0, size = NEAR[k]; n = 4096 if size < 50 else 2048; d = size / n; steep, bare_, seen, off, _, h, colour, green = ground(s0, z0, size, n)
    h = h * smooth(0.05, 1.3, off); fine = lambda a, b, d: np.linspace(a, b, int(round((b - a) / d)) + 1)
    if size < 50: a, r = (fine(s0, -14, 0.10)[:-1], fine(-14, 0, 0.05)) if s0 < 0 else (fine(0, 10, 0.06)[:-1], fine(10, size, 0.12)); cols, rows = np.r_[a, r], fine(z0, z0 + size, 0.06)
    else: cols = rows = None; cols, rows = fine(s0, s0 + size, 0.16), fine(z0, z0 + size, 0.16)
    # The mesh carries what its cells can; the picture of slopes the rest.
    cell = np.clip(0.06 / d if size < 50 else 0.16 / d, 1, None); shape = gaussian_filter(h, 0.55 * cell); sm, zm = np.meshgrid(cols, rows); px = lambda a: map_coordinates(a, [(zm - z0) / d - 0.5, (sm - s0) / d - 0.5], order=1, mode='nearest')
    base, nn = stood(sm, zm)
    # The road's own mesh draws its edge: the ground, which was measured every half metre, stays under it there.
    base = base + nn * px(shape)[..., None]; off = np.abs(base[..., 0] - mid(zm)) - half(zm); base[..., 1] = np.where(off < 1.0, np.minimum(base[..., 1], level(zm) - 0.03 + 1.6 * np.maximum(off - 0.10, 0)), base[..., 1])
    v, nn, t, uv = sheet(base, np.stack([(sm - s0) / size, (zm - z0) / size], -1), flip=True); on_road = (np.abs(v[t][:, :, 0].mean(1) - mid(v[t][:, :, 2].mean(1))) < half(v[t][:, :, 2].mean(1)) - 0.5) if s0 in (-40.96, 0, -81.92) else np.zeros(len(t), bool)
    print('near', k, 'steep %.0f' % np.median(steep), 'bare %.2f, asked %.2f' % (1 - green.mean(), bare_), 'colour', np.round(colour.mean((0, 1)), 3), 'measured', np.round(np.median(seen, (0, 1)), 3), flush=True)
    return v, nn, uv, t[~on_road], maps(h, d, shape, np.zeros_like(h), colour), planted(k, d, shape, colour, green) if size < 50 else np.zeros((0, 9), '<f4')


def near():
    # The pictures are read once, for all: OpenCV's own threads must not have run before the work is split.
    cv2.setNumThreads(1); spread(); lies(); few = np.zeros((2, 2), F)
    for d in (0.01, 0.02, 0.04): patches(few, few, d), broken(few, few, d)
    with ProcessPoolExecutor(5) as pool: tiles = list(pool.map(near_tile, range(len(NEAR))))
    glb.write(f'{OUT}/fly_near.glb', [q[:5] for q in tiles]); print('fly_near', sum(len(q[3]) for q in tiles), 'triangles')
    plants = np.concatenate([q[5] for q in tiles]); plants.tofile(f'{OUT}/heath.bin'); print(len(plants), 'plants', np.bincount(plants[:, 8].astype(int)))


# Pieces of that rock to bend over a slope: how large each is laid, how often it lies above the road and below it, the degrees that bring its layers along the road, and how much of its relief is kept.
FACES = ((1.0, 4, 2, 0, 0.8), (1.5, 1, 1, 0, 0.8), (1.25, 3, 2, 20, 0.8))


def steeps(gap, r):
    """Middles and normals of the faces that hide the hill's own cliffs: about one in `gap` metres where the ground is steeper than 1 in 1, away from the road and seen from it."""
    b = gaussian_filter(heights(), 3 / D); gz, gx = np.gradient(b, D); z, x = np.meshgrid(np.arange(-760, 230, 3.0), np.arange(-610, 380, 3.0), indexing='ij'); p = np.stack([x, on(b, x, z), z], -1); n = np.stack([-on(gx, x, z), np.ones_like(x), -on(gz, x, z)], -1)
    steep = (np.hypot(n[..., 0], n[..., 2]) > 1.0) & ~beside(x, z, -6); p, n = p[steep], n[steep]; n /= np.linalg.norm(n, axis=1, keepdims=True); seen = np.zeros(len(p), bool)
    for e in EYES: q = np.array(e) - p; seen |= ((n * q).sum(1) > 0) & ~np.any([p[:, 1] + q[:, 1] * t + 2 < on(b, p[:, 0] + q[:, 0] * t, p[:, 2] + q[:, 2] * t) for t in np.geomspace(0.03, 0.97, 40)], axis=0)
    p, n = p[seen], n[seen]; kept = []
    for i in r.permutation(len(p)):
        if not kept or np.linalg.norm(p[kept] - p[i], axis=1).min() > gap: kept.append(i)
    print('cliffs of the hill', len(p), 'places,', len(kept), 'faces', flush=True); return p[kept], n[kept]


def grown_over(h):
    """Where turf that lies on the blocks hides them: up to the edge of a real step, and across a joint whose two sides are nearly level, or its rims would stand out of the turf like the walls of a ruin."""
    return (h.wall > 0.16) | (h.own - h.other < 0.45)


def hewn_square(at):
    """Six metres of the blocks left of the road, `at` in the plan, as a mesh: every 5 cm, further from the road every 10."""
    h, d = hewn(), HEWN[4]; n = 120; i, j = at; far = 2 if HEWN[0] + (j + 1) * n * d < -14 else 1; cut = tuple(np.s_[max(k * n - far, 0):(k + 1) * n + far:far] for k in (i, j)); step = np.clip(h.own - h.other, 0, 1)[cut]; turf = TURF[cut] * (grown_over(h)[cut] + step / 0.30 * ((h.wall[cut] < 0.4) & (step < 0.45)))
    if (h.verge | ~h.broke[h.one] & (TURF > 0.25))[cut].all(): return None
    return h.solid(cut, lambda p: 0.17 * rock.facets(p, (2.6, 1.5, 2.0), 1) + 0.095 * rock.facets(p, (0.95, 0.55, 0.75), 2) + (0.038 * rock.facets(p, (0.34, 0.21, 0.28), 3) if far == 1 else 0), turf)


def hewn_rock(solid, s0, z0, size, rocks):
    """The blocks left of the road in their stone; `solid` is the picture of where it is bare, by metres walked from the road."""
    global TURF
    h, (x0, x1, z0_, _, d) = hewn(), HEWN; walk = np.arange(S0, S1, DS); x = x0 + d * np.arange(h.one.shape[1]); z = z0_ + d * np.arange(h.one.shape[0]); s = np.stack([np.interp(x, walked(across(), walk, q), walk) for q in z[::5]]); bare_ = map_coordinates(solid, np.broadcast_arrays((z[::5, None] - z0) / size - 0.5, (s - s0) / size - 0.5), order=1, mode='nearest')
    TURF = 0.30 * (1 - cv2.resize(bare_.astype(F), (len(x), 5 * len(s)), interpolation=cv2.INTER_LINEAR)[:len(z)]); squares = [(i, j) for i in range(len(z) // 120) for j in range(len(x) // 120)]
    with ProcessPoolExecutor(10) as pool: got = [q for q in pool.map(hewn_square, squares, chunksize=8) if q is not None and len(q[2])]
    p, n, t = rock.welded(got)
    # What lies under turf or on the verge is not seen.
    c = p[t].mean(1); up = n[t].mean(1)[:, 1] > 0.75; i, j = ((c[:, 2] - z0_) / d).astype(int).clip(0, len(z) - 1), ((c[:, 0] - x0) / d).astype(int).clip(0, len(x) - 1); t = t[~(up & ((TURF[i, j] > 0.2) & grown_over(h)[i, j] & ((h.wall[i, j] > 0.5) | (np.abs(h.own - h.other)[i, j] < 0.3)) | h.verge[i, j]))]
    r = np.random.default_rng(5); one = np.arange(len(h.broke)); many = np.bincount(h.one.ravel()); wet = N3(np.bincount(h.one.ravel(), np.repeat(x[None], len(z), 0).ravel()) / many, np.bincount(h.one.ravel(), np.repeat(z, len(x))) / many, 11.0) + r.normal(0, 0.5, len(one)); wet = np.argsort(np.argsort(wet)) / len(one)
    return rock.clad(p, n, t, h.block, rocks, np.where(wet < 0.30, 2, np.where(wet > 0.72, 1, 0)), STRIKE, 0.35)


def crags():
    """The bare rock beside the road: left of it blocks, elsewhere pieces of rock bent over the ground, each let into it until as much of it shows as the ground there is bare, so that turf fills its hollows."""
    n, size, s0, z0 = 2048, 163.84, -81.92, -235.84; d = size / n; both = [ground(s0, z, size, n) for z in (z0, z0 + size)]; off, verge, h, _, green = (np.concatenate(a) for a in list(zip(*both))[3:])
    solid = spread_out(1 - green, 0.6 / d) * (1 - np.clip(np.abs(verge) * 1.5, 0, 1)); top = h * smooth(0.05, 1.3, off); look = lambda a, s, z: map_coordinates(a, [(z - z0) / d - 0.5, (s - s0) / d - 0.5], order=1, mode='nearest')
    rocks = [rock.Recipe(f'{MADE}/{name}') for name in ROCKS]; few = [[rock.Face(rocks[0], big, cell=cell, seed=seed) for cell in (0.06, 0.11, 0.2)] for seed, (big, *_) in enumerate(FACES)]; r = np.random.default_rng(12); laid_ = []; which = lambda k: int(r.choice(len(FACES), p=np.array([f[k] for f in FACES]) / sum(f[k] for f in FACES)))
    # Further from the road larger ones, as the slabs of that hill are.
    for z in np.arange(-108, 84, 6.0):
        for s in np.r_[-np.arange(44, 80, 6.0), np.arange(12, 54, 6.5)]: laid_.append((which(1 if s < 0 else 2), s + r.uniform(-1.8, 1.8), z + r.uniform(-1.8, 1.8), np.radians(r.normal(0, 9)), r.uniform(0.85, 1.2) * (1 + 0.6 * smooth(20, 45, abs(s)))))
    parts = [[] for _ in ROCKS]
    # What stands together weathers alike: which dye a piece has goes slowly over the hill.
    at = np.array([a[1:3] for a in laid_], F); lot = N3(at[:, 0], at[:, 1], 17.0) + r.normal(0, 0.3, len(at)); lot = (np.argsort(np.argsort(lot)) + 0.5) / len(lot)
    for (k, sm, zm, roll, g), u in zip(laid_, lot):
        wet = 0.12 + 0.62 * float(smooth(-6, -26, zm)); tone = 2 if u < wet else int(u > 1 - 0.35 * (1 - wet))
        f = few[k][2 if abs(sm) > 32 else int(abs(sm) > 15 or zm < -75)]; turn, deep = FACES[k][3:]; roll = roll + np.radians(turn); c, i = np.cos(roll), np.sin(roll); s, z = sm - g * (i * f.u + c * f.v), zm - g * (c * f.u - i * f.v); bare_ = look(solid, s, z)
        if bare_.max() < 0.2: continue
        out = g * deep * (f.w - f.share(np.minimum(bare_, 0.62))) + 0.10 - 0.35 * smooth(0.25, 0.0, bare_) - 0.55 * smooth(1.1, 0.2, f.rim * g); shown = (out > look(top, s, z) - 0.15) & (bare_ > 0.02); t = f.t[shown[f.t].any(1) & (f.rim[f.t] * g > 0.2).all(1)]
        if len(t) < 200: continue
        p, up = stood(s, z); p = p + up * out[:, None]; nn = rock.normals(p, t, f.same); used, t = np.unique(t, return_inverse=True); parts[tone].append((p[used], nn[used], f.uv[used], t.reshape(-1, 3)))
    # The hill's own cliffs, with pieces twice and three times as large, bent over them.
    b = gaussian_filter(heights(), 2.5 / D)
    for p, n in zip(*steeps(9.0, r)):
        k = which(1); f = few[k][2]; g = r.uniform(2.2, 3.4); roll = r.normal(0, 0.2); c, i = np.cos(roll), np.sin(roll); a = np.cross((0, 1, 0), n); a /= np.linalg.norm(a); p = p + g * (np.outer(c * f.u - i * f.v, a) + np.outer(i * f.u + c * f.v, np.cross(n, a)))
        for _ in range(3): p = p + np.outer(np.clip((on(b, p[:, 0], p[:, 2]) - p[:, 1]) * n[1], -4, 4), n)
        out = g * FACES[k][4] * (f.w - f.share(0.85)) - 1.2 * smooth(2.2, 0.4, f.rim * g); t = f.t[(out > -0.4)[f.t].any(1) & (f.rim[f.t] * g > 0.4).all(1)]
        if len(t) < 200: continue
        p = p + np.outer(out, n); nn = rock.normals(p, t, f.same); used, t = np.unique(t, return_inverse=True); parts[int(r.choice(3, p=(0.5, 0.3, 0.2)))].append((p[used], nn[used], f.uv[used], t.reshape(-1, 3)))
    made = hewn_rock(solid, s0, z0, d, rocks); print('blocks', [len(q[3]) for q in made], 'triangles', flush=True)
    for q, recipe in zip(parts, rocks): at = np.cumsum([0] + [len(a[0]) for a in q[:-1]]); made.append((*(np.concatenate([a[i] for a in q]) for i in range(3)), np.concatenate([a[3] + o for a, o in zip(q, at)]), recipe.material)); print(recipe.material['name'], len(q), 'laid', len(made[-1][3]), 'triangles', flush=True)
    glb.write(f'{OUT}/fly_crags.glb', made)


def beside(x, z, e=0.0):
    """Whether `near` lies there, `e` metres and more within its rim."""
    s = np.where(x > mid(z), 1, -1); a = across(); edge = lambda q: walked(a, np.full(np.shape(z), q), z)
    return ((z > -72 + e) & (z < 91.84 - e) & (x > edge(-122.88) + e) & (x < edge(122.88) - e)) | ((z > -235.84 + e) & (z <= -72 + e) & (x > edge(-81.92) + e) & (x < edge(81.92) - e))


def hill():
    """The mountainside about it, a kilometre square."""
    n, x0, z0 = 4096, -630.0, -780.0; size = 1024.0; d = size / n; few = 1024; c = (np.arange(few) + 0.5) * size / few; x, z = np.meshgrid(x0 + c, z0 + c); b = gaussian_filter(heights(), 1.6); gz, gx = np.gradient(b, D); up = M[1]; nx, nz = -on(gx, x, z), -on(gz, x, z)
    steep = np.degrees(np.arccos(np.clip((nx * up[0] + up[1] + nz * up[2]) / np.sqrt(nx * nx + 1 + nz * nz), -1, 1))); hollow = on(gaussian_filter(heights(), 8) - b, x, z) / 0.5; seen = measured(x, z, on(heights(), x, z)); large = lambda a: cv2.resize(a.astype(F), (n, n), interpolation=cv2.INTER_CUBIC)
    c = (np.arange(n) + 0.5) * d; xx, zz = (a.astype(F) for a in np.meshgrid(x0 + c, z0 + c)); h, colour, _ = dressed(xx, zz, d, large(steep), large(hollow), np.stack([large(seen[..., i]) for i in range(4)], -1), np.zeros_like(xx)); colour = lined(colour, x0, z0, d)
    # From above a cliff has no room for a picture: there it keeps one tone, and `crags` hangs pieces of rock on it.
    cliff = smooth(44, 52, large(steep)); colour = colour * (1 - cliff[..., None]) + F((0.088, 0.082, 0.076)) * pale(large(there(x, z, on(heights(), x, z))[2]))[..., None] * cliff[..., None]; h = h * (1 - cliff)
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
                fall = np.clip(-np.gradient(gaussian_filter1d(h, 2), 2.0), 0, 3); big = 2.4 if kind == 'river' else 1.2; long = smooth(300, 900, a[-1])  # what comes a long way carries more, and fans out where it falls
                for i in range(len(t) - 1): w = float(smooth(0.25, 1.1, fall[i]) * (0.35 + 0.65 * (np.sin(0.21 * t[i]) + np.sin(0.077 * t[i] + 1) > -0.4))); cv2.polylines(fine, [at[i:i + 2]], False, tuple(float(q) for q in F((0.05, 0.055, 0.05)) * (1 - w) + 0.45 * w), max(1, round(big * (1 + 5 * w * long) / d)), cv2.LINE_AA, 4)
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


def crowned(e, s, wide):
    """Woods from above, a tree every `wide` metres: how high each place stands on its tree, 0 between them to 1, and that tree's own lot."""
    near, lot = np.full(e.shape, 9.0, F), np.zeros(e.shape, F); i, j = np.floor(e / wide), np.floor(s / wide); toss = lambda a, b, k: (lambda q: q - np.floor(q))(np.sin(a * 127.1 + b * 311.7 + k * 74.7).astype(np.float64) * 43758.5).astype(F)
    for a in (-1, 0, 1):
        for b in (-1, 0, 1): u, v = i + a, j + b; r = np.hypot(e / wide - u - 0.15 - 0.7 * toss(u, v, 0), s / wide - v - 0.15 - 0.7 * toss(u, v, 1)) / (0.55 + 0.35 * toss(u, v, 2)); m = r < near; near[m] = r[m]; lot[m] = toss(u, v, 3)[m]
    return np.sqrt(np.clip(1 - near ** 2, 0, 1)), lot


def picture(n, d, name, detail):
    """The colour of a square of the survey from above, `n` samples `d` metres apart, with what is finer than was measured taken from the recipes."""
    c = (np.arange(n) - n / 2 + 0.5) * d; e, s = (a.astype(F) for a in np.meshgrid(c, c)); c1 = land(name); k = len(c1); of = dict(c1=8192, c2=65536)[name] / k; at = [(s / of + k / 2 - 0.5).astype(F), (e / of + k / 2 - 0.5).astype(F)]; m = np.stack([cv2.remap(c1[..., i], at[1], at[0], cv2.INTER_CUBIC, borderMode=cv2.BORDER_REPLICATE) for i in range(4)], -1)
    h = high(e, s); gy, gx = np.gradient(gaussian_filter(h, max(1, 2 / d)), d); steep = np.hypot(gx, gy)
    # Snow that lay there when it was seen from above had gone by the day of the film.
    white = smooth(0.24, 0.40, m[..., :3].mean(-1))[..., None]; m[..., :3] = m[..., :3] * (1 - white) + white * F((0.215, 0.205, 0.195))
    # Bare rock shades itself in cracks no satellite tells apart, as measured in four places of the film: steep and low rock, that is, not what lies dry and open on the tops. No wood grows up there either.
    wood = smooth(0.62, 0.74, m[..., 3]) * smooth(1.2, 0.8, steep) * smooth(820, 640, h); lit = (0.32 + 0.60 * smooth(800, 1000, h) * smooth(1.1, 0.7, steep)) * pale(h); colour = np.maximum(m[..., :3], 0.006) * (lit + (1.2 - lit) * smooth(0.42, 0.72, m[..., 3]))[..., None]
    # The satellite saw it in summer; what grows above the woods has turned since.
    turned = (smooth(420, 600, h) * smooth(0.28, 0.46, m[..., 3]) * (1 - wood))[..., None]; rust = smooth(0.1, 1.2, N1(e, s, 60) + 0.6 * N2(e, s, 19))[..., None]; colour = colour * (1 - turned) + colour.mean(-1, keepdims=True) * 0.66 * (F((1.10, 1.0, 0.52)) * (1 - rust) + F((1.24, 0.94, 0.52)) * rust) * turned
    colour = colour * (1 - wood[..., None] * F((-0.06, 0.04, 0.42)))
    if detail:
        # The rock is laid larger than life, for blocks of a hand's width would be lost in a sample of it.
        light, up, _, open_ = laid(taken('cliff_rock', s, e, d, 0.3, (0, 0), big=70.0), taken('cliff_rock_mossy', s, e, d, 1.1, (1.9, 0.9), big=90.0), smooth(0.5, 1.1, steep)); wall = smooth(0.9, 1.6, steep); down = lumps(n, 6, (int(n * d / 22), 1), (int(n * d / 9), 0.8), (int(n * d / 5), 0.5))
        tree, lot = crowned(e, s, 6.5); light = np.clip(light, 0.25, 3.0) ** (0.8 + 0.6 * smooth(0.5, 1.1, steep)) * (0.45 + 0.55 * open_); light /= light.mean(); canopy = (0.12 + 1.15 * tree ** 1.5) * np.exp(0.8 * (lot - 0.5)); canopy /= canopy.mean()
        colour = colour * (light * np.exp(0.45 * wall * down) * (1 - wood) + canopy * wood)[..., None]; h = h + 0.12 * up * (1 - wood) + 3.0 * tree * wood
    return e, s, h, colour.astype(F)


TOP, WALL = 1850.0, 0.9  # where the pictures of the cliffs begin, metres above the sea, and metres a sample of them


def pale(h, much=1.1):
    """How much lighter bare rock is `h` metres up: above the last heath lichen has greyed it, where the film has a peak and a dome's top twice as light as the walls below."""
    return 1 + much * smooth(950, 1300, h)


def wall(axis, reach, d):
    """The survey's steep faces that look east or west (`axis` 0) or north or south (1), drawn from the side, since from above a cliff has no room for its picture:
    colour, and height over the face in metres, `d` a sample, along from `-2048 * d` and down from `TOP`."""
    a, y = (q.astype(F) for q in np.meshgrid((np.arange(4096) - 2047.5) * d, TOP - (np.arange(2048) + 0.5) * d))
    # shortcut: one colour for all such faces, the measured brightness in the rock's own hue; hang the measured colour itself on them when a cliff of two colours is wanted
    g = 8.0; c = np.arange(-reach, reach, g); e, s = np.meshgrid(c, c); gs, ge = np.gradient(gaussian_filter(high(e, s), 1), g); m = (np.hypot(ge, gs) > 1.2) & ((np.abs(ge) > np.abs(gs)) == (axis == 0)); c1 = land('c1'); k = len(c1)
    seen = np.mean([np.median(map_coordinates(c1[..., i], [s[m] / (8192 / k) + k / 2 - 0.5, e[m] / (8192 / k) + k / 2 - 0.5], order=1)) for i in range(3)]); pick = N1(a, y, 310) + 0.6 * N2(a, y, 120)
    # The pictures repeat, so they are looked up through a slow warp, and one turned upside down is laid through the other in patches of every size.
    warp = 9 * N1(a, y, 47) + 4 * N2(a, y, 17); t = 0.6 * y + 7 * N3(a, y, 53); light, up, _, open_ = laid(taken('cliff_rock', a + warp, t, d, 1.57, (1, 2), big=30.0), taken('cliff_rock_dark', 0.8 * t - warp, a, d, 0.35, (0.7, 3.1), big=47.0), 0.6 * N2(a, y, 41) + 0.5 * N4(a, y, 13)); light = light / np.maximum(gaussian_filter(light, 40), 1e-3)
    # Buttresses with gullies between them, cut the finer the smaller, and ledges across; what lies deep in them gets little of the sky.
    b = a + 11 * N3(a, y, 90) + 4 * N4(a, y, 31) + 1.6 * N1(a, y, 9); rise = lambda N, m, k: np.clip(np.abs(N(b + 7.7 * m, k * y, m)), 0, 1.6) ** 0.8; form = 34 * rise(N1, 88, 0.45) + 9 * rise(N2, 37, 0.7) + 3.0 * N2(0.35 * a, y + 0.12 * a, 23)
    # Between them it broke along its joints, each piece flat and cut off its own way; gullies alone look like a curtain.
    crack = np.zeros_like(a)
    for seed, (wide, tall, deep, open_at) in enumerate(((58, 74, 11.0, 2.2), (21, 26, 5.0, 1.3), (8.5, 9.5, 2.2, 0.9))):
        near, key = rock.joints(b + 0.22 * y + 0.03 * wide * N2(a, y, 0.4 * wide), y - 0.16 * a + 0.03 * tall * N3(a, y, 0.4 * tall), (wide, tall), 60 + seed, lean=0.6); one = np.unique(key, return_inverse=True)[1].reshape(a.shape); many = np.bincount(one.ravel()); du, dv = (q - (np.bincount(one.ravel(), q.ravel()) / many)[one] for q in (a, y))
        form = form + deep * (rock.lot(key, 21) - 0.5 + 0.9 * (rock.lot(key, 22) - 0.5) * du / wide + 0.9 * (rock.lot(key, 23) - 0.35) * dv / tall).astype(F); crack = np.maximum(crack, (smooth(open_at, 0.0, near) * (rock.lot(key, 24) < 0.6)).astype(F))
    up = 0.12 * up + form - 0.8 * crack
    # What faces the sky keeps earth, and lower down that is green.
    ledge = gaussian_filter(smooth(-0.1, -0.9, np.gradient(gaussian_filter(form, 1.0), d, axis=0)), 0.8) * smooth(-0.4, 0.8, N1(a, y, 70) + 0.6 * N3(a, y, 12) + 1.2 * smooth(950, 550, y) - 0.3)
    low = np.clip((form - gaussian_filter(form, 34)) / 9, -1.8, 0.9)
    return np.clip(ROCK * 1.12 * seen / ROCK.mean() * F((0.97, 1.0, 1.0)) * (np.clip(light, 0.2, 2.5) ** 0.9 * (0.40 + 0.70 * open_) * np.exp(0.25 * N4(a, y, 60) + 0.80 * low - 0.55 * crack) * pale(y, 0.3))[..., None] * (1 - 0.75 * ledge[..., None]) + 0.75 * ledge[..., None] * F((0.052, 0.060, 0.026)), 0.004, 0.8).astype(F), up.astype(F)


def shy(n, steep):
    """Normals `n` (x, y, z) of far ground, those of steep faces turned from the sun where it only grazes them: what stands out of such a face shades the rest, which neither the survey nor a relief of its picture can."""
    a, u = np.radians(SUN); sun = np.array([np.sin(a) * np.cos(u), np.sin(u), -np.cos(a) * np.cos(u)]); lit = n @ sun; want = np.interp(lit, (-0.3, 0.10, 0.45), (-0.3, -0.3, 0.45)); w = smooth(0.7, 1.1, steep) * (lit < 0.45) * (lit > -0.3)
    out = n + ((want - lit) * w)[..., None] * sun; return (out / np.linalg.norm(out, axis=-1, keepdims=True)).astype(np.float32)


def far():
    """The valley, 3.6 km of it at 2.4 m, then 8 km."""
    eyes = np.array([there(np.array(x), np.array(z), np.array(y)) for x, y, z in EYES])[:, [0, 2, 1]]; parts, cliffs = [], []
    for n, d, step, half in ((4096, 0.9, 2.4, 1830), (4096, 2.0, 8.0, 4080)):
        e, s, h, colour = picture(n, d, 'c1', d < 1.5); colour = lined(colour, -n * d / 2, -n * d / 2, d, lambda e, y, s: np.stack([e, y, s], -1)); g = np.arange(-half, half + 0.1, step); em, sm = np.meshgrid(g, g); hm = high(em, sm)
        look = seen_from(eyes, np.stack([em, hm, sm], -1)[::2, ::2], step * 2); look = cv2.dilate(look.astype(np.uint8), np.ones((5, 5))); look = cv2.resize(look, em.shape[::-1], interpolation=cv2.INTER_NEAREST) > 0
        inner = (np.maximum(np.abs(em), np.abs(sm)) < 1800) if d > 1.5 else np.zeros(em.shape, bool); q = ours(em, hm, sm); mine = (q[..., 0] > -626) & (q[..., 0] < 390) & (q[..., 2] > -776) & (q[..., 2] < 240); q = q - 0.5 * inner[..., None] * M[1]
        v, nn, t, uv = sheet(q, np.stack([(em / d + n / 2) / n, (sm / d + n / 2) / n], -1), flip=True); keep = (look & ~mine & ~inner).reshape(-1); t = t[keep[t].any(1)]; print('far', d, 'seen %.2f' % look.mean(), len(t), 'triangles', flush=True)
        def add(t, uv, pictures): used, index = np.unique(t, return_inverse=True); at = used % len(v); parts.append((v[at], nn[at], uv[used], index.reshape(-1, 3), pictures))
        gs, ge = np.gradient(gaussian_filter(hm, 1.5), step); nn = shy(nn, np.hypot(ge, gs).reshape(-1)); lean, east = np.hypot(ge, gs).reshape(-1)[t].mean(1) > 1.2, (np.abs(ge) > np.abs(gs)).reshape(-1)[t].mean(1) > 0.5
        # Both kinds share a square picture, the one above the other; past its end it goes on from its start.
        for k, along in enumerate((sm, em)): some = t[lean & (east == (k == 0))]; used, index = np.unique(some, return_inverse=True); side = np.stack([along / WALL / 4096 + 0.5, (TOP - hm) / WALL / 4096 + 0.5 * k], -1).reshape(-1, 2); cliffs.append((v[used], nn[used], side[used], index.reshape(-1, 3)))
        t = t[~lean]
        add(t, uv, maps(h, d, gaussian_filter(h, 1.0), np.zeros_like(h), np.clip(colour, 0.004, 0.8)))
    c, up = (np.concatenate(a) for a in zip(wall(0, 1830, WALL), wall(1, 1830, WALL))); print('  faces', [len(q[3]) for q in cliffs], 'colour', np.round(np.median(c, (0, 1)), 3), flush=True)
    at = np.cumsum([0] + [len(q[0]) for q in cliffs[:-1]]); parts.append((*(np.concatenate([q[i] for q in cliffs]) for i in range(3)), np.concatenate([q[3] + o for q, o in zip(cliffs, at)]), maps(up, WALL, np.zeros_like(up), np.zeros_like(up), c)))
    glb.write(f'{OUT}/fly_far.glb', parts)


def beyond():
    """The mountains round it, 65 km."""
    n, d = 4096, 16.0; e, s, h, colour = picture(n, d, 'c2', False); w = np.linspace(-1, 1, 1000); g = np.sign(w) * 32600 * (0.12 * np.abs(w) + 0.88 * np.abs(w) ** 2.2); em, sm = np.meshgrid(g, g); hm = high(em, sm); fall = (em ** 2 + sm ** 2) / 1.48e7; q = ours(em, hm - fall, sm)
    v, nn, t, uv = sheet(q, np.stack([(em / d + n / 2) / n, (sm / d + n / 2) / n], -1), flip=True); ge, gs = np.gradient(hm, g, axis=1), np.gradient(hm, g, axis=0); nn = shy(nn, 1.4 * np.hypot(ge, gs).reshape(-1)); m = np.maximum(np.abs(em), np.abs(sm)).reshape(-1); t = t[m[t].max(1) > 4060]; glb.write(f'{OUT}/fly_beyond.glb', [(v, nn, uv, t, maps(h, d, gaussian_filter(h, 1.2), np.zeros_like(h), np.clip(colour, 0.004, 0.8)))]); print('fly_beyond', len(t), 'triangles')


@lru_cache(1)
def chips(k):
    """The tarmac's own stones, `k` samples a side: colour, normal and how rough, as bytes."""
    return [cv2.resize(cv2.imread(f'{MADE}/worn_asphalt/{f}.png')[..., ::-1], (k, k), interpolation=cv2.INTER_AREA).astype(F) for f in ('color', 'normal', 'roughness')]


def tarmac(seed, lines=True):
    """One dash of the road from above, worn: it starts and ends alike whatever the seed, so that one goes on in any other."""
    w = n = 4096; k = 1464;  # square, as the engine takes them
    stone, bump, arm = chips(k); s, z = (a.astype(F) for a in np.meshgrid((np.arange(w) + 0.5) / w * 2 * HALF - HALF, (np.arange(n) + 0.5) / n * PACE))
    at = (((s / 2.0 + 0.31 * seed) * k % k).astype(F), ((z / PACE * 3 * k) % k).astype(F)); lay = lambda a: cv2.remap(a, *at, cv2.INTER_LINEAR, borderMode=cv2.BORDER_WRAP); c = (stone / 255.0) ** 2.2; hue = c / c.mean((0, 1)); arm = np.stack([arm[..., i] - gaussian_filter(arm[..., i], 0.10 * k / 2, mode='wrap') + arm[..., i].mean() for i in range(3)], -1); arm = np.clip(lay(arm), 0, 255)
    # Its stones, light and dark, without the blotches by which one would see it repeat.
    g = c.mean(-1).astype(F); flat = lambda a: gaussian_filter(a, 0.05 * k / 2, mode='wrap'); g = g / flat(g) - 1; g = 1 + g * g.std() / np.sqrt(flat(g * g)); g = np.maximum(lay(g), 0.05) ** 1.2; g /= g.mean(); hue = lay((hue / hue.mean(-1, keepdims=True)).astype(F))
    here = np.sin(np.pi * z / PACE) ** 0.5; o = 37.0 * seed; wheel = np.exp(-((np.abs(s) - 0.78) / 0.30) ** 2); wear = 0.06 * wheel + here * (0.05 * N1(s, z + o, 1.3) + 0.04 * N2(s, z + o, 0.31)); colour = 0.190 * (g * np.exp(wear))[..., None] * F((1.055, 0.985, 0.985)) * hue
    # Dust and earth at its sides.
    rag = 0.05 * N3(s, z + o, 0.23) * here; dust = lines * smooth(0.34, 0.02, HALF + s + rag)[..., None] * 0.55 + lines * smooth(0.16, 0.03, HALF - s + rag)[..., None] * 0.75; colour = colour * (1 - dust) + dust * F((0.115, 0.095, 0.070)) * (0.6 + 0.4 * g)[..., None]
    crumbled = lines * smooth(0.115, 0.075, HALF - s + 0.035 * N4(s, z + o, 0.09) * here + 0.03 * N3(s, z + o, 0.31) * here)[..., None]; colour = colour * (1 - 0.82 * crumbled)
    # The lines, half a metre in, worn where the stones stand up; where each begins along the tile, as the film has them.
    line = lambda at, z0: smooth(0.056, 0.050, np.abs(s - at)) * smooth(z0 - 0.015, z0 + 0.015, z) * smooth(z0 + DASH + 0.015, z0 + DASH - 0.015, z); m = np.maximum(line(HALF - 0.51, 2.91), line(0.51 - HALF, 1.38)) * lines; m = m * np.clip(1.05 + 0.35 * N4(s, z + o, 0.07) - 0.45 * np.maximum(1 - g, 0), 0, 0.95); colour = colour * (1 - m[..., None]) + m[..., None] * F((0.50, 0.49, 0.455)) * (0.75 + 0.25 * np.clip(g, 0, 1.5))[..., None]
    arm[..., 1] = np.clip(arm[..., 1] * (1 - 0.06 * wheel) * (1 - 0.18 * m) + 30 * dust[..., 0], 0, 255); arm[..., 2] = 0; return {'color': glb.png(glb.srgb(colour)), 'normal': glb.png(np.clip(lay(bump) * F((0.65, 0.65, 1)) + F((0.35 * 128, 0.35 * 128, 0)), 0, 255).astype(np.uint8)), 'rough': glb.png(arm.astype(np.uint8))}


def road():
    """The road with its lines, the kerb towards the valley, guard stones on that and the rubble it was banked up with, and blocks that lie on the hill."""
    p = Parts(); r = np.random.default_rng(3); tops = [tarmac(k) for k in range(3)]; bare = tarmac(3, False); crown = lambda s, z: level(z) + 0.035 * (1 - (s / half(z)) ** 2) + 0.006 * N2(s, z, 1.7)
    for k in range(-60, 17):
        z0 = 3.9 + PACE * (k - 1); q = z0 + np.linspace(0, PACE, 121 if -90 < z0 < 100 else 13); top = tops[r.integers(3)]; e = half(q)[:, None] - HALF
        # Where it is wider its sides keep their width, and bare tarmac lies between them.
        for low, high, stuff in ((-1, 0, top), (0, 1, top)) + (((None, None, bare),) if e.max() > 0 else ()):
            a = np.linspace(-1, 1, 29)[None] * e if low is None else np.linspace(low, high, 22)[None] * HALF + (low + high) * e; zz = np.broadcast_to(q[:, None], a.shape); u = a / 2 / HALF / 1.15 + 0.5 if low is None else np.broadcast_to(np.linspace(low, high, 22) / 2 + 0.5, a.shape)
            rim = np.abs(a) > half(zz) - 0.02; edge = (a < -half(zz) + 0.06) * (0.010 * N3(zz, 0 * zz, 0.7) + 0.004 * N4(zz, 0 * zz, 0.11)); p.add(stuff, sheet(np.stack([mid(zz) + a + edge, crown(a, zz) - 0.05 * rim, zz], -1), np.stack([u, (zz - z0) / PACE], -1), flip=True))
    kerb = {'name': 'hewn_granite'}; z = 98.0
    while z > -330:
        long = r.uniform(1.6, 3.8); q = np.linspace(z - long + 0.02, z, int(long / 0.03)); tall, s0, lean = r.normal(0.095, 0.018), half(q) + 0.21 + r.normal(0, 0.012), r.normal(0, 0.03); e = r.uniform(0.85, 1.12); prof = np.array([(-0.180, -1.2), (-0.184, 0.10), (-0.180, 0.45), (-0.178, 0.80), (-0.172, 0.96), (-0.158, 1.0), (-0.05, 1.01), (0.05, 1.0), (0.14, 0.99), (0.158, 0.95), (0.165, 0.7), (0.18, -4.0)]) * [e, tall]; tilt = r.normal(0, 0.012)
        # Hewn, not cast: every line along it runs straight from one break to the next, true on top, rough where it faces the road.
        breaks = lambda size, every: np.interp(q, z - long + long * np.sort(np.r_[0, r.uniform(size=max(int(long / every), 2)), 1]), r.normal(0, size, max(int(long / every), 2) + 2)); edge = breaks(0.006, 0.45); slope = tilt * np.linspace(-1, 1, len(q))
        lines = [(a + edge + breaks(0.012 if b < 0.9 * tall else 0.004, 0.16) - np.sign(a) * 0.05 * np.maximum(breaks(1, 0.2) - 1.1, 0) * (abs(a) > 0.1), b + lean * a + slope + breaks(0.0025, 0.3) - 0.03 * np.maximum(breaks(1, 0.2) - 1.1, 0) * (abs(a) > 0.1) * (b > 0.6 * tall)) for a, b in prof]
        p.add(kerb, sheet(np.stack([np.stack([mid(q) + s0 + a, level(q) + b, q], -1) for a, b in lines], 0), flip=False)[:3], 1.7); z -= long
    # Stones as they are found: some have stood by the road for a hundred years, the rest was broken out when it was built.
    kinds = {}
    rocks = [rock.Recipe(f'{MADE}/{name}') for name in ROCKS + ('split_rock',)]
    # No two lie there of one shape and colour: what was broken out, as it guards the road and lies below it, splinters off the hill, and old ones under moss.
    for seed in range(40):
        what, which, flat = (('rubble guard', 3, 0.70), ('rubble', 3, 0.35), ('clean', (0, 2)[seed // 4 % 2], 0.4), ('old guard', 1, 0.6))[seed % 4]; cut = [(p, uv, t) for p, _, uv, t, _ in (rock.stone(rocks, which, seed, c, flat) for c in (0.35, 0.16, 0.06))]
        for w in what.split(): kinds.setdefault(w, []).append((rocks[which].material, np.ptp(cut[1][0], axis=0), cut))
    print({k: len(a) for k, a in kinds.items()}, 'kinds of stone', [len(m[2]) for m in kinds['rubble'][0][2]], 'triangles'); b = lies(); a = across(); count = 0
    def block(what, big, s, z, sunk, any_way, up=None, far=0):
        nonlocal count; count += 1; paint, wide, cut = kinds[what][r.integers(len(kinds[what]))]; v, t, i = cut[max((big > 0.18) + (big > 0.45) - far, 0)]; g = r.normal(size=4) if any_way else np.r_[0, np.sin(h := r.uniform(0, np.pi)), 0, np.cos(h)] + r.normal(0, 0.07, 4); g /= np.linalg.norm(g); q, w = g[:3], g[3]
        v = v * big / wide.max() * r.uniform(0.85, 1.15, 3); v = v + 2 * np.cross(q, np.cross(q, v) + w * v); x = float(walked(a, [s], [z])[0]); y = float(on(b, [x], [z])[0]) if up is None else up; v = v + [x, y - (sunk - 0.5) * np.ptp(v[:, 1]), z]
        p.add(paint, (v, rock.normals(v, i), i, t))
    z = 6.0
    while z > -300:
        big = float(np.clip(r.lognormal(-0.28, 0.32), 0.40, 1.35)); block('guard', big, half(z) + 0.42 + 0.30 * big + abs(r.normal(0, 0.15)), z, 0.22, False, float(level(z)) + 0.02); z -= big * 0.8 + 0.8 + r.gamma(2.0, 0.75 if z < -42 else 1.2)
    for many, low, high, spread, (m, e), z0, z1, what in ((5200, 2.75, 5.0, 0.55, (-2.0, 0.45), -40, 96, 'rubble'), (160, 2.9, 6.2, 1.2, (-0.75, 0.35), -20, 70, 'old'), (420, 2.75, 12, 3.0, (-1.3, 0.55), -120, 96, 'rubble'), (700, -16, -3.0, 3.5, (-1.95, 0.5), -60, 92, 'clean'), (900, -34, -4.0, 14.0, (-1.55, 0.5), -60, 92, 'clean'), (110, 3.6, 16, 5.0, (-0.45, 0.4), -60, 92, 'old'), (220, -46, -5, 13.0, (-0.75, 0.5), -120, 90, 'old'), (60, -30, -4, 9.0, (-0.55, 0.45), -60, 80, 'clean')):
        for _ in range(many):
            s = low + r.exponential(spread) if low > 0 else high - r.exponential(spread)
            if low <= s <= high: big = float(np.clip(r.lognormal(m, e), 0.07, 1.5)); z = r.uniform(z0, z1); block(what, big, s + np.sign(low) * (half(z) - HALF), z, 0.25, True)
    # What the mountain lets fall lies in pale streams down the slope, few between them.
    s, z, big, lot = -26 - r.exponential(48, 9000), r.uniform(-240, 70, 9000), np.clip(r.lognormal(-0.75, 0.5, 9000), 0.22, 2.2), r.uniform(size=9000); keep = (lot < 0.06 + 0.5 * smooth(0.5, 1.5, N1(0.45 * s, z, 15) + 0.5 * N2(s, z, 5.5))) & (s > S0 + 4)
    for a_, b_, c_ in zip(s[keep], z[keep], big[keep]): block('rubble', float(c_), float(a_), float(b_), 0.25, True, far=1)
    # And the bank right of the road is what its builders broke out and threw over, with little that grows between.
    s, z, big, lot = r.uniform(5, 24, 5200), r.uniform(-34, 84, 5200), np.clip(r.lognormal(-0.95, 0.55, 5200), 0.16, 1.5), r.uniform(size=5200); keep = lot < (0.10 + 0.75 * smooth(-0.5, 0.9, N1(s, 0.5 * z, 7) + 0.6 * N2(s, z, 2.6))) * (0.12 + 0.88 * smooth(12, 7, s)) * smooth(-34, -14, z) * 0.6
    for a_, b_, c_ in zip(s[keep], z[keep], big[keep]): block('rubble', float(c_), float(a_), float(b_), 0.3, True, far=int(a_ > 9))
    p.write('fly_road'); print(count, 'stones')


JOBS = dict(near=near, crags=crags, road=road, hill=hill, far=far, beyond=beyond)
if __name__ == '__main__':
    for name in sys.argv[4:] or JOBS: JOBS[name]()
