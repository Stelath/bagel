"""Rock without a scan: blocks between joints as solids, and faces to lay over a slope, both with the surface of a recipe of tools/material."""
import json, os
import cv2
import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates
from scipy.spatial import ConvexHull, HalfspaceIntersection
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


def facets(p, size, seed, lean=0.9):
    """How far rock stands out at places (rows of x, y, z) where it broke into pieces about `size` metres, each cut off flat its own way: about -1 to 1. The same wherever it is asked for."""
    q = (p / np.asarray(size)).astype(F); i = np.floor(q).astype(np.int64); best, out = np.full(len(q), 9, F), np.zeros(len(q), F)
    for o in np.ndindex(3, 3, 3):
        c = i + np.array(o) - 1; key = scramble(((c * (73856093, 19349663, 83492791)).sum(1) + seed) & 0xffffffff); r = q - c - np.stack([0.1 + 0.8 * lot(key, k) for k in (1, 2, 3)], -1); far = (r * r).sum(1); m = far < best
        best[m] = far[m]; out[m] = (lot(key, 4) - 0.5 + lean * sum(r[:, k] * (2 * lot(key, 5 + k) - 1) for k in range(3)))[m]
    return out


class Blocks:
    """Ground broken into blocks between joints. A survey, or a shape drawn by hand, rounds such ground off to a slope; here each block is near the height that `ground` has at its middle and leans with it, with a wall that leans back wherever two meet at different heights, and cracks between them.
    `x`, `z` and `ground` are places of a plan (rows along z, `d` metres apart), `u` and `v` the same ones along and across its joints, `size` metres between those. `about(x, z)` gives the middles of the blocks anew, the height of each and whether it broke at all; `crack(x, z)` metres that a joint is open.
    By places of the plan: `one` the block there and `next` the one across the nearest joint, `wall` metres to that (less than 0 in a crack), `own` and `other` the heights of the two, `fill` of what lies in the cracks. By block: `broke`, and `back`, how far its walls lean back in each metre up."""

    def __init__(self, x, z, d, ground, u, v, size, seed, r, about, crack, breaks=3, whole=0.30, lean=0.5, keeps=(0.55, 0.95), tilt=0.07, back=(0.50, 0.20), rise=0.22):
        near, key = joints(u, v, size, seed, breaks, whole, lean); one = np.unique(key, return_inverse=True)[1].reshape(x.shape); n = one.max() + 1; many = np.bincount(one.ravel()); middle = lambda a: np.bincount(one.ravel(), a.ravel()) / many
        xc, zc, yc, broke = about(middle(x), middle(z)); keeps, tilt, back = r.uniform(*keeps, n), r.normal(0, tilt, (2, n)), np.clip(r.normal(*back, n), 0.08, 0.95); yc = yc + r.normal(0, rise, n); self.at, self.d = (float(z[0, 0]), float(x[0, 0])), d
        top = lambda b: yc[b] + keeps[b] * (ground - yc[b]) + tilt[0][b] * (x - xc[b]) + tilt[1][b] * (z - zc[b]); self.broke, self.back, self.one = broke, np.where(broke, back, 0).astype(F), one; self.own = np.where(broke[one], top(one), ground).astype(F)
        # Across the nearest joint, whose crack is a hand wide here and hardly open there.
        gz, gx = np.gradient(near, d); far = np.hypot(gx, gz) + 1e-3; next_ = one[tuple(np.clip(np.round(i).astype(int), 0, m - 1) for i, m in zip((np.arange(x.shape[0])[:, None] - (near / d + 1.5) * gz / far, np.arange(x.shape[1])[None] - (near / d + 1.5) * gx / far), x.shape))]
        same = ~broke[one] & ~broke[next_]; self.wall = np.where(same, 9, near - 0.5 * np.where(broke[one] & broke[next_], crack(x, z), 0)).astype(F); self.next, self.other = next_, np.where(broke[next_], top(next_), ground).astype(F); self.fill = self.filled(ground)

    def filled(self, ground):
        low = np.minimum(self.own, self.other); return np.minimum(low - 0.05, np.maximum(low - 0.7, ground - 1.2)).astype(F)

    def block(self, p):
        """The number of the block at places."""
        return self.one[np.clip(((p[:, 2] - self.at[0]) / self.d).astype(int), 0, self.one.shape[0] - 1), np.clip(((p[:, 0] - self.at[1]) / self.d).astype(int), 0, self.one.shape[1] - 1)]

    def solid(self, cut, rough, sunk=0):
        """Their mesh over a part of the plan, two slices of one step, `sunk` metres lower there."""
        far = cut[0].step or 1; return solid(tuple(a + self.d * c.start for a, c in zip(self.at, cut)), self.d * far, (self.own[cut] - sunk, self.other[cut] - sunk, self.wall[cut], self.back[self.one[cut]], self.back[self.next[cut]]), self.fill[cut] - sunk, rough)


