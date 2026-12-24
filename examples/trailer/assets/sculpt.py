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


def grown(c, metres, seed=9, tone=1.0, bare=0.55, black=1.0):
    """A scanned stone's colour made dark grey-green and grown over: crusts of every size from a coin to two hands, most pale grey, with darker middles where they
    are old, some black (`black` as many), yellow ones that keep together, a few orange. `tone` is the stone's own, `bare` how much of it stays so."""
    n = len(c); r = np.random.default_rng(seed); px = n / metres; grey = c.mean(2, keepdims=True); mean = grey.mean(); out = np.clip((grey / mean) ** 1.25, 0, 3.0) * 0.062 * tone * (0.72 + 0.28 * c / np.maximum(grey, 1e-3)) * np.float32((0.96, 1.02, 0.90))
    def lump(size, k): m = max(int(metres / size), 2); q = np.pad(np.random.default_rng(k).normal(size=(m, m)).astype(np.float32), 2, mode='wrap'); g = np.arange(n, dtype=np.float32) / n * m + 1.5; return cv2.remap(q, *np.meshgrid(g, g), cv2.INTER_CUBIC)
    wave = 0.5 * lump(0.030, 1) + 0.35 * lump(0.010, 2) + 0.25 * lump(0.004, 3); fine = 0.6 * lump(0.002, 4) + 0.5 * lump(0.0012, 5); where = lump(0.7, 6) + 0.6 * lump(0.25, 7); gold = lump(0.9, 8) + 0.5 * lump(0.3, 9); damp = lump(0.5, 10) + 0.7 * lump(0.16, 11)
    # Films that spread over whole faces, dark ones and pale ones.
    a = np.clip((damp + 0.5 * wave - 0.7) * 2.2, 0, 0.75)[..., None]; out = out * (1 - a) + out * np.float32((0.34, 0.34, 0.36)) * a; a = (np.clip((where + 0.8 * wave - 1.0) * 3, 0, 1) * np.clip(0.55 + 0.45 * fine, 0, 1) * 0.7)[..., None]; out = out * (1 - a) + np.float32((0.165, 0.170, 0.140)) * (0.8 + 0.25 * fine[..., None]) * a
    # Crusts that have grown into each other: lobed, crisp at the edge, at four sizes, thick here and thin there.
    for k, (size, cut, tone_) in enumerate(((0.16, 0.95, (0.19, 0.195, 0.165)), (0.06, 0.95, (0.016, 0.016, 0.017)), (0.055, 0.85, (0.27, 0.275, 0.245)), (0.022, 0.80, (0.17, 0.185, 0.130)), (0.018, 1.05, (0.020, 0.020, 0.020)), (0.009, 0.95, (0.25, 0.255, 0.225)))):
        q = lump(size, 20 + k) + 0.55 * lump(size * 0.4, 30 + k) + 0.30 * wave + 0.75 * (where if k % 2 == 0 else damp); edge = q - cut - bare + (0 if tone_[0] > 0.1 else 0.35 * (black - 1)); a = (np.clip(edge * size * px * 0.35 + 0.5, 0, 1) * np.clip(0.80 + 0.45 * fine - 0.10 * edge, 0, 0.95))[..., None]; shade = 0.80 + 0.16 * fine + 0.30 * np.exp(-(edge / 0.10) ** 2) + 0.10 * wave; out = out * (1 - a) + np.maximum(np.float32(tone_) * shade[..., None], 0.004) * a
    count = int(1100 * metres ** 2)
    for i in range(count):
        size = np.clip(r.lognormal(np.log(0.0065), 0.85), 0.0020, 0.060) * px; at = r.uniform(0, n, 2); y0, x0 = int(at[1]) % n, int(at[0]) % n; kind = r.uniform()
        if kind < 0.70 and where[y0, x0] < r.normal(0.1, 0.9) or 0.86 < kind < 0.995 and gold[y0, x0] < 0.75: continue
        m = int(size * 1.8) + 3; ys = np.arange(y0 - m, y0 + m) % n; xs = np.arange(x0 - m, x0 + m) % n; g = np.ix_(ys, xs); v, u = np.mgrid[-m:m, -m:m]; q = r.uniform(0, np.pi); e = r.uniform(0.75, 1.0); far = np.hypot(u * np.cos(q) + v * np.sin(q), (v * np.cos(q) - u * np.sin(q)) / e) / size + 0.42 * wave[g]; age = np.clip(size / px / 0.04, 0, 1) * r.uniform(0.3, 1)
        if 0.70 <= kind < 0.86 and r.uniform() > black: continue
        hue = np.float32((0.24, 0.245, 0.215) if kind < 0.45 else (0.15, 0.165, 0.115) if kind < 0.70 else (0.014, 0.014, 0.015) if kind < 0.86 else (0.30, 0.31, 0.055) if kind < 0.995 else (0.27, 0.10, 0.025)) * r.uniform(0.55, 1.1); shade = (0.92 + 0.22 * fine[g]) * (1 - 0.6 * age * np.clip((0.75 - far) * 3, 0, 1)) * (1 + 0.25 * np.exp(-((far - 0.93) / 0.06) ** 2)); a = (np.clip((1 - far) * size / 2.2, 0, 1) * np.clip(0.92 + 0.35 * fine[g] - 0.25 * age * (far < 0.6), 0, 0.97))[..., None]; out[g] = out[g] * (1 - a) + np.maximum(hue * shade[..., None], 0.004) * a
    return out


