"""sculpt.py TEXTURES OUT_FOLDER NAME…: rocks, dug snow and dirt as volumes, cut and heaped by hand, for what the camera
nearly touches. TEXTURES holds a folder for each surface with color.jpg, normal.jpg and arm.jpg."""
import os
import sys
import cv2
import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates, zoom
import glb
from laden import nets

# What scan.py saw of scanned rocks.
SCANS = os.environ.get('SCANS', '')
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
        """What lies behind every plane (a point, the way it faces and, where it bends into those before it instead of breaking, over how much)."""
        out = None
        for p, n, *soft in planes:
            n = np.array(n, float) / np.linalg.norm(n); f = (np.dot(p, n) - (n[0] * s.x + n[1] * s.y + n[2] * s.z)).astype(np.float32)
            out = np.broadcast_to(f, s.shape).copy() if out is None else smin(out, f, *(soft or [bevel]))
        return out

    def top(s, f):
        """For each column the height of the highest of `f`, the lowest there is where there is none."""
        inside = f > 0; k = f.shape[1] - 1 - np.argmax(inside[:, ::-1], 1); return np.where(inside.any(1), s.low[1] + s.d * k, s.low[1])

    def mesh(s, f, material, tile=None):
        """The surface of `f`, its texture laid on from the side each part of it faces, `tile` metres to a copy."""
        for k in range(3): i = [slice(None)] * 3; i[k] = [0, -1]; f[tuple(i)] = -1
        v, n, t = nets(f, s.low, s.d)
        return (v, n, v[:, [0, 2]], t, material) if tile is None else boxed(v, n, t, material, tile)


def finer(b, f, low, high, d):
    """The part of `b` from `low` to `high` sampled every `d` metres, and what `f` is there, its steps smoothed out."""
    c = Block(low, high, d); q = np.meshgrid(*((np.ravel(a) - o) / b.d for a, o in zip((c.z, c.y, c.x), b.low[::-1])), indexing='ij')
    return c, gaussian_filter(map_coordinates(f, q, order=1, mode='nearest', output=np.float32), 0.6 * b.d / d)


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


def surface(textures, name, side=2048, tint=(1, 1, 1), gamma=1.0, rough=1.0, dye=None, matt=0.0):
    """The material of a folder of textures, its colour times `tint`, nowhere smoother than `matt`."""
    read = lambda f: cv2.resize(cv2.imread(f'{textures}/{name}/{f}.jpg')[..., ::-1], (side, side), interpolation=cv2.INTER_AREA)
    c = ((read('color') / 255.0) ** 2.2).astype(np.float32); mean = c.mean((0, 1)); c = (c / mean) ** gamma * mean * np.float32(tint)
    if dye: c = dye(c)
    arm = read('arm').copy(); c *= (0.35 + 0.65 * arm[..., :1] / 255.0); arm[..., 1] = np.clip(arm[..., 1] * rough, 255 * matt, 255); arm[..., 2] = 0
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


def wrapped(a):
    """A square picture whose edges run over into the opposite ones."""
    n = len(a); band = np.clip(np.abs(np.arange(n) / n - 0.5) * 2 / 0.10 - 9, 0, 1); band = (0.5 * band * band * (3 - 2 * band)).astype(np.float32); a = a.astype(np.float32)
    w = band.reshape(-1, 1, *([1] * (a.ndim - 2))); a = a * (1 - w) + a[::-1] * w; w = band.reshape(1, -1, *([1] * (a.ndim - 2))); return a * (1 - w) + a[:, ::-1] * w


def wrapped_(a): return wrapped(cv2.resize(a, (len(a), len(a)), interpolation=cv2.INTER_CUBIC))


