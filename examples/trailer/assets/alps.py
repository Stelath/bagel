"""alps.py HEIGHTS.npy METRES FOLDER [NAME:HEIGHTS.npy:METRES:X:Z ...]: a snowed-in mountain range as alps.glb, and closer
pieces of it as NAME.glb, each in a hole of its own in the range. Heights are square arrays, row 0 north, METRES a side; the
range is centred on the origin, x east, y up, z south, and a piece on X, Z of it. The blue of each roughness texture is
how much snow lies there (surfaces/snow.slang)."""
import sys
import cv2
import numpy as np
import glb


def blur(a, texels): return cv2.GaussianBlur(a, (0, 0), texels, borderType=cv2.BORDER_REPLICATE)
def smooth(a, b, x): t = np.clip((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t)


def noise(n, cells, seed, octaves=5, gain=0.5):
    """Smooth noise about 0 over an n by n square, `cells` lumps across."""
    rng = np.random.default_rng(seed); out = np.zeros((n, n), np.float32); size = 1.0
    for _ in range(octaves):
        c = int(np.ceil(cells)) + 3
        if c >= n: break
        grid = rng.uniform(-1, 1, (c, c)).astype(np.float32)
        at = (np.arange(n, dtype=np.float32) + 0.5) / n * cells + 1
        out += size * cv2.remap(grid, *np.meshgrid(at, at), cv2.INTER_CUBIC, borderMode=cv2.BORDER_REPLICATE)
        cells *= 2.03; size *= gain
    return out


def snowed(h, d, seed):
    """Snow laid on heights `h`, `d` metres apart: the new heights, and how much snow shows, 0 to 1."""
    n = len(h); m = lambda metres: max(metres / d, 0.3)
    wide = blur(h, m(5))
    gy, gx = np.gradient(blur(h, m(2.5)), d); steep = np.hypot(gx, gy)
    hollow = blur(wide, m(9)) - wide  # above 0 in gullies
    small = blur(h, m(1.2)) - blur(h, m(6))
    n1 = noise(n, n * d / 60, seed); n2 = noise(n, n * d / 9, seed + 1)
    # It clings to what is not too steep, longer in gullies, and the wind takes it off knobs.
    lies = 1.42 - steep + 0.35 * np.clip(hollow, -2, 3) - 0.45 * np.clip(small, -1, 2) + 0.16 * n1 + 0.13 * n2
    cover = smooth(-0.22, 0.22, lies)
    deep = smooth(0.0, 0.7, lies)
    # Deep snow drowns what is small, and drifts.
    drift = noise(n, n * d / 14, seed + 2, 4) * 0.35 + noise(n, n * d / 3, seed + 3, 3) * 0.07
    return h + deep * (blur(h, m(3.5)) - h + 0.5 + drift), cover


def rock(n, d, h, seed):
    """Its colour: warm grey gneiss, streaked down the face and layered across, darker in its cracks."""
    a = noise(n, n * d / 220, seed); b = noise(n, n * d / 25, seed + 1); c = noise(n, n * d / 4, seed + 2)
    bands = np.sin(h / 7 + 3 * a + 1.2 * b); cracks = np.clip(blur(h, max(1.5 / d, 0.5)) - h, -1, 1.5)
    v = 0.19 * np.exp(0.35 * a + 0.28 * b + 0.22 * c + 0.12 * bands - 0.45 * cracks)
    warm = np.clip(0.5 + 0.5 * a + 0.35 * b, 0, 1)[..., None]
    return v[..., None] * ((1 - warm) * np.float32([0.95, 1.0, 1.05]) + warm * np.float32([1.28, 1.0, 0.68]))


def maps(h, d, shape, cover, colour):
    """The textures of ground `h` drawn on the plainer `shape`."""
    fy, fx = np.gradient(h, d); cy, cx = np.gradient(shape, d)
    n = np.stack([-cx, np.ones_like(cx), -cy], -1); n /= np.linalg.norm(n, axis=-1, keepdims=True)
    t = np.stack([np.ones_like(cx), cx, 0 * cx], -1); t -= n * (n * t).sum(-1, keepdims=True); t /= np.linalg.norm(t, axis=-1, keepdims=True)
    b = np.cross(n, t); b *= np.where(b[..., 2:] > 0, -1, 1)
    f = np.stack([-fx, np.ones_like(fx), -fy], -1); f /= np.linalg.norm(f, axis=-1, keepdims=True)
    ts = np.stack([(f * t).sum(-1), (f * b).sum(-1), np.maximum((f * n).sum(-1), 0.05)], -1); ts /= np.linalg.norm(ts, axis=-1, keepdims=True)
    rough = np.zeros((*h.shape, 3), np.uint8); rough[..., 1] = 215; rough[..., 2] = cover * 255 + 0.5
    return {'color': glb.png(glb.srgb(colour)), 'normal': glb.png((ts * 127.5 + 128).astype(np.uint8)), 'rough': glb.png(rough)}


def grid(at, h, d, keep=None):
    """A mesh over heights `h` with `at` the sample each row and column stands on."""
    n = len(h); k = len(at); ix = np.float32(at)
    xx, zz = np.meshgrid(ix, ix)
    y = cv2.remap(h.astype(np.float32), xx, zz, cv2.INTER_LINEAR)
    gy, gx = np.gradient(blur(h, 0.7 * max((at[-1] - at[0]) / (k - 1), 1)), d)
    p = np.stack([(xx + 0.5 - n / 2) * d, y, (zz + 0.5 - n / 2) * d], -1).reshape(-1, 3)
    nn = np.stack([-cv2.remap(gx, xx, zz, cv2.INTER_LINEAR), np.ones_like(y), -cv2.remap(gy, xx, zz, cv2.INTER_LINEAR)], -1).reshape(-1, 3)
    nn /= np.linalg.norm(nn, axis=1, keepdims=True)
    uv = np.stack([(xx + 0.5) / n, (zz + 0.5) / n], -1).reshape(-1, 2)
    i = np.arange((k - 1) * k).reshape(k - 1, k)[:, :-1]
    tri = np.stack([i, i + k, i + 1, i + 1, i + k, i + k + 1], -1)
    if keep is not None: tri = tri[keep(p.reshape(k, k, 3)[:-1, :-1])]
    tri = tri.reshape(-1, 3); used, index = np.unique(tri, return_inverse=True)
    return p[used], nn[used], uv[used], index.reshape(-1, 3), np.stack([(xx, zz)], 0)


def sampled(h, at):
    """What a mesh on samples `at` of `h` makes of it, at every sample."""
    n = len(h); ix = np.float32(at); xx, zz = np.meshgrid(ix, ix); k = len(at)
    low = cv2.remap(h.astype(np.float32), xx, zz, cv2.INTER_LINEAR)
    back = np.interp(np.arange(n), ix, np.arange(k)).astype(np.float32)
    return cv2.remap(low, *np.meshgrid(back, back), cv2.INTER_LINEAR)


def facets(n, cells, seed, stretch=1.0, turn=0.0):
    """Broken rock: blocks about `cells` to a side of the square, each a plane of its own height and lean, -1 to 1 or so."""
    rng = np.random.default_rng(seed); k = 256
    jx, jy, lean_x, lean_y, up = (rng.uniform(-1, 1, (k, k)).astype(np.float32) for _ in range(5))
    at = (np.arange(n, dtype=np.float32) + 0.5) / n * cells
    x, y = np.meshgrid(at, at); c, si = np.cos(turn), np.sin(turn)
    x, y = c * x + si * y, (c * y - si * x) * stretch
    fx, fy = np.floor(x), np.floor(y); best = np.full((n, n), 9, np.float32); out = np.zeros((n, n), np.float32)
    for oy in (-1, 0, 1):
        for ox in (-1, 0, 1):
            i, j = (fx + ox).astype(np.int32) % k, (fy + oy).astype(np.int32) % k
            dx = x - (fx + ox + 0.5 + 0.45 * jx[j, i]); dy = y - (fy + oy + 0.5 + 0.45 * jy[j, i])
            r = dx * dx + dy * dy; near = r < best
            best = np.where(near, r, best); out = np.where(near, 0.5 * up[j, i] + 0.9 * (lean_x[j, i] * dx + lean_y[j, i] * dy), out)
    return out


def tiled(path, n, repeats, turn):
    """A tiling displacement image over the square, about 0."""
    im = cv2.imread(path, cv2.IMREAD_GRAYSCALE).astype(np.float32) / 255; im -= im.mean(); m = len(im)
    at = (np.arange(n, dtype=np.float32) + 0.5) / n * repeats * m; x, y = np.meshgrid(at, at); c, s = np.float32(np.cos(turn)), np.float32(np.sin(turn))
    return cv2.remap(im, np.mod(c * x - s * y, m).astype(np.float32), np.mod(s * x + c * y, m).astype(np.float32), cv2.INTER_LINEAR, borderMode=cv2.BORDER_WRAP)


def carve(path, n, size, across, deep):
    """A groove `across` metres wide and `deep` deep along the points `path`, metres from the square's middle, with what was in it heaped beside."""
    line = np.zeros((n, n), np.uint8); q = ((np.float32(path) / size + 0.5) * n * 16).astype(np.int32)
    cv2.polylines(line, [q.reshape(-1, 1, 2)], False, 255, 1, cv2.LINE_8, 4)
    r = cv2.distanceTransform(255 - line, cv2.DIST_L2, 5) * size / n / (0.5 * across)
    return deep * (-smooth(1.0, 0.75, r) + 0.35 * np.exp(-((r - 1.35) / 0.3) ** 2))


def fall_line(h, size, x, z, long, sway=0.0, step=0.25):
    """The way down from x, z on heights `h`, `long` metres of it, in turns `sway` metres wide."""
    n = len(h); d = size / n; s = blur(h, 4 / d); gy, gx = np.gradient(s, d); out = []; x0, z0 = x, z
    for i in range(int(long / step)):
        c, r = int((x0 / size + 0.5) * n), int((z0 / size + 0.5) * n)
        if not (0 <= c < n and 0 <= r < n): break
        g = np.array([-gx[r, c], -gy[r, c]]); g /= np.linalg.norm(g) + 1e-6
        side = sway * np.sin(i * step / 9 * 2 * np.pi); out.append((x0 - g[1] * side, z0 + g[0] * side)); x0 += g[0] * step; z0 += g[1] * step
    return out


def piece(name, h1, size, x, z, far, far_metres, snow_images, extras):
    """The range again from nearer, over `size` metres: rock in blocks that stands out of drifted, wind-cut snow."""
    n = 4096; d = size / n; seed = sum(map(ord, name))
    h = cv2.resize(h1, (n, n), interpolation=cv2.INTER_CUBIC)
    # The range's own ground there, for the rim.
    at = ((np.arange(n, dtype=np.float32) + 0.5) * d - size / 2); fd = far_metres / len(far); fx, fz = np.meshgrid((x + at) / fd + len(far) / 2 - 0.5, (z + at) / fd + len(far) / 2 - 0.5)
    rim = cv2.remap(far, fx.astype(np.float32), fz.astype(np.float32), cv2.INTER_CUBIC)
    low = cv2.resize(h1, (512, 512), interpolation=cv2.INTER_AREA); ld = size / 512
    gy, gx = np.gradient(blur(low, 2 / ld), ld); steep = np.hypot(gx, gy); wide = blur(low, 5 / ld); hollow = blur(wide, 9 / ld) - wide
    lies = 1.36 - steep + 0.35 * np.clip(hollow, -2, 3) + 0.25 * noise(512, size / 40, seed, 4) + extras.get('snow', 0)
    lies = cv2.resize(lies.astype(np.float32), (n, n), interpolation=cv2.INTER_CUBIC); steep = cv2.resize(steep.astype(np.float32), (n, n), interpolation=cv2.INTER_LINEAR)
    turn = extras.get('grain', 0.5)
    broken = 1.5 * facets(n, size / 7, seed + 1, 2.2, turn) + 0.7 * facets(n, size / 2.3, seed + 2, 2, turn + 0.2) + 0.28 * facets(n, size / 0.75, seed + 3, 1.6, turn - 0.2) + 0.1 * facets(n, size / 0.24, seed + 4) + 0.03 * noise(n, size / 0.3, seed + 5, 3)
    bare = h + broken * smooth(0.35, 1.0, steep + extras.get('rough', 0)) + 0.4 * np.clip(noise(n, size / 11, seed + 6, 5), -1, 1.3)
    drift = 0.45 * noise(n, size / 17, seed + 7, 3) + 0.05 * noise(n, size / 1.7, seed + 8, 3)
    wind = blur(noise(n, size / 13, seed + 9, 2), 8); cut = extras.get('wind', 1.0)
    relief = cut * (0.16 * tiled(snow_images[0], n, size / 5.3, turn + 1.4) * smooth(-0.5, 0.5, wind) + 0.07 * tiled(snow_images[1], n, size / 2.9, turn + 0.3) * smooth(0.6, -0.4, wind)) + 0.02 * tiled(snow_images[2], n, size / 1.9, 2.1)
    laid = blur(h, 1.6 / d) + 1.1 * np.clip(lies, -1.5, 0.9) + drift + relief
    for path, across, deep in extras.get('grooves', lambda h: [])(laid): laid += carve(path, n, size, across, deep)
    deep = laid - bare; cover = smooth(-0.02, 0.05, deep)
    top = np.where(deep > 0, laid, bare)
    edge = np.minimum.reduce([at + size / 2, size / 2 - at]); edge = smooth(4, 20, np.minimum(edge[None], edge[:, None]))
    top = rim + (top - rim) * edge
    # Points crowd towards the middle of it, or wherever the eye goes.
    k = extras.get('points', 1200); u = np.linspace(-1, 1, k); focus = extras.get('focus', 0.35)
    where = (0.5 + 0.5 * (focus * u + (1 - focus) * u ** 3)) * (n - 1)
    p, nn, uv, index, _ = grid(where, top, d)
    p += np.float32([x, 0, z])
    glb.write(f'{sys.argv[3]}/alps_{name}.glb', [(p, nn, uv, index, maps(top, d, blur(sampled(top, where), 2.0), cover, rock(n, d, h, seed) * (1 + 0.35 * np.clip(broken, -1, 1))[..., None]))])
    print(name, len(index), 'triangles')
    small = cv2.resize(top, (512, 512), interpolation=cv2.INTER_AREA)
    return np.concatenate([np.float32([x, z, size, 0]), small.ravel()]).astype('<f4')


# What is particular to each closer piece.
def down(x, z, long, sway=0.0, apart=0.0):
    """Two ski tracks down from x, z."""
    def grooves(h):
        line = np.float32(fall_line(h, 160, x, z, long, sway)); side = np.gradient(line, axis=0); side = np.stack([-side[:, 1], side[:, 0]], -1) / (np.linalg.norm(side, axis=1, keepdims=True) + 1e-6)
        return [(line + side * q, 0.11, 0.07) for q in (-0.13 - apart, 0.13 + apart)]
    return grooves


PIECES = {
    'gully': {'grooves': lambda h: [g for q in ((0, 0), (1.2, 0.3), (-0.9, 1.5)) for g in down(*q, 75, 0.4)(h)], 'wind': 0.5, 'focus': 0.3},
    'face': {'wind': 1.3, 'focus': 0.45},
    'crest': {'wind': 1.4, 'focus': 0.25},
    'ridge': {'wind': 1.0, 'focus': 0.25, 'rough': 0.35},
}


def main():
    heights, metres, folder = np.load(sys.argv[1]).astype(np.float32), float(sys.argv[2]), sys.argv[3]
    snow_images = sys.argv[4].split(',')
    base = float(np.median(heights)); h = heights - base; n = len(h); d = metres / n
    pieces = []
    for s in sys.argv[5:]:
        name, file, size, x, z = s.split(':'); pieces.append((name, file, float(size), float(x), float(z)))
    laid, cover = snowed(h, d, 1)
    at = np.linspace(0, n - 1, n // 4)
    # The range stops short of a piece's rim, so that the two overlap.
    outside = lambda p: ~np.any([(np.abs(p[..., 0] + 4 * d / 2 - x) < 0.5 * size - 5 * d) & (np.abs(p[..., 2] + 4 * d / 2 - z) < 0.5 * size - 5 * d) for _, _, size, x, z in pieces] or [np.zeros(p.shape[:2], bool)], 0)
    p, nn, uv, index, _ = grid(at, laid, d, outside)
    glb.write(f'{folder}/alps.glb', [(p, nn, uv, index, maps(laid, d, blur(sampled(laid, at), 1.5), cover, rock(n, d, h, 11)))])
    print('alps', len(p), 'points', len(index), 'triangles')
    ground = [piece(name, np.load(file).astype(np.float32) - base, size, x, z, sampled(laid, at), metres, snow_images, PIECES.get(name, {})) for name, file, size, x, z in pieces]
    np.concatenate(ground).tofile(f'{folder}/ground.bin')
    print([p[0] for p in pieces])


if __name__ == '__main__':
    main()
