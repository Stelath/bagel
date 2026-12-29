"""Rock without a scan: blocks between joints as solids, and faces to lay over a slope, both with the surface of a recipe of tools/material."""
import json, os
import cv2
import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates
from laden import nets

F = np.float32


class Recipe:
    """A material as `material TEXELS FOLDER` writes it: its name in build.zig, the metres its picture covers, and the part of its height that a mesh is to show."""

    def __init__(self, folder):
        about = json.load(open(f'{folder}/material.json')); self.size = about['size'][0]; high = cv2.imread(f'{folder}/height.png', cv2.IMREAD_UNCHANGED).astype(F) / 65535 * about['relief']; high = cv2.resize(high, (1024, 1024), interpolation=cv2.INTER_AREA)
        self.high = gaussian_filter(high - np.median(high), about['shaped'] / self.size * len(high), mode='wrap'); self.material = {'name': os.path.basename(folder)}

    def out(self, u, v):
        """Metres it stands out at `u` and `v` of its picture, in tiles."""
        n = len(self.high); return map_coordinates(self.high, [np.mod(v, 1) * n - 0.5, np.mod(u, 1) * n - 0.5], order=1, mode='grid-wrap')


def scramble(h):
    h = h.astype(np.uint32); h ^= h >> np.uint32(16); h *= np.uint32(0x85ebca6b); h ^= h >> np.uint32(13); h *= np.uint32(0xc2b2ae35); return h ^ (h >> np.uint32(16))


def lot(key, k): return (scramble(key + np.uint32(k)) >> np.uint32(8)) / F(1 << 24)


def joints(u, v, size, seed, breaks=4, whole=0.25, lean=0.25):
    """`joints` of tools/material/joint.zig over a plane without an end: metres to the nearest joint, and a number for the block each place lies in."""
    p, q = u / size[0], v / size[1]; at = lambda i, k: scramble((i.astype(np.int64) * 7919 + k * 104729 + seed).astype(np.uint32)); mean = lambda h, i, by: i + by * (lot(h, 1) - 0.5)
    up = lambda i: (lambda h: (mean(h, i, 0.5) + 0.35 * min(lean, 0.5) * np.sin(q / 3.1 + 6.283 * lot(h, 2)), h, mean(h, i, 0.5)))(at(i, 1)); i = np.floor(p); i = i - (p < up(i)[0]) + (p >= up(i + 1)[0]); (left, key, l), (right, _, r) = up(i), up(i + 1); a = (p - left) / (right - left); wide = (right - left) * size[0]; near = np.minimum(a, 1 - a) * wide
    # What a block does next goes by its sides at their middles, `w` and `h`, the same all over it.
    w = (r - l) * size[0]; steep = np.minimum(lean * w / size[1], 0.28); across = lambda j: (lambda h: (mean(h, j, 0.4) + steep * (2 * lot(h, 2) - 1) * (a - 0.5), h, mean(h, j, 0.4)))(scramble(key + at(j, 2)))
    j = np.floor(q); j = j - (q < across(j)[0]) + (q >= across(j + 1)[0]); (top, below, l), (bottom, _, r) = across(j), across(j + 1); key = below; b = (q - top) / (bottom - top); tall = (bottom - top) * size[1]; h = (r - l) * size[1]; near = np.minimum(near, np.minimum(b, 1 - b) * tall); on = np.ones(np.shape(p), bool)
    for _ in range(breaks):
        on &= lot(key, 11) >= whole; way = w > h; long, t, along = np.where(way, wide, tall), np.where(way, a, b), np.where(way, b, a); half = 0.5 + 0.3 * (lot(key, 12) - 0.5); joint = half + np.clip(lean * (2 * lot(key, 13) - 1) * np.minimum(w, h) / np.maximum(w, h), -0.3, 0.3) * (along - 0.5)
        near = np.where(on, np.minimum(near, np.abs(t - joint) * long), near); second = t >= joint; t, long, share = np.where(second, (t - joint) / (1 - joint), t / joint), long * np.where(second, 1 - joint, joint), np.where(second, 1 - half, half); key = np.where(on, scramble(key * np.uint32(2) + second.astype(np.uint32) + np.uint32(15)), key)
        a, b, wide, tall, w, h = np.where(on & way, t, a), np.where(on & ~way, t, b), np.where(on & way, long, wide), np.where(on & ~way, long, tall), np.where(on & way, w * share, w), np.where(on & ~way, h * share, h)
    return near, key