def grown(c, metres, photo, seed=9, tone=0.07, pale=0.25, wide=1.8, flakes=-0.4, rounds=1.0, dark=0.72, long=1.0, few=0.0, hue_=(0.97, 1.0, 0.90), stone=(1.0, 1.0, 0.93), yellow=0.0, cracks=0.0):
    """A scanned stone's colour made that of dark schist, `tone` bright on average, and grown over with lichen; and how far that stands out, 0 to 1. The small pale crusts are
    those of `photo`, a photographed rock 2 m wide, `wide` times as large and `pale` bright. Under them lie crusts that have grown into each other, more with `flakes`, and
    about them single round ones with a raised rim, `rounds` as many: most grey, some green or black, yellow and a few orange where those keep together. `dark` is how
    black the stone gets in places, `long` how much longer than high all but the round ones are, `few` how much of the photograph's is left out and `hue_` its colour;
    `stone` the stone's, `yellow` how much more there is of that, and `cracks` how many run along the stone's layers, across the picture."""
    n = len(c); r = np.random.default_rng(seed); px = n / metres; grey = c.mean(2, keepdims=True)
    out = np.clip((grey / grey.mean()) ** 1.2, 0.05, 3.5) * tone * (0.92 + 0.08 * c / np.maximum(grey, 1e-3)) * np.float32(stone); lift = np.zeros((n, n), np.float32)
    def lump(size, k, long=long): h, w = (max(int(metres / v), 2) for v in (size, size * long)); q = np.pad(np.random.default_rng(k + 100 * seed).normal(size=(h, w)).astype(np.float32), 2, mode='wrap'); g = np.arange(n, dtype=np.float32) / n; return cv2.remap(q, *np.meshgrid(g * w + 1.5, g * h + 1.5), cv2.INTER_CUBIC)
    wave = 0.55 * lump(0.020, 1) + 0.35 * lump(0.008, 2) + 0.2 * lump(0.0035, 3); fine = 0.6 * lump(0.002, 4) + 0.5 * lump(0.0012, 5); where = lump(0.45, 6) + 0.5 * lump(0.16, 7); gold = lump(0.6, 8) + 0.5 * lump(0.2, 9)
    out = out * (1 - dark * np.clip((lump(0.4, 10) + 0.6 * lump(0.12, 11) + 0.4 * wave - 0.5) * 1.6, 0, 0.8)[..., None])
    for k, (size, hue, cut) in enumerate(((0.11, (0.075, 0.082, 0.072), 0.55), (0.045, (0.010, 0.010, 0.011), 0.75), (0.050, (0.17, 0.18, 0.165), 0.95), (0.028, (0.012, 0.012, 0.012), 1.0), (0.022, (0.24, 0.25, 0.235), 1.15), (0.075, (0.008, 0.008, 0.009), 1.25))):
        q = lump(size, 20 + k) + 0.5 * lump(size * 0.4, 30 + k) + 0.45 * wave + 0.35 * where * (1 if k % 2 == 0 else -1); edge = (q - cut + flakes - (2 * (0.72 - dark) if max(hue) < 0.05 else 0)) * size * px * 0.30; a = np.clip(edge + 0.5, 0, 1) * np.clip(0.88 + 0.3 * fine, 0, 0.97); light = hue[0] > 0.1
        hue = np.float32(hue) * (pale / 0.25 if light else 1); shade = 0.85 + 0.16 * fine + 0.12 * wave + 0.22 * light * np.exp(-((edge - 1.5) / 1.5) ** 2); out = out * (1 - a[..., None]) + np.maximum(np.float32(hue) * shade[..., None], 0.004) * a[..., None]; lift = np.maximum(lift * (1 - 0.4 * a), 0.5 * a * light)
    def rounds_(count, small, large, kinds):
        # Each kind: its share, colour, how much brighter its rim is, how much of the stone it hides, and whether it keeps together.
        chance = np.array([q[0] * (dark / 0.72 if max(q[1]) < 0.05 else 1) for q in kinds]); chance /= chance.sum()
        for _ in range(int(count * rounds * metres ** 2)):
            size = np.clip(r.lognormal(np.log(small), 0.55), 0.003, large) * px; y0, x0 = r.integers(0, n, 2); _, hue, rim, fill, close = kinds[r.choice(len(kinds), p=chance)]; hue = np.float32(hue) * (1 if close or max(hue) < 0.05 else pale / 0.25)
            if (gold[y0, x0] < r.normal(1.3 - yellow, 0.3)) if close else (where[y0, x0] < r.normal(0, 0.6)): continue
            m = int(size * 1.6) + 3; g = np.ix_(np.arange(y0 - m, y0 + m) % n, np.arange(x0 - m, x0 + m) % n); v, u = np.mgrid[-m:m, -m:m]; q = r.uniform(0, np.pi); e = r.uniform(0.65, 1.0); way = np.arctan2(v, u)
            far = np.hypot(u * np.cos(q) + v * np.sin(q), (v * np.cos(q) - u * np.sin(q)) / e) / size * (1 + 0.05 * np.sin(way * r.integers(2, 5) + r.uniform(0, 6)) + 0.025 * np.sin(way * r.integers(5, 11) + r.uniform(0, 6))) + 0.13 * wave[g]
            edge = (1 - far) * size; band = np.exp(-((edge - 0.0022 * px) / (0.0018 * px)) ** 2); rings = 0.10 * np.sin(far * size / px / 0.001 + 0.8 * wave[g]) * (size > 0.02 * px)
            a = np.clip(edge / 1.6 + 0.5, 0, 1) * np.clip(np.clip(fill + 0.25 * fine[g] + 0.25 * wave[g], 0, 1) + rim * band, 0, 1) * 0.97; shade = 0.86 + 0.22 * fine[g] + 0.10 * wave[g] + rings
            out[g] = out[g] * (1 - a[..., None]) + np.maximum(np.float32(hue) * r.uniform(0.7, 1.15) * shade[..., None], 0.004) * (1 + 0.35 * rim * band[..., None]) * a[..., None]; lift[g] = np.maximum(lift[g] * (1 - 0.5 * a), a * (0.5 + 0.8 * band))
    rounds_(520, 0.024, 0.060, ((0.55, (0.12, 0.125, 0.11), 1.3, 0.4, 0), (0.25, (0.21, 0.215, 0.195), 0.6, 0.75, 0), (0.20, (0.012, 0.012, 0.013), 0, 0.9, 0)))
    m = min(int(len(photo) * metres / (2.0 * wide)), len(photo)); q = cv2.resize(wrapped_((photo[:m, :int(m / long)] / 255.0).astype(np.float32)).clip(0) ** 2.2, (n, n), interpolation=cv2.INTER_CUBIC); light = q.mean(2)
    # Lichen is the only thing in the photograph that is not brown.
    a = np.clip((q[..., 2] + 0.5 * (q[..., 1] - q[..., 0]) - 0.065 - 0.05 * few + 0.025 * np.clip(where, -1, 1)) / 0.05, 0, 1); out = out * (1 - a[..., None]) + np.clip(light / 0.16, 0.45, 1.6)[..., None] * pale * np.float32(hue_) * a[..., None]; lift = np.maximum(lift, a * np.clip(light / 0.2, 0, 1.2))
    rounds_(1500, 0.0075, 0.030, ((0.40, (0.33, 0.34, 0.30), 0.5, 0.75, 0), (0.24, (0.26, 0.28, 0.19), 0.5, 0.8, 0), (0.22, (0.010, 0.010, 0.011), 0, 0.95, 0), (0.125, (0.40, 0.40, 0.06), 0.1, 0.9, 1), (0.015, (0.30, 0.09, 0.02), 0, 0.9, 1)))
    if cracks:
        # Hairlines, two millimetres wide at most: where a drawn-out noise passes through nothing, and does so steeply, or they would close into rings; they come and go.
        for size, k in ((0.10, 50), (0.035, 52)):
            q = lump(size, k, 9) + 0.04 * wave; steep = np.gradient(q, axis=0); a = np.exp(-(q / (np.abs(steep) + 1e-5) / px / 0.0009) ** 2) * np.clip(2.5 * (lump(3 * size, k + 1, 3) + cracks - 1), 0, 1) * np.clip(np.abs(steep) * size * px - 0.5, 0, 1); out = out * (1 - 0.92 * a[..., None]); lift = lift * (1 - a) - 1.5 * a
    return out, lift


def scanned(path, photo, seed=9, n=4096, tint=(1, 1, 1), **k):
    """What scan.py saw of a rock, grown over (see `grown`), as a stuff that repeats: its material, and how far it stands out by the place in the picture, in metres."""
    q = np.load(path); size = float(q['size'])
    c = wrapped((q['color'] / np.float32(255)) ** 2.2); arm = wrapped(q['arm']); normal = wrapped(q['normal'] / np.float32(127.5) - 1); high = q['high']; small = cv2.resize(high, (512, 512), interpolation=cv2.INTER_AREA); wide = cv2.resize(cv2.GaussianBlur(small, (0, 0), 0.55 / size * 512, borderType=cv2.BORDER_REFLECT), (n, n), interpolation=cv2.INTER_CUBIC); close = cv2.resize(cv2.GaussianBlur(cv2.resize(high, (1024, 1024), interpolation=cv2.INTER_AREA), (0, 0), 0.09 / size * 1024, borderType=cv2.BORDER_REFLECT), (n, n), interpolation=cv2.INTER_CUBIC); high = wrapped(0.10 * np.clip(high - wide, -0.16, 0.16) + 0.8 * np.clip(high - close, -0.025, 0.02))
    # The picture's own slant goes, as the shape it is laid on has its own.
    normal[..., :2] -= cv2.resize(cv2.GaussianBlur(cv2.resize(normal, (512, 512), interpolation=cv2.INTER_AREA), (0, 0), 0.3 / size * 512), (n, n))[..., :2]; normal[..., 2] = np.maximum(normal[..., 2], 0.25); normal /= np.linalg.norm(normal, axis=2, keepdims=True)
    c, lift = grown(c, size, photo, seed, **k); c = c * np.float32(tint) * (0.35 + 0.65 * arm[..., :1] / 255.0); arm[..., 1] = np.clip(arm[..., 1], 150, 245); arm[..., 2] = 0
    # Lichen lies a millimetre thick.
    lift = cv2.GaussianBlur(lift, (0, 0), 0.8); step = 2 * size / n; normal[..., 0] -= 0.0011 * (np.roll(lift, -1, 1) - np.roll(lift, 1, 1)) / step; normal[..., 1] += 0.0011 * (np.roll(lift, -1, 0) - np.roll(lift, 1, 0)) / step; normal /= np.linalg.norm(normal, axis=2, keepdims=True)
    return {'color': glb.png(glb.srgb(c)), 'normal': glb.png((normal * 127.5 + 128).astype(np.uint8)), 'rough': glb.png(arm.astype(np.uint8))}, high, size


