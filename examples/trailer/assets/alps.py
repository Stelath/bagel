"""alps.py HEIGHTS.npy METRES FOLDER [NAME:HEIGHTS.npy:METRES:X:Z ...]: a snowed-in mountain range as alps.glb, and closer
pieces of it as NAME.glb, each in a hole of its own in the range. Heights are square arrays, row 0 north, METRES a side; the
range is centred on the origin, x east, y up, z south, and a piece on X, Z of it. The blue of each roughness texture is
how much snow lies there (snow.slang)."""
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


def woods(h, d, seed, line=0):
    """Where conifers stand, 0 to 1: below the tree line, about `line`, in patches, off the cliffs."""
    n = len(h); gy, gx = np.gradient(blur(h, max(8 / d, 0.5)), d); steep = np.hypot(gx, gy)
    thick = smooth(90, -260, h - line + 170 * noise(n, n * d / 900, seed, 5)) * smooth(1.15, 0.6, steep) * smooth(-0.9, 0.5, noise(n, n * d / 700, seed + 1, 6, 0.5) + 0.35)
    crowns = blur(np.random.default_rng(seed + 2).normal(size=(n, n)).astype(np.float32), max(2.2 / d, 0.6)); crowns /= crowns.std()
    return smooth(1.5, 2.3, crowns + 3.2 * thick) if d < 6 else thick


def rock(n, d, h, seed):
    """Its colour: warm grey gneiss, streaked down the face and layered across, darker in its cracks."""
    a = noise(n, n * d / 220, seed); b = noise(n, n * d / 25, seed + 1); c = noise(n, n * d / 4, seed + 2)
    bands = np.sin(h / 7 + 3 * a + 1.2 * b); cracks = np.clip(blur(h, max(1.5 / d, 0.5)) - h, -1, 1.5)
    v = 0.19 * np.exp(0.35 * a + 0.28 * b + 0.22 * c + 0.12 * bands - 0.45 * cracks)
    warm = np.clip(0.5 + 0.5 * a + 0.35 * b, 0, 1)[..., None]
    return v[..., None] * ((1 - warm) * np.float32([0.95, 1.0, 1.05]) + warm * np.float32([1.28, 1.0, 0.68]))


def snowed(colour, cover):
    """`colour` with the snow itself where it lies thick: snow.slang lays it there anyway, but bounced light sees textures alone, and took open snow for brown earth."""
    if not cover.any(): return colour  # which may be drawn finer than its heights
    thick = smooth(0.75, 1.0, cover)[..., None]
    return colour * (1 - thick) + np.float32([0.86, 0.885, 0.91]) * thick


def maps(h, d, shape, cover, colour):
    """The textures of ground `h` drawn on the plainer `shape`."""
    fy, fx = np.gradient(h, d); cy, cx = np.gradient(shape, d)
    n = np.stack([-cx, np.ones_like(cx), -cy], -1); n /= np.linalg.norm(n, axis=-1, keepdims=True)
    t = np.stack([np.ones_like(cx), cx, 0 * cx], -1); t -= n * (n * t).sum(-1, keepdims=True); t /= np.linalg.norm(t, axis=-1, keepdims=True)
    b = np.cross(n, t); b *= np.where(b[..., 2:] > 0, -1, 1)
    f = np.stack([-fx, np.ones_like(fx), -fy], -1); f /= np.linalg.norm(f, axis=-1, keepdims=True)
    ts = np.stack([(f * t).sum(-1), (f * b).sum(-1), np.maximum((f * n).sum(-1), 0.05)], -1); ts /= np.linalg.norm(ts, axis=-1, keepdims=True)
    rough = np.zeros((*h.shape, 3), np.uint8); rough[..., 1] = 215; rough[..., 2] = cover * 255 + 0.5
    # The engine takes only sides that are a power of two.
    even = lambda a: a if len(a) & (len(a) - 1) == 0 else cv2.resize(a, (2 ** len(a).bit_length(),) * 2, interpolation=cv2.INTER_LINEAR)
    return {'color': glb.png(even(glb.srgb(snowed(colour, cover)))), 'normal': glb.png(even((ts * 127.5 + 128).astype(np.uint8))), 'rough': glb.png(even(rough))}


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


