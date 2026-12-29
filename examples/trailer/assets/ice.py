"""ice.py OUT_FOLDER: an ice run at night: `ice_run`, 120 m of it bending left about the origin, which lies on its floor and looks along it down -z, and
`ice_rider`, the legs and shoes of one who lies on his sled, as seen from between his eyes at (0, 0, 0)."""
import sys
import cv2
import numpy as np
from scipy.interpolate import PchipInterpolator
from scipy.ndimage import gaussian_filter
import lot
from laden import nets
from lot import Parts, field, lumps, painted, pipe, relief, sheet
from sculpt import Block, smin

lot.OUT = sys.argv[1]
BEND = 1 / 75.0  # to the left, per metre
N1, N2, N3 = (field(k) for k in (71, 72, 73))


def along(s, x, y):
    """What lies `x` right of the run's middle, `y` up and `s` metres along it."""
    a = s * BEND; return np.stack([-(1 - np.cos(a)) / BEND + x * np.cos(a), y, -np.sin(a) / BEND - x * np.sin(a)], -1)


def strip(points, s, step, off=None, flip=False):
    """What `points` (right, up) sweep out along the run: its shape and how far along and across it each place lies, in metres."""
    p = np.array(points, float); far = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(p, axis=0), axis=1))]); c = np.linspace(0, far[-1], int(far[-1] / step) + 2); q = PchipInterpolator(far, p)(c); n = np.gradient(q, c, axis=0)[:, ::-1] * [-1, 1]; n /= np.linalg.norm(n, axis=1, keepdims=True)
    ss, cc = np.meshgrid(s, c, indexing='ij'); d = off(ss, cc) if off else 0 * ss; return along(ss, q[:, 0] + n[:, 0] * d, q[:, 1] + n[:, 1] * d), ss, cc


def boards(n=2048, count=11, seed=5):
    """1.6 m of boards, their grain down the picture, 4 m long: weathered, stained, dark in the joints."""
    r = np.random.default_rng(seed); u = (np.arange(n) + 0.5) / n * count; k = u.astype(int); at = u - k; v = np.arange(n)[:, None] / n; end = r.uniform(0, 1, count)[k]
    long = lambda seed, w, h: cv2.resize(np.random.default_rng(seed).normal(size=(h, w)).astype(np.float32), (n, n), interpolation=cv2.INTER_CUBIC); grain = long(1, 900, 5) * 0.5 + long(2, 260, 9) * 0.6 + long(3, 2048, 24) * 0.3; stain = lumps(n, seed, (3, 1), (9, 0.7), (30, 0.4))
    tone = np.exp(r.normal(0, 0.20, count)[k][None] + 0.16 * grain + 0.14 * stain); gap = np.clip(np.minimum(at, 1 - at) / 0.035, 0, 1)[None] * np.clip(np.abs((v - end + 0.5) % 1 - 0.5) / 0.0012, 0, 1); red = r.normal(0, 0.10, count)[k][None]
    c = np.float32((0.205, 0.185, 0.150)) * tone[..., None] * np.stack([1 + red, 1 + 0 * red, 1 - red], -1) * (0.10 + 0.90 * gap[..., None]); return painted(c.astype(np.float32), 0.52 + 0.08 * grain.clip(-1, 1), relief((0.10 * grain + 1.4 * gap).astype(np.float32), 0.6))


def frozen(n=2048):
    """2 m by 4 of ice that water was sprayed on and runners have scraped: milky, its marks all one way."""
    long = lambda seed, w, h: cv2.resize(np.random.default_rng(seed).normal(size=(h, w)).astype(np.float32), (n, n), interpolation=cv2.INTER_CUBIC); cloud = lumps(n, 9, (4, 1), (12, 0.7), (40, 0.4)); mark = long(4, 700, 3) * 0.5 + long(5, 1500, 7) * 0.5; cut = np.clip(long(6, 420, 2) - 1.9, 0, 1)
    c = np.float32((0.70, 0.735, 0.76)) * np.exp(0.055 * cloud + 0.03 * mark - 0.25 * cut)[..., None]; return painted(c.astype(np.float32), np.clip(0.34 + 0.07 * cloud + 0.05 * mark + 0.2 * cut, 0.16, 0.8), relief((0.25 * cloud + 0.10 * mark - 0.5 * cut).astype(np.float32), 0.35))