def halved(v, n, t, some=None):
    """Every triangle, or `some`, in four."""
    if some is not None: v, n, q = halved(v, n, t[some]); return v, n, np.concatenate([q, t[~some]])
    e = np.sort(np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]]), 1); u, i = np.unique(e, axis=0, return_inverse=True); i = i.reshape(3, -1) + len(v); v = np.concatenate([v, v[u].mean(1)]); n = np.concatenate([n, n[u].mean(1)]); n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-9
    return v, n, np.concatenate([np.stack(q, 1) for q in ((t[:, 0], i[0], i[2]), (t[:, 1], i[1], i[0]), (t[:, 2], i[2], i[1]), (i[0], i[1], i[2]))])


def clad(mesh, scan, planes, angle, much=1.0):
    """A block's bare surface, places, normals and triangles, which was cut by `planes`, with a scanned rock's laid on each of its faces, turned by `angle` or along the layers that lie across it: its colours and its ledges, one on the other.
    It is finer where an eye at 0 can see it."""
    material, high, size = scan; v, n, t = mesh; c = v[t].mean(1); q = n[t].sum(1); some = (q * c).sum(1) < 0.3 * np.linalg.norm(q, axis=1) * np.linalg.norm(c, axis=1)
    # Which way a place faces, evened out over a few centimetres, so that its picture does not change from one triangle to the next.
    for _ in range(8): w = n[t].sum(1); n = np.zeros_like(n); [np.add.at(n, t[:, j], w) for j in range(3)]; n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-9
    v, n, t = halved(v, n, t, some); out = np.array([p[1] for p in planes], float); out /= np.linalg.norm(out, axis=1, keepdims=True)
    e = np.cross((0, 1.0, 0), out); flat = np.linalg.norm(e, axis=1) < 0.35; e[flat] = np.cross(out[flat], (0, 0, 1.0)); e /= np.linalg.norm(e, axis=1, keepdims=True); g = np.cross(out, e); r = np.random.default_rng(3).uniform(size=(len(out), 2))
    angles = [np.radians(angle)] * len(out) if np.ndim(angle) == 0 else [np.arctan2(w @ g[k], w @ e[k]) for k, w in enumerate(np.cross(out, angle))]
    def place(p, k): x, y = p @ e[k], -p @ g[k]; c, s = np.cos(angles[k]), np.sin(angles[k]); return np.stack([(c * x - s * y) / size, (s * x + c * y) / size], 1) + r[k]
    near = np.maximum(n @ out.T, 0) ** 14 + 1e-9; near /= near.sum(1, keepdims=True); m = len(high); lift = np.zeros(len(v))
    for k in range(len(out)): on = near[:, k] > 0.01; lift[on] += near[on, k] * map_coordinates(high, np.mod(place(v[on], k)[:, ::-1], 1).T * m, order=1, mode='grid-wrap') * (0.4 if out[k, 1] > 0.8 else 1)
    p = v + n * (much * lift)[:, None]; side = np.argmax(n[t].sum(1) @ out.T, 1); q = np.zeros_like(p); face = np.cross(p[t[:, 1]] - p[t[:, 0]], p[t[:, 2]] - p[t[:, 0]]); [np.add.at(q, t[:, j], face) for j in range(3)]; q /= np.linalg.norm(q, axis=1, keepdims=True) + 1e-9; vs, ns, uvs, ts, count = [], [], [], [], 0
    for k in np.unique(side):
        used, index = np.unique(t[side == k], return_inverse=True); vs.append(p[used]); ns.append(q[used]); uvs.append(place(v[used], k)); ts.append(index.reshape(-1, 3) + count); count += len(used)
    return np.concatenate(vs), np.concatenate(ns), np.concatenate(uvs), np.concatenate(ts), material


def hewn(b, planes, bed, seed, d, inside):
    """The block that `planes` cut in `b`, by itself and fine, as `clad` takes it: along its layers, which lie across `bed[0]` and are about `bed[1]` metres thick, it broke in ledges `bed[2]` deep; open where it lies inside the volume `inside`."""
    a = b; on = b.cut(planes, 1e-6) > -b.d; span = [np.flatnonzero(on.any(tuple(j for j in range(3) if j != 2 - k))) for k in range(3)]; low, high = (np.array([a[q] for a in span]) * b.d + b.low for q in (0, -1)); b = Block(low - 4 * d, high + 4 * d, d); f = b.cut(planes, 0.25 * d)
    m = np.array(bed[0], float); m /= np.linalg.norm(m); s = (m[0] * b.x + m[1] * b.y + m[2] * b.z) / bed[1] + 0.35 * b.noise(6 * bed[1], seed); s += 0.30 * np.sin(2.3 * s) + 0.17 * np.sin(5.9 * s + 1); s -= np.floor(s); s = np.minimum(s / 0.86, (1 - s) / 0.14)
    f -= bed[2] * s * np.clip(0.6 + 0.8 * b.noise(5 * bed[1], seed + 1), 0.1, 1.6); f -= 0.25 * bed[2] * np.floor(np.clip(1.5 + 1.4 * b.noise((0.30, 0.42, 0.30), seed + 2, 3), 0, 4)); f -= 0.004 * b.noise(0.07, seed + 3, 2)
    v, n, _, t, _ = b.mesh(f, None); t = t[map_coordinates(inside, ((v[t].mean(1) - a.low) / a.d)[:, ::-1].T, order=1, mode='nearest') <= 0]; used, t = np.unique(t, return_inverse=True); return v[used], n[used], t.reshape(-1, 3).astype(np.int32)


def joined(*meshes):
    """Meshes of one material as one."""
    v, n, uv, t, material = zip(*meshes); start = np.cumsum([0] + [len(q) for q in v]); return np.concatenate(v), np.concatenate(n), np.concatenate(uv), np.concatenate([q + i for q, i in zip(t, start)]), material[0]


def powder(textures, name='Snow010A'):
    """The grain of photographed snow: a white material with its normals, its hollows darker as less of the sky gets into them, and its heights about their middle."""
    read = lambda k: cv2.imread(f'{textures}/../ambientcg/{name}/{name}_2K-JPG_{k}.jpg'); high = read('Displacement')[..., 0].astype(np.float32) / 255
    # Hollows from half a centimetre to four wide: 0.9 m of snow to the picture.
    within = lambda metres: cv2.GaussianBlur(high, (0, 0), metres / 0.9 * len(high), borderType=cv2.BORDER_REFLECT); deep = sum(k * (lambda q: np.clip(q / q.std(), -3, 1.5))(high - within(m)) for m, k in ((0.004, 0.015), (0.012, 0.018), (0.04, 0.016)))
    return {'color': glb.png(glb.srgb(np.exp(np.minimum(deep - 0.05, 0.06))[..., None] * np.float32(SNOW['factor']))), 'normal': glb.png(read('NormalGL')[..., ::-1].copy()), 'roughness': SNOW['roughness']}, high - high.mean()


def outside(mesh, boxes):
    """What of a mesh lies in none of `boxes`, each from its lowest corner to its highest."""
    v, n, uv, t, material = mesh; c = v[t].mean(1); return v, n, uv, t[~np.any([((c > low) & (c < high)).all(1) for low, high in boxes], 0)], material


