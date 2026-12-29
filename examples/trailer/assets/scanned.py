"""Scanned rock (glTF of Poly Haven, CC0) as pieces to build with: loose stones, and faces laid over any ground as a skin, which the ground's own turf then fills."""
import json
from functools import lru_cache
import cv2
import numpy as np
from scipy.ndimage import distance_transform_edt, gaussian_filter, map_coordinates
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import connected_components
import glb

F = np.float32
CELL = 0.05  # metres between the samples of a face seen from the front


def load(folder, name):
    """Every mesh of a scan: (points, uv, triangles), each about its own middle, and standing as it was found."""
    path = f'{folder}/{name}/{name}.gltf'; doc = json.load(open(path)); blob = open(f'{folder}/{name}/{doc["buffers"][0]["uri"]}', 'rb').read(); out = []

    def read(i):
        a = doc['accessors'][i]; v = doc['bufferViews'][a['bufferView']]; kind = {5123: '<u2', 5125: '<u4', 5126: '<f4'}[a['componentType']]; wide = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3}[a['type']]
        assert v.get('byteStride', 0) in (0, wide * int(kind[2])); return np.frombuffer(blob, kind, a['count'] * wide, v.get('byteOffset', 0) + a.get('byteOffset', 0)).reshape(-1, wide)

    for mesh in doc['meshes']:
        for q in mesh['primitives']: p = read(q['attributes']['POSITION']).astype(float); out.append((p - (p.min(0) + p.max(0)) / 2, read(q['attributes']['TEXCOORD_0']).astype(F), read(q['indices']).reshape(-1, 3).astype(np.int64)))
    return out


def picture(folder, name, dye, size=2048, shine=1.0, skins=()):
    """Its material, with `dye` over its colour, which is linear, and what lies open to the sky, 0 to 1; `shine` times as rough, and smoother still where it is light, which is where it has been broken last.
    `skins`, (uv, triangles) of each mesh that is laid: only the part of its pictures that they use counts for `dye`, so that what is laid has the colour asked for, and not the whole sheet of it."""
    import glob
    tex = lambda what: (lambda f: cv2.resize(cv2.imread(f[0])[..., ::-1], (size, size), interpolation=cv2.INTER_AREA) if f else None)(glob.glob(f'{folder}/{name}/textures/*_{what}_*')); c = tex('diff').astype(F) / 255; arm = tex('arm'); rough = tex('rough') if arm is None else arm
    c = np.where(c < 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4); sky = np.ones(c.shape[:2], F) if arm is None else arm[..., 0] / F(255)
    if skins:
        used = np.zeros((size, size), np.uint8); at = np.concatenate([uv[t] for uv, t in skins]) * size; few = at.reshape(-1, 2).astype(int) % size; used[few[:, 1], few[:, 0]] = 1; [cv2.fillConvexPoly(used, q, 1) for q in at[np.ptp(at, axis=1).max(1) > 8].round().astype(np.int32)]; used = cv2.dilate(used, np.ones((13, 13), np.uint8)) > 0; c[~used] = c[used].mean(0); sky = np.where(used, sky, sky[used].mean())
    light = c.mean(-1); light = np.clip(light / light.mean(), 0.3, 2.2); r = np.zeros_like(rough); r[..., 1] = np.clip(rough[..., 1] * (shine * light ** (-0.35 * (shine < 1))), 105, 250)
    return {'color': glb.png(glb.srgb(np.clip(dye(c, sky), 0.004, 0.8))), 'normal': glb.png(tex('nor_gl')), 'rough': glb.png(r)}


def pieces(p, uv, t):
    """A scan of several stones as one each, about their own middles."""
    same = np.unique(np.round(p, 5), axis=0, return_inverse=True)[1].ravel(); n = same.max() + 1; e = np.concatenate([same[t[:, :2]], same[t[:, 1:]]]); which = connected_components(coo_matrix((np.ones(len(e)), e.T), (n, n)), False)[1][same]
    for k in np.flatnonzero(np.bincount(which[t[:, 0]]) > 1500): m = t[which[t[:, 0]] == k]; used, i = np.unique(m, return_inverse=True); q = p[used]; yield q - (q.min(0) + q.max(0)) / 2, uv[used], i.reshape(-1, 3)


