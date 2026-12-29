"""lake.py NEAR.npy METRES FAR.npy METRES FOLDER [NAME EAST]: a snowed-in lake at the origin with dry, half snowed hills about it, as lake.glb and, to
the horizon, lake_far.glb; and as more pieces of FOLDER/ground.bin (alps.py), LAKE metres east of the range, its heights, and as far
south again how thick trees stand, 0 to 1. With another NAME, EAST metres east: the same under deep snow, with woods up to 350 m above the lake."""
import sys
import cv2
import numpy as np
from alps import blur, glb, grid, maps, noise, sampled, smooth, woods

LAKE = 20000


def covered(h, d, seed, dry):
    """Snow a hand deep on dry hills, and how much of it shows: the sun has had it off steep southern slopes, and stubble stands out of it by the shore."""
    n = len(h); gy, gx = np.gradient(blur(h, max(6 / d, 0.4)), d); fine = noise(n, n * d / 7, seed, 4); wide = noise(n, n * d / 90, seed + 1, 5)
    sunny = np.clip(-gy, 0, 1)  # falls away to the south
    lies = 1.25 - 1.1 * sunny - 0.4 * np.hypot(gx, gy) + 0.25 * wide + 0.25 * fine if dry else 1.6 - 0.8 * np.hypot(gx, gy)
    shore = smooth(0.4, 1.5, h) * smooth(16, 7, h) * dry; lies -= shore * (0.25 + 0.55 * noise(n, n * d / 40, seed + 2, 4) + 0.5 * fine)
    return h + 0.12 * fine * smooth(0.4, 1.5, h), smooth(-0.15, 0.4, lies), shore


def soil(n, d, shore, seed):
    """Sagebrush and dead grass, paler and a little reddish by the shore."""
    v = np.exp(0.45 * noise(n, n * d / 5, seed, 4) + 0.3 * noise(n, n * d / 60, seed + 1, 4))[..., None]
    return v * (np.float32([0.110, 0.099, 0.068]) * (1 - shore[..., None]) + np.float32([0.31, 0.25, 0.20]) * shore[..., None])


def main():
    near, metres, far, wide, folder = np.load(sys.argv[1]).astype(np.float32), float(sys.argv[2]), np.load(sys.argv[3]).astype(np.float32), float(sys.argv[4]), sys.argv[5]
    name, east = (sys.argv[6], float(sys.argv[7])) if len(sys.argv) > 6 else ('lake', LAKE); dry = name == 'lake'; needles = np.float32([0.020, 0.026, 0.012])
    n, m, s = len(near), len(far), 512; level = near[n // 2, n // 2]; h = near - level; f = far - level; d, e = metres / n, wide / m
    small = lambda a: a.reshape(s, n // s, s, n // s).mean((1, 3))
    top, cover, shore = covered(h, d, 5, dry); low = small(h); stand = smooth(-0.12, 0.12, noise(s, metres / 170, 41, 6, 0.6) + 0.14) * smooth(3, 9, low)
    wood = cv2.resize(stand, (n, n), interpolation=cv2.INTER_CUBIC); cover *= 1 - 0.35 * wood; colour = soil(n, d, shore, 9)
    if not dry: colour = np.tile(needles, (n, n, 1))  # nothing shows through deep snow but its trees
    at = np.linspace(0, n - 1, n // 4)
    p, nn, uv, index, _ = grid(at, top, d)
    glb.write(f'{folder}/{name}.glb', [(p, nn, uv, index, maps(top, d, blur(sampled(top, at), 1.5), cover, colour))]); print(name, len(index), 'triangles')
    # Its woods are too far to be told apart: they stand 40 m lower where the nearer piece lies over them.
    trees = woods(f, e, 31, 900 if dry else 350) * smooth(3, 25, f); up, white, shore = covered(f, e, 6, dry); q = np.abs((np.arange(m, dtype=np.float32) + 0.5 - m / 2) * e); rim = np.maximum(q[None], q[:, None])
    up = up + 5 * trees - 40 * smooth(metres / 2 + 100, metres / 2 - 100, rim); to = np.linspace(0, m - 1, m // 2 + 1)
    p, nn, uv, index, _ = grid(to, up, e, lambda p: np.maximum(np.abs(p[..., 0] + e), np.abs(p[..., 2] + e)) > metres / 2 - 6 * e)
    colour = soil(m, e, shore, 10) * (1 - trees[..., None]) + needles * trees[..., None] if dry else np.tile(needles, (m, m, 1))
    glb.write(f'{folder}/{name}_far.glb', [(p, nn, uv, index, maps(up, e, blur(sampled(up, to), 1.5), white * (1 - 0.9 * trees), colour))]); print(f'{name}_far', len(index), 'triangles')
    rows = [np.concatenate([np.float32([east, z, metres, 0]), a.ravel()]).astype('<f4') for z, a in ((0, small(top)), (east, stand))]
    old = np.fromfile(f'{folder}/ground.bin', '<f4').reshape(-1, len(rows[0])); np.concatenate([old[old[:, 0] != np.float32(east)].ravel(), *rows]).tofile(f'{folder}/ground.bin')


if __name__ == '__main__':
    main()
