"""suit.py BODY_FOLDER GEAR_FOLDER: a winged suit as it is cut, for rider.py to throw into folds: one skin round a body at rest, with a wing from
each arm to the knee and one between the legs, open at neck, wrists and ankles. Metres, x to the wearer's left, facing -y, z up."""
import sys
import numpy as np
from scipy.ndimage import gaussian_filter
from scipy.spatial import cKDTree
from body import Body, MAN
from laden import nets
from sculpt import Block, smax

smooth = lambda a, b, x: (lambda t: t * t * (3 - 2 * t))(np.clip((x - a) / (b - a), 0, 1))
FOLDER, GEAR = sys.argv[1:3]
B = Body(FOLDER, MAN); at = lambda k: B.bones[k][0]
shoulder, elbow, wrist, hip, knee, ankle = (at(f'{k}.L') for k in ('upperarm01', 'lowerarm01', 'wrist', 'upperleg01', 'lowerleg01', 'foot'))
NECK, CUFF, HEM = at('neck01')[2] + 0.035, wrist - 0.02 * (wrist - elbow) / np.linalg.norm(wrist - elbow), ankle[2] + 0.02
d = 0.011; b = Block((-0.98, -0.30, ankle[2] - 0.06), (0.98, 0.30, NECK + 0.08), d)


def skin():
    """How far inside the body points are, as near as its own points tell."""
    f = np.array([q for q in B.groups['body']]); p = B.points; n = np.zeros_like(p); c = p[f]; a = np.cross(c[:, 2] - c[:, 0], c[:, 3] - c[:, 1])
    for k in range(4): np.add.at(n, f[:, k], a)
    q = np.concatenate([p[:13380], c.mean(1), (c[:, 0] + c[:, 1]) / 2, (c[:, 1] + c[:, 2]) / 2]); m = np.concatenate([n[:13380], a, a, a]); m /= np.linalg.norm(m, axis=1, keepdims=True) + 1e-12
    z, y, x = np.broadcast_arrays(b.z, b.y, b.x); g = np.stack([x, y, z], -1).reshape(-1, 3); far, i = cKDTree(q).query(g, k=6, workers=-1); s = -((g[:, None] - q[i]) * m[i]).sum(-1).mean(1); return (np.sign(s) * far[:, 0]).reshape(b.shape).astype(np.float32)


def inside(points):
    """How far (x, z) lies within a convex outline, given either way round; for the left side, both sides alike."""
    x, z = np.abs(b.x), b.z; q = np.array(points)[:, [0, 2]]; mid = q.mean(0); out = 1e9
    for u, v in zip(q, np.roll(q, -1, 0)):
        n = np.array([v[1] - u[1], u[0] - v[0]]); n = n / np.linalg.norm(n); n = n * np.sign((mid - u) @ n); out = np.minimum(out, (x - u[0]) * n[0] + (z - u[1]) * n[1])
    return out


def near(line):
    """How far (x, z) is from a bent line seen from ahead, and how far back the line lies there."""
    x, z = np.abs(b.x), b.z; best = np.full(np.broadcast_shapes(x.shape, z.shape), 1e9, np.float32); y = np.zeros_like(best)
    for u, v in zip(line, line[1:]):
        w = v - u; t = np.clip(((x - u[0]) * w[0] + (z - u[2]) * w[2]) / (w[0] ** 2 + w[2] ** 2), 0, 1); r = np.hypot(x - u[0] - t * w[0], z - u[2] - t * w[2]); m = r < best; best = np.where(m, r, best); y = np.where(m, u[1] + t * w[1], y)
    return best, y


def panel(outline, trail, lines, thick, cells, way):
    """A wing within `outline`, between `lines`, blown up to `thick` metres but at its trailing edge, and drawn in where its ribs are sewn."""
    r = [near(l) for l in lines]; w = [1 / (q[0] + 0.02) ** 2 for q in r]; y = sum(a * q[1] for a, q in zip(w, r)) / sum(w); edge = near(trail)[0]; rib = np.abs(np.sin(np.pi * cells * (np.abs(b.x) * way[0] + b.z * way[1]))) ** 0.6
    return np.minimum(thick / 2 * smooth(-0.01, 0.22, edge) * (0.62 + 0.38 * rib) + 0.007 - np.abs(b.y - y), inside(outline))


out = np.array([1.0, 0, 0]); foot = ankle + [0.0, 0, 0.03]
f = skin() + 0.012 + 0.020 * smooth(hip[2], knee[2], b.z) - 0.003 * smooth(0.6, 0.72, np.abs(b.x))
low = knee * 0.75 + hip * 0.25 + 0.085 * out
f = smax(f, panel([shoulder - 0.02 * out, elbow, wrist, low, hip * [0.2, 1, 1]], [wrist, low], [[shoulder, elbow, wrist], [shoulder * [0.4, 1, 1], hip, knee]], 0.075, 7, (0.75, 0.66)), 0.05)
f = smax(f, panel([hip * [0.0, 1, 1] - [0, 0, 0.02], hip, knee, foot, foot * [0, 1, 1]], [foot, foot * [0, 1, 1]], [[q + [0, 0.045, 0] for q in (hip, knee, ankle)]], 0.030, 9, (1.0, 0.0)), 0.015)
f = gaussian_filter(f, 0.8)
q, _, t = nets(f, b.low, b.d)
print('suit', len(q), 'points', q.min(0).round(2), q.max(0).round(2)); np.savez_compressed(f'{GEAR}/suit_cut.npz', points=q, triangles=t, neck=NECK, cuff=np.stack([CUFF, wrist - elbow]), hem=HEM)
