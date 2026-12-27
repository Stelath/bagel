"""python test_lot.py: a sheet along a curve is as long as asked and level before its foot, the raised mat on it has no gaps, faces out and repeats with its picture;
the heap's detail ends at its sheet's rim, where the lot has its height, and a broken crust's pieces are about as wide as asked."""
import numpy as np
from lot import BEND, HEAP, HIGH, HOLES, MAT, along, broken_up, ground, inside, raised, trim

s = np.linspace(-2, 12, 3000); y, z, a = along(BEND, s, 1.0); assert np.allclose(np.hypot(np.diff(y), np.diff(z)), np.diff(s), rtol=1e-3) and np.allclose(y[s < 0], 0) and np.allclose(z[s < 0], 1 - s[s < 0], atol=1e-3)
y, z, _ = along((1 / 6, 0), np.array([6 * np.pi / 2])); assert np.allclose([y[0], z[0]], [6, -6], atol=0.02)  # a quarter of a circle
for fine in (True, False):
    p, n, t, uv = raised((0, 0), 0, 1.0, 0.6, 1.1, fine=fine); q = p[t]; assert (np.cross(q[:, 1] - q[:, 0], q[:, 2] - q[:, 0])[:, 1] > 0).all() and (n[:, 1] > 0).all()
    edges = np.sort(np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]]), 1); assert np.unique(edges, axis=0, return_counts=True)[1].max() == 2 and 0 <= p[:, 1].min() and p[:, 1].max() <= HIGH + 1e-9
    # In the middle of a hole's foot it is low, at its head high, as the picture has it.
    u, v = uv[:, 0] * HOLES[0], -uv[:, 1] * HOLES[1]; a, b = (v + u + 1e-6) % 1, (v - u + 1e-6) % 1; rise = np.maximum(a, b) + 0.5 * (np.minimum(a, b) - 0.5); assert p[rise < 0.3, 1].max() < 0.2 * HIGH < 0.8 * HIGH < p[rise > 0.8, 1].min()

x, z, h, at = ground(); assert np.allclose(at(h, 1)(x[::50, ::50], z[::50, ::50]), h[::50, ::50], atol=1e-6)
assert np.allclose(inside(np.array([HEAP[0], -15, -15, HEAP[1]]), np.array([0, HEAP[2], HEAP[3], 6])), 0) and inside(np.array([-9.0]), np.array([0.0]))[0] > 1
a, b = np.meshgrid(np.arange(0, 6, 0.02), np.arange(0, 6, 0.02)); gap, own, *_ = broken_up(a, b, 0.5, 3); assert gap.min() >= 0 and 0.2 < gap.max() < 0.8 and 110 < len(np.unique(own)) < 200
kept = []; trim(type('', (), {'add': lambda s, m, q, tile: kept.append(q)})(), 0, 2.0, (0, 0), 0, 1.0); assert len(kept) == 2 and all(q[1][:, 1].mean() > 0.3 for q in kept)  # both face up