def lip(path, n, size, tall, seed):
    """Snow the wind has thrown over a ridge along `path`: heaped towards its edge from the left, gone past it."""
    at = ((np.arange(n, dtype=np.float32) + 0.5) / n - 0.5) * size; x, z = np.meshgrid(at, at); best = np.full((n, n), 1e9, np.float32); side = best.copy(); along = np.zeros((n, n), np.float32); gone = 0.0
    for (ax, az), (bx, bz) in zip(path[:-1], path[1:]):
        dx, dz = bx - ax, bz - az; long = np.hypot(dx, dz); t = ((x - ax) * dx + (z - az) * dz) / long; off = ((x - ax) * -dz + (z - az) * dx) / long
        away = off * off + np.maximum(np.maximum(-t, t - long), 0) ** 2; near = away < best
        best = np.where(near, away, best); side = np.where(near, off, side); along = np.where(near, gone + np.clip(t, 0, long), along); gone += long
    r = np.random.default_rng(seed); wave = lambda w, a: a * np.interp(along, np.arange(0, gone + 2 * w, w), r.uniform(-1, 1, len(np.arange(0, gone + 2 * w, w)))).astype(np.float32)
    side = side + wave(4.5, 0.9) + wave(1.6, 0.45) + wave(0.5, 0.08); high = tall * np.clip(0.75 + wave(6, 0.45) + wave(2.1, 0.25), 0.15, 1.4)
    # Its layers show where the wind has cut it.
    layers = 0.03 * np.sin(17 * side + 2.5 * noise(n, size / 3, seed, 3)) + 0.05 * np.sin(6.1 * side + 0.8 * along)
    ends = smooth(0, 6, along) * smooth(gone, gone - 6, along)
    return np.where(side < 0, (high * np.exp(side / 2.6) + layers * smooth(-7, -1, side)), 0) * ends


def ridge_line(h, size, z0, z1):
    """The top of a ridge that runs from row z0 to row z1, every two metres."""
    n = len(h); s = blur(h, 1.5 * n / size); zs = np.arange(z0, z1, -2 if z1 < z0 else 2); xs = [(np.argmax(s[int((z / size + 0.5) * n)]) + 0.5) / n * size - size / 2 for z in zs]
    return list(zip(cv2.GaussianBlur(np.float32(xs).reshape(-1, 1), (1, 5), 1.2).ravel().tolist(), zs.tolist()))


def piece(name, h1, size, x, z, far, far_metres, snow_images, extras):
    """The range again from nearer, over `size` metres: rock in blocks that stands out of drifted, wind-cut snow."""
    n = extras.get('texels', 4096); d = size / n; seed = sum(map(ord, name))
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
    relief = cut * (0.30 * tiled(snow_images[0], n, size / 5.3, turn + 1.4) * smooth(-0.5, 0.5, wind) + 0.14 * tiled(snow_images[1], n, size / 2.9, turn + 0.3) * smooth(0.6, -0.4, wind)) + 0.035 * tiled(snow_images[2], n, size / 1.9, 2.1)
    laid = blur(h, 1.6 / d) + 1.1 * np.clip(lies, -1.5, 0.9) + drift + relief
    if 'more' in extras: more = extras['more'](*np.meshgrid(at, at), n, size); laid += more; bare += np.minimum(more, 0) - 0.4
    for path, across, deep in extras.get('grooves', lambda h: [])(laid): laid += carve(path, n, size, across, deep)
    if 'lip' in extras:
        path = ridge_line(h, size, *extras['lip']); print('lip from', path[0], 'to', path[-1]); laid = np.maximum(laid, blur(h, 1.2 / d)) + lip(path, n, size, 1.9, seed)
    deep = laid - bare; cover = smooth(-0.02, 0.05, deep)
    top = np.where(deep > 0, laid, bare)
    edge = np.minimum.reduce([at + size / 2, size / 2 - at]); edge = smooth(4, 20, np.minimum(edge[None], edge[:, None]))
    top = rim + (top - rim) * edge
    # Points crowd towards the middle of it, or wherever the eye goes.
    k = extras.get('points', 1200); u = np.linspace(-1, 1, k); focus = extras.get('focus', 0.35)
    where = (0.5 + 0.5 * (focus * u + (1 - focus) * u ** 3)) * (n - 1)
    # No detail finer than the mesh, which would show as teeth.
    out = np.abs(at) / size * 2; out = smooth(focus, 1, np.maximum(out[None], out[:, None])); fine = blur(top, 0.07 / d); fine += (blur(top, 0.16 / d) - fine) * out
    p, nn, uv, index, _ = grid(where, fine, d)
    p += np.float32([x, 0, z])
    glb.write(f'{sys.argv[3]}/alps_{name}.glb', [(p, nn, uv, index, maps(top, d, blur(sampled(fine, where), 2.0), cover, rock(n, d, h, seed) * (1 + 0.35 * np.clip(broken, -1, 1))[..., None]))])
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


