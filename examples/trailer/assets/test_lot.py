"""python test_lot.py: a sheet along a curve is as long as asked and level before its foot, and the raised mat on it has no gaps, faces out and repeats with its picture."""
import numpy as np
from lot import BEND, HIGH, HOLES, MAT, along, raised

s = np.linspace(-2, 12, 3000); y, z, a = along(BEND, s, 1.0); assert np.allclose(np.hypot(np.diff(y), np.diff(z)), np.diff(s), rtol=1e-3) and np.allclose(y[s < 0], 0) and np.allclose(z[s < 0], 1 - s[s < 0], atol=1e-3)
y, z, _ = along((1 / 6, 0), np.array([6 * np.pi / 2])); assert np.allclose([y[0], z[0]], [6, -6], atol=0.02)  # a quarter of a circle
for fine in (True, False):
    p, n, t, uv = raised((0, 0), 0, 1.0, 0, 0.5, fine=fine); q = p[t]; assert (np.cross(q[:, 1] - q[:, 0], q[:, 2] - q[:, 0])[:, 1] > 0).all() and (n[:, 1] > 0).all()
    edges = np.sort(np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]]), 1); assert np.unique(edges, axis=0, return_counts=True)[1].max() == 2 and 0 <= p[:, 1].min() and p[:, 1].max() <= HIGH + 1e-9
    # In the middle of a hole's foot it is low, at its head high, as the picture has it.
    u, v = uv[:, 0] * HOLES[0], -uv[:, 1] * HOLES[1]; rise = np.maximum((v + u + 1e-6) % 1, (v - u + 1e-6) % 1); assert p[rise < 0.05, 1].max() < 0.2 * HIGH < 0.8 * HIGH < p[(rise > 0.88) & (rise < 0.97), 1].min()
