"""sculpt.py TEXTURES OUT_FOLDER NAME…: rocks, dug snow and dirt as volumes, cut and heaped by hand, for what the camera
nearly touches. TEXTURES holds a folder for each surface with color.jpg, normal.jpg and arm.jpg; for `crack`, one for each of ours."""
import json
import os
import sys
from functools import reduce
import cv2
import numpy as np
from scipy.ndimage import gaussian_filter, label, map_coordinates, zoom
import glb
from laden import accessor, laid, nets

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


def made(folder):
    """A material of tools/material as `clad` takes it: its name in build.zig, metres it stands out by the place in its picture, and how many it covers."""
    with open(f'{folder}/material.json') as f: about = json.load(f)
    size = about['size'][0]; high = cv2.imread(f'{folder}/height.png', cv2.IMREAD_UNCHANGED).astype(np.float32) / 65535 * about['relief']
    # What is finer than the triangles is left to its normals.
    return {'name': os.path.basename(folder)}, gaussian_filter(high - high.mean(), 0.003 / size * len(high), mode='wrap'), size


def halved(v, n, t, some=None, round=False):
    """Every triangle, or `some`, in four; `round` puts the new points on the curve the normals speak of (Phong tessellation, Boubekeur and Alexa 2008) and not on the flat triangle."""
    if some is not None: v, n, q = halved(v, n, t[some]); return v, n, np.concatenate([q, t[~some]])
    e = np.sort(np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]]), 1); u, i = np.unique(e, axis=0, return_inverse=True); i = i.reshape(3, -1) + len(v); m = v[u].mean(1); off = ((v[u] - m[:, None]) * n[u]).sum(2, keepdims=True) * n[u]; v = np.concatenate([v, m + 0.75 * round * off.mean(1)]); n = np.concatenate([n, n[u].mean(1)]); n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-9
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
    """The block that `planes` cut in `b`, by itself and fine, as `clad` takes it: along its layers, which lie across `bed[0]` and are about `bed[1]` metres thick, each broke off `bed[2]` or so further back than the next, sharp, and some stand apart by a crack; open where it lies inside the volume `inside`."""
    a = b; on = b.cut(planes, 1e-6) > -b.d; span = [np.flatnonzero(on.any(tuple(j for j in range(3) if j != 2 - k))) for k in range(3)]; low, high = (np.array([a[q] for a in span]) * b.d + b.low for q in (0, -1)); b = Block(low - 4 * d, high + 4 * d, d); f = b.cut(planes, 0.25 * d)
    m = np.array(bed[0], float); m /= np.linalg.norm(m); s = (m[0] * b.x + m[1] * b.y + m[2] * b.z) / bed[1] + 0.35 * b.noise(6 * bed[1], seed); s += 0.30 * np.sin(2.3 * s) + 0.17 * np.sin(5.9 * s + 1); each = np.random.default_rng(seed + 9).uniform(size=(3, 64)).astype(np.float32); k = np.floor(s).astype(np.int32) % 64; leaf = np.floor(3.7 * s).astype(np.int32) % 64; s -= np.floor(s)
    f -= bed[2] * (0.35 * np.minimum(s / 0.94, (1 - s) / 0.06) + 1.2 * each[0][k] * np.clip(0.6 + 0.8 * b.noise(5 * bed[1], seed + 1), 0.1, 1.6) + 0.3 * each[1][leaf]); f -= 0.045 * (each[2][k] > 0.66) * np.clip(1 - np.minimum(s, 1 - s) * bed[1] / (1.4 * d), 0, 1) * np.clip(0.6 + b.noise(4 * bed[1], seed + 4), 0, 1)
    f -= 0.12 * bed[2] * np.floor(np.clip(1.5 + 1.4 * b.noise((0.30, 0.42, 0.30), seed + 2, 3), 0, 4)); f -= 0.004 * b.noise(0.07, seed + 3, 2)
    v, n, _, t, _ = b.mesh(f, None); t = t[map_coordinates(inside, ((v[t].mean(1) - a.low) / a.d)[:, ::-1].T, order=1, mode='nearest') <= 0]; used, t = np.unique(t, return_inverse=True); return v[used], n[used], t.reshape(-1, 3).astype(np.int32)


def joined(*meshes):
    """Meshes of one material as one."""
    v, n, uv, t, material = zip(*meshes); start = np.cumsum([0] + [len(q) for q in v]); return np.concatenate(v), np.concatenate(n), np.concatenate(uv), np.concatenate([q + i for q, i in zip(t, start)]), material[0]


def outside(mesh, boxes):
    """What of a mesh lies in none of `boxes`, each from its lowest corner to its highest."""
    v, n, uv, t, material = mesh; c = v[t].mean(1); return v, n, uv, t[~np.any([((c > low) & (c < high)).all(1) for low, high in boxes], 0)], material


def whole(v, n, t, least=0.06):
    """A mesh without its crumbs: no piece that hangs together and is smaller than `least`."""
    from scipy.sparse import coo_matrix
    from scipy.sparse.csgraph import connected_components
    count, piece = connected_components(coo_matrix((np.ones(2 * len(t)), (t[:, :2].T.ravel(), t[:, 1:].T.ravel())), (len(v), len(v))), False); low, high = np.full((count, 3), np.inf), np.full((count, 3), -np.inf)
    np.minimum.at(low, piece, v); np.maximum.at(high, piece, v); return v, n, t[(high - low).max(1)[piece[t[:, 0]]] >= least]


def facing(v, t):
    """Each place's normal, from its triangles."""
    q = np.zeros_like(v); face = np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]]); [np.add.at(q, t[:, j], face) for j in range(3)]; return q / (np.linalg.norm(q, axis=1, keepdims=True) + 1e-9)


def clumped(v, n, t, sizes, much=1.0, seed=11):
    """Snow that slid or was thrown sticks together in balls, small ones on large ones: round outward, with soft creases between, much as in Worley's noise turned over (Schneider and Vos 2015, for clouds). `sizes`: how wide the
    balls are and how far they stand out, large ones first; `much` of it at each place, or everywhere."""
    from scipy.spatial import cKDTree
    r = np.random.default_rng(seed)
    for wide, far in sizes:
        c = np.unique(np.floor(v / wide).astype(np.int32), axis=0); high = far * r.uniform(0.15, 1, len(c))
        d, i = cKDTree((c + r.random(c.shape)) * wide).query(v, k=4, workers=4); v = v + n * (much * np.sqrt(((high[i] * np.clip(1 - (0.9 * d / wide) ** 2, 0, None) ** 1.5) ** 2).sum(1)))[:, None]; n = facing(v, t)
    return v, n


def strewn(mesh, high, tile, scales, much=1.0, turn=np.eye(3), times=1, balls=None):
    """A mesh with its triangles cut in four `times` over, moved out by `much` of the snow's own unevenness, once for each of `scales`, so many times as large: broken snow is broken at every size. `balls` clump it first. `turn`: the ways the pattern is laid on from, as columns, for one that lies aslant."""
    v, n, _, t, material = mesh; v, n = v @ turn, n @ turn
    for _ in range(times): v, n, t = halved(v, n, t, round=True)
    if balls: v, n = clumped(v, n, t, *balls(v @ turn.T))
    w = np.abs(n) ** 4 + 1e-20; w /= w.sum(1, keepdims=True); m = len(high)
    # What the triangles are too large for would come out as threads across them.
    edge = np.median(np.linalg.norm(v[t[:, 0]] - v[t[:, 1]], axis=1)); held = {z: gaussian_filter(high, 0.7 * edge / (z * tile) * m, mode='wrap') for z in scales}
    out = sum(z * w[:, k] * map_coordinates(held[z], np.mod(np.stack([flip * v[:, c] / (z * tile) + 0.61 * k, v[:, a] / (z * tile) + 0.37 * k]), 1) * m, order=1, mode='grid-wrap') for z in scales for k, (a, c, flip) in enumerate(((2, 1, -1), (0, 2, 1), (0, 1, -1))))
    v = v + n * much * out[:, None]; v, n, uv, t, material = boxed(v, facing(v, t), t, material, tile); return v @ turn.T, n @ turn.T, uv, t, material