def scanned(path, seed=9, n=4096, tint=(1, 1, 1), **k):
    """What scan.py saw of a rock as a stuff that repeats: its material, and how far it stands out by the place in the picture, in metres."""
    q = np.load(path); size = float(q['size']); band = np.clip(np.abs(np.arange(n) / n - 0.5) * 2 / 0.10 - 9, 0, 1); band = 0.5 * band * band * (3 - 2 * band)
    def round_(a):
        # Its edges run over into the opposite ones.
        a = a.astype(np.float32); w = band.reshape(-1, 1, *([1] * (a.ndim - 2))); a = a * (1 - w) + a[::-1] * w; w = band.reshape(1, -1, *([1] * (a.ndim - 2))); return a * (1 - w) + a[:, ::-1] * w
    c = round_((q['color'] / 255.0) ** 2.2); arm = round_(q['arm']); normal = round_(q['normal'] / 127.5 - 1.0); high = q['high']; small = cv2.resize(high, (512, 512), interpolation=cv2.INTER_AREA); wide = cv2.resize(cv2.GaussianBlur(small, (0, 0), 0.55 / size * 512, borderType=cv2.BORDER_REFLECT), (n, n), interpolation=cv2.INTER_CUBIC); close = cv2.resize(cv2.GaussianBlur(cv2.resize(high, (1024, 1024), interpolation=cv2.INTER_AREA), (0, 0), 0.09 / size * 1024, borderType=cv2.BORDER_REFLECT), (n, n), interpolation=cv2.INTER_CUBIC); high = round_(0.5 * np.clip(high - wide, -0.16, 0.16) + 1.0 * np.clip(high - close, -0.05, 0.05))
    # The picture's own slant goes, as the shape it is laid on has its own.
    normal[..., :2] -= cv2.resize(cv2.GaussianBlur(cv2.resize(normal, (512, 512), interpolation=cv2.INTER_AREA), (0, 0), 0.3 / size * 512), (n, n))[..., :2]; normal[..., 2] = np.maximum(normal[..., 2], 0.25); normal /= np.linalg.norm(normal, axis=2, keepdims=True)
    c = grown(c, size, seed, **k) * np.float32(tint) * (0.22 + 0.78 * arm[..., :1] / 255.0); arm[..., 1] = np.clip(arm[..., 1], 150, 245); arm[..., 2] = 0
    return {'color': glb.png(glb.srgb(c)), 'normal': glb.png((normal * 127.5 + 128).astype(np.uint8)), 'rough': glb.png(arm.astype(np.uint8))}, high, size


def halved(v, n, t):
    """Every triangle in four."""
    e = np.sort(np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]]), 1); u, i = np.unique(e, axis=0, return_inverse=True); i = i.reshape(3, -1) + len(v); v = np.concatenate([v, v[u].mean(1)]); n = np.concatenate([n, n[u].mean(1)]); n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-9
    return v, n, np.concatenate([np.stack(q, 1) for q in ((t[:, 0], i[0], i[2]), (t[:, 1], i[1], i[0]), (t[:, 2], i[2], i[1]), (i[0], i[1], i[2]))])


