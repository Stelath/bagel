"""python test_laden.py: a ball out of nets() is closed, round, and faces out."""
import numpy as np
from laden import nets

a = np.arange(32) - 15.3; z, y, x = np.meshgrid(a, a, a, indexing='ij')
p, n, t = nets(100 - x * x - y * y - z * z, (-15.3 * 0.1,) * 3, 0.1)
assert np.allclose(np.linalg.norm(p, axis=1), 1, atol=0.01) and (np.sum(p * n, 1) > 0.95).all()
q = p[t]; assert (np.sum(np.cross(q[:, 1] - q[:, 0], q[:, 2] - q[:, 0]) * q.mean(1), 1) > 0).all()
edges = np.sort(np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]]), 1); assert (np.unique(edges, axis=0, return_counts=True)[1] == 2).all()
print('ok')