def strewn(mesh, high, tile, much):
    """A mesh in four times the triangles, moved out by the snow's own unevenness, `much` from its lowest to its highest."""
    v, n, _, t, material = mesh; v, n, t = halved(v, n, t); w = np.abs(n) ** 4; w /= w.sum(1, keepdims=True); m = len(high)
    out = sum(w[:, k] * map_coordinates(high, np.mod(np.stack([flip * v[:, c] / tile + 0.61 * k, v[:, a] / tile + 0.37 * k]), 1) * m, order=1, mode='grid-wrap') for k, (a, c, flip) in enumerate(((2, 1, -1), (0, 2, 1), (0, 1, -1))))
    v = v + n * (much * out)[:, None]; q = np.zeros_like(v); face = np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]]); [np.add.at(q, t[:, j], face) for j in range(3)]; return boxed(v, q / (np.linalg.norm(q, axis=1, keepdims=True) + 1e-9), t, material, tile)


def turned(yaw, pitch, roll):
    """camera.zig's: degrees to the right, up, and clockwise."""
    y, p, r = np.radians((yaw, pitch, roll)); return np.array([[np.cos(y), 0, -np.sin(y)], [0, 1, 0], [np.sin(y), 0, np.cos(y)]]) @ np.array([[1, 0, 0], [0, np.cos(p), -np.sin(p)], [0, np.sin(p), np.cos(p)]]) @ np.array([[np.cos(r), np.sin(r), 0], [-np.sin(r), np.cos(r), 0], [0, 0, 1]])


def seen(eye, fov, bend, x, y, far):
    """camera.zig's: the place `far` off that a picture of 1920 by 1080 shows at `x`, `y`, from an eye at 0 turned by `eye`."""
    a = 16 / 9; u, v = x / 960 - 1, 1 - y / 540; by = (1 + bend * ((u * u * a * a + v * v) / (1 + a * a) - 1)) * np.tan(np.radians(fov / 2)); d = np.array([u * by * a, v * by, -1.0]); return eye @ d / np.linalg.norm(d) * far


# Of the camera of rock_gully: its field of view, up and down, and how it bends.
LENS = (74.6, 0.04)
# Where it was 14 frames in and how it turned, from where it was 72 frames in: a metre to the left, which tells how far off things are there.
BESIDE = (np.array([-0.839, 0.067, -0.193]), turned(-33.60, 8.48, -10.69))


def crack_planes():
    """The blocks of `crack` by the planes that cut them, each through three places in the picture 72 frames in, so many metres off."""
    eye = turned(0, 30, 8); at = lambda *p: seen(eye, *LENS, *p)
    def face(a, b, c, away=False):
        a, b, c = (at(*q) if len(q) == 3 and max(q) > 9 else np.array(q, float) for q in (a, b, c)); n = np.cross(b - a, c - a); n /= np.linalg.norm(n); return a, n if (n @ a < 0) != away else -n
    def over(a, b, steep):
        # What lies behind an edge, out of sight from below: up by `steep` a metre, away from the eye.
        a, b = at(*a), at(*b); m = (a + b) / 2; back = np.array([m[0], 0, m[2]]); back /= np.linalg.norm(back); n = np.cross(b - a, back + [0, steep, 0]); return a, n / np.linalg.norm(n) * np.sign(n[1])
    back = lambda z: (np.array([0, 0, z]), np.array([0, 0, -1.0])); below = lambda y: (np.array([0, y, 0]), np.array([0, -1.0, 0]))
    # The plane that is an edge on to the eye, facing the picture's right.
    def wide(a, b): n = np.cross(at(*a, 1.0), at(*b, 1.0)); n /= np.linalg.norm(n); return n * np.sign(n[0])
    lead = [face((650, 440, 1.52), (600, 690, 1.13), (480, 470, 2.10)), (*face((735, 232, 3.60), (560, 268, 4.00), (650, 440, 1.52)), 0.3), (np.array([-1.139, 0.895, -1.203]), np.array([0.722, 0.368, 0.586]), 0.1), face((650, 440, 1.42), (600, 690, 1.13), (885, 770, 2.25)), (*face((735, 232, 3.60), (860, 450, 2.60), (650, 440, 1.46)), 0.3), below(at(600, 770, 1.12)[1] - 0.04),
        over((560, 255, 4.00), (735, 218, 3.62), 0.05), over((735, 218, 3.62), (870, 312, 3.60), 0.1), (at(874, 325, 3.45), wide((874, 325), (892, 780))), over((100, 565, 1.68), (480, 288, 3.00), 0.35), back(-4.8)]
    slab = [face((884, 345, 4.54), (884, 550, 2.38), (1035, 550, 2.15)), (*face((885, 550, 2.38), (1035, 550, 2.15), (990, 820, 2.42)), 0.5), face((985, 415, 3.10), (1040, 600, 2.05), (1047, 520, 4.6)), face((1040, 600, 2.05), (1063, 840, 2.42), (1075, 700, 4.6)), over((880, 325, 4.70), (985, 415, 3.10), 0.1), back(-5.0), (at(780, 325, 4.6), -wide((780, 325), (820, 780)))]
    # Where the one below ends on the left, as the camera saw it from beside.
    aside = np.cross(seen(BESIDE[1], *LENS, 955, 470, 1.0), seen(BESIDE[1], *LENS, 915, 800, 1.0)); aside = BESIDE[0], aside / np.linalg.norm(aside) * np.sign(aside @ BESIDE[1] @ [-1, 0, 0])
    # Below the ledge a face that leans out, and right of a crack in it another that stands a hand's width before it.
    foot = [(np.array([-1.137, 0.074, -1.289]), np.array([0.745, -0.582, 0.326])), over((20, 745, 1.43), (300, 765, 1.50), 0.12), aside, (at(610, 800, 1.4), wide((640, 790), (590, 1075))), back(-2.6)]
    sill = [(np.array([-0.732, 0.253, -1.213]), np.array([0.577, -0.608, 0.545])), over((308, 765, 1.34), (640, 780, 1.44), 0.2), (at(308, 780, 1.35), -wide((308, 780), (533, 983))), (at(610, 800, 1.4), wide((640, 790), (590, 1075))), back(-2.6)]
    strip = [face((1085, 330, 2.80), (1190, 680, 3.38), (1110, 560, 5.2)), face((1090, 350, 2.72), (1190, 675, 3.36), (1250, 360, 2.55)), over((1085, 330, 2.80), (1255, 355, 2.55), 0.5), back(-6.0), (at(1275, 355, 2.55), wide((1275, 355), (1455, 850)))]
    right = [face((1262, 360, 2.48), (1440, 850, 3.49), (1330, 560, 5.2)), face((1330, 300, 2.10), (1700, 970, 2.66), (1905, 240, 1.38)), over((1290, 285, 2.22), (1460, 192, 1.71), 0.95), over((1460, 192, 1.71), (1910, 225, 1.37), 0.95), back(-5.0)]
    stop = [face((985, 385, 4.46), (1075, 360, 3.62), (1040, 475, 3.47)), face((990, 480, 3.60), (1100, 460, 3.30), (1045, 505, 4.6)), over((980, 372, 4.52), (1090, 350, 3.55), 0.15), back(-5.4), (at(1130, 420, 3.4), wide((1110, 340), (1140, 480))), (at(950, 420, 3.9), -wide((940, 360), (965, 480)))]
    tower = [face((1010, 180, 12.5), (1060, 20, 15.0), (1230, 190, 10.0)), face((1010, 180, 12.5), (1050, 15, 15.0), (1015, 90, 19.0)), over((1050, -10, 15.3), (1330, 0, 12.5), 0.8), face((1330, 0, 12.5), (1375, 150, 9.5), (1390, 60, 17.0)), back(-15.5)]
    side = lambda x, y, far, a, b, s: (at(x, y, far), s * wide(a, b))
    spire = [face((868, 196, 5.0), (908, 190, 5.0), (960, 322, 4.7)), side(908, 190, 5.0, (908, 190), (974, 305), 1), side(868, 196, 5.0, (868, 196), (952, 330), -1), over((868, 196, 5.0), (908, 190, 5.0), 0.3), back(-6.2), below(1.2)]
    nub = [face((948, 226, 8.3), (978, 174, 8.3), (1006, 205, 8.5)), side(948, 226, 8.3, (948, 226), (962, 178), -1), over((958, 180, 8.3), (1002, 188, 8.5), 0.3), side(1010, 200, 8.5, (1010, 188), (990, 260), 1), back(-10.0), below(4.2)]
    # Ribs that run down the right one, each between two faces that meet in an edge from `a` to `b`, so far before its plane; `l` and `r` are where they go into it.
    def on(x, y, near=0.0): (q, n), ray = right[1], at(x, y, 1.0); return x, y, (q @ n) / (ray @ n) - near
    def rib(a, b, l, r, near=0.08): a, b = on(*a, near), on(*b, near); return [face(a, b, on(*l, -0.12)), face(a, b, on(*r, -0.02)), over(a, on(*r, -0.02), 0.6), back(-5.0)]
    ribs = dict(rib_a=rib((1277, 545), (1425, 855), (1240, 700), (1420, 690)), rib_b=rib((1350, 640), (1490, 800), (1385, 770), (1500, 690), 0.06))
    return at, dict(lead=lead, slab=slab, foot=foot, sill=sill, strip=strip, right=right, stop=stop, tower=tower, spire=spire, nub=nub) | ribs