def clad(b, f, scan, planes, angle, much=1.0):
    """The surface of `f`, which was cut by `planes`, with a scanned rock's laid on each of its faces, turned by `angle`: its colours and its ledges, one on the other."""
    material, high, size = scan; v, n, _, t, _ = b.mesh(f, material)
    # Which way a place faces, evened out over a few centimetres, so that its picture does not change from one triangle to the next.
    for _ in range(8): w = n[t].sum(1); n = np.zeros_like(n); [np.add.at(n, t[:, j], w) for j in range(3)]; n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-9
    v, n, t = halved(v, n, t); c, s = np.cos(np.radians(angle)), np.sin(np.radians(angle)); out = np.array([q for _, q in planes], float); out /= np.linalg.norm(out, axis=1, keepdims=True)
    e = np.cross((0, 1.0, 0), out); flat = np.linalg.norm(e, axis=1) < 0.35; e[flat] = np.cross(out[flat], (0, 0, 1.0)); e /= np.linalg.norm(e, axis=1, keepdims=True); g = np.cross(out, e); r = np.random.default_rng(3).uniform(size=(len(out), 2))
    def place(p, k): x, y = p @ e[k], -p @ g[k]; return np.stack([(c * x - s * y) / size, (s * x + c * y) / size], 1) + r[k]
    near = np.maximum(n @ out.T, 0) ** 14 + 1e-9; near /= near.sum(1, keepdims=True); m = len(high); lift = np.zeros(len(v))
    for k in range(len(out)): on = near[:, k] > 0.01; lift[on] += near[on, k] * map_coordinates(high, np.mod(place(v[on], k)[:, ::-1], 1).T * m, order=1, mode='grid-wrap') * (0.4 if out[k, 1] > 0.8 else 1)
    p = v + n * (much * lift)[:, None]; side = np.argmax(n[t].sum(1) @ out.T, 1); q = np.zeros_like(p); face = np.cross(p[t[:, 1]] - p[t[:, 0]], p[t[:, 2]] - p[t[:, 0]]); [np.add.at(q, t[:, j], face) for j in range(3)]; q /= np.linalg.norm(q, axis=1, keepdims=True) + 1e-9; vs, ns, uvs, ts, count = [], [], [], [], 0
    for k in np.unique(side):
        used, index = np.unique(t[side == k], return_inverse=True); vs.append(p[used]); ns.append(q[used]); uvs.append(place(v[used], k)); ts.append(index.reshape(-1, 3) + count); count += len(used)
    return np.concatenate(vs), np.concatenate(ns), np.concatenate(uvs), np.concatenate(ts), material


def joined(*meshes):
    """Meshes of one material as one."""
    v, n, uv, t, material = zip(*meshes); start = np.cumsum([0] + [len(q) for q in v]); return np.concatenate(v), np.concatenate(n), np.concatenate(uv), np.concatenate([q + i for q, i in zip(t, start)]), material[0]


def powder(textures, name='Snow010A'):
    """The grain of photographed snow: a white material with its normals, and its heights about their middle."""
    read = lambda k: cv2.imread(f'{textures}/../ambientcg/{name}/{name}_2K-JPG_{k}.jpg'); high = read('Displacement')[..., 0].astype(np.float32) / 255
    return SNOW | {'normal': glb.png(read('NormalGL')[..., ::-1].copy())}, high - high.mean()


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


