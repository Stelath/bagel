"""laden.py TREES.gltf TWIGS OUT_FOLDER NAME [VOXEL]: the snow that lies on each tree of a file, as NAME_a.glb and on, in the
place of its tree; TWIGS is the material that catches it. laden.py ROCK.gltf boulder OUT_FOLDER: a boulder and its cap.
laden.py clods OUT_FOLDER: lumps of snow to throw."""
import json, os, sys
import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates
import glb


def nets(f, at, d):
    """The surface where the volume `f` (z, y, x) passes 0, more being inside, as points, normals and triangles; `at` is the
    place of its first sample and `d` the metres between them. Surface nets: a point in each cell the surface crosses."""
    s = f > 0; c = np.stack([s[k & 1:s.shape[0] - 1 + (k & 1), k >> 1 & 1:s.shape[1] - 1 + (k >> 1 & 1), k >> 2:s.shape[2] - 1 + (k >> 2)] for k in range(8)])
    cells = np.argwhere(c.any(0) & ~c.all(0)); number = np.full(c.shape[1:], -1, np.int32); number[tuple(cells.T)] = np.arange(len(cells))
    corner = np.array([[k & 1, k >> 1 & 1, k >> 2] for k in range(8)]); v = np.stack([f[tuple((cells + o).T)] for o in corner], 1)
    total = np.zeros((len(cells), 3)); count = np.zeros(len(cells))
    for i in range(8):
        for j in range(i + 1, 8):
            if np.abs(corner[i] - corner[j]).sum() != 1: continue
            cross = (v[:, i] > 0) != (v[:, j] > 0); t = v[cross, i] / (v[cross, i] - v[cross, j])
            total[cross] += corner[i] + t[:, None] * (corner[j] - corner[i]); count[cross] += 1
    q = cells + total / count[:, None]
    grad = [map_coordinates(g, q.T, order=1) for g in np.gradient(f)]
    faces = []
    for axis in range(3):
        a, b = (axis + 1) % 3, (axis + 2) % 3; hi = [slice(None)] * 3; lo = [slice(None)] * 3; hi[axis] = slice(1, None); lo[axis] = slice(None, -1)
        e = np.argwhere(s[tuple(lo)] != s[tuple(hi)]); e = e[(e[:, a] > 0) & (e[:, b] > 0) & (e[:, a] < f.shape[a] - 1) & (e[:, b] < f.shape[b] - 1)]
        def cell(i, j): p = e.copy(); p[:, a] -= i; p[:, b] -= j; return number[tuple(p.T)]
        quad = np.stack([cell(1, 1), cell(0, 1), cell(0, 0), cell(1, 0)], 1); out = s[tuple(e.T)]
        # Seen from outside; (z, y, x) is a mirrored frame.
        quad = np.where(out[:, None], quad[:, ::-1], quad); faces += [quad[:, [0, 1, 2]], quad[:, [0, 2, 3]]]
    n = -np.stack(grad[::-1], -1); n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-9
    return np.asarray(at) + q[:, ::-1] * d, n, np.concatenate(faces)


def accessor(doc, blob, i):
    a = doc['accessors'][i]; v = doc['bufferViews'][a['bufferView']]; kind = {5126: '<f4', 5125: '<u4', 5123: '<u2'}[a['componentType']]; wide = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3}[a['type']]
    return np.frombuffer(blob, kind, a['count'] * wide, v.get('byteOffset', 0) + a.get('byteOffset', 0)).reshape(-1, wide)


def lying(points, d, seed):
    """What of it falls on `points` stays: a volume of snow about them, with the place of its first sample."""
    low = points.min(0) - 8 * d; size = np.ceil((points.max(0) + 12 * d - low) / d).astype(int); cell = ((points - low) / d).astype(int)
    held = np.zeros(size[::-1], np.float32); np.add.at(held, (cell[:, 2], cell[:, 1], cell[:, 0]), 1)
    held = gaussian_filter(np.minimum(held / 6, 1), 1.3)
    above = np.cumsum(held[:, ::-1], 1)[:, ::-1] - held; open_ = np.exp(-0.55 * above * d / 0.03)
    snow = held * open_
    # It heaps upward from the bough that holds it, and slumps over the edge.
    heap = sum(np.roll(snow, k, 1) * w for k, w in ((0, 0.6), (1, 1), (2, 1), (3, 0.8), (4, 0.5)))
    lumps = gaussian_filter(np.random.default_rng(seed).normal(size=heap.shape).astype(np.float32), 2.5); lumps /= lumps.std()
    return gaussian_filter(heap, (1.9, 1.3, 1.9)) - 0.13 - 0.035 * lumps, low + 0.5 * d