def run():
    p = Parts(); s = np.concatenate([np.arange(-6, 30, 0.06), np.arange(30, 112, 0.14)]); ice, wood = frozen(), boards(); snow = painted(np.float32((0.80, 0.82, 0.85)) * np.exp(0.05 * lumps(1024, 3, (9, 1), (60, 0.7), (250, 0.6)))[..., None].astype(np.float32), np.full((1024, 1024), 0.92, np.float32), relief(lumps(1024, 4, (12, 1), (40, 0.8), (160, 0.6)).astype(np.float32), 1.6))
    sheeting = painted(np.float32((0.50, 0.44, 0.33)) * np.exp(0.10 * lumps(1024, 6, (3, 1), (12, 0.6), (90, 0.3)))[..., None].astype(np.float32), np.full((1024, 1024), 0.62, np.float32)); steel, rim = lot.plain((0.055, 0.045, 0.038), 0.55, metal=0.2, dust=0.2), lot.plain((0.62, 0.55, 0.42), 0.6, dust=0.15)
    def lay(stuff, points, step, tile, off=None): q, ss, cc = strip(points, s, step, off); v, n, t, uv = sheet(q, np.stack([cc / tile[0], ss / tile[1]], -1)); p.add(stuff, (v, n, t, uv)); return n
    wave = lambda a, c: 0.010 * N1(a, c, 3.1) + 0.004 * N2(a, c, 0.9) + 0.0012 * N3(a * 0.2, c, 0.10)
    n = lay(ice, [(-1.44, 1.29), (-1.36, 1.30), (-1.27, 1.25), (-1.21, 1.12), (-1.19, 0.85), (-1.10, 0.44), (-0.86, 0.13), (-0.48, 0.0), (0, -0.01), (0.48, 0.0), (0.92, 0.13), (1.24, 0.46), (1.42, 0.95), (1.50, 1.45), (1.51, 1.66)], 0.035, (2, 4), wave)
    assert n[:, 1].mean() > 0.3, 'its walls face the one who rides in it'
    lay(wood, [(1.525, 1.58), (1.50, 2.1), (1.40, 2.55), (1.22, 2.95), (1.10, 3.13)], 0.05, (1.6, 4)); lay(sheeting, [(1.12, 3.10), (0.80, 3.38), (0.42, 3.55), (0.02, 3.62)], 0.08, (1.2, 1.5), lambda a, c: 0.012 * np.sin(np.pi * ((a / 1.5) % 1)) + 0.008 * N1(a, c, 0.8))
    lay(snow, [(-2.75, 1.10), (-2.62, 1.75), (-2.35, 2.05), (-2.0, 2.10), (-1.78, 1.92), (-1.60, 1.60), (-1.40, 1.27)], 0.03, (0.9, 0.9), lambda a, c: 0.05 * N1(a, c, 0.55) + 0.022 * N2(a, c, 0.16) + 0.008 * N3(a, c, 0.05) - 0.03 * np.clip(N2(a, c, 0.35) - 0.5, 0, 1))
    line = lambda x, y, r, stuff, a=-6, b=110: p.add(stuff, pipe(along(np.arange(a, b, 0.5), np.full(int((b - a) / 0.5), x), np.full(int((b - a) / 0.5), y)), r), 0.5)
    line(0.02, 3.62, 0.055, rim); line(-1.47, 1.40, 0.017, steel); line(-2.45, 2.75, 0.020, steel); line(-2.45, 2.40, 0.014, steel); line(1.00, 3.24, 0.028, steel); line(0.50, 3.50, 0.022, steel)
    bow = np.array([(1.62, 1.55), (1.58, 2.15), (1.47, 2.6), (1.17, 3.10), (0.80, 3.34), (0.42, 3.51), (0.02, 3.58)])
    for a in np.arange(-6, 109, 1.5): p.add(steel, pipe(along(np.full(4, a), bow[3:, 0] - 0.012, bow[3:, 1] - 0.035), 0.030, 6), 0.5); p.add(steel, pipe(along(np.full(2, a), np.array([-2.45, -2.45]), np.array([1.1, 2.75])), 0.018, 6), 0.5)
    # Beams from side to side, far between.
    for a in (31.0, 52.0, 74.0): p.add(rim, pipe(along(np.full(2, a), np.array([0.05, -2.5]), np.array([3.66, 3.2])), 0.045), 0.5)
    p.write('ice_run')