def solid(at, d, tops, fill):
    """Blocks as a volume, more than 0 inside, and its mesh: `at` is the place (z, x) of the first sample, `d` the metres between them; `tops` the height of the block at each place of the plan (z, x), of the one across its nearest joint, the metres to the wall
    between them, less than 0 within the crack, and how far the wall of either leans back in each metre up; `fill` the height of what fills the cracks."""
    own, other, wall, back, back_other = (a[:, None] for a in tops); low, high = float(fill.min()) - 2 * d, float(max(own.max(), other.max())) + 2.5 * d; y = low + d * np.arange(int(np.ceil((high - low) / d)) + 1)[None, :, None]; fill = fill[:, None]
    f = np.maximum(np.minimum(wall - back * (y - fill), own - y), np.maximum(np.minimum(-wall - back_other * (y - fill), other - y), fill - y)); return nets(f.astype(F), (at[1], low, at[0]), d)


def clad(p, n, t, block, recipes, which, turn, much=1.0, seed=8):
    """The mesh with a recipe's surface on it, from five sides: `block` gives the number of the block at places, `which` the recipe of each block, `turn` the way its joints run (radians, about y). Its pictures change at its corners and joints only.
    Gives (points, normals, uv, triangles, material) for each recipe."""
    c, s = np.cos(turn), np.sin(turn); out = np.array([(c, 0, s), (-c, 0, -s), (-s, 0, c), (s, 0, -c), (0, 1, 0)]); e = np.array([(-s, 0, c), (s, 0, -c), (-c, 0, -s), (c, 0, s), (c, 0, s)]); g = np.cross(out, e)
    r = np.random.default_rng(seed).uniform(size=(len(which), 5, 2)); size = recipes[0].size; place = lambda q, k, b: np.stack([(q * e[k]).sum(1) / size + r[b, k, 0], -(q * g[k]).sum(1) / size + r[b, k, 1]], 1)
    near = np.maximum(n @ out.T, 0) ** 14 + 1e-12; near /= near.sum(1, keepdims=True); b = block(p - 0.10 * n); lift = np.zeros(len(p))
    for k in range(5):
        for w, recipe in enumerate(recipes): m = (near[:, k] > 0.01) & (which[b] == w); lift[m] += near[m, k] * recipe.out(*place(p[m], np.full(m.sum(), k), b[m]).T) * (0.6 if k == 4 else 1)
    p = p + n * (much * lift)[:, None]; face = np.cross(p[t[:, 1]] - p[t[:, 0]], p[t[:, 2]] - p[t[:, 0]]); n = np.stack([np.bincount(t.ravel(), np.repeat(face[:, k], 3), len(p)) for k in range(3)], -1); n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-12
    unit = face / (np.linalg.norm(face, axis=1, keepdims=True) + 1e-12); side = np.argmax(unit @ out.T, 1); b = block(p[t].mean(1) - 0.10 * unit); made = []
    for w, recipe in enumerate(recipes):
        m = which[b] == w; key = t[m].astype(np.int64) * 5 * len(which) + (b[m] * 5 + side[m])[:, None]; one, i = np.unique(key, return_inverse=True); v, rest = np.divmod(one, 5 * len(which)); made.append((p[v], n[v], place(p[v], rest % 5, rest // 5).astype(F), i.reshape(-1, 3), recipe.material))
    return made


def stone(recipes, which, seed, cell, flat=0.6, faces=11):
    """A loose stone about a metre long, broken along a few planes and a little worn: (points, normals, uv, triangles, material). `flat`: how far those stand square to each other, as those of a block do."""
    r = np.random.default_rng(seed); long = np.array([0.5, r.uniform(0.26, 0.42), r.uniform(0.30, 0.46)]); square = np.concatenate([np.eye(3), -np.eye(3)]); way = np.concatenate([square + r.normal(0, 0.5 * (1 - flat), (6, 3)), r.normal(size=(faces - 6, 3))]); way /= np.linalg.norm(way, axis=1, keepdims=True)
    reach = np.linalg.norm(way * long, axis=1) * np.r_[r.uniform(0.80, 1.0, 6), r.uniform(0.92, 1.25, faces - 6)]; a = np.arange(-0.62, 0.62 + cell, cell).astype(F); z, y, x = np.meshgrid(a, a, a, indexing='ij'); f = np.full(x.shape, 9, F)
    for w, d in zip(way, reach): f = np.minimum(f, d - (w[0] * x + w[1] * y + w[2] * z))
    f = gaussian_filter(f, 0.012 / cell); p, n, t = nets(f, (a[0],) * 3, cell); return clad(p, n, t, lambda q: np.zeros(len(q), int), recipes, np.array([which]), r.uniform(0, 3), 0.5, seed)[which]


def normals(p, t, same=None):
    """Smooth ones; points of the same place, by `same`, share theirs."""
    if same is None: same = np.unique(np.round(p, 5), axis=0, return_inverse=True)[1].ravel()
    a, b, c = (p[t[:, k]] for k in range(3)); n = np.cross(b - a, c - a); total = np.stack([np.bincount(same[t].ravel(), np.repeat(n[:, k], 3), same.max() + 1) for k in range(3)], -1)[same]
    return total / np.maximum(np.linalg.norm(total, axis=1, keepdims=True), 1e-12)


class Face:
    """A piece of a recipe's surface to bend over a slope, `big` times as large, `wide` by `tall` metres, a point every `cell`: `u` metres along and `v` up it, `w` out of it, `rim` how far each point is from its ragged edge, and `share(x)`: the height over which that share of it stands."""

    def __init__(self, recipe, big=1.0, wide=8.0, tall=7.0, cell=0.06, seed=0):
        a, b = np.arange(-wide / 2, wide / 2 + cell, cell), np.arange(-tall / 2, tall / 2 + cell, cell); u, v = (q.astype(F) for q in np.meshgrid(a, b)); r = np.random.default_rng(seed); o = r.uniform(size=2); uv = np.stack([u / recipe.size / big + o[0], -v / recipe.size / big + o[1]], -1); rag = gaussian_filter(r.normal(size=u.shape), 0.45 / cell); rag /= rag.std()
        i = np.arange(u.size).reshape(u.shape); q = i[:-1, :-1], i[:-1, 1:], i[1:, 1:], i[1:, :-1]; self.t = np.concatenate([np.stack([q[0], q[1], q[2]], -1).reshape(-1, 3), np.stack([q[0], q[2], q[3]], -1).reshape(-1, 3)])
        self.u, self.v, self.uv, self.w = u.ravel(), v.ravel(), uv.reshape(-1, 2).astype(F), big * recipe.out(uv[..., 0].ravel(), uv[..., 1].ravel()); self.rim = (np.minimum(wide / 2 - np.abs(u), tall / 2 - np.abs(v)) - 0.45 + 0.4 * rag).ravel(); self.same = np.arange(u.size); inner = np.sort(self.w[self.rim > 0.5]); self.share = lambda x: np.interp(1 - np.asarray(x), np.linspace(0, 1, len(inner)), inner)
        self.big, self.wide, self.tall = big, wide, tall


if __name__ == '__main__':
    # A block is one block between its joints, whatever its height, and a step between two is a wall of that height.
    z, x = np.meshgrid(np.arange(0, 12, 0.05), np.arange(0, 12, 0.05), indexing='ij'); near, key = joints(x, z, (3.0, 2.5), 5, 3)
    for a, b in ((np.s_[1:], np.s_[:-1]), (np.s_[:, 1:], np.s_[:, :-1])): assert (np.minimum(near[a], near[b])[key[a] != key[b]] < 0.12).all()
    wall = 3 - x[:120, :120]; own, other = np.where(wall > 0, 2.0, 1.0), np.where(wall > 0, 1.0, 2.0); p, n, t = solid((0, 0), 0.05, (own, other, np.abs(wall), 0 * wall, 0 * wall), np.zeros((120, 120))); q = p[np.abs(p[:, 0] - 3) < 0.02]; assert q[:, 1].max() > 1.9 and q[:, 1].min() < 1.1 and abs(p[:, 1].max() - 2) < 0.01
    print('blocks', len(np.unique(key)), 'passed')