def crusts(mesh, spots, stuff, seed=1):
    """Cushions of one lichen, all of the plain material `stuff`, on a block that is clad already: `spots` rows of about where one is, how large, and how far it is drawn out level. Each is grown together from many round ones, as they are."""
    v, n, _, t, _ = mesh; r = np.random.default_rng(seed); c = v[t].mean(1); parts = []
    for *at, size, long in spots:
        at = c[np.argmin(np.linalg.norm(c - at, axis=1))]; near = t[np.linalg.norm(c - at, axis=1) < 1.6 * size * long]; used, q = np.unique(near, return_inverse=True); p, m, q = v[used], n[used], q.reshape(-1, 3)
        while np.median(np.linalg.norm(p[q[:, 0]] - p[q[:, 1]], axis=1)) > 0.0025: p, m, q = halved(p, m, q)
        heart = at + r.normal(size=(26, 3)) * (0.40 * size * long, 0.40 * size, 0.40 * size); wide = size * r.uniform(0.12, 0.42, 26)
        inside = np.max(wide - np.linalg.norm(p[:, None] - heart, axis=2), 1); q = q[(inside[q] > 0).all(1)]
        parts.append((p + m * (0.0012 + np.minimum(0.25 * np.maximum(inside, 0), 0.003) + 0.0012 * np.sin(p @ (900, 0, 500)) * np.sin(p @ (0, 1100, 0)))[:, None], q))
    parts = [(p[(k := np.unique(q, return_inverse=True))[0]], k[1].reshape(-1, 3)) for p, q in parts if len(q)]
    return joined(*((p, facing(p, q), p[:, :2], q, stuff) for p, q in parts))


def turned(yaw, pitch, roll):
    """camera.zig's: degrees to the right, up, and clockwise."""
    y, p, r = np.radians((yaw, pitch, roll)); return np.array([[np.cos(y), 0, -np.sin(y)], [0, 1, 0], [np.sin(y), 0, np.cos(y)]]) @ np.array([[1, 0, 0], [0, np.cos(p), -np.sin(p)], [0, np.sin(p), np.cos(p)]]) @ np.array([[np.cos(r), np.sin(r), 0], [-np.sin(r), np.cos(r), 0], [0, 0, 1]])


def sunk(mesh, much):
    """A mesh that lies a little deeper where `much` of its places, as (x, y, z), nears 1: two laid over each other so at their rims meet in a line, whatever their grain."""
    v, n, uv, t, material = mesh; return v - 0.012 * np.clip(much(v.T), 0, 1)[:, None] * n, n, uv, t, material


def seen(eye, fov, bend, x, y, far):
    """camera.zig's: the place `far` off that a picture of 1920 by 1080 shows at `x`, `y`, from an eye at 0 turned by `eye`."""
    a = 16 / 9; u, v = x / 960 - 1, 1 - y / 540; by = (1 + bend * ((u * u * a * a + v * v) / (1 + a * a) - 1)) * np.tan(np.radians(fov / 2)); d = np.array([u * by * a, v * by, -1.0]); return eye @ d / np.linalg.norm(d) * far


# Of the camera of rock_gully: its field of view, up and down, and how it bends.
LENS = (74.6, 0.04)
# Where it was 14 frames in and how it turned, from where it was 72 frames in: a metre to the left, which tells how far off things are there.
BESIDE = (np.array([-0.839, 0.067, -0.193]), turned(-33.60, 8.48, -10.69))


# From the frame of the pictures 72 frames in, in which `crack` is made, to one whose y is up; as rock_gully in src/snow.zig turns it, but for the way round.
LEVEL = turned(4.3, -25.5, -8.6)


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
    lead = [face((650, 440, 1.52), (600, 690, 1.13), (480, 470, 2.10)), (*face((735, 232, 3.60), (560, 268, 4.00), (650, 440, 1.52)), 0.03), face((650, 440, 1.42), (600, 690, 1.13), (885, 770, 2.25)), (*face((735, 232, 3.60), (860, 450, 2.60), (650, 440, 1.46)), 0.03), below(at(600, 770, 1.12)[1] - 0.04),
        over((560, 255, 4.00), (735, 218, 3.62), 0.05), over((735, 218, 3.62), (870, 312, 3.60), 0.1), (at(874, 325, 3.45), wide((874, 325), (892, 780))), over((100, 565, 1.68), (480, 288, 3.00), 0.35), back(-4.8)]
    slab = [face((884, 345, 4.54), (884, 550, 2.38), (1035, 550, 2.15)), (*face((885, 550, 2.38), (1035, 550, 2.15), (990, 820, 2.42)), 0.15), face((985, 415, 3.10), (1040, 600, 2.05), (1047, 520, 4.6)), face((1040, 600, 2.05), (1063, 840, 2.42), (1075, 700, 4.6)), over((880, 325, 4.70), (985, 415, 3.10), 0.1), back(-5.0), (at(780, 325, 4.6), -wide((780, 325), (820, 780)))]
    # Where the one below ends on the left, as the camera saw it from beside.
    aside = np.cross(seen(BESIDE[1], *LENS, 955, 470, 1.0), seen(BESIDE[1], *LENS, 915, 800, 1.0)); aside = BESIDE[0], aside / np.linalg.norm(aside) * np.sign(aside @ BESIDE[1] @ [-1, 0, 0])
    # Below the ledge a face that leans out, and right of a crack in it another that stands a hand's width before it.
    foot = [(np.array([-1.202, 0.158, -1.101]), np.array([0.556, -0.802, 0.218])), over((20, 745, 1.43), (300, 765, 1.50), 0.12), aside, (at(610, 800, 1.4), wide((640, 790), (590, 1075))), back(-2.6)]
    sill = [(np.array([-0.732, 0.253, -1.213]), np.array([0.577, -0.608, 0.545])), over((308, 765, 1.34), (640, 780, 1.44), 0.2), (at(308, 780, 1.35), -wide((308, 780), (533, 983))), (at(610, 800, 1.4), wide((640, 790), (590, 1075))), back(-2.6)]
    # Right of both the lead one's right face runs on down into the snow.
    heel = [lead[2], (at(610, 800, 1.4), -wide((640, 790), (590, 1075))), (at(600, 700, 1.12), np.array([0, 1.0, 0])), lead[7], back(-2.6)]
    strip = [face((1085, 330, 2.80), (1190, 680, 3.38), (1110, 560, 5.2)), face((1090, 350, 2.72), (1190, 675, 3.36), (1250, 360, 2.55)), over((1085, 330, 2.80), (1255, 355, 2.55), 0.5), back(-6.0), (at(1275, 355, 2.55), wide((1275, 355), (1455, 850)))]
    right = [face((1262, 360, 2.48), (1440, 850, 3.49), (1330, 560, 5.2)), face((1330, 300, 2.10), (1700, 970, 2.66), (1905, 240, 1.38)), over((1290, 285, 2.22), (1460, 192, 1.71), 0.95), over((1460, 192, 1.71), (1910, 225, 1.37), 0.95), back(-5.0)]
    stop = [face((985, 385, 4.46), (1075, 360, 3.62), (1040, 475, 3.47)), face((990, 480, 3.60), (1100, 460, 3.30), (1045, 505, 4.6)), over((980, 372, 4.52), (1090, 350, 3.55), 0.15), back(-5.4), (at(1130, 420, 3.4), wide((1110, 340), (1140, 480))), (at(950, 420, 3.9), -wide((940, 360), (965, 480)))]
    tower = [face((1010, 180, 12.5), (1060, 20, 15.0), (1230, 190, 10.0)), face((1010, 180, 12.5), (1050, 15, 15.0), (1015, 90, 19.0)), over((1085, -130, 15.6), (1320, -80, 12.8), 0.8), face((1330, 0, 12.5), (1375, 150, 9.5), (1390, 60, 17.0)), back(-15.5)]
    side = lambda x, y, far, a, b, s: (at(x, y, far), s * wide(a, b))
    spire = [face((868, 196, 5.0), (908, 190, 5.0), (960, 322, 4.7)), side(908, 190, 5.0, (908, 190), (974, 305), 1), side(868, 196, 5.0, (868, 196), (952, 330), -1), over((868, 196, 5.0), (908, 190, 5.0), 0.3), back(-6.2), below(1.2)]
    nub = [face((948, 226, 8.3), (978, 174, 8.3), (1006, 205, 8.5)), side(948, 226, 8.3, (948, 226), (962, 178), -1), over((958, 180, 8.3), (1002, 188, 8.5), 0.3), side(1010, 200, 8.5, (1010, 188), (990, 260), 1), back(-10.0), below(4.2)]
    # Ribs that run down the right one, each between two faces that meet in an edge from `a` to `b`, so far before its plane; `l` and `r` are where they go into it.
    def on(x, y, near=0.0): (q, n), ray = right[1], at(x, y, 1.0); return x, y, (q @ n) / (ray @ n) - near
    def rib(a, b, l, r, near=0.08): a, b = on(*a, near), on(*b, near); return [face(a, b, on(*l, -0.12)), face(a, b, on(*r, -0.02)), over(a, on(*r, -0.02), 0.6), back(-5.0)]
    ribs = dict(rib_a=rib((1277, 545), (1425, 855), (1240, 700), (1420, 690)), rib_b=rib((1350, 640), (1490, 800), (1385, 770), (1500, 690), 0.06))
    return at, dict(lead=lead, slab=slab, foot=foot, sill=sill, strip=strip, right=right, stop=stop, tower=tower, spire=spire, nub=nub) | ribs | dict(heel=heel)