def rider():
    """A pale suit drawn smooth over legs held together, and past its end two blue shoes side by side, their toes up and turned out."""
    b = Block((-0.36, -0.80, -1.45), (0.36, 0.05, -0.18), 0.006); p = Parts()
    def solid(f, stuff, tile=1): p.add(stuff, nets(np.pad(f[1:-1, 1:-1, 1:-1], 1, constant_values=-1).astype(np.float32), b.low, b.d), tile)
    def egg(c, r, power=2.0, lean=0.0, turn=0.0):
        """Metres inside a rounded block at `c`, its half widths `r`: `lean` degrees over to its right and `turn` degrees to its left."""
        l, u = np.radians((lean, turn)); x, y, z = b.x - c[0], b.y - c[1], b.z - c[2]; x, z = x * np.cos(u) - z * np.sin(u), x * np.sin(u) + z * np.cos(u); x, y = x * np.cos(l) - y * np.sin(l), x * np.sin(l) + y * np.cos(l)
        return (1 - (abs(x / r[0]) ** power + abs(y / r[1]) ** power + abs(z / r[2]) ** power) ** (1 / power)) * min(r)
    legs = np.full(b.shape, -9.0, np.float32)
    for a in np.linspace(0, 1, 11): legs = -smin(-legs, -egg((0.012 * np.sin(5 * a), -0.360 - 0.085 * a, -1.12 + 0.88 * a), (0.118 + 0.125 * a, 0.085 + 0.030 * a, 0.13), 2.3), 0.03)
    pull = np.sin(b.x * 60 + 7 * b.noise(0.30, 5, 2)) * np.clip(b.noise(0.16, 4, 1), 0, 1); solid(legs + 0.0035 * pull + 0.004 * b.noise(0.12, 3, 2) - 0.0025 * np.exp(-((b.x - 0.02) / 0.004) ** 2), {'factor': (0.62, 0.60, 0.58), 'roughness': 0.42})
    for side, up in ((-1, 0.0), (1, 0.026)):
        at = lambda x, y, z: (side * x, y + up, z); lean, turn = side * 13, -side * 9
        toe = -smin(-egg(at(0.057, -0.312, -1.235), (0.052, 0.078, 0.050), 2.8, lean, turn), -egg(at(0.054, -0.350, -1.185), (0.052, 0.062, 0.080), 2.6, lean, turn), 0.03)
        solid(toe + 0.0012 * b.noise(0.03, 8, 2) - 0.002 * np.exp(-(egg(at(0.063, -0.335, -1.205), (0.040, 0.050, 0.16), 2.6, lean, turn) / 0.003) ** 2), {'factor': (0.030, 0.032, 0.20), 'roughness': 0.38})
        solid(egg(at(0.060, -0.312, -1.283), (0.056, 0.084, 0.011), 3.5, lean, turn), {'factor': (0.018, 0.018, 0.022), 'roughness': 0.6})
        solid(egg(at(0.055, -0.336, -1.190), (0.058, 0.013, 0.060), 3.0, lean, turn), {'factor': (0.020, 0.020, 0.030), 'roughness': 0.7})
    p.write('ice_rider')


if __name__ == '__main__':
    assert np.allclose(along(0.0, 1.0, 2.0), (1, 2, 0)) and along(50.0, 0.0, 0.0)[0] < -10, 'the run starts at the origin and bends left'
    run(); rider()