WOOD = np.radians(40)  # the way its slope falls


def pillows(x, z, n, size):
    """Boulders and stumps under deep snow, 38 m to the right of the piece's middle as one skis down it, and below them a step."""
    x, z = x * np.cos(WOOD) + z * np.sin(WOOD), z * np.cos(WOOD) - x * np.sin(WOOD); rng = np.random.default_rng(5); top = np.zeros_like(x)
    for _ in range(38):
        px, pz, r, high = 38 + rng.uniform(-11, 11), 11 + rng.uniform(-13, 13), rng.uniform(1.6, 3.6), rng.uniform(0.7, 1.7)
        w = 1 + 0.12 * np.sin(3 * np.arctan2(z - pz, x - px) + px); top = np.maximum(top, high * np.maximum(1 - (((x - px) ** 2 + ((z - pz) / 0.8) ** 2) / (r * w) ** 2) ** 2, 0) ** 0.5)
    inside = smooth(17, 11, np.hypot(x - 38, z - 11)); edge = 2 + 1.5 * np.sin(x / 3) + 0.7 * np.sin(x / 1.3)
    return blur(top, 0.16 * n / size) * inside - 3.4 * smooth(-0.6, 0.7, edge - z) * smooth(15, 9, np.abs(x - 38)) * smooth(-28, -15, z)


def churned(x, z, n, size):
    """Snow thrown up between tracks."""
    clods = np.maximum(noise(n, size / 0.45, 71, 3, 0.5) + 0.1, 0) * 0.10; ruts = 0.09 * np.sin(5.2 * x + 1.6 * np.sin(z / 9)) * smooth(-0.4, 0.8, noise(n, size / 14, 72, 2))
    return (clods + ruts) * smooth(11, 6, np.abs(x + 1.5 + 0.06 * z)) * smooth(16, 8, z)


def climbed(x, z, n, size):
    """Boot prints up the snow north from (2, 17), and what the rope has rubbed smooth beside them."""
    a, b = x - 2, 17 - z; a = a - 0.55 - 0.06 * b - 0.12 * np.sin(b / 1.7)
    out = np.zeros_like(x)
    for party, shift in ((0, 0.0), (1, 0.17)):
        k = np.round((b + shift) / 0.36); foot = np.where(k % 2 == 0, 0.13, -0.13) + 0.05 * np.sin(k * 7.3 + party); u, v = a - foot - 0.09 * party, (b + shift) - 0.36 * k - 0.05 * np.sin(k * 3.1)
        r = (u / 0.075) ** 2 + (v / 0.16) ** 2; out += -0.15 * np.exp(-r ** 2) + 0.045 * np.exp(-((r - 2.2) / 0.9) ** 2)
    return (out - 0.10 * np.exp(-(a / 0.42) ** 4)) * smooth(-14, -10, b) * smooth(26, 18, b)


PIECES = {
    'wood': {'points': 1000, 'snow': 0.7, 'wind': 0.45, 'focus': 0.7, 'more': pillows, 'grooves': lambda h: [g for a, b, w in ((0.4, 66, 1.2), (-1.6, 62, 1.7), (2.5, 54, 1.4), (-0.6, 42, 2.2)) for g in down(a * np.cos(WOOD) - b * np.sin(WOOD), a * np.sin(WOOD) + b * np.cos(WOOD), 130, w)(h)]},
    'field': {'points': 1000, 'snow': 0.7, 'wind': 0.5, 'focus': 0.3, 'more': churned, 'grooves': lambda h: [([(x + 0.02 * k * (x - 1) + 0.5 * np.sin(k / 9 + x), 12 - k) for k in np.arange(0, 88, 0.5)], w, q) for x, w, q in ((-3.6, 0.42, 0.16), (-2.7, 0.16, 0.10), (-1.2, 0.42, 0.20), (0.4, 0.5, 0.22), (1.3, 0.15, 0.1), (2.2, 0.42, 0.15), (3.9, 0.45, 0.18), (6.2, 0.4, 0.12))]},
    'gully': {'snow': 0.12, 'grooves': lambda h: [g for q in ((0, 0), (1.2, 0.3), (-0.9, 1.5)) for g in down(*q, 75, 0.4)(h)], 'wind': 0.5, 'focus': 0.3},
    'face': {'wind': 1.5, 'focus': 0.5, 'snow': 0.35},
    'crest': {'wind': 1.4, 'focus': 0.35, 'snow': 0.95, 'lip': (-10, -58)},
    'ridge': {'wind': 1.4, 'focus': 0.8, 'snow': 0.45, 'points': 1500, 'more': climbed},
}