def drift():
    """The snow left of the rocks of `crack`, by its height: a bank blown up against them with a hollow before them. Heights over the way
    round (0 along -z, to the right) and the logarithm of the way off, from places in the pictures 14 and 72 frames in."""
    from scipy.interpolate import RBFInterpolator
    late = turned(0, 30, 8); at = lambda p: BESIDE[0] + seen(BESIDE[1], *LENS, *p)
    q = np.array([at(p) for p in (
        # The near bank from its brow away, and the ground before it. The gap between it and the rock is `gap`'s.
        (1000, 110, 2.55), (930, 220, 2.24), (780, 330, 2.40), (830, 250, 2.45), (720, 350, 2.75), (860, 150, 2.85), (780, 200, 3.20), (900, 300, 1.50), (870, 380, 1.36), (840, 420, 1.40), (840, 540, 1.32), (830, 640, 1.28), (780, 460, 1.62), (780, 560, 1.40), (770, 660, 1.21),
        (720, 440, 2.25), (720, 540, 1.62), (720, 640, 1.36), (720, 740, 1.12), (660, 460, 2.50), (660, 540, 1.85), (660, 620, 1.65), (660, 740, 1.12), (600, 420, 2.90), (600, 500, 2.35), (600, 580, 2.08), (600, 660, 1.82), (600, 740, 1.45), (640, 345, 3.00),
        (720, 860, 1.10), (780, 860, 1.15), (840, 900, 1.05), (660, 900, 1.10), (940, 880, 1.28), (880, 940, 1.14), (1000, 920, 1.42), (1060, 930, 1.45), (1180, 930, 1.57), (1240, 980, 1.40), (820, 980, 1.08), (1000, 980, 1.28), (900, 1000, 1.12), (1100, 1050, 1.20),
        # The slope that runs down and away behind it.
        (540, 420, 2.95), (540, 540, 2.63), (540, 620, 2.24), (540, 700, 2.04), (480, 460, 3.10), (480, 580, 2.87), (480, 660, 2.54), (480, 740, 2.34), (420, 540, 3.40), (420, 620, 3.25), (420, 700, 2.82), (420, 770, 2.62), (300, 640, 4.05), (300, 740, 3.92), (180, 660, 5.00), (180, 740, 4.75),
        (540, 900, 1.50), (460, 980, 1.70), (20, 560, 5.80), (60, 620, 5.60), (-150, 620, 5.40), (-300, 680, 5.20),
        # Past its edge it falls to the valley: hidden, a little under the lines of sight.
        (20, 660, 9.0), (200, 700, 9.0), (-150, 730, 9.0), (-300, 800, 9.0), (20, 780, 18.0), (200, 800, 18.0), (-150, 900, 18.0), (-300, 960, 18.0), (380, 600, 9.0), (380, 640, 18.0),
        (690, 290, 4.20), (700, 310, 6.50), (700, 330, 12.00), (740, 330, 16.50), (860, 330, 17.50), (620, 370, 15.00))]
        + [seen(late, *LENS, *p) for p in ((250, 345, 4.6), (100, 350, 4.8))]
        # Under the rocks and to the right, where nothing of it is seen; and all about behind the eye.
        + [(0.3, -1.7, -2.0), (1.0, -1.7, -1.0), (0.2, -1.7, -4.5), (3.5, -1.7, -3.5), (1.5, -1.8, 1.5), (0, -1.6, 2.5), (-1.5, -1.6, 2.2), (-5, -2.4, 4.0), (-9, -3.0, 6.0), (0, -2.5, 9.0), (6, -2.5, 4.0), (3.0, 0.5, -14.0)])
    way = lambda x, z: np.stack([1.6 * np.arctan2(x, -z), np.log(np.maximum(np.hypot(x, z), 0.35))], -1); flat = way(q[:, 0], q[:, 2]); wrap = np.concatenate([flat, flat + [1.6 * 2 * np.pi, 0], flat - [1.6 * 2 * np.pi, 0]])
    a, l = np.meshgrid(np.linspace(-np.pi, np.pi, 721), np.linspace(np.log(0.35), np.log(24), 460), indexing='ij'); h = RBFInterpolator(wrap, np.tile(q[:, 1] / np.exp(flat[:, 1]), 3), kernel='thin_plate_spline', smoothing=6e-3)(np.stack([1.6 * a.ravel(), l.ravel()], 1)).reshape(a.shape) * np.exp(l)
    # Blown into long waves and lumps, each as large as it is far off,.
    r = np.random.default_rng(31); wave = lambda n, m: zoom(np.concatenate([w := r.normal(size=(n, m)), w[:1]]), (a.shape[0] / (n + 1), a.shape[1] / m), order=3)[:a.shape[0], :a.shape[1]]
    # Behind its brow it falls away, before the hillside.
    h -= 0.5 * np.clip(np.exp(l) - 5, 0, 20) * np.exp(-((np.degrees(a) + 45) / 25) ** 4); back = np.clip((-75 - np.degrees(a)) / 45, 0, 1); h -= 0.9 * back * back * (3 - 2 * back) * smax(np.exp(l) - 2.5, 0, 1.5)
    h += np.exp(l) * (0.012 * wave(26, 9) + 0.003 * wave(50, 34) + 0.0022 * wave(150, 90)); return a, l, h.astype(np.float32)