def crack_planes():
    """The blocks of `crack` by the planes that cut them, each through three places in the picture 72 frames in, so many metres off."""
    eye = turned(0, 30, 8); at = lambda *p: seen(eye, 97, 0.45, *p)
    def face(a, b, c, away=False):
        a, b, c = (at(*q) if len(q) == 3 and max(q) > 9 else np.array(q, float) for q in (a, b, c)); n = np.cross(b - a, c - a); n /= np.linalg.norm(n); return a, n if (n @ a < 0) != away else -n
    def over(a, b, steep):
        # What lies behind an edge, out of sight from below: up by `steep` a metre, away from the eye.
        a, b = at(*a), at(*b); m = (a + b) / 2; back = np.array([m[0], 0, m[2]]); back /= np.linalg.norm(back); n = np.cross(b - a, back + [0, steep, 0]); return a, n / np.linalg.norm(n) * np.sign(n[1])
    back = lambda z: (np.array([0, 0, z]), np.array([0, 0, -1.0]))
    # The plane that is an edge on to the eye, facing the picture's right.
    def wide(a, b): n = np.cross(at(*a, 1.0), at(*b, 1.0)); n /= np.linalg.norm(n); return n * np.sign(n[0])
    lead = [face((735, 230, 2.45), (590, 650, 1.62), (100, 570, 2.5)), face((735, 230, 2.45), (590, 650, 1.62), (888, 780, 1.95)), over((560, 262, 2.75), (735, 225, 2.45), 0.05), over((735, 225, 2.45), (870, 325, 2.6), 0.1), ((at(874, 325, 2.6)), wide((874, 325), (892, 780))), over((100, 570, 2.6), (480, 295, 2.85), 0.35), back(-4.5)]
    slab = [face((880, 325, 2.62), (893, 780, 1.99), (1058, 835, 1.90)), face((985, 415, 2.5), (1060, 840, 1.90), (1047, 560, 3.6)), over((880, 325, 2.62), (985, 415, 2.5), 0.1), back(-4.5), (at(840, 325, 2.6), -wide((840, 325), (858, 780)))]
    foot = [face((20, 745, 1.9), (300, 770, 1.42), (250, 1075, 1.22)), face((300, 770, 1.42), (560, 1010, 1.15), (640, 800, 1.62)), over((20, 745, 1.9), (300, 770, 1.42), 0.12), (at(-10, 745, 1.9), -wide((-10, 745), (-30, 1070))), over((300, 770, 1.42), (640, 790, 1.62), 0.2), (at(610, 800, 1.4), wide((640, 790), (590, 1075))), back(-3.5)]
    strip = [face((1085, 330, 2.7), (1190, 680, 2.25), (1110, 560, 3.8)), face((1085, 330, 2.7), (1190, 680, 2.25), (1262, 700, 2.12)), over((1085, 330, 2.7), (1255, 355, 2.6), 0.5), back(-4.5), (at(1275, 355, 2.6), wide((1275, 355), (1455, 850)))]
    right = [face((1262, 360, 2.62), (1440, 850, 1.72), (1330, 560, 3.6)), face((1262, 360, 2.62), (1440, 850, 1.72), (1900, 560, 1.55)), over((1290, 285, 2.7), (1460, 192, 2.6), 0.95), over((1460, 192, 2.6), (1910, 225, 1.95), 0.95), back(-5.0)]
    stop = [face((980, 372, 2.75), (1090, 350, 2.8), (1040, 478, 2.62)), face((990, 480, 2.65), (1100, 460, 2.7), (1045, 505, 3.4)), over((980, 372, 2.75), (1090, 350, 2.8), 0.15), back(-3.6), (np.array([0.75, 0, 0]), np.array([1.0, 0, 0])), (np.array([-0.45, 0, 0]), np.array([-1.0, 0, 0]))]
    tower = [face((1010, 180, 4.6), (1060, 20, 5.2), (1300, 180, 4.3)), face((1010, 180, 4.6), (1050, 15, 5.2), (1015, 90, 6.5)), over((1050, -10, 5.2), (1330, 0, 4.9), 0.8), face((1330, 0, 4.9), (1375, 150, 4.3), (1390, 60, 6.5)), back(-7.2)]
    return at, dict(lead=lead, slab=slab, foot=foot, strip=strip, right=right, stop=stop, tower=tower)