def coarser(p, uv, t, cell):
    """The mesh with one point to every `cell` metres. Pieces of its picture keep apart, their shared rim does not open."""
    n = len(p); e = np.concatenate([t[:, :2], t[:, 1:]]); chart = connected_components(coo_matrix((np.ones(len(e)), e.T), (n, n)), False)[1]
    box = np.unique(np.floor(p / cell).astype(np.int64), axis=0, return_inverse=True)[1].ravel(); many = np.bincount(box)[:, None]; mean = np.stack([np.bincount(box, p[:, k]) for k in range(3)], -1) / many
    key, i = np.unique(np.stack([box, chart], -1), axis=0, return_inverse=True); i = i.ravel(); k = np.bincount(i)[:, None]; at = np.stack([np.bincount(i, uv[:, j]) for j in range(2)], -1) / k; t = i[t]
    same = key[:, 0]; whole = (same[t[:, 0]] != same[t[:, 1]]) & (same[t[:, 1]] != same[t[:, 2]]) & (same[t[:, 0]] != same[t[:, 2]]); return mean[same], at.astype(F), t[whole]


def normals(p, t, same=None):
    """Smooth ones; points of the same place, by `same`, share theirs."""
    if same is None: same = np.unique(np.round(p, 5), axis=0, return_inverse=True)[1].ravel()
    a, b, c = (p[t[:, k]] for k in range(3)); n = np.cross(b - a, c - a); total = np.stack([np.bincount(same[t].ravel(), np.repeat(n[:, k], 3), same.max() + 1) for k in range(3)], -1)[same]
    return total / np.maximum(np.linalg.norm(total, axis=1, keepdims=True), 1e-12)


class Face:
    """A scanned face as a skin: `u` metres along and `v` up its mean plane, `w` out of it less what is wider than `wide` metres, `rim` how far each point is from
    its edge, and `share(x)`: the height over which that share of it stands."""

    def __init__(self, folder, name, big=1.0, cell=0.0, wide=2.0):
        p, uv, t = load(folder, name)[0]; p = p * big
        if cell: p, uv, t = coarser(p, uv, t, cell)
        n = np.cross(p[t[:, 1]] - p[t[:, 0]], p[t[:, 2]] - p[t[:, 0]]).sum(0); n /= np.linalg.norm(n); u = np.cross((0, 1, 0), n); u /= np.linalg.norm(u); v = np.cross(n, u); q = p @ np.stack([u, v, n], -1)
        low = q[:, :2].min(0) - 1; size = np.ceil((q[:, :2].max(0) + 1 - low) / CELL).astype(int); at = ((q[:, :2] - low) / CELL).astype(int); many, tall = (np.zeros(size, F) for _ in range(2)); np.add.at(many, tuple(at.T), 1); np.add.at(tall, tuple(at.T), q[:, 2])
        # The face without its relief, and where there is any face at all.
        r = wide / CELL; ground = gaussian_filter(tall, r) / np.maximum(gaussian_filter(many, r), 1e-6); there = cv2.morphologyEx((many > 0).astype(np.uint8), cv2.MORPH_CLOSE, np.ones((9, 9))); look = lambda a: map_coordinates(a, (q[:, :2] - low).T / CELL - 0.5, order=1, mode='nearest')
        self.u, self.v = (q[:, k] - (q[:, k].min() + q[:, k].max()) / 2 for k in (0, 1)); self.w, self.rim = q[:, 2] - look(ground), look(distance_transform_edt(there) * CELL); self.uv, self.t, self.big = uv, t, big
        self.same = np.unique(np.round(q, 5), axis=0, return_inverse=True)[1].ravel(); inner = np.sort(self.w[self.rim > 0.5]); self.share = lambda x: np.interp(1 - np.asarray(x), np.linspace(0, 1, len(inner)), inner)
        self.name, self.wide, self.tall = name, np.ptp(q[:, 0]), np.ptp(q[:, 1])
