"""sculpt.py TEXTURES OUT_FOLDER NAME…: rocks, dug snow and dirt as volumes, cut and heaped by hand, for what the camera
nearly touches. TEXTURES holds a folder for each surface with color.jpg, normal.jpg and arm.jpg."""
import sys
import cv2
import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates, zoom
import glb
from laden import nets

SNOW = {'factor': (0.86, 0.885, 0.91), 'roughness': 0.6}


class Block:
    """A box of space sampled every `d` metres from `low` to `high`; volumes over it are (z, y, x) and above 0 inside things."""
    def __init__(s, low, high, d):
        s.low, s.d = np.array(low, float), d; s.shape = tuple(np.ceil((np.array(high) - low) / d).astype(int)[::-1])
        s.z, s.y, s.x = (s.low[2 - k] + d * np.arange(n, dtype=np.float32).reshape([-1 if i == k else 1 for i in range(3)]) for k, n in enumerate(s.shape))
        s.x, s.y, s.z = (a.astype(np.float32) for a in (s.x, s.y, s.z))

    def noise(s, size, seed, octaves=1, turn=None):
        """Lumps `size` metres wide (x, y, z, or one for all), of about unit height; turned by the matrix `turn`."""
        size = np.broadcast_to(np.asarray(size, float), 3); out = np.zeros(s.shape, np.float32); r = np.random.default_rng(seed)
        for o in range(octaves):
            step = size / 2 ** o
            if turn is None:
                n = [int(np.ceil(m * s.d / w)) + 4 for m, w in zip(s.shape, step[::-1])]; a = r.normal(size=n).astype(np.float32)
                for k in range(3):
                    p = np.arange(s.shape[k]) * s.d / step[2 - k] + 1; i = p.astype(int); f = (p - i).astype(np.float32); f = (f * f * (3 - 2 * f)).reshape([-1 if j == k else 1 for j in range(3)])
                    a = np.take(a, i, k) * (1 - f) + np.take(a, i + 1, k) * f
            else:
                c = 3; z, y, x = np.meshgrid(*(s.low[2 - k] + s.d * c * np.arange(-(-m // c) + 1) for k, m in enumerate(s.shape)), indexing='ij')
                p = np.stack([x, y, z]).reshape(3, -1); q = (turn @ p) / step[:, None]; a = map_coordinates(r.normal(size=(40, 40, 40)).astype(np.float32), q[::-1], order=1, mode='grid-wrap').reshape(x.shape)
                for k in range(3):
                    i = np.arange(s.shape[k]); f = ((i % c) / c).astype(np.float32).reshape([-1 if j == k else 1 for j in range(3)]); a = np.take(a, i // c, k) * (1 - f) + np.take(a, i // c + 1, k) * f
            out += a * 0.55 ** o
        return out

    def cut(s, planes, bevel=0.04):
        """What lies behind every plane (a point, and the way it faces)."""
        out = None
        for p, n in planes:
            n = np.array(n, float) / np.linalg.norm(n); f = (np.dot(p, n) - (n[0] * s.x + n[1] * s.y + n[2] * s.z)).astype(np.float32)
            out = np.broadcast_to(f, s.shape).copy() if out is None else smin(out, f, bevel)
        return out

    def top(s, f):
        """For each column the height of the highest of `f`, the lowest there is where there is none."""
        inside = f > 0; k = f.shape[1] - 1 - np.argmax(inside[:, ::-1], 1); return np.where(inside.any(1), s.low[1] + s.d * k, s.low[1])

    def mesh(s, f, material, tile=None):
        """The surface of `f`, its texture laid on from the side each part of it faces, `tile` metres to a copy."""
        for k in range(3): i = [slice(None)] * 3; i[k] = [0, -1]; f[tuple(i)] = -1
        v, n, t = nets(f, s.low, s.d)
        return (v, n, v[:, [0, 2]], t, material) if tile is None else boxed(v, n, t, material, tile)


def smin(a, b, k):
    h = np.clip(0.5 + 0.5 * (b - a) / k, 0, 1); return b * (1 - h) + a * h - k * h * (1 - h)


def smax(a, b, k): return -smin(-a, -b, k)


def boxed(v, n, t, material, tile):
    """The mesh with texture coordinates from the side: x, y or z, whichever a triangle most faces."""
    face = np.abs(n[t].sum(1)); side = np.argmax(face * [1, 1.15, 1], 1); 
    vs, ns, uvs, ts, count = [], [], [], [], 0
    for k, (a, b, flip) in enumerate(((2, 1, -1), (0, 2, 1), (0, 1, -1))):
        mine = t[side == k]
        if not len(mine): continue
        used, index = np.unique(mine, return_inverse=True); p = v[used]
        vs.append(p); ns.append(n[used]); uvs.append(np.stack([p[:, a] / tile + 0.37 * k, flip * p[:, b] / tile + 0.61 * k], 1)); ts.append(index.reshape(-1, 3) + count); count += len(used)
    return np.concatenate(vs), np.concatenate(ns), np.concatenate(uvs), np.concatenate(ts), material


def surface(textures, name, side=2048, tint=(1, 1, 1), gamma=1.0, rough=1.0, dye=None):
    """The material of a folder of textures, its colour times `tint`."""
    read = lambda f: cv2.resize(cv2.imread(f'{textures}/{name}/{f}.jpg')[..., ::-1], (side, side), interpolation=cv2.INTER_AREA)
    c = ((read('color') / 255.0) ** 2.2).astype(np.float32); mean = c.mean((0, 1)); c = (c / mean) ** gamma * mean * np.float32(tint)
    if dye: c = dye(c)
    arm = read('arm').copy(); c *= (0.35 + 0.65 * arm[..., :1] / 255.0); arm[..., 1] = np.clip(arm[..., 1] * rough, 0, 255); arm[..., 2] = 0
    return {'color': glb.png(glb.srgb(c)), 'normal': glb.png(read('normal').copy()), 'rough': glb.png(arm)}


def text(image, words, at, size, colour, slant=0.0, thick=None):
    """Bold letters of our own on `image`, `at` the left end of their foot in pixels and `size` high."""
    scale = size / 21.0; w, h = cv2.getTextSize(words, cv2.FONT_HERSHEY_DUPLEX, scale, thick or max(int(size * 0.17), 1))[0]; pad = int(size); m = np.zeros((h + 2 * pad, w + 2 * pad), np.uint8)
    cv2.putText(m, words, (pad, h + pad), cv2.FONT_HERSHEY_DUPLEX, scale, 255, thick or max(int(size * 0.17), 1), cv2.LINE_AA)
    a = np.float32([[1, -slant, at[0] - pad + slant * (h + pad)], [0, 1, at[1] - h - pad]]); m = cv2.warpAffine(m, a, image.shape[1::-1], flags=cv2.INTER_AREA)[..., None] / 255.0
    image[:] = image * (1 - m) + np.float32(colour) * m


def lichen(c, metres=1.5):
    """Dark grey-green stone, with the round crusts that grow on it: most pale, some yellow and a few orange."""
    n = len(c); r = np.random.default_rng(9); grey = c.mean(2, keepdims=True); out = (0.8 * grey + 0.2 * c) * 0.75 * np.float32((0.95, 1.02, 0.88))
    y, x = np.mgrid[0:n, 0:n].astype(np.float32)
    wave = sum(cv2.resize(np.pad(r.normal(size=(k, k)), ((0, 1), (0, 1)), mode='wrap').astype(np.float32), (n, n), interpolation=cv2.INTER_CUBIC) / w for k, w in ((40, 1), (110, 1.4), (300, 2.2)))
    fine = cv2.resize(r.normal(size=(n // 4, n // 4)).astype(np.float32), (n, n), interpolation=cv2.INTER_CUBIC)
    for i in range(1150):
        size = np.clip(r.lognormal(np.log(0.016), 0.65), 0.005, 0.075) / metres * n; at = r.uniform(0, n, 2); m = int(size * 1.7) + 2
        ys = np.arange(int(at[1]) - m, int(at[1]) + m) % n; xs = np.arange(int(at[0]) - m, int(at[0]) + m) % n; g = np.ix_(ys, xs)
        v, u = np.mgrid[-m:m, -m:m]; far = np.hypot(u * r.uniform(0.8, 1.2), v) / size + 0.20 * wave[g]
        kind = r.uniform(); tone = (0.30, 0.31, 0.25) if kind < 0.72 else (0.17, 0.19, 0.12) if kind < 0.93 else (0.27, 0.27, 0.08) if kind < 0.985 else (0.24, 0.11, 0.04)
        tone = np.float32(tone) * r.uniform(0.35, 0.95) * (0.72 + 0.35 * np.clip(far, 0, 1) + 0.18 * fine[g])[..., None]
        a = (np.clip((1 - far) * 7, 0, 1) * np.clip(0.75 + 0.35 * fine[g] + 0.3 * far, 0, 0.95))[..., None]; out[g] = out[g] * (1 - a) + np.maximum(tone, 0.01) * a
    return out


def crack(textures):
    """Two blocks of dark schist grown over with lichen, a gap between them stopped by a third, snow on top and dug out in
    front. The eye is at 0, 1.1 m above the snow, and looks at the gap along -z."""
    b = Block((-3.8, -1.6, -5.2), (3.6, 3.6, 0.9), 0.02)
    c, s = np.cos(0.35), np.sin(0.35); layers = np.array([[c, s, 0], [-s, c, 0], [0, 0, 1]])
    # Broken along its layers: steps a few centimetres deep, and flakes gone from them.
    rough = 0.022 * b.noise((0.5, 0.9, 0.5), 1, 2) + 0.024 * np.abs(b.noise((0.07, 0.8, 0.45), 2, 2, layers)) + 0.010 * b.noise((0.03, 0.25, 0.2), 3, 1, layers)
    lead = b.cut([((-0.75, 0, -1.75), (-0.16, 0.22, 1)), ((-0.75, 0, -1.75), (0.85, 0.05, 0.62)), ((-0.8, 2.15, -2.0), (-0.34, 1, 0.16)), ((-0.24, 0, -3), (1, 0.03, 0)), ((-3.75, 0, -2), (-1, 0.2, 0))])
    slab = b.cut([((-0.30, 0, -1.98), (0.10, 0.08, 1)), ((-0.06, 0, -2), (1, 0.05, 0.10)), ((-0.42, 1.75, -2), (0.1, 1, 0.1)), ((-0.62, 0, -2), (-1, 0, 0))], 0.02)
    right = b.cut([((0.30, 0.6, -2.25), (-1, -0.16, -0.10)), ((0.34, 0, -2.4), (-0.62, -0.17, 1)), ((0.45, 2.10, -2.2), (0.42, 1, 0.10)), ((0.30, 0.6, -2.25), (-0.93, -0.12, 0.45))])
    # Hollows run up the right one, a hand deep.
    right -= 0.10 * np.clip(b.noise((0.33, 3.0, 0.5), 5, 1) - 0.2, 0, 2)
    stop = b.cut([((-0.1, 1.55, -2.55), (0.1, -1, 0.2)), ((0, 1.9, -2.5), (0, 0.3, 1)), ((0, 2.35, -2.6), (0, 1, 0.1)), ((0, 0, -3.6), (0, 0, -1)), ((0.5, 0, 0), (1, 0, 0)), ((-0.5, 0, 0), (-1, 0, 0))])
    behind = b.cut([((0.2, 0, -3.7), (-0.25, 0.25, 1)), ((-0.35, 0, -4), (-1, 0.15, 0.2)), ((1.2, 0, -4), (1, 0.35, 0.3)), ((0, 3.5, -4), (0.2, 1, 0))])
    rock = np.maximum.reduce([lead, slab, right, stop, behind]) - rough + 0.03
    # What lies on their tops, as deep as they are wide and flat, bulging over their edges.
    top = gaussian_filter(b.top(rock), 3); flat = np.clip(2.6 - 1.2 * np.hypot(*np.gradient(top, b.d)), 0, 1); flat = gaussian_filter(flat * (top > 1.2), 3)
    lie = top[:, None, :] + (0.50 * flat * np.clip(1 + 0.45 * zoom(np.random.default_rng(4).normal(size=(20, 24)), (flat.shape[0] / 20, flat.shape[1] / 24), order=3)[:flat.shape[0], :flat.shape[1]], 0.3, 2))[:, None, :]
    cap = np.minimum(lie - b.y, (b.y - top[:, None, :]) + 0.16); cap = np.where(flat[:, None, :] > 0.05, cap, -0.2).astype(np.float32)
    cap = gaussian_filter(np.clip(cap, -0.12, 0.12), (4, 3, 4)) + 0.02 + 0.022 * b.noise(0.16, 6, 2)
    # Shelves of it on the left face, and the ground: up into the gap, dug and thrown to the left of it.
    lump = b.noise(0.22, 7, 3); grain = b.noise(0.05, 8, 2)
    up = np.clip((-1.0 - b.z) / 2.6, 0, 1.2); ground = -1.12 + 1.75 * up ** 1.2 + 0.55 * np.clip(-b.x - 1.5, 0, 3) ** 1.2 * 0.4 + 0.25 * np.exp(-((b.x + 0.02) / 0.35) ** 2) * up
    bank = np.clip((-b.x - 2.5) / 1.1, 0, 1) * np.clip((-b.z - 0.9) / 1.2, 0, 1); ground = ground + 3.1 * bank * bank * (3 - 2 * bank)
    snow = ground - b.y + 0.018 * lump
    def heap(at, size): return 1 - np.sqrt(((b.x - at[0]) / size[0]) ** 2 + ((b.y - at[1]) / size[1]) ** 2 + ((b.z - at[2]) / size[2]) ** 2)
    dug = np.maximum.reduce([0.5 * heap((-0.50, -0.72, -1.45), (0.62, 0.72, 0.55)), 0.4 * heap((-0.95, -0.85, -1.35), (0.45, 0.45, 0.45)), 0.3 * heap((0.25, -0.85, -1.6), (0.5, 0.45, 0.4)), 0.3 * heap((0.9, -1.0, -1.3), (0.5, 0.35, 0.5))])
    snow = smax(snow, dug + 0.032 * lump + 0.010 * grain, 0.06) + 0.003 * grain
    # Pillows on a ledge of the left one: flat below, where they lie, and round above.
    def pillow(at, size): return smin(heap(at, size) * size[1], b.y - (at[1] - 0.25 * size[1]) + 0.02 * lump, 0.05)
    shelf = np.maximum.reduce([pillow((-1.50, 0.22, -1.62), (0.34, 0.20, 0.30)), pillow((-2.10, 0.27, -1.62), (0.42, 0.27, 0.36)), pillow((-3.0, 0.95, -1.75), (0.75, 0.42, 0.5))]) + 0.028 * lump + 0.004 * grain
    # Clods in what was dug: cells with round faces and gaps between them.
    r = np.random.default_rng(12); cells = np.stack([r.uniform(-1.6, 1.8, 900), r.uniform(-1.3, 0.1, 900), r.uniform(-2.2, -0.7, 900)], 1); size = r.uniform(0.03, 0.10, 900)
    clods = np.full(b.shape, -0.5, np.float32)
    for at, w in zip(cells, size):
        lo = [int(np.clip((at[k] - w - b.low[k]) / b.d, 0, b.shape[2 - k])) for k in range(3)]; hi = [int(np.clip((at[k] + w - b.low[k]) / b.d + 2, 0, b.shape[2 - k])) for k in range(3)]
        g = tuple(slice(lo[k], hi[k]) for k in (2, 1, 0)); f = w - np.sqrt((b.x[:, :, g[2]] - at[0]) ** 2 + (b.y[:, g[1]] - at[1]) ** 2 + (b.z[g[0]] - at[2]) ** 2)
        clods[g] = np.maximum(clods[g], np.where(np.abs(snow[g]) < 0.06, f, -0.5))
    snow = smax(snow, clods + 0.012 * lump, 0.02)
    white = np.maximum.reduce([snow, cap, shelf])
    return [b.mesh(rock, surface(textures, 'lichen_rock', 4096, (1.5, 1.6, 1.4), dye=lichen), 1.5), b.mesh(white, SNOW)]


def chute(textures):
    """The same rock as in `crack`, two walls of it with a steep chute of snow between, seen from inside: the eye is at 0, looking down along -z."""
    b = Block((-2.9, -3.2, -4.6), (3.0, 2.6, 1.2), 0.02); c, s = np.cos(-0.5), np.sin(-0.5); layers = np.array([[c, s, 0], [-s, c, 0], [0, 0, 1]])
    rough = 0.03 * b.noise((0.6, 0.9, 0.6), 21, 2) + 0.026 * np.abs(b.noise((0.08, 0.8, 0.5), 22, 2, layers)) + 0.010 * b.noise((0.03, 0.25, 0.2), 23, 1, layers)
    left = b.cut([((-0.62, 0, -1.2), (1, -0.10, 0.10)), ((-0.42, 0, -2.0), (0.75, -0.12, -1)), ((-1.0, 1.9, -1.5), (0.1, 1, 0))])
    right = b.cut([((0.95, 0, -1.4), (-1, 0.28, 0.35)), ((0.62, -0.4, -2.2), (-0.6, 0.35, -1)), ((1.2, 1.25, -1.5), (-0.25, 1, 0)), ((0.98, 0, -0.2), (-1, 0.30, 0))])
    rock = np.maximum(left, right) - rough + 0.03; top = gaussian_filter(b.top(rock), 3)
    lie = top[:, None, :] + 0.34 * np.clip(1 + 0.4 * b.noise(0.6, 24, 2), 0.3, 2); cap = np.minimum(lie - b.y, b.y - top[:, None, :] + 0.16); cap = np.where(top[:, None, :] > 0.8, cap, -0.2)
    cap = gaussian_filter(np.clip(cap, -0.12, 0.12), 3) + 0.02
    lump, grain = b.noise(0.22, 25, 3), b.noise(0.05, 26, 2)
    ground = -0.95 + 0.62 * b.z * (b.z < 0) + 0.16 * b.x ** 2 + 0.22 * np.exp(-((b.x - 0.75) / 0.3) ** 2) * np.exp(-((b.z + 1.5) / 0.6) ** 2) + 0.12 * b.z * (b.z > 0)
    snow = ground - b.y + 0.045 * lump + 0.010 * grain
    return [b.mesh(rock, surface(textures, 'lichen_rock', 4096, (1.5, 1.6, 1.4), dye=lichen), 1.5), b.mesh(np.maximum(snow, cap).astype(np.float32), SNOW)]


def chips(b, f, where, sizes, seed):
    """Into `f` broken bits of a wind slab, boxes with sharp edges tumbled any way; `where` rows of centres, `sizes` of half widths."""
    r = np.random.default_rng(seed)
    for at, w in zip(where, sizes):
        q, _ = np.linalg.qr(r.normal(size=(3, 3))); half = w * np.array([1, r.uniform(0.6, 1), r.uniform(0.35, 0.7)]); far = np.linalg.norm(half)
        g = tuple(slice(*(int(np.clip((at[k] + e * far - b.low[k]) / b.d + (e > 0) * 2, 0, b.shape[2 - k])) for e in (-1, 1))) for k in (2, 1, 0))
        p = [(b.x[:, :, g[2]] - at[0]), (b.y[:, g[1]] - at[1]), (b.z[g[0]] - at[2])]; e = None
        for k in range(3):
            away = half[k] - np.abs(q[0, k] * p[0] + q[1, k] * p[1] + q[2, k] * p[2]); e = away if e is None else np.minimum(e, away)
        f[g] = np.maximum(f[g], e)
    return f


def lip(textures):
    """The crest of a ridge seen by one who stands on it, eyes at 0 and looking along -z: a drift packed by the wind on the
    left, a slab of it broken off and leaning in a gap full of bits, a round shoulder on the right, and nothing either side."""
    b = Block((-4.6, -4.6, -6.0), (2.6, 0.2, 1.4), 0.018); r = np.random.default_rng(3); x, z = b.x[0, 0], b.z[:, 0, 0]; X, Z = np.meshgrid(x, z)
    lumps = lambda n, seed: cv2.resize(np.random.default_rng(seed).normal(size=n).astype(np.float32), X.shape[::-1], interpolation=cv2.INTER_CUBIC)
    # The drift: a crest that wanders and is scalloped, worn into terraces along its layers.
    crest = -1.75 + 0.28 * Z * 0.35 + 0.22 * np.sin(Z * 2.3) ; high = -0.52 - 0.30 * np.abs(np.sin(Z * 1.45 + 0.6)) - 0.13 * np.clip(-Z - 2.2, 0, 9) ** 1.3
    foot = -0.62 + 0.10 * np.sin(Z * 2.1); up = np.clip((foot - X) / (foot - crest), 0, 1); face = -1.62 + (high + 1.62) * (1 - (1 - up) ** 1.7)
    worn = (face * 1.0 + 0.10 * X + 0.05 * Z + 0.03 * lumps((9, 7), 5)) / 0.075; step = worn - np.floor(worn); face += 0.020 * (np.clip(step * 5, 0, 1) - step) * np.clip(up * 4, 0, 1) * np.clip(0.8 + lumps((7, 9), 6), 0, 1.4)
    shoulder = -1.60 + 0.16 * np.exp(-((X - 0.72) / 0.42) ** 2) - 0.10 * np.clip(-Z - 1.5, 0, 9); far = np.clip(X - 1.02 - 0.12 * np.sin(Z * 1.9), 0, 9)
    top = np.where(X < foot, face, shoulder) - 2.6 * far ** 1.15 - 6.0 * np.clip(crest - X, 0, 9) ** 1.05
    top -= 1.2 * np.clip(-Z - 3.4, 0, 9) ** 1.3 * 0.6 + 1.2 * np.clip(np.abs(X + 0.1) - 0.9, 0, 9) * np.clip((-Z - 2.6) / 1.5, 0, 1)
    ridges = np.abs(lumps((60, 15), 8)); top += 0.010 * lumps((26, 22), 7) + 0.007 * ridges * (X > foot)
    # The gap the slab came out of, with a clean broken edge on the left.
    edge = foot + 0.02 + 0.05 * lumps((14, 3), 9); wide = 0.62; gap = (X > edge) & (X < edge + wide) & (Z < -0.55 + 0.1 * lumps((3, 9), 10)) & (Z > -2.45); hole = cv2.GaussianBlur(gap.astype(np.float32), (0, 0), 1.0)
    top -= 0.34 * hole; snow = (top[:, None, :] - b.y).astype(np.float32)
    # Under the drift's crest, on the far side, the wind has hollowed it, so that it hangs over.
    hollow = 0.55 - np.sqrt(((b.x - (crest - 0.42)[:, None, :]) / 1.0) ** 2 + ((b.y - (high - 0.62)[:, None, :]) / 1.0) ** 2); snow = np.where(b.x < crest[:, None, :], np.minimum(snow, -hollow), snow)
    n = 700; where = np.stack([r.uniform(-0.62, 0.05, n), np.zeros(n), r.uniform(-2.4, -0.6, n)], 1); size = np.clip(r.lognormal(np.log(0.020), 0.6, n), 0.009, 0.11)
    height = lambda p: top[np.clip(((p[:, 2] - b.low[2]) / b.d).astype(int), 0, len(z) - 1), np.clip(((p[:, 0] - b.low[0]) / b.d).astype(int), 0, len(x) - 1)]
    where[:, 1] = height(where) + size * r.uniform(-0.2, 0.9, n); snow = chips(b, snow, where, size, 4)
    big = np.array([[-0.42, 0, -1.35], [-0.50, 0, -1.75], [-0.33, 0, -2.0], [-0.52, 0, -1.05], [-0.36, 0, -1.6], [-0.18, 0, -0.85]]); big[:, 1] = height(big) + 0.07; snow = chips(b, snow, big, [0.13, 0.15, 0.14, 0.10, 0.12, 0.08], 8)
    m = 160; near = np.stack([r.normal(-0.2, 0.42, m), np.zeros(m), r.uniform(-1.5, 0.3, m)], 1); w = np.clip(r.lognormal(np.log(0.012), 0.5, m), 0.008, 0.04); near[:, 1] = height(near) + 0.4 * w; snow = chips(b, snow, near, w, 5)
    # The slab itself, stood on its end and leaning to the left.
    lean, back = np.radians(9), np.radians(-24); ax = np.array([np.cos(lean), np.sin(lean), 0]); ay = np.array([-np.sin(lean), np.cos(lean) * np.cos(back), np.sin(back)]); az = np.cross(ax, ay); ay /= np.linalg.norm(ay); az /= np.linalg.norm(az)
    at = np.array([-0.13, -1.22, -1.62]); p = [b.x - at[0], b.y - at[1], b.z - at[2]]; u, v, w = (a[0] * p[0] + a[1] * p[1] + a[2] * p[2] for a in (ax, ay, az))
    slab = np.minimum.reduce([0.17 - np.abs(u) - 0.03 * np.sin(v * 5), 0.50 - 0.10 * u - np.abs(v), 0.10 - np.abs(w)]); snow = np.maximum(snow, slab + 0.006 * b.noise(0.12, 11, 2))
    # Prints beside it and grain all over.
    snow += 0.0025 * b.noise(0.045, 12, 1)
    return [b.mesh(snow, SNOW)]


def tower(textures):
    """A crag a dozen metres high, plastered with wind-blown snow; its foot is at 0."""
    b = Block((-5.5, -7, -5.5), (5.5, 9.2, 5.5), 0.055); high = np.clip((b.y + 7) / 15.5, 0, 1); c, s = np.cos(0.5), np.sin(0.5); layers = np.array([[c, s, 0], [-s, c, 0], [0, 0, 1]])
    rock = b.cut([((-1.3, 7.8, 0), (-1, 0.36, 0.15)), ((1.4, 7.0, 0), (1, 0.30, 0.1)), ((0, 8, 1.3), (0.1, 0.34, 1)), ((0, 8, -1.2), (0, 0.3, -1)), ((0.4, 8.2, 0), (0.75, 1, 0.1)), ((2.2, 3.5, 0), (0.9, 0.75, 0.4)), ((-2.3, 4.2, 0), (-0.8, 0.9, 0.3))], 0.1)
    rock += 0.55 * b.noise((1.6, 2.6, 1.6), 1, 2) + 0.30 * np.abs(b.noise((0.35, 2.4, 1.6), 2, 2, layers)) - 0.2 + 0.05 * b.noise((0.12, 0.8, 0.6), 3, 2, layers)
    top = b.top(gaussian_filter(rock, 2)); plaster = gaussian_filter(rock, 2.5) + 0.02 + 0.15 * np.clip(b.noise((0.8, 1.6, 0.8), 5, 3), -1.2, 1) + 0.10 * (0.5 - high) + 0.10 * np.clip(-b.x / 3, -1, 1)
    return [b.mesh(rock, surface(textures, 'lichen_rock', 2048, (0.75, 0.74, 0.72)), 3.0), b.mesh(plaster.astype(np.float32), SNOW)]


MADE = dict(crack=crack, chute=chute, lip=lip, tower=tower)

if __name__ == '__main__':
    textures, out = sys.argv[1:3]
    for name in sys.argv[3:]:
        parts = MADE[name](textures); glb.write(f'{out}/{name}.glb', parts); print(name, [len(p[3]) for p in parts], 'triangles', flush=True)