def drift():
    """The snow left of the rocks of `crack`, by its height: a bank blown up against them with a hollow before them, and a hillside behind. Heights over the way
    round (0 along -z, to the right) and the logarithm of the way off, from places in the picture 21 frames in."""
    from scipy.interpolate import RBFInterpolator
    eye = turned(-31.87, 19.39, -6.13); at = lambda p: seen(eye, 97, 0.45, *p) + np.array([-0.114, -0.150, 0.038])
    q = np.array([at(p) for p in (
        # The near bank, its brow, and the hollow it falls into.
        (-400, 1300, 0.95), (100, 1300, 0.90), (500, 1200, 0.84), (900, 1180, 0.78), (1300, 1250, 0.78), (-300, 900, 1.35), (200, 950, 1.20), (100, 700, 1.75), (330, 720, 1.70), (0, 560, 2.25), (300, 520, 2.35), (520, 420, 2.60),
        (405, 830, 1.36), (465, 650, 1.78), (580, 490, 2.25), (660, 340, 2.75), (725, 245, 3.05), (500, 870, 1.30), (640, 900, 1.12), (760, 905, 1.05), (880, 925, 1.00), (1000, 935, 0.97), (700, 1000, 0.93), (620, 700, 1.80), (650, 560, 2.25), (740, 400, 2.75),
        # Behind its brow a dip, then the hillside to its edge against the sky.
        (100, 400, 3.3), (280, 425, 3.4), (560, 335, 3.7), (780, 250, 4.0), (110, 355, 4.6), (250, 330, 5.0), (600, 240, 5.6), (820, 200, 5.8), (-200, 330, 4.6), (-600, 420, 4.2), (-900, 700, 3.0), (-500, 100, 7.5),
        (230, 190, 6.6), (500, 160, 7.4), (760, 160, 7.8), (420, 0, 11.0), (590, 12, 10.6), (740, 75, 10.0), (855, 128, 9.5), (150, -150, 12.5), (-300, -250, 13.0))]
        # Under the rocks and to the right, where nothing of it is seen; and all about behind the eye.
        + [(0.3, -1.7, -2.0), (1.0, -1.7, -1.0), (0.2, -1.7, -4.5), (3.5, -1.7, -3.5), (-0.9, -0.6, -4.2), (1.5, -1.8, 1.5), (0, -1.6, 2.5), (-1.5, -1.3, 2.2), (-4, -0.6, 3.0), (-8, 0.5, 6.0), (0, -2.5, 9.0), (6, -2.5, 4.0), (1.0, 0.5, -11.0), (-1.5, 3.5, -10.5)])
    way = lambda x, z: np.stack([1.6 * np.arctan2(x, -z), np.log(np.maximum(np.hypot(x, z), 0.35))], -1); flat = way(q[:, 0], q[:, 2]); wrap = np.concatenate([flat, flat + [1.6 * 2 * np.pi, 0], flat - [1.6 * 2 * np.pi, 0]])
    a, l = np.meshgrid(np.linspace(-np.pi, np.pi, 721), np.linspace(np.log(0.35), np.log(24), 460), indexing='ij'); h = RBFInterpolator(wrap, np.tile(q[:, 1] / np.exp(flat[:, 1]), 3), kernel='thin_plate_spline', smoothing=1e-4)(np.stack([1.6 * a.ravel(), l.ravel()], 1)).reshape(a.shape) * np.exp(l)
    # Blown into long waves and lumps, each as large as it is far off, and a slide's crumbs on the hillside.
    r = np.random.default_rng(31); wave = lambda n, m: zoom(np.concatenate([w := r.normal(size=(n, m)), w[:1]]), (a.shape[0] / (n + 1), a.shape[1] / m), order=3)[:a.shape[0], :a.shape[1]]
    h += np.exp(l) * (0.012 * wave(26, 9) + 0.003 * wave(50, 34) + 0.0022 * wave(150, 90)); mid = at((500, 170, 7.4)); far = np.hypot(np.exp(l) * np.sin(a) - mid[0], (-np.exp(l) * np.cos(a) - mid[2]) * 0.8)
    h += 0.16 * np.clip(wave(230, 150) - 0.7, 0, 1.6) * np.exp(-(far / 0.8) ** 2); return a, l, h.astype(np.float32)