def drift():
    """The snow left of the rocks of `crack`, by its height: a bank blown up against them with a hollow before them, and a hillside behind. Heights over the way
    round (0 along -z, to the right) and the logarithm of the way off, from places in the pictures 14 and 72 frames in."""
    from scipy.interpolate import RBFInterpolator
    late = turned(0, 30, 8); at = lambda p: BESIDE[0] + seen(BESIDE[1], *LENS, *p)
    q = np.array([at(p) for p in (
        # The near bank from its brow down, and the ground before it.
        (1000, 110, 2.05), (930, 220, 1.80), (780, 330, 2.05), (830, 250, 2.05), (720, 350, 2.40), (860, 150, 2.45), (780, 200, 2.90), (900, 300, 1.42), (900, 380, 1.22), (900, 460, 1.12), (900, 540, 1.13), (900, 620, 1.22), (890, 700, 1.30), (840, 420, 1.38), (840, 540, 1.20), (830, 640, 1.08), (780, 460, 1.72), (780, 560, 1.30), (770, 660, 1.06),
        (720, 440, 2.05), (720, 540, 1.42), (720, 640, 1.20), (720, 740, 0.92), (660, 460, 2.28), (660, 540, 1.59), (660, 620, 1.50), (660, 740, 1.00), (600, 420, 2.73), (600, 500, 2.17), (600, 580, 1.96), (600, 660, 1.74), (600, 740, 1.27), (640, 345, 2.80),
        (720, 860, 0.88), (780, 860, 0.92), (840, 900, 0.98), (660, 900, 0.96), (940, 835, 1.56), (1060, 835, 1.75), (940, 880, 1.25), (880, 940, 0.98), (1000, 920, 1.28), (1060, 930, 1.38), (1180, 930, 1.55), (1240, 980, 1.35), (820, 980, 0.88), (1000, 980, 1.08), (900, 1000, 0.92), (1100, 1050, 1.08),
        # The slope that runs down and away behind it, and the hillside above.
        (540, 420, 2.95), (540, 540, 2.63), (540, 620, 2.24), (540, 700, 2.04), (480, 460, 3.10), (480, 580, 2.87), (480, 660, 2.54), (480, 740, 2.34), (420, 540, 3.40), (420, 620, 3.25), (420, 700, 2.82), (420, 770, 2.62), (300, 640, 4.05), (300, 740, 3.92), (180, 660, 5.00), (180, 740, 4.75),
        (540, 900, 1.50), (460, 980, 1.70), (20, 560, 5.80), (60, 620, 5.60), (-150, 620, 5.40), (-300, 680, 5.20),
        # Past its edge it falls to the valley: hidden, a little under the lines of sight.
        (20, 660, 9.0), (200, 700, 9.0), (-150, 730, 9.0), (-300, 800, 9.0), (20, 780, 18.0), (200, 800, 18.0), (-150, 900, 18.0), (-300, 960, 18.0), (380, 600, 9.0), (380, 640, 18.0),
        (690, 290, 4.20), (700, 250, 6.50), (700, 200, 12.00), (740, 110, 16.50), (860, 60, 17.50), (620, 150, 15.00))]
        + [seen(late, *LENS, *p) for p in ((300, 335, 7.0), (120, 310, 7.0), (100, 250, 12.0), (20, 60, 16.0), (180, 20, 18.0), (300, 190, 17.0), (420, 300, 15.0))]
        # Under the rocks and to the right, where nothing of it is seen; and all about behind the eye.
        + [(0.3, -1.7, -2.0), (1.0, -1.7, -1.0), (0.2, -1.7, -4.5), (3.5, -1.7, -3.5), (1.5, -1.8, 1.5), (0, -1.6, 2.5), (-1.5, -1.6, 2.2), (-5, -2.4, 4.0), (-9, -3.0, 6.0), (0, -2.5, 9.0), (6, -2.5, 4.0), (3.0, 0.5, -14.0)])
    way = lambda x, z: np.stack([1.6 * np.arctan2(x, -z), np.log(np.maximum(np.hypot(x, z), 0.35))], -1); flat = way(q[:, 0], q[:, 2]); wrap = np.concatenate([flat, flat + [1.6 * 2 * np.pi, 0], flat - [1.6 * 2 * np.pi, 0]])
    a, l = np.meshgrid(np.linspace(-np.pi, np.pi, 721), np.linspace(np.log(0.35), np.log(24), 460), indexing='ij'); h = RBFInterpolator(wrap, np.tile(q[:, 1] / np.exp(flat[:, 1]), 3), kernel='thin_plate_spline', smoothing=6e-3)(np.stack([1.6 * a.ravel(), l.ravel()], 1)).reshape(a.shape) * np.exp(l)
    # Blown into long waves and lumps, each as large as it is far off, and a slide's crumbs on the hillside.
    r = np.random.default_rng(31); wave = lambda n, m: zoom(np.concatenate([w := r.normal(size=(n, m)), w[:1]]), (a.shape[0] / (n + 1), a.shape[1] / m), order=3)[:a.shape[0], :a.shape[1]]
    h += np.exp(l) * (0.012 * wave(26, 9) + 0.003 * wave(50, 34) + 0.0022 * wave(150, 90)); mid = at((740, 90, 16.0)); far = np.hypot(np.exp(l) * np.sin(a) - mid[0], (-np.exp(l) * np.cos(a) - mid[2]) * 0.8)
    h += 0.30 * np.clip(wave(230, 150) - 0.7, 0, 1.6) * np.exp(-(far / 1.8) ** 2); return a, l, h.astype(np.float32)