def solid(at, d, tops, fill, rough=None):
    """Blocks as a volume, more than 0 inside, and its mesh: `at` is the place (z, x) of the first sample, `d` the metres between them; `tops` the height of the block at each place of the plan (z, x), of the one across its nearest joint, the metres to the wall
    between them, less than 0 within the crack, and how far the wall of either leans back in each metre up; `fill` the height of what fills the cracks; `rough(p)` what stands out at places, metres, less than 0.3."""
    own, other, wall, back, back_other = (a[:, None] for a in tops); low, high = float(fill.min()) - 2 * d, float(max(own.max(), other.max())) + 2.5 * d; y = low + d * np.arange(int(np.ceil((high - low) / d)) + 1)[None, :, None]; fill = fill[:, None]
    f = np.maximum(np.minimum(wall - back * (y - fill), own - y), np.maximum(np.minimum(-wall - back_other * (y - fill), other - y), fill - y)).astype(F)
    if rough: k = np.nonzero(np.abs(f) < 0.3); f[k] += rough(np.stack([at[1] + d * k[2], low + d * k[1], at[0] + d * k[0]], -1))
    return nets(f, (at[1], low, at[0]), d)


def welded(parts):
    """Meshes (points, normals, triangles) cut side by side as one: they share the points along their rims, and some triangles."""
    at = np.cumsum([0] + [len(q[0]) for q in parts[:-1]]); p, n, t = (np.concatenate(a) for a in zip(*((p, n, t + k) for (p, n, t), k in zip(parts, at)))); same, i = np.unique(np.round(p * 2000).astype(np.int64) @ np.array([1, 1 << 20, 1 << 40]), return_index=True, return_inverse=True)[1:]
    p, n, t = p[same], n[same], i.ravel()[t]; return p, n, t[np.unique(np.sort(t, 1), axis=0, return_index=True)[1]]


def eased(a, t, times):
    """Values at points (rows), each made the mean of what lies about it, that many times over."""
    many = np.maximum(np.bincount(t.ravel(), minlength=len(a)), 1)[:, None]
    for _ in range(times): q = np.repeat(a[t].mean(1), 3, 0); a = np.stack([np.bincount(t.ravel(), c, len(a)) for c in q.T], -1) / many
    return a