def crack(textures):
    """Blocks of dark schist grown over with lichen, a gap between them stopped by another, snow on top and dug out in front. The eye is at 0 and looks up at the gap along -z."""
    b = Block((-4.0, -1.5, -6.4), (3.6, 4.8, 0.7), 0.022); at, planes = crack_planes(); cut = {k: b.cut(p, 0.012) for k, p in planes.items()}
    layers = turned(0, 0, 20); rough = 0.020 * b.noise((0.5, 0.9, 0.5), 1, 2) + 0.020 * np.abs(b.noise((0.07, 0.8, 0.45), 2, 2, layers))
    # Hollows run up the right one, a hand deep.
    cut['right'] -= 0.09 * np.clip(b.noise((0.33, 3.0, 0.5), 5, 1) - 0.2, 0, 2); rock = np.maximum.reduce(list(cut.values())) - 0.3 * rough
    # What lies on their tops, as deep as they are wide and flat, bulging over their edges.
    from scipy.ndimage import distance_transform_edt as far
    top = gaussian_filter(b.top(rock), 2); flat = (gaussian_filter((np.hypot(*np.gradient(top, b.d)) < 1.5).astype(np.float32), 3) > 0.5) & (top > 0.75); out, near = far(~flat, sampling=b.d, return_indices=True); deep = far(flat, sampling=b.d) - out; under = gaussian_filter(top[tuple(near)], 2) - 0.9 * np.clip(out, 0, 0.3)
    r = np.random.default_rng(4); uneven = zoom(r.normal(size=(20, 22)), (flat.shape[0] / 20, flat.shape[1] / 22), order=3)[:flat.shape[0], :flat.shape[1]]; tall = 0.44 * np.sqrt(np.clip((deep + 0.20 + 0.05 * uneven) / 0.35, 0, 1)) * np.clip(1 + 0.30 * uneven, 0.4, 1.6); tall = tall * (0.30 + 0.70 * np.clip((b.x[0] - at(700, 230, 2.5)[0]) / 0.25, 0, 1))
    cap = np.minimum((under + tall)[:, None, :] - b.y, b.y - under[:, None, :] + 0.08); cap = np.where(tall[:, None, :] > 0.02, cap, -0.2).astype(np.float32); lump = b.noise(0.22, 7, 3); grain = b.noise(0.05, 8, 2); cap = gaussian_filter(np.clip(cap, -0.12, 0.12), 2.5) + 0.030 * b.noise(0.26, 6) + 0.014 * b.noise(0.10, 13) + 0.004 * grain
    # The ground: up into the gap, a trench trodden in its middle; the bank on the left is `drift`'s.
    a, c, d = at(1130, 1040, 1.25), at(1700, 1060, 1.35), at(1055, 520, 3.9); n = np.cross(c - a, d - a); n *= np.sign(n[1]); ground = (n @ a - n[0] * b.x - n[2] * b.z) / n[1]; mid = np.interp(b.z, (d[2], a[2]), (d[0], a[0])); ground = ground - 0.10 * np.exp(-((b.x - mid) / 0.16) ** 2) + 0.05 * np.clip(np.abs(b.x - mid) - 0.3, 0, 1)
    ground = np.minimum(ground, 1.6); bank = np.clip((at(20, 745, 1.9)[0] - 0.10 - 0.40 * np.clip((-0.8 - b.z) / 0.4, 0, 1) + 0.12 * b.noise((0.7, 50, 0.7), 16) - b.x) / 1.0, 0, 1); bank = bank * bank * (3 - 2 * bank); ground = ground - 2 * bank
    side = np.clip((-0.2 - b.x) / 0.5, 0, 1); ground = np.where(bank > 0, ground, ground - 0.30 * side) - 0.12 * np.exp(-((b.x - at(1040, 800, 2.0)[0]) / 0.22) ** 2) * np.exp(-((b.z - at(1040, 800, 2.0)[2]) / 0.5) ** 2); snow = (ground - b.y) * 0.75 + 0.012 * lump + 0.055 * (0.8 - np.abs(b.noise((0.30, 0.5, 0.22), 14))) + 0.026 * (np.abs(b.noise(0.11, 15)) - 0.7) + 0.009 * (np.abs(b.noise(0.05, 17)) - 0.7)
    def heap(p, size): return 1 - np.sqrt(((b.x - p[0]) / size[0]) ** 2 + ((b.y - p[1]) / size[1]) ** 2 + ((b.z - p[2]) / size[2]) ** 2)
    dug = np.maximum.reduce([s[1] * heap(at(*p), s) for p, s in (((800, 960, 1.45), (0.34, 0.36, 0.30)), ((930, 900, 1.62), (0.26, 0.24, 0.26)), ((640, 1060, 1.30), (0.24, 0.24, 0.24)), ((1010, 1000, 1.45), (0.24, 0.20, 0.30)))])
    # Thrown up in lumps with creases between them, large and small.
    burst = 0.060 * (np.abs(b.noise(0.27, 21)) - 0.7) + 0.022 * (np.abs(b.noise((0.13, 0.09, 0.13), 22)) - 0.7) + 0.010 * (np.abs(b.noise(0.055, 23)) - 0.7) + 0.012 * grain; snow = smax(snow, dug + burst, 0.03) + 0.003 * grain
    # Pillows on the ledge of the left one: flat below, where they lie, and round above.
    def pillow(p, size): p = at(*p); return smin(heap(p, size) * size[1], b.y - (p[1] - 0.45 * size[1]) + 0.012 * lump, 0.04)
    shelf = np.maximum.reduce([pillow((165, 676, 1.72), (0.355, 0.130, 0.24)), pillow((440, 725, 1.45), (0.185, 0.105, 0.17))]) + 0.007 * lump + 0.003 * grain
    # The great cushion that hangs over the right one.
    size = (1.35, 0.72, 0.85); cap = smax(cap, heap(at(1740, 95, 3.0), size) * size[1] + 0.10 * b.noise((0.55, 0.40, 0.55), 31) + 0.045 * (np.abs(b.noise((0.36, 0.22, 0.36), 32)) - 0.7) + 0.018 * lump + 0.004 * grain, 0.05)
    # What bridges the gap lies thick enough to hide the rock below it.
    cap = smax(cap, heap(at(1160, 330, 2.62), (0.30, 0.13, 0.30)) * 0.13 + 0.014 * lump, 0.04)
    white = np.maximum.reduce([snow, cap, shelf]); lay = {}
    if not textures: return b, cut, white
    for path, seed, k in (('a', 9, dict(tone=1.5, bare=0.95, black=0.4, tint=(1.14, 0.98, 0.80))), ('b', 10, dict(tone=0.62, bare=0.70, black=1.3, tint=(0.92, 0.79, 0.65)))): lay[path] = scanned(f'{SCANS}/{path}.npz', seed, **k)
    solid = lambda *names: ((np.maximum.reduce([cut[k] for k in names]) - 0.15 * rough).astype(np.float32), sum((planes[k] for k in names), []))
    snow_, high = powder(textures); a, l, h = drift(); p = np.stack([np.exp(l) * np.sin(a), h, -np.exp(l) * np.cos(a)], -1); d = np.cross(np.gradient(p, axis=0), np.gradient(p, axis=1)); d *= np.sign(d[..., 1:2]); d /= np.linalg.norm(d, axis=2, keepdims=True)
    n, m = a.shape; k = np.arange(n * m).reshape(n, m); t = np.concatenate([np.stack([k[:-1, :-1], k[1:, 1:], k[1:, :-1]], 2).reshape(-1, 3), np.stack([k[:-1, :-1], k[:-1, 1:], k[1:, 1:]], 2).reshape(-1, 3)]); p, d = p.reshape(-1, 3), d.reshape(-1, 3); q = t[len(t) // 3]
    slope = (p, d, p[:, [0, 2]], t if np.cross(p[q[1]] - p[q[0]], p[q[2]] - p[q[0]]) @ d[q[0]] > 0 else t[:, ::-1], snow_)
    # What stands behind the eye, up the sun's way (155 degrees to the left, 34 up), and keeps the sun off all but the bank and the slope.
    m = turned(-155, 34, 0); w, u = np.linspace(-7, 9, 65)[:, None] * [[1.0]] * np.ones((1, 41)), np.linspace(0, 1, 41)[None]
    w = np.where(np.abs(w) < 3, w ** 3 / 9, w); u = -7.6 + u * (np.interp(w, (-0.62, -0.45, -0.28, 0, 0.5, 0.8), (0.3, 0.95, 1.40, 1.80, 2.05, 2.40)) + 7.6); p = np.stack([u, w, np.full_like(u, -9.0)], -1).reshape(-1, 3) @ m.T; k = np.arange(65 * 41).reshape(65, 41); t = np.concatenate([np.stack([k[:-1, :-1], k[:-1, 1:], k[1:, 1:]], 2).reshape(-1, 3), np.stack([k[:-1, :-1], k[1:, 1:], k[1:, :-1]], 2).reshape(-1, 3)]); shade = (np.concatenate([p, p + 0.5 * m[:, 2] * -1]), np.concatenate([np.broadcast_to(m[:, 2], p.shape), np.broadcast_to(-m[:, 2], p.shape)]), np.zeros((2 * len(p), 2)), np.concatenate([t, t[:, ::-1] + len(p)]), snow_)
    left, right = solid('lead', 'slab', 'foot'), solid('strip', 'right', 'stop', 'tower')
    return [clad(b, left[0], lay['a'], left[1], 28, 0.6), clad(b, right[0], lay['b'], right[1], 68, 0.9), joined(strewn(b.mesh(white, snow_), high, 0.9, 0.034), strewn(slope, high, 0.9, 0.034), shade)]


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