def brow(z):
    """The bank's crest, how far to the right and how high, by how far on: it climbs steeply away from the eye."""
    at = (0.4, 0.73, 0.78, 0.885, 1.02, 1.13, 1.26, 1.41, 1.60, 1.70, 2.1, 2.6, 3.5); return [np.interp(-z, at, q).astype(np.float32) for q in ((-1.20, -1.50, -1.545, -1.65, -1.76, -1.83, -1.89, -1.97, -2.05, -2.15, -2.45, -2.70, -3.2), (-0.50, -0.37, -0.30, -0.20, -0.07, 0.09, 0.30, 0.57, 0.95, 1.20, 1.90, 2.40, 2.8))]


def gap(b, blown):
    """What the wind scoured out between the bank and the rock: the bank ends in a side that leans back by 60 degrees and runs out into a level floor, and one tongue of snow reaches over to the rock, whose thin end is `tongue`'s."""
    from scipy.interpolate import RBFInterpolator
    x, y = brow(b.z)
    q = np.array([(-1.5, -0.44, -0.65), (-1.3, -0.36, -0.8), (-1.6, -0.30, -1.0), (-1.3, -0.29, -1.1), (-1.7, -0.29, -1.2), (-1.3, -0.33, -1.35), (-1.8, -0.31, -1.45), (-1.5, -0.38, -1.6), (-1.9, -0.36, -1.75), (-1.4, -0.37, -1.8), (-2.0, -0.42, -2.0), (-1.4, -0.43, -2.0), (-2.2, -0.50, -2.4), (-1.4, -0.52, -2.4), (-2.4, -0.60, -3.0), (-1.4, -0.65, -3.0), (-1.0, -0.20, -1.0), (-0.93, -0.12, -1.15), (-0.95, -0.14, -1.45), (-0.65, -0.08, -1.15), (-0.65, -0.12, -1.6)])
    floor = RBFInterpolator(q[:, [0, 2]], q[:, 1], smoothing=0.01)(np.stack([g.ravel() for g in np.broadcast_arrays(b.x[0], b.z[:, 0])], 1)).reshape(b.shape[0], 1, b.shape[2]) + 0.006 * b.noise((0.15, 9, 0.15), 20)
    low = np.cross(*(seen(turned(0, 30, 8), *LENS, x, 1110, 1.0) for x in (60, 1100))); low *= np.sign(low[1]); floor = smin(floor, (-(low[0] * b.x + low[2] * b.z) / low[1]).astype(np.float32), 0.05)
    # It rises to the front of the left rock's foot, or one looks up under the rock; right of that a hole stays open.
    u, v = b.x + 1.58, b.z + 1.36; along, out = 0.514 * u - 0.857 * v, 0.857 * u + 0.514 * v; on = np.clip((along + 0.35) / 0.2, 0, 1) * np.clip((0.42 - along) / 0.14, 0, 1)
    floor = floor + on * (smax(floor, (-0.135 - 0.62 * np.maximum(out, 0) + 0.010 * b.noise((0.10, 9, 0.10), 23)).astype(np.float32), 0.07) - floor)
    wall = (x + 0.34 * (y - smax(b.y, floor, 0.22)) + 0.014 * b.noise(0.24, 18) + 0.003 * b.noise((0.10, 0.07, 0.10), 19, 2) - b.x) / 1.25
    a, c = np.array([-1.86, 0.52, -1.40]), np.array([-1.42, 0.345, -1.02]); t = np.clip(((b.x - a[0]) * (c - a)[0] + (b.y - a[1]) * (c - a)[1] + (b.z - a[2]) * (c - a)[2]) / ((c - a) @ (c - a)), 0, 1)
    tongue = 0.20 * (1 - t) ** 1.6 + 0.015 - np.sqrt(sum((g - (o + t * (e - o))) ** 2 * k for g, o, e, k in zip((b.x, b.y, b.z), a, c, (1, 2.2, 1)))); inside = np.clip((-0.45 - b.x) / 0.2, 0, 1)
    return smax(smax(smin(blown, wall, 0.38), np.where(inside > 0, (floor - 1.1 * smax(x - 0.05 - b.x, 0, 0.16) - b.y) / 1.25 - 0.5 * (1 - inside), -1), 0.26), tongue, 0.16).astype(np.float32)