def clad(p, n, t, block, recipes, which, turn, much=1.0, seed=8, tops=None):
    """The mesh with a recipe's surface on it, from five sides: `block` gives the number of the block at places, `which` the recipe of each block, `turn` the way its joints run (radians, about y). Its pictures change at its corners and joints only.
    `tops` is the recipe of all that faces up, where dust or turf lies on them.
    Gives (points, normals, uv, triangles, material) for each recipe."""
    c, s = np.cos(turn), np.sin(turn); out = np.array([(c, 0, s), (-c, 0, -s), (-s, 0, c), (s, 0, -c), (0, 1, 0)]); e = np.array([(-s, 0, c), (s, 0, -c), (-c, 0, -s), (c, 0, s), (c, 0, s)]); g = np.cross(out, e)
    r = np.random.default_rng(seed).uniform(size=(len(which), 5, 2)); worn = lambda b, k: which[b] if tops is None else np.where(k == 4, tops, which[b]); place = lambda q, k, b, size: np.stack([(q * e[k]).sum(1) / size + r[b, k, 0], -(q * g[k]).sum(1) / size + r[b, k, 1]], 1)
    # Along an edge that runs aslant to the grid the normals flip from step to step, and with them where a point is lifted to: that gave the edges teeth. So the normals are evened, and the edges worn a little.
    soft = eased(n, t, 4); soft /= np.linalg.norm(soft, axis=1, keepdims=True) + 1e-12; near = np.maximum(soft @ out.T, 0) ** 8 + 1e-12; near /= near.sum(1, keepdims=True); b = block(p - 0.10 * soft); lift = np.zeros(len(p))
    for k in range(5):
        for w, recipe in enumerate(recipes): m = (near[:, k] > 0.01) & (worn(b, k) == w); lift[m] += near[m, k] * recipe.out(*place(p[m], np.full(m.sum(), k), b[m], recipe.size).T) * (0.6 if k == 4 else 1)
    edge = np.clip((0.985 - (soft @ out.T).max(1)) / 0.07, 0, 1); edge = np.minimum(1.5 * eased(edge[:, None], t, 2)[:, 0], 1); lift += (0.6 * eased(lift[:, None], t, 6)[:, 0] - lift) * edge
    p = p + edge[:, None] * (eased(p, t, 1) - p) + soft * (much * lift)[:, None]; face = np.cross(p[t[:, 1]] - p[t[:, 0]], p[t[:, 2]] - p[t[:, 0]]); n = np.stack([np.bincount(t.ravel(), np.repeat(face[:, k], 3), len(p)) for k in range(3)], -1); n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-12
    unit = soft[t].mean(1); side = np.argmax(unit @ out.T, 1); b = block(p[t].mean(1) - 0.10 * unit); made = []
    for w, recipe in enumerate(recipes):
        m = worn(b, side) == w; key = t[m].astype(np.int64) * 5 * len(which) + (b[m] * 5 + side[m])[:, None]; one, i = np.unique(key, return_inverse=True); v, rest = np.divmod(one, 5 * len(which)); made.append((p[v], n[v], place(p[v], rest % 5, rest // 5, recipe.size).astype(F), i.reshape(-1, 3), recipe.material))
    return made


def split(p, t, longest):
    """The mesh with every edge cut in two until none is longer; triangles share their edges, so no gap opens."""
    while True:
        e = np.sort(t[:, [0, 1, 1, 2, 2, 0]].reshape(-1, 2), 1); e, i = np.unique(e, axis=0, return_inverse=True); i = i.reshape(-1, 3); cut = np.linalg.norm(p[e[:, 0]] - p[e[:, 1]], axis=1) > longest
        if not cut.any(): return p, t
        new = np.where(cut, len(p) + np.cumsum(cut) - 1, -1); p = np.concatenate([p, p[e[cut]].mean(1)]); m = new[i]; many = (m >= 0).sum(1); out = [t[many == 0]]
        # Turned so that the edge cut alone, or the one left whole, comes first.
        for k, first in ((1, m >= 0), (2, m < 0)):
            a = np.nonzero(many == k)[0]; o = (np.argmax(first[a], 1)[:, None] + np.arange(3)) % 3; (a0, a1, a2), (m0, m1, m2) = np.take_along_axis(t[a], o, 1).T, np.take_along_axis(m[a], o, 1).T
            out += [np.stack(q, -1) for q in (((a0, m0, a2), (m0, a1, a2)) if k == 1 else ((a0, a1, m1), (a0, m1, m2), (m2, m1, a2)))]
        (a0, a1, a2), (m0, m1, m2) = t[many == 3].T, m[many == 3].T; t = np.concatenate(out + [np.stack(q, -1) for q in ((a0, m0, m2), (m0, a1, m1), (m2, m1, a2), (m0, m1, m2))])


def stone(recipes, which, seed, cell, flat=0.6, faces=11, big=1.0):
    """A loose stone about `big` metres long, broken along a few planes, with the true edges where those meet: (points, normals, uv, triangles, material). `flat`: how far those stand square to each other, as those of a block do."""
    r = np.random.default_rng(seed); long = np.array([0.5, r.uniform(0.26, 0.42), r.uniform(0.30, 0.46)]); square = np.concatenate([np.eye(3), -np.eye(3)]); way = np.concatenate([square + r.normal(0, 0.5 * (1 - flat), (6, 3)), r.normal(size=(faces - 6, 3))]); way /= np.linalg.norm(way, axis=1, keepdims=True)
    reach = np.linalg.norm(way * long, axis=1) * np.r_[r.uniform(0.80, 1.0, 6), r.uniform(0.80, 1.15, faces - 6)]; p = HalfspaceIntersection(np.c_[way, -reach], np.zeros(3)).intersections; p = p[np.unique(np.round(p, 5), axis=0, return_index=True)[1]]; hull = ConvexHull(p); t = hull.simplices
    turned = (np.cross(p[t[:, 1]] - p[t[:, 0]], p[t[:, 2]] - p[t[:, 0]]) * hull.equations[:, :3]).sum(1) < 0; t = np.where(turned[:, None], t[:, ::-1], t); p, t = split(big * p, t, cell); n = normals(p, t, np.arange(len(p)))
    # The larger one is, the more it has broken besides.
    if big > 1: n = eased(n, t, 3); p = p + n * (0.055 * big * facets(p, big * np.array((0.42, 0.26, 0.36)), seed) + 0.018 * big * facets(p, big * np.array((0.13, 0.08, 0.12)), seed + 1))[:, None]; n = normals(p, t, np.arange(len(p)))
    return clad(p, n, t, lambda q: np.zeros(len(q), int), recipes, np.array([which]), r.uniform(0, 3), 0.5, seed)[which]


def normals(p, t, same=None):
    """Smooth ones; points of the same place, by `same`, share theirs."""
    if same is None: same = np.unique(np.round(p, 5), axis=0, return_inverse=True)[1].ravel()
    a, b, c = (p[t[:, k]] for k in range(3)); n = np.cross(b - a, c - a); total = np.stack([np.bincount(same[t].ravel(), np.repeat(n[:, k], 3), same.max() + 1) for k in range(3)], -1)[same]
    return total / np.maximum(np.linalg.norm(total, axis=1, keepdims=True), 1e-12)


def steps(u, v, seed, size=(3.2, 2.3), high=0.45):
    """How far blocks between joints stand out of a face, each its own way and a little aslant, metres: a recipe's own relief is too shallow for turf to fill its hollows."""
    near, key = joints(u, v, size, seed + 40, 3, 0.3, 0.45); one = np.unique(key, return_inverse=True)[1].ravel(); many = np.bincount(one); r = np.random.default_rng(seed); mean = lambda a: (np.bincount(one, a) / many)[one]; k = r.normal(0, [[1], [0.16], [0.16]], (3, len(many)))[:, one]
    return high * np.clip(k[0], -1.6, 1.6) + k[1] * (u - mean(u)) + k[2] * (v - mean(v)) - 0.25 * np.exp(-np.square(near / 0.05))


class Face:
    """A piece of a recipe's surface to bend over a slope, `big` times as large, `wide` by `tall` metres, a point every `cell`: `u` metres along and `v` up it, `w` out of it, `rim` how far each point is from its ragged edge, and `share(x)`: the height over which that share of it stands."""

    def __init__(self, recipe, big=1.0, wide=8.0, tall=7.0, cell=0.06, seed=0):
        a, b = np.arange(-wide / 2, wide / 2 + cell, cell), np.arange(-tall / 2, tall / 2 + cell, cell); u, v = (q.astype(F) for q in np.meshgrid(a, b)); r = np.random.default_rng(seed); o = r.uniform(size=2); uv = np.stack([u / recipe.size / big + o[0], -v / recipe.size / big + o[1]], -1); rag = gaussian_filter(r.normal(size=u.shape), 0.45 / cell); rag /= rag.std()
        i = np.arange(u.size).reshape(u.shape); q = i[:-1, :-1], i[:-1, 1:], i[1:, 1:], i[1:, :-1]; self.t = np.concatenate([np.stack([q[0], q[1], q[2]], -1).reshape(-1, 3), np.stack([q[0], q[2], q[3]], -1).reshape(-1, 3)])
        self.u, self.v, self.uv, self.w = u.ravel(), v.ravel(), uv.reshape(-1, 2).astype(F), big * (recipe.out(uv[..., 0].ravel(), uv[..., 1].ravel()) + steps(u.ravel() / big, v.ravel() / big, seed)); self.rim = (np.minimum(wide / 2 - np.abs(u), tall / 2 - np.abs(v)) - 0.45 + 0.4 * rag).ravel(); self.same = np.arange(u.size); inner = np.sort(self.w[self.rim > 0.5]); self.share = lambda x: np.interp(1 - np.asarray(x), np.linspace(0, 1, len(inner)), inner)
        self.big, self.wide, self.tall = big, wide, tall


if __name__ == '__main__':
    # A block is one block between its joints, whatever its height, and a step between two is a wall of that height.
    z, x = np.meshgrid(np.arange(0, 12, 0.05), np.arange(0, 12, 0.05), indexing='ij'); near, key = joints(x, z, (3.0, 2.5), 5, 3)
    for a, b in ((np.s_[1:], np.s_[:-1]), (np.s_[:, 1:], np.s_[:, :-1])): assert (np.minimum(near[a], near[b])[key[a] != key[b]] < 0.12).all()
    wall = 3 - x[:120, :120]; own, other = np.where(wall > 0, 2.0, 1.0), np.where(wall > 0, 1.0, 2.0); p, n, t = solid((0, 0), 0.05, (own, other, np.abs(wall), 0 * wall, 0 * wall), np.zeros((120, 120))); q = p[np.abs(p[:, 0] - 3) < 0.02]; assert q[:, 1].max() > 1.9 and q[:, 1].min() < 1.1 and abs(p[:, 1].max() - 2) < 0.01
    # An edge aslant to the grid has no teeth, though one picture lifts what lies above it and another lowers what lies below.
    class Uneven:
        size, material, calls = 4.0, 0, 0
        def out(k, u, v): k.calls += 1; return np.full(len(u), 0.15 if k.calls % 5 == 0 else -0.15)
    wall = (3 - x - 0.3 * z)[:120, :120]; own, other = np.where(wall > 0, 2.0, 1.0), np.where(wall > 0, 1.0, 2.0); p, n, t = solid((0, 0), 0.05, (own, other, np.abs(wall), 0 * wall, 0 * wall), np.zeros((120, 120))); q = clad(p, n, t, lambda a: np.zeros(len(a), int), [Uneven()], np.array([0]), 0.3)[0][0]
    rim = q[(q[:, 1] > 1.75) & (np.abs(3 - q[:, 0] - 0.3 * q[:, 2]) < 0.30) & (np.abs(q[:, 2] - 3) < 2)]; line = [rim[np.abs(rim[:, 2] - a) < 0.04][:, :2] @ (1, 0.3) for a in np.arange(1.2, 4.8, 0.05)]; out = np.array([(b[:].max()) for b in line]) + 0.3 * np.arange(1.2, 4.8, 0.05); teeth = np.abs(out[1:-1] - (out[:-2] + out[2:]) / 2).max(); print('teeth %.3f m' % teeth); assert teeth < 0.02
    # Cut finer, a body stays closed and as large as it was.
    p = np.array([(0, 0, 0), (1, 0, 0), (0, 1, 0), (0, 0, 3)], float); t = np.array([(0, 2, 1), (0, 1, 3), (0, 3, 2), (1, 2, 3)]); big = lambda p, t: np.einsum('ij,ij->', p[t[:, 0]], np.cross(p[t[:, 1]], p[t[:, 2]])) / 6; q, k = split(p, t, 0.2); e = k[:, [0, 1, 1, 2, 2, 0]].reshape(-1, 2)
    assert abs(big(q, k) - big(p, t)) < 1e-9 and (np.unique(np.sort(e, 1), axis=0, return_counts=True)[1] == 2).all() and np.linalg.norm(q[e[:, 0]] - q[e[:, 1]], axis=1).max() <= 0.2
    print('blocks', len(np.unique(key)), 'passed')