def crack_shapes():
    """`crack` without its surfaces, which takes much room and no pictures: by name the places, normals and triangles of each block, of the pieces of snow, and of what shades it all."""
    b = Block((-4.2, -1.7, -6.6), (3.2, 5.2, 0.7), 0.024); at, planes = crack_planes(); beyond = {k: planes.pop(k) for k in ('tower', 'nub')}; cut = {k: b.cut(p, 0.004) for k, p in planes.items()}
    lump = b.noise(0.22, 7, 3); grain = b.noise(0.05, 8, 2)
    # The ground: up into the gap, a trench trodden in its middle; the bank on the left is `drift`'s.
    from scipy.interpolate import RBFInterpolator
    q = np.array([at(*p) for p in ((1050, 510, 4.1), (1050, 590, 3.14), (1100, 590, 3.17), (1180, 700, 2.95), (1130, 760, 2.68), (1060, 760, 2.55), (1100, 860, 2.30), (1090, 950, 2.22), (1110, 1050, 2.12), (1220, 860, 2.62), (1220, 950, 2.42), (1250, 1050, 2.20), (1240, 700, 3.45), (1330, 790, 3.50), (1440, 870, 3.45), (1460, 960, 3.05), (1560, 980, 2.85), (1700, 1050, 2.55), (1400, 1050, 2.32), (850, 1000, 2.6), (900, 800, 3.0))]
        + [(0, -0.9, -0.9), (1, -1.0, -0.5), (0.3, -1.0, 0.3), (2.2, -1.0, -0.4), (-1.1, -0.31, -1.01), (-1.09, -0.22, -1.26), (-1.22, -0.17, -1.53), (-0.85, -0.36, -0.55), (-0.8, -0.55, 0.0), (0.5, 2.3, -5.2), (-1.5, 2.3, -5.2), (2.4, 2.3, -5.2)])
    ground = gaussian_filter(RBFInterpolator(q[:, [0, 2]], q[:, 1], kernel='linear', smoothing=0.02)(np.stack([g.ravel() for g in np.broadcast_arrays(b.x[0], b.z[:, 0])], 1)).reshape(b.shape[0], 1, b.shape[2]), (4, 0, 4)).astype(np.float32); steep = 1 / np.sqrt(1 + sum(g ** 2 for g in np.gradient(ground, b.d, axis=(0, 2))))
    ground = smax(np.minimum(ground, 2.2), -0.9, 0.25); bank = np.clip((-1.05 - 0.25 * np.clip((-0.6 - b.z) / 0.3, 0, 1) + 0.12 * b.noise((0.7, 50, 0.7), 16) - b.x) / 1.0, 0, 1); bank = bank * bank * (3 - 2 * bank); ground = ground - 2 * bank
    side = np.clip((-0.13 - b.x) / 0.35, 0, 1); ground = np.where(bank > 0, ground, ground - 0.30 * side) - 0.12 * np.exp(-((b.x - at(1040, 800, 2.35)[0]) / 0.22) ** 2) * np.exp(-((b.z - at(1040, 800, 2.35)[2]) / 0.5) ** 2); snow = (ground - b.y) * steep + 0.012 * lump + 0.055 * (0.8 - np.abs(b.noise((0.30, 0.5, 0.22), 14))) + 0.026 * (np.abs(b.noise(0.11, 15)) - 0.7) + 0.009 * (np.abs(b.noise(0.05, 17)) - 0.7)
    def heap(p, size): return 1 - np.sqrt(((b.x - p[0]) / size[0]) ** 2 + ((b.y - p[1]) / size[1]) ** 2 + ((b.z - p[2]) / size[2]) ** 2)
    dug = np.maximum.reduce([s[1] * heap(at(*p), s) for p, s in (((820, 1010, 1.95), (0.40, 0.52, 0.42)), ((790, 880, 1.82), (0.25, 0.27, 0.27)), ((935, 960, 2.15), (0.34, 0.36, 0.36)), ((700, 1085, 1.62), (0.25, 0.30, 0.28)), ((1010, 1050, 2.24), (0.30, 0.28, 0.38)))])
    # Thrown up in lumps with creases between them, large and small.
    burst = 0.045 * (0.6 - np.abs(b.noise((0.24, 0.34, 0.24), 21))) + 0.030 * (0.6 - np.abs(b.noise((0.10, 0.15, 0.10), 22))) + 0.016 * (0.6 - np.abs(b.noise(0.05, 23))) + 0.010 * grain; snow = smax(snow, dug + burst, 0.03) + 0.003 * grain
    # Lumps of it hang over their edges: where in the picture, how far off and how large there.
    over = np.array(((575, 260, 5.00, 22, 13), (620, 238, 4.60, 26, 26), (660, 228, 4.20, 24, 29), (698, 218, 3.90, 24, 35), (728, 215, 3.72, 26, 44), (762, 206, 3.80, 36, 49), (792, 215, 3.85, 36, 58), (812, 246, 3.80, 30, 49), (832, 276, 3.72, 26, 44), (824, 302, 3.52, 16, 26), (850, 322, 3.50, 16, 38), (864, 346, 3.45, 8, 26),
            (848, 206, 4.90, 34, 24), (886, 184, 5.25, 30, 20), (918, 186, 5.30, 26, 20), (936, 214, 5.30, 18, 30), (955, 250, 5.20, 20, 28), (888, 256, 4.75, 34, 32), (902, 298, 4.65, 38, 30), (872, 236, 4.85, 34, 26), (936, 300, 4.55, 16, 28), (946, 346, 4.35, 14, 26), (962, 384, 3.90, 10, 24), (974, 408, 3.65, 6, 14),
            (1004, 292, 4.90, 34, 34), (998, 330, 4.65, 36, 32), (1036, 326, 4.25, 30, 24), (982, 362, 4.45, 18, 18), (1066, 330, 3.80, 12, 14), (1078, 362, 3.55, 7, 18), (1086, 296, 3.75, 24, 22), (1082, 316, 3.60, 16, 16), (1122, 292, 3.35, 30, 26), (1162, 290, 3.10, 30, 26), (1160, 322, 2.85, 22, 18), (1202, 292, 2.90, 30, 28), (1234, 294, 2.72, 28, 30), (1242, 330, 2.58, 14, 22), (1252, 352, 2.52, 7, 10), (1266, 298, 2.50, 24, 26), (1276, 318, 2.38, 10, 12),
            (1292, 262, 2.35, 32, 30), (1304, 222, 2.45, 34, 32), (1342, 212, 2.30, 40, 38), (1336, 252, 2.08, 26, 18), (1402, 188, 2.12, 42, 40), (1390, 226, 1.90, 24, 18), (1462, 168, 1.95, 42, 36), (1504, 160, 1.92, 46, 42), (1564, 158, 1.88, 50, 42), (1628, 166, 1.80, 52, 42), (1694, 180, 1.72, 54, 42), (1764, 196, 1.65, 56, 42), (1836, 212, 1.58, 58, 42), (1910, 226, 1.50, 60, 42),
            (1284, 74, 3.65, 16, 28), (1296, 112, 3.65, 18, 24), (1306, 148, 3.60, 18, 20), (1330, 128, 3.60, 8, 14)))
    aloft = np.array(((1024, 76, 14.2, 14, 20), (1018, 108, 13.8, 11, 18), (1030, 146, 13.2, 15, 16), (1016, 166, 12.8, 12, 10), (1000, 178, 8.45, 16, 8), (975, 172, 8.35, 18, 10)))
    def hung(b, f, some):
        # A ridge from each to the next, where that is near: round above, and broken off almost flat below, where the wind has eaten it away from the rock.
        lump, crease, grain, crumb = b.noise(0.22, 7, 3), b.noise(0.09, 71), b.noise(0.05, 8, 2), b.noise(0.022, 9, 2); q = np.array([at(x, y, far + 0.012) for x, y, far, _, _ in some])
        size = np.array([[np.linalg.norm(at(x + p, y + r, far) - at(x, y, far)) for p, r in ((1.35 * wide, 0), (0, 1.35 * tall))] for x, y, far, wide, tall in some]); out = np.full(f.shape, -1, np.float32)
        for i, c in enumerate(q):
            j = min(i + 1, len(q) - 1); way = q[j] - c; far = np.linalg.norm(way); way = way * (far < 1.9 * (size[i].max() + size[j].max())); ends = np.array([c, c + way]); most = 1.5 * max(size[i].max(), size[j].max())
            g = tuple(slice(*np.clip(((np.array((ends[:, k].min() - most, ends[:, k].max() + most)) - b.low[k]) / b.d).astype(int), 0, b.shape[2 - k])) for k in (2, 1, 0))
            if 0 in out[g].shape: continue
            o = [b.x[:, :, g[2]] - c[0], b.y[:, g[1]] - c[1], b.z[g[0]] - c[2]]; t = np.clip(sum(a * w for a, w in zip(o, way)) / max(way @ way, 1e-9), 0, 1); w, h = (size[i, k] * (1 - t) + size[j, k] * t for k in (0, 1)); o = [a - k * t for a, k in zip(o, way)]; small = np.minimum(w, h)
            ball = (1 - np.sqrt((o[0] / w) ** 2 + (o[1] / h) ** 2 + (o[2] / np.maximum(w, 0.8 * h)) ** 2)) * small; out[g] = smax(out[g], smin(ball, o[1] + 0.62 * h + 0.12 * h * crease[g] + 0.006 * crumb[g], 0.006).astype(np.float32), 0.05)
        return smax(f, out + np.clip(out + 0.1, 0, 0.1) * (0.25 * lump + 0.08 * (0.6 - np.abs(crease)) + 0.02 * grain), 0.03)
    # The great cushion that hangs over the right one.
    size = (1.05, 0.62, 0.72); cap = heap(at(1800, 75, 2.62), size) * size[1] + 0.10 * b.noise((0.55, 0.40, 0.55), 31) + 0.045 * (np.abs(b.noise((0.36, 0.22, 0.36), 32)) - 0.7) + 0.018 * lump + 0.004 * grain
    white = np.maximum(snow, cap)
    # What is near is finer: the edges with what hangs over them, the heap, and pillows on the ledge of the left one, thick in the middle, thin at the rim and nearly flat below.
    def window(some, d):
        # The room those lumps take up, in finer steps, and the snow that is there.
        q, w = np.array([at(*p[:3]) for p in some]), np.array([np.linalg.norm(at(*p[:3]) - at(p[0] + max(p[3:]), *p[1:3])) for p in some])[:, None]; return finer(b, white, (q - 1.3 * w).min(0) - 0.05, (q + 1.3 * w).max(0) + 0.05, d)
    parts = []
    for some, d in ((over[:24], 0.018), (over[24:41], 0.014), (over[41:], 0.010)): c, f = window(some, d); parts.append((c, hung(c, f, some)))
    # The heap and the way up into the gap, with bits of the wind's slab broken over them.
    c, f = window(((800, 950, 1.80, 240, 0), (640, 1060, 1.45, 160, 0), (1050, 540, 3.6, 40, 0), (1260, 720, 3.5, 40, 0), (1690, 1060, 2.5, 60, 0), (1900, 1075, 2.45, 40, 0)), 0.011); f += 0.007 * (0.6 - np.abs(c.noise(0.030, 24))) + 0.0025 * c.noise(0.014, 25)
    r = np.random.default_rng(6); lie = np.array([at(*p) for p in zip(np.concatenate([r.uniform(600, 1000, 150), r.uniform(1080, 1600, 14)]), np.concatenate([r.uniform(770, 1080, 150), r.uniform(700, 1080, 14)]), np.full(164, 1.0))]); steps = np.arange(1.0, 3.8, 0.012)[:, None, None] * lie[None]
    deep = map_coordinates(f, ((steps - c.low) / c.d)[..., ::-1].reshape(-1, 3).T, order=1, cval=-1).reshape(steps.shape[:2]) > 0; hit = deep.any(0); size = np.clip(r.lognormal(np.log(0.020), 0.5, 164), 0.010, 0.060) * np.where(np.arange(164) < 150, 1, 1.6); f = chips(c, f, steps[deep.argmax(0), np.arange(164)][hit], size[hit], 7)
    parts.append((c, f)); near = [(c.low + 0.03, c.low + c.d * np.array(c.shape[::-1]) - 0.03) for c, _ in parts]
    def pillow(p, size, torn=9.0):
        c = Block(p - np.array(size) * 1.15, p + np.array(size) * 1.15, 0.007); bulge = 1 - ((c.x - p[0]) / size[0]) ** 2 - ((c.z - p[2]) / size[2]) ** 2; rough = c.noise(0.05, 72, 3); long = c.noise((0.20, 0.05, 0.05), 73, 2)
        f = smin(p[1] + size[1] * (bulge + 0.05 * long) - c.y, c.y - p[1] + size[1] * (0.45 * bulge + 0.05 * long), 0.006); return c, smin(f, p[0] + torn * size[0] + 0.022 * rough + 0.10 * (c.y - p[1]) - c.x, 0.008)
    parts += [pillow(np.array([-1.154, 0.455, -0.908]), (0.16, 0.17, 0.23)), pillow(np.array([-0.813, 0.390, -1.019]), (0.27, 0.19, 0.19), 0.72)]
    # The crag beyond, larger and farther than it looks.
    far_off = Block((-2.5, 3.6, -16.0), (8.5, 16.0, -4.6), 0.07); parts.append((far_off, hung(far_off, np.full(far_off.shape, -1, np.float32), aloft)))
    a, l, h = drift(); p = np.stack([np.exp(l) * np.sin(a), h, -np.exp(l) * np.cos(a)], -1); d = np.cross(np.gradient(p, axis=0), np.gradient(p, axis=1)); d *= np.sign(d[..., 1:2]); d /= np.linalg.norm(d, axis=2, keepdims=True)
    n, m = a.shape; k = np.arange(n * m).reshape(n, m); t = np.concatenate([np.stack([k[:-1, :-1], k[1:, 1:], k[1:, :-1]], 2).reshape(-1, 3), np.stack([k[:-1, :-1], k[:-1, 1:], k[1:, 1:]], 2).reshape(-1, 3)]); p, d = p.reshape(-1, 3), d.reshape(-1, 3); q = t[len(t) // 3]
    slope = (p, d, p[:, [0, 2]], t if np.cross(p[q[1]] - p[q[0]], p[q[2]] - p[q[0]]) @ d[q[0]] > 0 else t[:, ::-1], None)
    # Close by it is cut from a volume instead: on the steep side of the bank the rings' triangles are long and thin, and the grain of the snow combs them into hair.
    c = Block((-4.0, -2.0, -4.0), (0.7, 2.6, 1.0), 0.016); x, z = c.x[0], c.z[:, 0]; far = np.log(np.clip(np.hypot(x, z), 0.35, 24))
    top = map_coordinates(h, [(np.arctan2(x, -z) + np.pi) / (2 * np.pi) * (n - 1), (far - np.log(0.35)) / np.log(24 / 0.35) * (m - 1)], order=1, mode='nearest')[:, None, :]; steep = 1 / np.sqrt(1 + sum(g ** 2 for g in np.gradient(top, c.d, axis=(0, 2))))
    bank = [c.mesh(((top - c.y) * steep).astype(np.float32), None), outside(slope, [(c.low + 0.03, np.array((0.67, 2.57, 0.97)))])]
    # What stands behind the eye, up the sun's way (155 degrees to the left, 34 up), and keeps the sun off all but the bank and the slope.
    m = turned(-155, 34, 0); w, u = np.linspace(-7, 9, 65)[:, None] * [[1.0]] * np.ones((1, 41)), np.linspace(0, 1, 41)[None]
    w = np.where(np.abs(w) < 3, w ** 3 / 9, w); u = -7.6 + u * (np.interp(w, (-0.62, -0.45, -0.28, 0, 0.5, 0.8), (0.3, 0.95, 1.40, 1.80, 2.05, 2.40)) + 7.6); p = np.stack([u, w, np.full_like(u, -45.0)], -1).reshape(-1, 3) @ m.T; k = np.arange(65 * 41).reshape(65, 41); t = np.concatenate([np.stack([k[:-1, :-1], k[:-1, 1:], k[1:, 1:]], 2).reshape(-1, 3), np.stack([k[:-1, :-1], k[1:, 1:], k[1:, :-1]], 2).reshape(-1, 3)]); shade = (np.concatenate([p, p + 0.5 * m[:, 2] * -1]), np.concatenate([np.broadcast_to(m[:, 2], p.shape), np.broadcast_to(-m[:, 2], p.shape)]), np.zeros((2 * len(p), 2)), np.concatenate([t, t[:, ::-1] + len(p)]), None)
    layers, blocks = crack_beds(at, planes), {}
    for k, d in dict(lead=0.014, foot=0.009, sill=0.009, nub=0.03, slab=0.012, strip=0.014, right=0.012, rib_a=0.012, rib_b=0.012, stop=0.016, tower=0.045, spire=0.02).items():
        if k in beyond: blocks[k] = hewn(far_off, beyond[k], layers[k], 73, d, np.full(far_off.shape, -1, np.float32))
        else: blocks[k] = hewn(b, planes[k], layers[k], 40 + 5 * list(planes).index(k), d, np.maximum.reduce([white - 0.05] + [v - 0.04 for j, v in cut.items() if j != k]))
    snow = [outside(b.mesh(white, None), near), *(c.mesh(f, None) for c, f in parts)]; bare = lambda m: (np.float32(m[0]), np.float32(m[1]), np.int32(m[3])); return blocks | {f'snow{i}': bare(m) for i, m in enumerate(snow)} | {f'bank{i}': bare(m) for i, m in enumerate(bank)} | {'shade': bare(shade)}


def crack_beds(at, planes):
    """Of each block of `crack`: across what its layers lie, how thick they are and how deep the ledges; the lead one's right face is one of them, the walls to the right are cut across theirs."""
    way = lambda p, q: (at(*q) - at(*p)) / np.linalg.norm(at(*q) - at(*p)); across = lambda k, i, t, tilt: np.cross(t, planes[k][i][1]) + tilt * planes[k][i][1]; down = way((1277, 545, 3.04), (1425, 855, 3.60))
    return dict(lead=((-0.085, 0.349, 0.933), 0.10, 0.014), foot=((-0.085, 0.349, 0.933), 0.10, 0.014), sill=((-0.085, 0.349, 0.933), 0.10, 0.014), slab=((0.1, 1, 0.2), 0.05, 0.005), strip=(across('strip', 1, down, 0.6), 0.07, 0.022), right=(across('right', 1, down, 0.6), 0.13, 0.030), rib_a=(across('right', 1, down, 0.6), 0.06, 0.014), rib_b=(across('right', 1, down, 0.6), 0.06, 0.014), stop=((0.35, 1, 0.2), 0.07, 0.016), tower=((-0.45, 1, 0.3), 0.16, 0.050), spire=((1, 0.5, 0.2), 0.07, 0.020), nub=((0.3, 1, 0), 0.10, 0.020))


def crack(textures):
    """Blocks of dark schist grown over with lichen, a gap between them stopped by another, snow on top and dug out in front. The eye is at 0 and looks up at the gap along -z.
    Its shapes come from the file SHAPES names, if it does: `sculpt.py shapes FILE` makes that, on a machine with 10 GB to spare."""
    lay = {}; shapes = os.environ.get('SHAPES'); file = np.load(shapes) if shapes else None; shapes = {k[:-2]: [file[f'{k[:-1]}{i}'] for i in range(3)] for k in file if k.endswith('/0')} if shapes else crack_shapes(); at, planes = crack_planes(); beds = crack_beds(at, planes)
    photo = cv2.imread(f'{textures}/lichen_rock/color.jpg')[..., ::-1]
    for path, seed, k in (('a', 9, dict(tint=(0.93, 0.80, 0.67), tone=0.105, cracks=0.7, pale=0.17, flakes=-0.22, rounds=0.40, dark=0.28, few=0.5, long=1.3, stone=(1.0, 1.0, 0.88))), ('b', 4, dict(tint=(0.50, 0.46, 0.41), tone=0.018, pale=0.20, rounds=0.20, wide=3.6, flakes=0.0, dark=0.80, cracks=0.9, long=1.8, few=1.0, hue_=(1.0, 0.98, 1.0), stone=(1.0, 1.0, 0.98))), ('b', 7, dict(tint=(0.88, 0.84, 0.65), tone=0.100, pale=0.17, rounds=0.25, wide=2.0, flakes=-0.7, long=1.5, few=1.0, dark=0.45, cracks=0.8, stone=(0.90, 1.05, 0.80), yellow=1.1))): lay[path, seed] = scanned(f'{SCANS}/{path}.npz', photo, seed, **k)
    block = lambda k, key, much: clad(shapes.pop(k), lay[key], planes[k], np.array(beds[k][0], float) / np.linalg.norm(beds[k][0]), much); one, two = ('a', 9), ('b', 4)
    left = joined(block('lead', one, 0.35), block('foot', one, 0.5), block('sill', one, 0.5), block('nub', one, 0.6)); right = joined(*(block(k, two, 0.6) for k in ('strip', 'right', 'rib_a', 'rib_b', 'stop', 'tower', 'spire'))); print('blocks', len(left[3]), len(right[3]), flush=True)
    snow, high = powder(textures); return [left, right, block('slab', ('b', 7), 0.5), joined(*(strewn((v, n, None, t, snow), high, 0.9, 0.012 if k.startswith('bank') else 0.034) if k != 'shade' else (v, n, v[:, :2], t, snow) for k, (v, n, t) in shapes.items()))]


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
    if sys.argv[1] == 'shapes': np.savez(sys.argv[2], **{f'{k}/{i}': a for k, m in crack_shapes().items() for i, a in enumerate(m)}); sys.exit()
    textures, out = sys.argv[1:3]
    for name in sys.argv[3:]:
        parts = MADE[name](textures); glb.write(f'{out}/{name}.glb', parts); print(name, [len(p[3]) for p in parts], 'triangles', flush=True)
