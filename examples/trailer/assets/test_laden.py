"""python test_laden.py: a ball out of nets() is closed, round, and faces out; and snow lies on a block and a gentle roof, not on a steep one, and touches what it lies on."""
import numpy as np
from laden import laid, nets

a = np.arange(32) - 15.3; z, y, x = np.meshgrid(a, a, a, indexing='ij')
p, n, t = nets(100 - x * x - y * y - z * z, (-15.3 * 0.1,) * 3, 0.1)
assert np.allclose(np.linalg.norm(p, axis=1), 1, atol=0.01) and (np.sum(p * n, 1) > 0.95).all()
q = p[t]; assert (np.sum(np.cross(q[:, 1] - q[:, 0], q[:, 2] - q[:, 0]) * q.mean(1), 1) > 0).all()
edges = np.sort(np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]]), 1); assert (np.unique(edges, axis=0, return_counts=True)[1] == 2).all()

d = 0.02; z, y, x = (d * a for a in np.meshgrid(np.arange(60), np.arange(80), np.arange(200), indexing='ij'))
# A block 0.8 m high, then roofs of 20 and of 65 degrees, each falling to the right.
rock = np.maximum.reduce([np.minimum.reduce([0.8 - y, x - 0.2, 1.0 - x]), np.minimum.reduce([0.8 - y - (x - 1.5) * np.tan(np.radians(20)), x - 1.5, 2.5 - x]), np.minimum.reduce([0.8 - y - (x - 3.0) * np.tan(np.radians(65)), x - 3.0, 3.3 - x])]).astype(np.float32)
snow = laid(rock, d, 0.2) > 0; deep = (snow & (rock <= 0)).sum(1) * d; at = lambda a: deep[20:40, int(a / d)].mean()
assert 0.15 < at(0.6) < 0.35 and 0.1 < at(2.0) < 0.35 and at(3.15) < 0.05 and at(1.25) == 0, [at(a) for a in (0.6, 2.0, 3.15, 1.25)]
# Nothing hangs in the air: under all snow is rock, but for a little over the edges.
under = np.maximum.accumulate(rock > 0, 1); assert (snow & ~under).sum() < 0.12 * snow.sum()
# Of snow that was there before, a heap on the block stays and one in the air goes.
heap = lambda *c: 0.15 - np.sqrt(sum((a - b) ** 2 for a, b in zip((x, y, z), c))); there = laid(rock, d, 0.2, more=np.maximum(heap(0.6, 0.9, 0.6), heap(1.25, 1.2, 0.6))) > 0
assert there[30, 48, 30] and not there[:, :, 55:70].any()
print('ok')