def main():
    heights, metres, folder = np.load(sys.argv[1]).astype(np.float32), float(sys.argv[2]), sys.argv[3]
    snow_images = sys.argv[4].split(',')
    base = float(np.median(heights)); h = heights - base; n = len(h); d = metres / n
    pieces = []
    for s in sys.argv[5:]:
        name, file, size, x, z = s.split(':'); pieces.append((name, file, float(size), float(x), float(z)))
    # What lies beyond, to the horizon; and pieces with a dash before their names are there already, as is then the range.
    beyond = [p for p in pieces if p[0] == 'far']; pieces = [p for p in pieces if p[0] != 'far']
    PINE = np.float32([0.016, 0.022, 0.011])
    for _, file, size, _, _ in beyond:
        f = np.load(file).astype(np.float32) - base; m = len(f); e = size / m; up, white = snowed(f, e, 21); trees = woods(f, e, 31)
        q = ((np.arange(m, dtype=np.float32) + 0.5) - m / 2) * e; near = np.maximum(np.abs(q)[None], np.abs(q)[:, None]); up = up - 30 * smooth(metres / 2 + 250, metres / 2 - 100, near)
        to = np.linspace(0, m - 1, m // 2 + 1); inside = lambda p: np.maximum(np.abs(p[..., 0] + e), np.abs(p[..., 2] + e)) > metres / 2 - 3 * e
        p, nn, uv, index, _ = grid(to, up, e, inside)
        plain = np.float32([[-1, 0, -1], [1, 0, -1], [1, 0, 1], [-1, 0, 1]]) * 4e5 + np.float32([0, np.percentile(up, 20) - 60, 0])
        glb.write(f'{folder}/alps_far.glb', [(plain, np.float32([[0, 1, 0]] * 4), np.zeros((4, 2)), np.array([[0, 2, 1], [0, 3, 2]]), {'factor': (0.32, 0.33, 0.33), 'roughness': 1}), (p, nn, uv, index, maps(up, e, blur(sampled(up, to), 1.5), white * smooth(0.55, 0.35, trees), rock(m, e, f, 41) * (1 - smooth(0.2, 0.5, trees)[..., None]) + (0.05 + PINE + 0.28 * (1 - trees[..., None]) ** 2) * smooth(0.2, 0.5, trees)[..., None]))]); print('far', len(index), 'triangles')
    laid, cover = snowed(h, d, 1); trees = woods(h, d, 51); laid += 1.5 * blur(trees, 1.5); cover *= 1 - trees
    at = np.linspace(0, n - 1, n // 4)
    # The range stops short of a piece's rim, so that the two overlap.
    outside = lambda p: ~np.any([(np.abs(p[..., 0] + 4 * d / 2 - x) < 0.5 * size - 5 * d) & (np.abs(p[..., 2] + 4 * d / 2 - z) < 0.5 * size - 5 * d) for _, _, size, x, z in pieces] or [np.zeros(p.shape[:2], bool)], 0)
    kept = [p[0].startswith('-') for p in pieces]
    if not any(kept):
        p, nn, uv, index, _ = grid(at, laid, d, outside)
        glb.write(f'{folder}/alps.glb', [(p, nn, uv, index, maps(laid, d, blur(sampled(laid, at), 1.5), cover, rock(n, d, h, 11) * (1 - trees[..., None]) + PINE * trees[..., None]))]); print('alps', len(index), 'triangles')
    old = np.fromfile(f'{folder}/ground.bin', '<f4').reshape(len(pieces), -1) if any(kept) else None
    ground = [old[i] if kept[i] else piece(name, np.load(file).astype(np.float32) - base, size, x, z, sampled(laid, at), metres, snow_images, PIECES.get(name, {})) for i, (name, file, size, x, z) in enumerate(pieces)]
    np.concatenate(ground).tofile(f'{folder}/ground.bin')


if __name__ == '__main__':
    main()
