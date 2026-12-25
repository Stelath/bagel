"""scan.py SCAN_FOLDER OUT.npz SIZE [YAW [PITCH [X Y]]]: a scanned rock (a .gltf of Poly Haven's) as seen straight on, `SIZE` metres square about X, Y of its middle:
colour, normal, roughness and how far each point stands out, in register, to lay on other shapes."""
import glob
import json
import sys
import cv2
import numpy as np


def load(folder):
    """Its points, normals, places in its pictures, triangles, and the pictures' names."""
    f = glob.glob(f'{folder}/*.gltf')[0]; d = json.load(open(f)); raw = open(f'{folder}/{d["buffers"][0]["uri"]}', 'rb').read(); p = d['meshes'][0]['primitives'][0]
    def read(i):
        a = d['accessors'][i]; v = d['bufferViews'][a['bufferView']]; k = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4}[a['type']]; t = {5123: np.uint16, 5125: np.uint32, 5126: np.float32}[a['componentType']]; assert 'byteStride' not in v or v['byteStride'] == k * t().nbytes
        return np.frombuffer(raw, t, a['count'] * k, v.get('byteOffset', 0) + a.get('byteOffset', 0)).reshape(-1, k)
    at = p['attributes']; names = {k: glob.glob(f'{folder}/textures/*_{k}_*.jpg')[0] for k in ('diff', 'nor_gl', 'arm')}
    return read(at['POSITION']).astype(float), read(at['NORMAL']).astype(float), read(at['TEXCOORD_0']).astype(float), read(p['indices']).reshape(-1, 3).astype(np.int64), names


def turn(yaw, pitch):
    a, b = np.radians([yaw, pitch]); return np.array([[1, 0, 0], [0, np.cos(b), -np.sin(b)], [0, np.sin(b), np.cos(b)]]) @ np.array([[np.cos(a), 0, np.sin(a)], [0, 1, 0], [-np.sin(a), 0, np.cos(a)]])


def seen(folder, size, yaw=0, pitch=0, x=0, y=0, n=4096):
    """Rasterised from +z, nearest first; holes are filled from about them."""
    p, nor, uv, t, names = load(folder); m = turn(yaw, pitch); p = p @ m.T; nor = nor @ m.T; mid = (p.min(0) + p.max(0)) / 2; q = (p[:, :2] - mid[:2] - [x, y]) / size + 0.5; q = np.stack([q[:, 0], 1 - q[:, 1]], 1) * n
    deep = np.full((n, n), -1e9, np.float32); u, v = np.zeros((n, n), np.float32), np.zeros((n, n), np.float32); N = np.zeros((n, n, 3), np.float32); T = np.zeros((n, n, 3), np.float32)
    for tri in t:
        a, b, c = q[tri]; lo = np.maximum(np.floor(np.minimum(np.minimum(a, b), c)).astype(int), 0); hi = np.minimum(np.ceil(np.maximum(np.maximum(a, b), c)).astype(int) + 1, n)
        if (hi <= lo).any(): continue
        area = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
        if abs(area) < 1e-9: continue
        Y, X = np.mgrid[lo[1]:hi[1], lo[0]:hi[0]] + 0.5; w1 = ((X - a[0]) * (c[1] - a[1]) - (Y - a[1]) * (c[0] - a[0])) / area; w2 = ((b[0] - a[0]) * (Y - a[1]) - (b[1] - a[1]) * (X - a[0])) / area; w0 = 1 - w1 - w2; g = np.s_[lo[1]:hi[1], lo[0]:hi[0]]
        z = w0 * p[tri[0], 2] + w1 * p[tri[1], 2] + w2 * p[tri[2], 2]; on = (w0 >= -1e-6) & (w1 >= -1e-6) & (w2 >= -1e-6) & (z > deep[g])
        if not on.any(): continue
        deep[g][on] = z[on]; W = np.stack([w0, w1, w2], -1)[on]; s = W @ uv[tri]; u[g][on], v[g][on] = s[:, 0], s[:, 1]; N[g][on] = W @ nor[tri]
        e1, e2, d1, d2 = p[tri[1]] - p[tri[0]], p[tri[2]] - p[tri[0]], uv[tri[1]] - uv[tri[0]], uv[tri[2]] - uv[tri[0]]; r = d1[0] * d2[1] - d1[1] * d2[0]; T[g][on] = (e1 * d2[1] - e2 * d1[1]) * (np.sign(r) or 1)
    miss = deep < -1e8; print('missing %.3f' % miss.mean(), flush=True); take = lambda k: cv2.imread(names[k])[..., ::-1]
    look = lambda im: cv2.remap(im, np.mod(u, 1) * im.shape[1] - 0.5, np.mod(v, 1) * im.shape[0] - 0.5, cv2.INTER_CUBIC, borderMode=cv2.BORDER_REPLICATE)
    c, arm, tn = look(take('diff')), look(take('arm')), look(take('nor_gl')).astype(np.float32) / 127.5 - 1; N /= np.linalg.norm(N, axis=-1, keepdims=True) + 1e-9; T -= N * (N * T).sum(-1, keepdims=True); T /= np.linalg.norm(T, axis=-1, keepdims=True) + 1e-9; B = np.cross(N, T); out = T * tn[..., :1] + B * tn[..., 1:2] + N * tn[..., 2:]; out /= np.linalg.norm(out, axis=-1, keepdims=True) + 1e-9
    if miss.any():
        near = cv2.distanceTransformWithLabels(miss.astype(np.uint8), cv2.DIST_L2, 5, labelType=cv2.DIST_LABEL_PIXEL)[1]; ys, xs = np.nonzero(~miss); where = np.zeros(near.max() + 1, np.int64); where[near[ys, xs]] = ys * n + xs; k = where[near]; deep, c, arm, out = deep.reshape(-1)[k], c.reshape(-1, 3)[k], arm.reshape(-1, 3)[k], out.reshape(-1, 3)[k]
    return dict(color=c, arm=arm, normal=np.clip(out * 127.5 + 128, 0, 255).astype(np.uint8), high=(deep - np.median(deep)).astype(np.float32), missing=miss, size=size)


if __name__ == '__main__':
    np.savez(sys.argv[2], **seen(sys.argv[1], *map(float, sys.argv[3:])))