def boulder(path, out):
    """A scanned boulder as dark, lichened rock, and the cap of snow it carries."""
    import cv2
    folder = os.path.dirname(path); doc = json.load(open(path)); blob = open(os.path.join(folder, doc['buffers'][0]['uri']), 'rb').read(); q = doc['meshes'][0]['primitives'][0]; m = doc['materials'][0]; pbr = m['pbrMetallicRoughness']
    image = lambda t: cv2.imread(os.path.join(folder, doc['images'][doc['textures'][t['index']]['source']]['uri']))[..., ::-1]
    p, n, uv = (accessor(doc, blob, q['attributes'][k]) for k in ('POSITION', 'NORMAL', 'TEXCOORD_0')); t = accessor(doc, blob, q['indices']).reshape(-1, 3)
    c = (image(pbr['baseColorTexture']) / 255.0) ** 2.2; c = c.astype(np.float32); grey = c.mean(-1); grey /= grey.mean(); k = len(c)
    def lumps(size, seed): a = cv2.GaussianBlur(np.random.default_rng(seed).normal(size=(k, k)).astype(np.float32), (0, 0), size); return a / a.std()
    # Pale crusts and black ones, in rounds that run together.
    pale = np.clip(6 * (0.8 * lumps(k / 90, 1) + 0.45 * lumps(k / 300, 2) + 0.3 * lumps(k / 900, 3) - 1.05), 0, 1)[..., None]; dark = np.clip(5 * (0.8 * lumps(k / 60, 4) + 0.5 * lumps(k / 400, 5) - 0.8), 0, 1)[..., None]
    tone = (0.13 * grey ** 1.3)[..., None] * np.float32([1.0, 0.97, 0.86]) * (1 + 0.25 * lumps(k / 14, 6)[..., None])
    tone = tone * (1 - pale) + pale * np.float32([0.30, 0.31, 0.23]) * grey[..., None] ** 0.6; tone = tone * (1 - dark) + dark * 0.018
    rough = image(pbr['metallicRoughnessTexture']).copy(); rough[..., 2] = 0
    stone = {'color': glb.png(glb.srgb(tone)), 'normal': glb.png(image(m['normalTexture']).copy()), 'rough': glb.png(rough)}
    glb.write(f'{out}/boulder.glb', [(p, n, uv, t, stone)])
    # Snow lies where the rock faces up; a dense shower of points on it stands for boughs.
    a = np.cross(p[t[:, 1]] - p[t[:, 0]], p[t[:, 2]] - p[t[:, 0]]); size = np.linalg.norm(a, axis=1); up = a[:, 1] / (size + 1e-12); r = np.random.default_rng(3)
    pick = r.choice(len(t), 400000, p=size * (up > 0.55) / (size * (up > 0.55)).sum()); u = r.random((400000, 2)); u = np.where(u.sum(1, keepdims=True) > 1, 1 - u, u); tri = p[t[pick]]
    f, low = lying(tri[:, 0] + u[:, :1] * (tri[:, 1] - tri[:, 0]) + u[:, 1:] * (tri[:, 2] - tri[:, 0]), 0.022, 9); v, vn, faces = nets(f, low, 0.022)
    glb.write(f'{out}/boulder_cap.glb', [(v, vn, v[:, [0, 2]], faces, {'factor': (0.86, 0.885, 0.91), 'roughness': 0.6})]); print('boulder', len(t), 'cap', len(faces))


def clods(out):
    """Lumps of thrown snow, about a metre across, as clod_a.glb to clod_c.glb."""
    a = np.linspace(-0.8, 0.8, 36); z, y, x = np.meshgrid(a, a, a, indexing='ij'); d = a[1] - a[0]
    for k in range(3):
        r = np.random.default_rng(k); f = 0.42 - np.sqrt(x * x + y * y * 1.5 + z * z * 0.8)
        for size, much in ((6, 0.9), (2.5, 0.16), (1.1, 0.05)): q = gaussian_filter(r.normal(size=f.shape), size); f = f + much * (0.13 if size == 6 else 1) * q / q.std()
        f[[0, -1]] = f[:, [0, -1]] = f[:, :, [0, -1]] = -1
        v, n, faces = nets(f, (-0.8,) * 3, d); glb.write(f'{out}/clod_{"abc"[k]}.glb', [(v, n, v[:, [0, 2]], faces, {'factor': (0.86, 0.885, 0.91), 'roughness': 0.6})]); print('clod', k, len(faces))


if __name__ == '__main__':
    if sys.argv[1] == 'clods': clods(sys.argv[2]); sys.exit()
    path, twigs, out = sys.argv[1:4]
    if twigs == 'boulder': boulder(path, out); sys.exit()
    name = sys.argv[4]; d = float(sys.argv[5]) if len(sys.argv) > 5 else 0.03
    doc = json.load(open(path)); blob = open(os.path.join(os.path.dirname(path), doc['buffers'][0]['uri']), 'rb').read(); which = [m['name'] for m in doc['materials']].index(twigs)
    for k, mesh in enumerate(doc['meshes']):
        q = next(p for p in mesh['primitives'] if p['material'] == which); p = accessor(doc, blob, q['attributes']['POSITION']); t = accessor(doc, blob, q['indices']).reshape(-1, 3)
        f, at = lying(p[t].mean(1), d, k); v, n, faces = nets(f, at, d)
        glb.write(f'{out}/{name}_{"abcdef"[k]}.glb', [(v, n, v[:, [0, 2]], faces, {'factor': (0.86, 0.885, 0.91), 'roughness': 0.6})]); print(name, k, f.shape, len(faces), 'triangles', v.min(0).round(2), v.max(0).round(2), flush=True)