def tongue():
    """The end of the snow that reaches from the bank over to the rock, which is too thin for the bank's own steps."""
    way = np.array(((-1.66, 0.445, -1.23), (-1.50, 0.38, -1.09), (-1.36, 0.308, -0.935), (-1.28, 0.240, -0.826), (-1.235, 0.211, -0.800))); thick = (0.085, 0.045, 0.020, 0.011, 0.003)
    c = Block(way.min(0) - 0.12, way.max(0) + 0.12, 0.006); g = [np.broadcast_to(q, c.shape) for q in (c.x, c.y, c.z)]; f = np.full(c.shape, -1, np.float32)
    for a, d, u, v in zip(way, np.diff(way, axis=0), thick, thick[1:]):
        t = np.clip(sum((q - o) * e for q, o, e in zip(g, a, d)) / (d @ d), 0, 1); f = np.maximum(f, u + t * (v - u) - np.sqrt(sum(k * (q - o - t * e) ** 2 for q, o, e, k in zip(g, a, d, (1, 3, 1)))))
    return c.mesh((gaussian_filter(f, 1.5) + 0.005 * c.noise(0.05, 75, 2)).astype(np.float32), None)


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
    side = np.clip((-0.13 - b.x) / 0.35, 0, 1); ground = ground - 0.30 * side * np.clip(1 - 2 * bank, 0, 1) - 0.26 * np.exp(-((b.x - at(1090, 800, 2.45)[0]) / 0.17) ** 2) * np.exp(-((b.z - at(1090, 800, 2.45)[2]) / 0.9) ** 2); still = np.clip((b.x + 0.80) / 0.35, 0, 1) # nobody trod below the bank
    snow = (ground - b.y) * steep + 0.012 * still * lump + still * (0.055 * (0.8 - np.abs(b.noise((0.30, 0.5, 0.22), 14))) + 0.026 * (np.abs(b.noise(0.11, 15)) - 0.7) + 0.009 * (np.abs(b.noise(0.05, 17)) - 0.7))
    def heap(p, size): return 1 - np.sqrt(((b.x - p[0]) / size[0]) ** 2 + ((b.y - p[1]) / size[1]) ** 2 + ((b.z - p[2]) / size[2]) ** 2)
    dug = np.maximum.reduce([s[1] * heap(at(*p), s) for p, s in (((820, 1010, 1.88), (0.40, 0.52, 0.42)), ((790, 880, 1.66), (0.25, 0.27, 0.27)), ((935, 960, 2.15), (0.34, 0.36, 0.36)), ((700, 1085, 1.62), (0.25, 0.30, 0.28)), ((715, 930, 1.36), (0.22, 0.25, 0.24)), ((640, 1040, 1.18), (0.16, 0.18, 0.18)), ((1010, 1050, 2.24), (0.30, 0.28, 0.38)))] + [r * heap(q, (r, r, r)) for *q, r in ((-0.27, 0.14, -1.27, 0.25), (-0.38, 0.06, -1.31, 0.26), (-0.49, -0.03, -1.34, 0.27), (-0.56, -0.19, -1.34, 0.27))])
    # Thrown up in lumps with creases between them, large and small.
    burst = 0.075 * (np.abs(b.noise((0.24, 0.34, 0.24), 21)) - 0.7) + 0.050 * (np.abs(b.noise((0.10, 0.15, 0.10), 22)) - 0.7) + 0.012 * (np.abs(b.noise(0.05, 23)) - 0.7) + 0.004 * grain; snow = smax(snow, dug + burst, 0.03) + 0.003 * still * grain
    # Close by the bank is part of the same volume, and runs down into what was trodden: as a heightfield about the eye its steep side is long thin triangles, and the grain of the snow combs them into hair.
    a, l, h = drift(); x, z = b.x[0], b.z[:, 0]; far = np.log(np.clip(np.hypot(x, z), 0.35, 24)); top = map_coordinates(h, [(np.arctan2(x, -z) + np.pi) / (2 * np.pi) * (a.shape[0] - 1), (far - np.log(0.35)) / np.log(24 / 0.35) * (a.shape[1] - 1)], order=1, mode='nearest')[:, None, :]
    # It is a ridge, not a step: left of its brow it falls away nearly as steeply.
    u, v = brow(b.z); left = u - b.x; on = np.clip((-0.3 - b.z) / 0.3, 0, 1) * np.clip((3.4 + b.z) / 0.8, 0, 1); there = np.take_along_axis(top, np.clip(np.round((u - b.low[0]) / b.d), 0, b.shape[2] - 1).astype(int), 2)
    top = top + on * ((v + 0.04 - there) * np.clip((1.9 - left) / 1.5, 0, 1) - 0.5 * smax(np.minimum(left, 0.8), 0, 0.1) * np.clip((1.9 - left) / 0.7, 0, 1))
    blown = gap(b, ((top - b.y) / np.sqrt(1 + sum(g ** 2 for g in np.gradient(top, b.d, axis=(0, 2))))).astype(np.float32)); blown += 0.003 * (np.abs(b.noise(0.10, 31)) - 0.7) + 0.002 * b.noise(0.055, 32); trodden = snow; white = smax(snow, blown, 0.2).astype(np.float32)
    # Where it lies against rock it clings a few centimetres up it, or an edge that only just breaks through shows as shards.
    white = np.maximum(white, np.minimum(white + 0.035 + 0.015 * b.noise(0.12, 27), np.maximum.reduce([*cut.values()]) + 0.012)).astype(np.float32)
    # What is near is finer: the heap, and pillows on the ledge of the left one, thick in the middle, thin at the rim and nearly flat below.
    def window(some, d):
        # The room those lumps take up, in finer steps, and the snow that is there.
        q, w = np.array([at(*p[:3]) for p in some]), np.array([np.linalg.norm(at(*p[:3]) - at(p[0] + max(p[3:]), *p[1:3])) for p in some])[:, None]; return finer(b, white, (q - 1.3 * w).min(0) - 0.05, (q + 1.3 * w).max(0) + 0.05, d)
    parts = []
    # The heap and the way up into the gap, with bits of the wind's slab broken over them.
    c, f = window(((800, 950, 1.80, 240, 0), (640, 1060, 1.45, 160, 0), (1050, 540, 3.6, 40, 0), (1260, 720, 3.5, 40, 0), (1690, 1060, 2.5, 60, 0), (1900, 1075, 2.45, 40, 0)), 0.011); f += 0.004 * (np.abs(c.noise(0.030, 24)) - 0.7)
    thrown = np.clip(1 + map_coordinates(dug, [((a - o) / b.d).ravel() for a, o in zip(np.broadcast_arrays(c.z, c.y, c.x), b.low[::-1])], order=1).reshape(f.shape) / 0.06, 0, 1); f += thrown * (0.016 * (np.abs(c.noise(0.075, 25)) - 0.6) + 0.008 * (np.abs(c.noise(0.036, 26)) - 0.6))
    r = np.random.default_rng(6); lie = np.array([at(*p) for p in zip(np.concatenate([r.uniform(600, 1000, 150), r.uniform(1080, 1600, 14)]), np.concatenate([r.uniform(770, 1080, 150), r.uniform(700, 1080, 14)]), np.full(164, 1.0))]); steps = np.arange(1.0, 3.8, 0.012)[:, None, None] * lie[None]
    deep = map_coordinates(f, ((steps - c.low) / c.d)[..., ::-1].reshape(-1, 3).T, order=1, cval=-1).reshape(steps.shape[:2]) > 0; hit = deep.any(0) & (np.arange(164) % 3 == 0); size = np.clip(r.lognormal(np.log(0.020), 0.5, 164), 0.010, 0.060) * np.where(np.arange(164) < 150, 1, 1.6); f = gaussian_filter(chips(c, f, steps[deep.argmax(0), np.arange(164)][hit], size[hit], 7), 0.9)
    parts.append((c, f)); near = [(c.low + 0.06, c.low + c.d * np.array(c.shape[::-1]) - 0.06) for c, _ in parts]; within = lambda p: np.max([np.minimum(p.T - low, high - p.T).min(1) for low, high in near], 0)
    def pillow(p, size, torn=9.0):
        c = Block(p - np.array(size) * 1.15, p + np.array(size) * 1.15, 0.007); rough = c.noise(0.05, 72, 3); up = c.y - p[1]; tall = np.where(up > 0, size[1], 0.5 * size[1])
        # Round all over, dented where bits fell on it.
        f = (1 - np.sqrt(((c.x - p[0]) / size[0]) ** 2 + ((c.z - p[2]) / size[2]) ** 2 + (up / tall) ** 2)) * size[1] + 0.007 * c.noise(0.13, 73, 2) + 0.0015 * (0.7 - np.abs(c.noise(0.035, 74)))
        return c, smin(f, p[0] + torn * size[0] + 0.014 * rough + 0.10 * up - c.x, 0.02)
    parts += [pillow(np.array([-1.20, 0.47, -0.99]), (0.18, 0.185, 0.24)), pillow(np.array([-0.819, 0.437, -1.12]), (0.22, 0.13, 0.16), 0.72)]
    whole = b.mesh(white, None); some = lambda m, here: (*m[:3], m[3][map_coordinates(here.astype(np.float32), ((m[0][m[3]].mean(1) - b.low) / b.d)[:, ::-1].T, order=1) > 0.5], None)
    far_off = Block((-2.5, 3.6, -16.0), (8.5, 16.0, -4.6), 0.07); lain = [*crack_snow(at, planes | beyond), crack_fir(), crack_hill()]
    p = np.stack([np.exp(l) * np.sin(a), h, -np.exp(l) * np.cos(a)], -1); d = np.cross(np.gradient(p, axis=0), np.gradient(p, axis=1)); d *= np.sign(d[..., 1:2]); d /= np.linalg.norm(d, axis=2, keepdims=True)
    n, m = a.shape; k = np.arange(n * m).reshape(n, m); t = np.concatenate([np.stack([k[:-1, :-1], k[1:, 1:], k[1:, :-1]], 2).reshape(-1, 3), np.stack([k[:-1, :-1], k[:-1, 1:], k[1:, 1:]], 2).reshape(-1, 3)]); p, d = p.reshape(-1, 3), d.reshape(-1, 3); q = t[len(t) // 3]
    slope = (p, d, p[:, [0, 2]], t if np.cross(p[q[1]] - p[q[0]], p[q[2]] - p[q[0]]) @ d[q[0]] > 0 else t[:, ::-1], None)
    bank = [sunk(outside(some(whole, (blown - trodden > -0.04) | (b.x < -0.15)), near), lambda p: within(p) / 0.02), outside(slope, [(b.low + 0.12, b.low + b.d * np.array(b.shape[::-1]) - 0.12)])]
    layers, blocks = crack_beds(at, planes), {}
    for k, d in dict(lead=0.010, heel=0.010, foot=0.008, sill=0.008, nub=0.03, slab=0.010, strip=0.010, right=0.009, rib_a=0.009, rib_b=0.009, stop=0.014, tower=0.045, spire=0.02).items():
        if k in beyond: blocks[k] = hewn(far_off, beyond[k], layers[k], 73, d, np.full(far_off.shape, -1, np.float32))
        # Each may have broken off as far behind its planes as that.
        else: blocks[k] = hewn(b, planes[k], layers[k], 40 + 5 * list(planes).index(k), d, np.maximum.reduce([white - 0.05] + [v - 0.05 - 3 * layers[j][2] for j, v in cut.items() if j != k]))
    snow = [sunk(outside(some(whole, (blown - trodden < 0.04) & (b.x > -0.17)), near), lambda p: within(p) / 0.02), *(c.mesh(f, None) for c, f in parts), *lain, tongue()]; snow[1] = sunk(snow[1], lambda p: -within(p) / 0.03)
    # About the heap's foot nobody dug: that is the bank's snow still, though in the heap's fine steps.
    past = lambda p: np.minimum(p[0] + 0.85, np.maximum(-1.2 - p[2], p[0] + 0.15)); v, n, uv, t, _ = snow[1]; far = past(v[t].mean(1).T); snow[1] = sunk((v, n, uv, t[far > 0], None), lambda p: 1 - past(p) / 0.03); bank.append(sunk((v, n, uv, t[far < 0.05], None), lambda p: past(p) / 0.04)); bare = lambda m: (np.float32(m[0]), np.float32(m[1]), np.int32(m[3])); return blocks | {f'snow{i}': bare(m) for i, m in enumerate(snow)} | {f'bank{i}': bare(m) for i, m in enumerate(bank)} | {'shade': bare(crack_shade())}


def crack_shade():
    """What stands behind the eye, up the sun's way (164 degrees round and 17 up, up being up): the shoulder of the hill, which keeps the sun off the rocks, the bank and the hillside, but not off the valley and the tops of what stands lower down."""
    m = LEVEL.T @ turned(164, 17, 0); u = np.array([-45, 8, 10, 13, 18, 70.0]); top = np.array([34, 34, 13, 2, -3, -8.0]); p = np.concatenate([np.stack([u, h, np.full(6, -95.0)], 1) for h in (top, np.full(6, -45.0))]) @ m.T; t = np.array([q for k in range(5) for q in ((k, k + 6, k + 7), (k, k + 7, k + 1))])
    shade = (np.concatenate([p, p - 0.5 * m[:, 2]]), np.concatenate([np.broadcast_to(m[:, 2], p.shape), np.broadcast_to(-m[:, 2], p.shape)]), np.zeros((24, 2)), np.concatenate([t, t[:, ::-1] + 12]), None)
    # And a floor under it all, or the light of the valley comes up between the rocks and the snow.
    f = np.array([(x, -2.3, z) for x in (-1.9, 6.0) for z in (-9.0, 2.5)]) @ LEVEL; t = np.array([(0, 1, 2), (1, 3, 2)]); return joined(shade, (np.concatenate([f, f]), np.repeat([LEVEL[1], -LEVEL[1]], 4, 0), np.zeros((8, 2)), np.concatenate([t, t[:, ::-1] + 4]), None))


def crack_snow(at, planes):
    """What fell on the rocks of `crack`, on the near ones and on the crag beyond."""
    def fallen(names, low, high, d, deep, more=lambda c: None, broken=0):
        c = Block(low, high, d); rock = np.maximum.reduce([c.cut([(LEVEL @ (p - n * broken), LEVEL @ n, *soft) for p, n, *soft in planes[k]], 0.004) for k in names]); v, n, _, t, _ = c.mesh((laid(rock, d, deep, 7, more(c), 39) + (d < 0.03) * (0.025 * (np.abs(c.noise(0.16, 61)) - 0.7) + 0.009 * (np.abs(c.noise(0.07, 62)) - 0.7))).astype(np.float32), None)
        # What runs along just under a face would show where that broke off further back, so past its rim it is pressed in deeper.
        inside = lambda p: map_coordinates(rock, ((p - c.low) / d)[:, ::-1].T, order=1); t = t[inside(v[t].mean(1)) < 0.03]; under = np.clip(inside(v) / 0.012, 0, 1); into = np.stack([map_coordinates(np.gradient(rock, d, axis=k), ((v - c.low) / d)[:, ::-1].T, order=1) for k in (2, 1, 0)], 1)
        v = v + 0.06 * (under * under * (3 - 2 * under))[:, None] * into; used, t = np.unique(t, return_inverse=True); return v[used] @ LEVEL, n[used] @ LEVEL, None, t.reshape(-1, 3), None
    # What slid down from above lies in heaps along the crest and over the block in the gap, and the great cushion over the right one hangs from what is higher still: where in the picture, how far off, half how wide and how thick.
    heaps = [(at(x, y, far), (w, tall, w)) for x, y, far, w, tall in ((790, 220, 3.70, 0.26, 0.20), (835, 270, 3.62, 0.22, 0.18), (870, 215, 4.30, 0.30, 0.18), (905, 200, 4.85, 0.28, 0.16), (905, 290, 3.95, 0.22, 0.16), (950, 300, 4.40, 0.24, 0.18), (965, 250, 4.90, 0.24, 0.20), (1012, 315, 4.10, 0.20, 0.18), (1085, 300, 3.50, 0.16, 0.10))] + [(at(1800, 75, 2.62), (1.05, 0.62, 0.72))]
    slid = lambda c: reduce(lambda a, b: smax(a, b, 0.5), [1 - np.sqrt(sum(((a - o) / w) ** 2 for a, o, w in zip((c.x, c.y, c.z), LEVEL @ p, size))) for p, size in heaps]) + 0.35 * (np.abs(c.noise(0.26, 63)) - 0.55) + 0.12 * (np.abs(c.noise(0.12, 64)) - 0.6)
    return [fallen([k for k in planes if k not in ('foot', 'sill', 'heel', 'tower', 'nub')], (-3.2, 0.0, -6.4), (3.2, 3.6, -0.3), 0.016, 0.20, slid), fallen(['tower', 'nub'], (-2.0, 2.5, -15.0), (8.0, 13.0, -5.0), 0.05, 0.5, broken=0.25)]  # so far its ledges broke off


def crack_hill():
    """The hillside far left of the rocks of `crack`, a heightfield about the eye: how high it stands against the sky, degrees, by the way there (0 along -z), as the pictures have it."""
    a, l = np.meshgrid(np.radians(np.linspace(-100, 0, 420)), np.linspace(np.log(4.5), np.log(34), 330), indexing='ij'); r = np.exp(l); rng = np.random.default_rng(12)
    wave = lambda n, m: zoom(rng.normal(size=(n, m)), (a.shape[0] / n, a.shape[1] / m), order=3)
    sky = np.interp(np.degrees(a), (-100, -88, -78, -66, -60, -56, -48.7, -46.4, -43.5, -40, -36.8, -34, -29, -20, 0), (-50, -45, -35, -5, 28, 34, 30.2, 27.4, 24.4, 21.7, 20.2, 19.6, 18, 14, 4)); sky = np.apply_along_axis(lambda q: gaussian_filter(q, 6), 0, sky)
    far = np.exp(-(l - np.log(14)) ** 2 / 0.32); y = r * np.tan(np.radians(sky)); y = y * far + np.minimum(y, -2.6) * (1 - far)
    # Blown into ripples and long waves, and strewn with what slid down it.
    y += r * (0.009 * wave(9, 12) + 0.0022 * wave(26, 60) + 0.0011 * wave(60, 150)) + 0.13 * np.clip(wave(120, 100) - 0.8, 0, 1.5) * np.exp(-((np.degrees(a) + 40) / 5) ** 2 - ((l - np.log(12)) / 0.16) ** 2)
    p = np.stack([r * np.sin(a), y, -r * np.cos(a)], -1); d = np.cross(np.gradient(p, axis=0), np.gradient(p, axis=1)); d *= np.sign(d[..., 1:2]); d /= np.linalg.norm(d, axis=2, keepdims=True); n, m = a.shape; k = np.arange(n * m).reshape(n, m)
    t = np.concatenate([np.stack([k[:-1, :-1], k[1:, 1:], k[1:, :-1]], 2).reshape(-1, 3), np.stack([k[:-1, :-1], k[:-1, 1:], k[1:, 1:]], 2).reshape(-1, 3)]); p, d = p.reshape(-1, 3), d.reshape(-1, 3); q = t[len(t) // 3]
    return p @ LEVEL, d @ LEVEL, None, t if np.cross(p[q[1]] - p[q[0]], p[q[2]] - p[q[0]]) @ d[q[0]] > 0 else t[:, ::-1], None


def crack_fir():
    """The bushes below that fir, so deep under snow that they are cushions, one on the other."""
    c = Block((-7.7, -3.6, -3.3), (-3.2, 0.4, 2.2), 0.025); f = np.full(c.shape, -1, np.float32)
    for p, size in (((-4.69, -1.74, -0.11), (0.78, 0.66, 0.72)), ((-5.04, -1.95, 0.64), (0.56, 0.34, 0.5)), ((-4.53, -2.03, 0.7), (0.74, 0.36, 0.62)), ((-4.24, -1.73, -0.7), (0.56, 0.3, 0.5))): f = np.maximum(f, min(size) * (1 - np.sqrt(sum(((a - o) / w) ** 2 for a, o, w in zip((c.x, c.y, c.z), p, size)))))
    f = gaussian_filter(f, 2.2) + 0.02 * c.noise(0.16, 51); v, n, _, t, _ = c.mesh(smax(laid(f, c.d, 0.10, 9, steep=55), f, 0.03).astype(np.float32), None); return v @ LEVEL, n @ LEVEL, None, t, None


def crack_beds(at, planes):
    """Of each block of `crack`: across what its layers lie, how thick they are and how deep the ledges; the lead one's right face is one of them, the walls to the right are cut across theirs."""
    way = lambda p, q: (at(*q) - at(*p)) / np.linalg.norm(at(*q) - at(*p)); across = lambda k, i, t, tilt: np.cross(t, planes[k][i][1]) + tilt * planes[k][i][1]; down = way((1277, 545, 3.04), (1425, 855, 3.60))
    return dict(lead=((-0.085, 0.349, 0.933), 0.10, 0.014), heel=((-0.085, 0.349, 0.933), 0.10, 0.014), foot=((-0.085, 0.349, 0.933), 0.10, 0.014), sill=((-0.085, 0.349, 0.933), 0.10, 0.014), slab=((0.1, 1, 0.2), 0.05, 0.005), strip=(across('strip', 1, down, 0.6), 0.07, 0.022), right=(across('right', 1, down, 0.6), 0.13, 0.030), rib_a=(across('right', 1, down, 0.6), 0.06, 0.014), rib_b=(across('right', 1, down, 0.6), 0.06, 0.014), stop=((0.35, 1, 0.2), 0.07, 0.016), tower=((-0.45, 1, 0.3), 0.55, 0.36), spire=((1, 0.5, 0.2), 0.07, 0.020), nub=((0.3, 1, 0), 0.10, 0.020))


def crack(materials):
    """Blocks of dark schist grown over with lichen, a gap between them stopped by another, snow on top and dug out in front. The eye is at 0 and looks up at the gap along -z.
    `materials` holds what examples/materials/materials makes of these four. Its shapes come from the file SHAPES names, if it does: `sculpt.py shapes FILE` makes that, on a machine with 10 GB to spare."""
    shapes = os.environ.get('SHAPES'); file = np.load(shapes) if shapes else None; shapes = {k[:-2]: [file[f'{k[:-1]}{i}'] for i in range(3)] for k in file if k.endswith('/0')} if shapes else crack_shapes(); at, planes = crack_planes(); beds = crack_beds(at, planes)
    shapes = {k: whole(*m[:3]) if k[:4] in ('snow', 'bank') else m for k, m in shapes.items()}
    # The heap had climbed the crack between the ledge and the lead block: a white splinter there.
    v = shapes['bank2'][0]; v[:, 1] = np.where((v[:, 0] < -0.44) & (v[:, 2] < -1.02), np.minimum(v[:, 1], 0.15), v[:, 1])
    sunny, shady, dug, fallen = (made(f'{materials}/{k}') for k in ('lichen_rock', 'lichen_rock_dark', 'packed_snow', 'settled_snow'))
    sunny[0]['factor'] = (0.70, 0.70, 0.92); shady[0]['factor'] = (2.5, 2.35, 2.5)  # this rock is a colder grey, and what lies in the shade not as dark; the ledge is the black one, though the light finds it
    block = lambda k, stuff: clad(shapes.pop(k), stuff, planes[k], np.array(beds[k][0], float) / np.linalg.norm(beds[k][0]))
    left = [block(k, sunny) for k in ('lead', 'heel', 'nub', 'slab')]
    # The one strong colour of the place: a yellow lichen down the block in the middle.
    yellow = crusts(left[3], ((-0.20, 1.60, -2.27, 0.055, 1.2), (-0.24, 1.50, -2.21, 0.050, 1.2), (-0.20, 1.38, -2.14, 0.042, 1.5), (-0.20, 1.20, -2.09, 0.050, 1.4), (-0.18, 1.10, -2.08, 0.036, 1.0), (-0.09, 0.86, -2.13, 0.024, 1.3), (-0.23, 0.76, -2.22, 0.030, 1.0)), {'factor': (0.44, 0.37, 0.035), 'roughness': 0.95})
    left = joined(*left); ledge = joined(*(block(k, ({**shady[0], 'factor': (2.2, 2.2, 3.0)}, *shady[1:])) for k in ('foot', 'sill'))); right = joined(*(block(k, shady) for k in ('strip', 'right', 'rib_a', 'rib_b', 'stop', 'tower', 'spire'))); print('blocks', len(left[3]), len(right[3]), flush=True)
    # The bed and the heap, snow0 and 1, were trodden and dug; all else lies as it fell.
    # The bank and the hillside have their grain laid on square to the way they lean, the hillside a larger one, or it shows how often that is repeated.
    def aslant(n): n = n.mean(0); n /= np.linalg.norm(n); a = np.cross(n, (0, 0, 1)); a /= np.linalg.norm(a); return np.stack([a, n, np.cross(a, n)], 1)
    # The wind left the bank pitted finely; what was dug holds together in lumps.
    pitted = lambda v: (((0.075, 0.016), (0.032, 0.007)),); balls = {'bank0': pitted, 'snow2': pitted, 'snow3': pitted, 'snow4': lambda v: (((0.17, 0.020), (0.055, 0.006)),), 'snow1': lambda v: (((0.11, 0.024), (0.045, 0.007)),)}
    white = lambda stuff, much, names: joined(*(strewn((*shapes[k][:2], None, shapes[k][2], stuff[0]), stuff[1], stuff[2] * (5 if k == 'snow7' else 1), (1, 4) if k == 'snow0' else (1,), much, aslant(shapes['bank0' if k[:4] == 'bank' else k][1]) if k[:4] == 'bank' or k == 'snow7' else np.eye(3), 2 if k == 'bank0' else 1, balls.get(k)) for k in names)); v, n, t = shapes.pop('shade')
    # What keeps the sun off is as dark as rock: the snow's sides that look back at it are near black in the reel.
    return [left, joined(right, (v, n, v[:, :2], t, shady[0])), joined(white(dug, 0.35, ['snow0']), white(dug, 0.6, ['snow1'])), white(fallen, 1, sorted(set(shapes) - {'snow0', 'snow1'})), ledge, yellow]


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


def spruce_snow(materials):
    """What fell on the bent spruce whose plant.gltf is in the folder PLANT names (`zig build laden` writes it): a long cushion on every bough, whose end stays bare, grown together where they lie close, and the heap below."""
    folder = os.environ['PLANT']; doc = json.load(open(f'{folder}/plant.gltf')); blob = open(f"{folder}/{doc['buffers'][0]['uri']}", 'rb').read(); bark = [m['name'] for m in doc['materials']].index('bark'); r = np.random.default_rng(5)
    b = Block((-1.8, -1.3, -1.8), (1.8, 3.9, 1.8), 0.013); white = np.full(b.shape, -1, np.float32); twigs = {}
    for i, mesh in enumerate(doc['meshes']):
        q = next(q for q in mesh['primitives'] if q['material'] == bark); v = accessor(doc, blob, q['attributes']['POSITION'])[accessor(doc, blob, q['indices']).reshape(-1, 3)]; w = np.linspace(0, 1, 9)[:, None, None]; twigs[i] = np.concatenate([(v[:, k] + (v[:, k - 1] - v[:, k]) * w).reshape(-1, 3) for k in range(3)])
    boughs, crown = [], []
    for node in doc['nodes']:
        if node['mesh'] == 0: continue  # the stem
        # Bare close to the stem, where those above keep the snow off, and higher up at the end, where it slid off.
        m = np.reshape(node['matrix'], (4, 4)).T; p = twigs[node['mesh']]; long = p[:, 0].max(); out = p[:, 0] / long; q = p[(out > 0.2) & (out < r.uniform(0.76, 0.92) + 0.2 * (m[1, 3] < 0.9))] @ m[:3, :3].T + m[:3, 3]
        (crown if m[1, 3] > 2.45 else boughs).append((q, long))
    for k, (p, long) in enumerate(boughs + [(np.concatenate([p for p, _ in crown]), 0.5)]):
        n = np.clip(((p.min(0) - 0.25 - b.low) / b.d).astype(int), 0, None), np.minimum(((p.max(0) + (0.25, 0.45, 0.25) - b.low) / b.d).astype(int), b.shape[::-1])
        # The twigs, filled in where they are less than a hand apart.
        held = np.zeros((n[1] - n[0])[::-1], np.float32); held[tuple(((p - b.low) / b.d).astype(int).T[::-1] - n[0][::-1, None])] = 1; high = (p[:, 1].mean() + 0.3) / 3.6
        g = tuple(slice(n[0][j], n[1][j]) for j in (2, 1, 0)); white[g] = smax(white[g], laid(gaussian_filter(held, 3.2) - 0.02, b.d, 0.16 if k == len(boughs) else (0.21 - 0.12 * np.clip(high, 0, 1)) * min(long, 1.2) * r.uniform(0.75, 1.3), k, steep=62), 0.025)
    # Its lower half stands in what fell off the boughs above: one torn heap about as wide as they reach.
    p = np.concatenate([p for p, _ in boughs]); out = np.hypot(p[:, 0], p[:, 2]); up = np.linspace(-1.2, 3.0, 15); wide = [np.percentile(out[np.abs(p[:, 1] - y) < 0.25], 99.5) if (np.abs(p[:, 1] - y) < 0.25).any() else 1.2 for y in up]; y = b.y + 0.15 * b.noise(0.5, 58)
    heap = 0.7 * (0.62 * np.interp(b.y, up, wide) - np.hypot(b.x, b.z)) - 1.4 * np.clip(y - 1.1, 0, None) + 0.12 * b.noise(0.45, 59)
    # On it bags as thick as an arm is long, each hanging over the hollow below it.
    low = p[(p[:, 1] < 1.15) & (out > 0.72 * np.interp(p[:, 1], up, wide))]; bags = np.full(b.shape, -1, np.float32)
    for c in low[r.choice(len(low), 70)]:
        w = r.uniform(0.15, 0.34) * np.array([1.25, 0.8, 1.25]); g = tuple(slice(*np.clip(((c[j] - b.low[j] + np.array([-1.1, 1.1]) * w[j]) / b.d).astype(int), 0, b.shape[2 - j])) for j in (2, 1, 0))
        bags[g] = smax(bags[g], w[1] * (1 - np.sqrt(((b.x[:, :, g[2]] - c[0]) / w[0]) ** 2 + ((b.y[:, g[1]] - c[1]) / np.where(b.y[:, g[1]] > c[1], w[1], 0.6 * w[1])) ** 2 + ((b.z[g[0]] - c[2]) / w[2]) ** 2)), 0.05)
    white = smax(white, smax(heap.astype(np.float32), bags + 0.045 * b.noise(0.20, 60), 0.06), 0.03)
    white += 0.02 * (np.abs(b.noise(0.20, 52)) - 0.6); lumps, _ = label(white > 0); large = np.bincount(lumps.ravel()) > 1000; large[0] = True; white[~large[lumps]] = -0.01
    v, n, _, t, _ = b.mesh(white, None); fallen, high, tile = made(f'{materials}/settled_snow'); # What slid off lies in balls, what still lies on the boughs is nearly smooth.
    return [strewn((v, n, None, t, fallen), high, tile, (1,), balls=lambda v: (((0.17, 0.09), (0.075, 0.038), (0.034, 0.010)), np.clip((1.25 - v[:, 1]) / 0.25, 0.2, 1)))]


MADE = dict(crack=crack, chute=chute, lip=lip, tower=tower, spruce_snow=spruce_snow)

if __name__ == '__main__':
    if sys.argv[1] == 'shapes': np.savez(sys.argv[2], **{f'{k}/{i}': a for k, m in crack_shapes().items() for i, a in enumerate(m)}); sys.exit()
    textures, out = sys.argv[1:3]
    for name in sys.argv[3:]:
        parts = MADE[name](textures); glb.write(f'{out}/{name}.glb', parts); print(name, [len(p[3]) for p in parts], 'triangles', flush=True)
