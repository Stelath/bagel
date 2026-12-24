"""dress.py GEAR_FOLDER OUT_FOLDER: the parts gear.py made as models, in the outfits below: NAME.glb. Whole people stand on
the origin and face -z; what the wearer sees of itself (NAME_legs, NAME_left, NAME_right) is seen from the origin, his eye."""
import sys
import cv2
import numpy as np
import glb
from scipy.sparse import csr_matrix, diags
from sculpt import Block, nets, smax, smin, surface, text

GEAR, OUT = sys.argv[1:3]
load = lambda name: (lambda f: {p: {k.split('.')[1]: f[k] for k in f.files if k.startswith(p + '.')} for p in {k.split('.')[0] for k in f.files}})(np.load(f'{GEAR}/{name}.npz'))
smooth = lambda a, b, x: (lambda t: t * t * (3 - 2 * t))(np.clip((x - a) / (b - a), 0, 1))


def relief(h, steep):
    """The normal map of tiling heights `h`."""
    gx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * steep; gy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * steep
    n = np.stack([-gx, gy, np.ones_like(h)], -1); n /= np.linalg.norm(n, axis=-1, keepdims=True)
    return glb.png((n * 127.5 + 128).astype(np.uint8))


def lumps(n, sizes, seed):
    """Tiling noise with features `sizes` texels wide."""
    rng = np.random.default_rng(seed); out = np.zeros((n, n), np.float32)
    for s, a in sizes:
        q = cv2.GaussianBlur(np.tile(rng.normal(size=(n, n)).astype(np.float32), (3, 3)), (0, 0), s)[n:2 * n, n:2 * n]; out += a * q / q.std()
    return out


y, x = np.mgrid[0:1024, 0:1024] / 1024
# Six centimetres of ripstop: a fine plain weave, a stronger thread every 5 mm; its wrinkles are lumps.
weave = 0.5 * np.sin(2 * np.pi * 96 * x) * np.sign(np.sin(2 * np.pi * 48 * y)) + 0.5 * np.sin(2 * np.pi * 96 * y) * np.sign(np.sin(2 * np.pi * 48 * x))
rip = np.exp(-((np.mod(12 * x, 1) - 0.5) / 0.09) ** 2) + np.exp(-((np.mod(12 * y, 1) - 0.5) / 0.09) ** 2)
CLOTH = relief((0.10 * weave + 0.35 * rip + lumps(1024, [(40, 0.3), (14, 0.10)], 1)).astype(np.float32), 0.8)
HIDE = relief(lumps(1024, [(9, 1.0), (4, 0.5), (50, 2.5)], 2), 0.45)
SCUFF = lumps(1024, [(3, 0.3), (30, 0.6), (120, 0.8)], 3)


def made(colour, kind='cloth', rough=0.8, metal=0.0):
    wear = np.clip(1 + (0.10 if kind != 'hard' else 0.05) * SCUFF, 0.5, 1.5)[..., None] * np.float32(colour)
    mr = np.zeros((1024, 1024, 3), np.uint8); mr[..., 1] = np.clip(rough + 0.05 * SCUFF, 0.05, 1) * 255; mr[..., 2] = metal * 255
    return {'color': glb.png(glb.srgb(wear)), 'rough': glb.png(mr), **({'normal': CLOTH if kind == 'cloth' else HIDE} if kind != 'hard' else {})}


def part(d, material, tile=0.06, keep=None, move=lambda p: p, spin=lambda n: n, side=None):
    """One part as glb.write takes it, its texture laid on by the side each triangle faced at rest, or by axis `side`."""
    t = d['triangles']
    if keep is not None: t = t[keep(d['rest'][t].mean(1))]
    r = d['rest'][t]; axis = np.abs(np.cross(r[:, 1] - r[:, 0], r[:, 2] - r[:, 0])).argmax(1); axis = axis if side is None else np.full_like(axis, side)
    corner = t.reshape(-1).astype(np.int64) * 3 + np.repeat(axis, 3); used, index = np.unique(corner, return_inverse=True); i, a = used // 3, used % 3
    q = d['rest'][i]; uv = np.where((a == 0)[:, None], q[:, [1, 2]], np.where((a == 1)[:, None], q[:, [0, 2]], q[:, [0, 1]])) / tile
    turn = lambda p: np.stack([-p[:, 0], p[:, 2], p[:, 1]], -1)
    return turn(move(d['points'][i])), turn(spin(d['normals'][i])), uv * [1, -1], index.reshape(-1, 3), material


BLACK = (0.012, 0.012, 0.013)
black, hide, rubber = made(BLACK), made((0.014, 0.013, 0.013), 'hide', 0.62), made((0.02, 0.02, 0.021), 'hide', 0.7)
steel, dark_metal = made((0.55, 0.55, 0.56), 'hard', 0.3, 1.0), made((0.04, 0.04, 0.043), 'hard', 0.35, 1.0)
glass = made((0.012, 0.010, 0.016), 'hard', 0.06)


def poles(gear, side):
    """Where a pole is held in the fist of `side`."""
    j = gear['joints']['points']; k = 'LR'.index(side); index, little, wrist = j[4 + k], j[6 + k], j[2 + k]
    along = (little - index) / np.linalg.norm(little - index); arm = (index + little) / 2 - wrist; arm -= along * (arm @ along); arm /= np.linalg.norm(arm)
    palm = np.cross(along, arm); mid = gear[f'glove_{side}']['points'].mean(0) - (index + little) / 2
    if palm @ mid < 0: palm = -palm
    return (index + little) / 2 + 0.034 * palm + 0.004 * arm, along


def pole_parts(gear, side, shaft, grip, back):
    pole = load('pole'); at, along = poles(gear, side)
    z = -(along + np.array([0, back, 0])); z /= np.linalg.norm(z); x_ = np.cross([0, 1.0, 0], z); x_ /= np.linalg.norm(x_); m = np.stack([x_, np.cross(z, x_), z], 1)
    go = dict(move=lambda p: p @ m.T + at, spin=lambda n: n @ m.T)
    return [part(pole['shaft'], shaft, **go), part(pole['grip'], grip, **go), part(pole['basket'], grip, **go), part(pole['strap'], black, **go)]


def person(gear, trousers, jacket, gloves, helmet):
    own = [part(gear['trousers'], trousers), part(gear['jacket'], jacket), part(gear['mask'], black), part(gear['helmet'], helmet), part(gear['lens'], glass), part(gear['frame'], black)]
    for s in 'LR': own += [part(gear[f'glove_{s}'], gloves), part(gear[f'boot_{s}'], rubber)]
    return own


def sack(gear, bag, lid):
    """A pack on his back, as far as his jacket goes."""
    p, back = gear['jacket']['points'], load('pack'); p = p[np.abs(p[:, 0]) < 0.12]; up, low = (p[np.abs(p[:, 2] - z) < 0.02][:, 1].max() for z in (1.30, 1.00)); lean = np.arctan2(low - up, 0.30); c, s = np.cos(lean), np.sin(lean)
    m = np.array([[1, 0, 0], [0, c, -s], [0, s, c]]); at = np.array([0, (up + low) / 2 - 0.01, 1.15]); go = dict(move=lambda q: q @ m.T + at, spin=lambda n: n @ m.T)
    return [part(back['bag'], bag, **go), part(back['lid'], lid, **go), part(back['straps'], black, **go), part(back['mat'], made((0.02, 0.035, 0.05)), **go)]


def wearer(name, gear, trousers, jacket, gloves, shaft):
    """What a camera on the front of his helmet sees of him, and the rest of him for his shadow: all but his arms, and each arm."""
    j = gear['joints']['points']; eye = j[8] + 0.165 * j[9] + [0, 0, 0.05]; off = dict(move=lambda p: p - eye)
    seen = lambda parts: [(p + (np.float32([-1, 1, 1]) * -eye[[0, 2, 1]]), n, uv, i, m) for p, n, uv, i, m in parts]
    glb.write(f'{OUT}/{name}_legs.glb', [part(gear['trousers'], trousers, **off), part(gear['jacket'], jacket, keep=lambda r: np.abs(r[:, 0]) <= 0.21, **off), part(gear['helmet'], black, **off)] + ([] if shaft else [part(gear['mask'], black, **off)]) + [part(gear[f'boot_{s}'], rubber, **off) for s in 'LR'])
    for s, side in (('L', 'left'), ('R', 'right')):
        way = 1 if s == 'L' else -1
        glb.write(f'{OUT}/{name}_{side}.glb', [part(gear['jacket'], jacket, keep=lambda r: r[:, 0] * way > 0.21, **off), part(gear[f'glove_{s}'], gloves, **off)] + (seen(pole_parts(gear, s, shaft, rubber, 0.35)) if shaft else []))
    print(name, 'eye', eye.round(3), 'feet', (j[:2] - eye).round(3).tolist())


def hand(name, gear, jacket, gloves):
    """His right arm by itself, its fist around the x axis at 0 and its forearm down -y."""
    at, along = poles(gear, 'R'); j = gear['joints']['points']; arm = (j[5] + j[7]) / 2 - j[3]; arm -= along * (arm @ along); arm /= np.linalg.norm(arm)
    turn = lambda p: np.stack([-p[..., 0], p[..., 2], p[..., 1]], -1); m = np.stack([turn(along), turn(arm), np.cross(turn(along), turn(arm))]).astype(np.float32); o = turn(at)
    own = [part(gear['jacket'], jacket, keep=lambda r: r[:, 0] < -0.21), part(gear['glove_R'], gloves)]
    glb.write(f'{OUT}/{name}.glb', [((p - o) @ m.T, n @ m.T, uv, i, mat) for p, n, uv, i, mat in own])


def ski(name, top, base):
    s = load('ski')
    glb.write(f'{OUT}/{name}.glb', [part(s['top'], top, 0.5), part(s['base'], base, 0.5), part(s['edge'], dark_metal, 0.3), part(s['binding'], rubber, 0.1), part(s['brake'], steel, 0.1)])


def lid():
    """A motocross helmet with its goggles about the middle of the head, facing -y with z up: parts as gear.py makes them."""
    b = Block((-0.18, -0.19, -0.25), (0.18, 0.22, 0.20), 0.0026); x, z, y = b.x, b.y, -b.z  # the block's y is up and its z behind
    egg = lambda at, size, out=0.0: (1 - np.sqrt(((x - at[0]) / (size[0] + out)) ** 2 + ((y - at[1]) / (size[1] + out)) ** 2 + ((z - at[2]) / (size[2] + out)) ** 2)) * min(size)
    def shell(out): return smax(smax(egg((0, 0.012, 0.012), (0.126, 0.150, 0.140), out), egg((0, -0.02, -0.075), (0.112, 0.135, 0.085), out), 0.03), egg((0, -0.115, -0.088), (0.070, 0.095, 0.045), out), 0.035)
    body = shell(0.0) + 0.0035 * np.clip(np.cos((np.abs(x) - 0.045) * 90), -0.2, 1) * (z > 0.03) * np.clip((z - 0.03) * 30, 0, 1); hollow = shell(-0.020)
    port = smin(smin(0.050 - np.abs(z + 0.004) - 0.10 * np.abs(x) ** 1.5, -0.028 - y, 0.012), 0.2 - np.abs(x), 0.01)
    holes = np.maximum.reduce([np.zeros(b.shape, np.float32) + 0.006 - np.maximum(np.maximum(np.abs(z + 0.088 + k * 0.016) - 0.001, np.abs(x) - 0.030 + 0.006 * k), y + 0.13) for k in (-1, 0, 1)])
    body = np.minimum(np.minimum(np.minimum(body, -hollow), np.minimum(-port, z + 0.148)), -holes).astype(np.float32); f = np.pad(body[1:-1, 1:-1, 1:-1], 1, constant_values=-1); v, n, t = nets(f, b.low, b.d)
    zup = lambda q: np.stack([q[:, 0], -q[:, 2], q[:, 1]], -1); out = {'shell': dict(points=zup(v), normals=zup(n), triangles=t, rest=zup(v))}
    def grid(rows, thick):
        rows = np.array(rows, float); m, k = rows.shape[:2]; a = np.cross(np.gradient(rows, axis=0), np.gradient(rows, axis=1)); a /= np.linalg.norm(a, axis=-1, keepdims=True)
        q = np.concatenate([(rows + a * thick / 2).reshape(-1, 3), (rows - a * thick / 2).reshape(-1, 3)]); i = np.arange(m * k).reshape(m, k); c = np.stack([i[:-1, :-1], i[1:, :-1], i[1:, 1:], i[:-1, 1:]], -1).reshape(-1, 4)
        tri = np.concatenate([c[:, [0, 1, 2]], c[:, [0, 2, 3]]]); edge = np.concatenate([i[0], i[1:, -1], i[-1, -2::-1], i[-2:0:-1, 0]]); nxt = np.roll(edge, -1); w = m * k
        tri = np.concatenate([tri, tri[:, ::-1] + w, np.stack([edge, edge + w, nxt + w], 1), np.stack([edge, nxt + w, nxt], 1)]); return dict(points=q, normals=np.concatenate([a.reshape(-1, 3), -a.reshape(-1, 3)]), triangles=tri, rest=q)
    u = np.linspace(-1, 1, 41)
    out['peak'] = grid([[(0.108 * w * q, -0.055 - 0.150 * t + 0.03 * q ** 2 * t, 0.118 + 0.050 * t - 0.048 * q ** 2 * (1 - 0.35 * t) + 0.006 * np.clip(np.cos(q * 9), 0, 1)) for q in u] for t, w in zip(np.linspace(0, 1, 18), 1 - 0.32 * np.linspace(0, 1, 18) ** 2)], 0.004)
    a = np.linspace(-1.12, 1.12, 41); arc = lambda out_, q, tall: [((0.098 + out_) * np.sin(p), -(0.104 + out_) * np.cos(p) - 0.014, -0.004 + tall * q * (1 - 0.18 * (p / 1.1) ** 2) - 0.012 * q * np.exp(-(p / 0.16) ** 2) * (q < 0)) for p in a]
    out['lens'] = grid([arc(0.0, q, 0.036) for q in np.linspace(-1, 1, 13)], 0.002);
    top, low = (grid([arc(0.004 * np.sin(np.pi * k), q0 + 0.24 * k * np.sign(q0), 0.036) for k in np.linspace(0, 1, 7)], 0.006) for q0 in (0.98, -0.98)); at = len(top['points'])
    out['frame'] = {k: np.concatenate([top[k], low[k] + (at if k == 'triangles' else 0)]) for k in top}
    # The strap goes about the outside of the shell behind the port.
    p = np.linspace(0.98, 2 * np.pi - 0.98, 80); ring = [[((0.131 + 0.0015) * np.sin(q), 0.010 - 0.153 * np.cos(q), 0.002 + w + 0.012 * (1 - np.cos(q)) / 2) for q in p] for w in np.linspace(-0.021, 0.021, 7)]
    out['strap'] = grid(ring, 0.003)
    return out


def livery(base, dark, bright, number, words):
    """The sides of a bike's plastics as seen from its left, 2.4 m wide from y = -1.2 and 1.2 m high, and below that the same from its right."""
    n = 4096; k = n / 2.4; image = np.zeros((n, n, 3), np.float32) + np.float32(base)
    for i in (0, 1):
        # From the left the nose is at the left; from the right at the right.
        X = lambda y: (1.2 + y) * k if i == 0 else (1.2 - y) * k
        half = image[i * n // 2:(i + 1) * n // 2]; P = lambda pts: np.int32([[X(y), (1.2 - z) * k] for y, z in pts])
        cv2.fillPoly(half, [P([(-0.52, 0.66), (-0.30, 0.74), (0.02, 0.98), (-0.12, 0.98), (-0.52, 0.80)])], dark, cv2.LINE_AA); cv2.fillPoly(half, [P([(-0.52, 0.80), (-0.12, 0.98), (-0.18, 0.99), (-0.52, 0.845)])], bright, cv2.LINE_AA)
        cv2.fillPoly(half, [P([(0.05, 0.5), (0.30, 0.5), (0.70, 0.93), (0.45, 0.93)])], dark, cv2.LINE_AA); cv2.fillPoly(half, [P([(0.33, 0.55), (0.36, 0.55), (0.74, 0.96), (0.71, 0.96)])], bright, cv2.LINE_AA)
        s = 0.35 if i == 0 else -0.35
        text(half, words, (X(-0.47 if i == 0 else 0.0), (1.2 - 0.875) * k), 0.050 * k, (0.8, 0.8, 0.78), 0.2); text(half, number, (X(0.17 if i == 0 else 0.50), (1.2 - 0.70) * k), 0.10 * k, (0.8, 0.8, 0.78), 0.2)
    scuff = cv2.resize(SCUFF, (n, n)); image *= np.clip(1 + 0.07 * scuff, 0.6, 1.4)[..., None]; mr = np.zeros((1024, 1024, 3), np.uint8); mr[..., 1] = np.clip(0.28 + 0.06 * SCUFF, 0.1, 0.6) * 255
    return {'color': glb.png(glb.srgb(image)), 'rough': glb.png(mr)}


def sided(d, material):
    """A part with a livery on it."""
    p, n, _, t, _ = part(d, material); right = d['normals'][:, 0] < 0; y, z = d['points'][:, 1], d['points'][:, 2]
    return turned_(d['points']), turned_(d['normals']), np.stack([np.where(right, 1.2 - y, 1.2 + y) / 2.4, (np.where(right, 1.2, 0) + 1.2 - z) / 2.4], 1), d['triangles'], material


turned_ = lambda p: np.stack([-p[:, 0], p[:, 2], p[:, 1]], -1)


def motorbike(name, base, dark, bright, seat, frame, rim, number, words):
    m, f = load('moto'), load('moto_steer'); art = livery(base, dark, bright, number, words); plain, trim = made(base, 'hard', 0.3), made(dark, 'hard', 0.3); alloy = made((0.45, 0.45, 0.46), 'hard', 0.38, 1.0); cast = made((0.16, 0.16, 0.165), 'hard', 0.5, 1.0); grip = made((0.02, 0.02, 0.022), 'hide', 0.75); bar = made(bright, 'hard', 0.3, 0.6); burnt = made((0.30, 0.22, 0.17), 'hard', 0.3, 1.0); tube = made(frame, 'hard', 0.35, 0.3); gold = made((0.50, 0.30, 0.08), 'hard', 0.25, 1.0)
    glb.write(f'{OUT}/{name}.glb', [sided(m['wings'], art), sided(m['panels'], art), part(m['tail'], plain, 0.5), part(m['tank'], trim, 0.5), part(m['seat'], made(seat, 'hide', 0.7), 0.12), part(m['frame'], tube, 0.4), part(m['arm'], alloy, 0.4), part(m['pegs'], alloy, 0.2), part(m['cases'], cast, 0.3), part(m['covers'], cast, 0.3), part(m['barrel'], cast, 0.3),
        part(m['radiators'], alloy, 0.3), part(m['hoses'], rubber, 0.1), part(m['header'], burnt, 0.3), part(m['silencer'], alloy, 0.4), part(m['spring'], bar, 0.1), part(m['shock'], cast, 0.2), part(m['chain'], gold, 0.2)])
    glb.write(f'{OUT}/{name}_steer.glb', [part(f['tubes'], alloy, 0.3), part(f['legs'], gold, 0.3), part(f['clamps'], dark_metal, 0.3), part(f['guards'], trim, 0.4), part(f['bar'], bar, 0.3), part(f['grips'], grip, 0.05), part(f['cables'], rubber, 0.05), part(f['plate'], plain, 0.4), part(f['fender'], plain, 0.5)])
    tyre = made((0.028, 0.026, 0.025), 'hide', 0.85)
    for end in ('front', 'rear'):
        w = load(f'moto_{end}'); glb.write(f'{OUT}/{name}_{end}.glb', [part(w['tyre'], tyre, 0.1), part(w['rim'], made(rim, 'hard', 0.3, 0.5), 0.3), part(w['spokes'], steel, 0.2), part(w['hub'], made(bright, 'hard', 0.3, 0.6), 0.2), part(w['disc'], steel, 0.2)])


def bicycle(name, frame, fork):
    m, f, w = load('cycle'), load('cycle_steer'), load('cycle_wheel'); paint, alloy, grip = made(frame, 'hard', 0.22), made((0.03, 0.03, 0.032), 'hard', 0.35, 0.8), made((0.02, 0.02, 0.022), 'hide', 0.75)
    glb.write(f'{OUT}/{name}.glb', [part(m['frame'], paint, 0.5), part(m['post'], alloy, 0.3), part(m['saddle'], made(BLACK, 'hide', 0.5), 0.1), part(m['drive'], steel, 0.2), part(m['pedals'], alloy, 0.2)])
    glb.write(f'{OUT}/{name}_steer.glb', [part(f['tubes'], made((0.5, 0.36, 0.14), 'hard', 0.12, 1.0), 0.3), part(f['legs'], made(fork, 'hard', 0.25), 0.4), part(f['bar'], alloy, 0.3), part(f['grips'], grip, 0.05), part(f['cables'], rubber, 0.05)])
    glb.write(f'{OUT}/{name}_wheel.glb', [part(w['tyre'], made((0.030, 0.028, 0.026), 'hide', 0.85), 0.1), part(w['rim'], alloy, 0.3), part(w['spokes'], steel, 0.2), part(w['hub'], alloy, 0.2), part(w['disc'], steel, 0.2)])


def helmeted(gear, shell, peak, frame, lens):
    """The helmet and goggles of `lid` on the head of `gear`."""
    j = gear['joints']['points']; at, way = j[8], j[9]; a = np.arctan2(-way[2], -way[1]); c, s = np.cos(a), np.sin(a); m = np.array([[1, 0, 0], [0, c, -s], [0, s, c]]); m = m if (m @ [0, -1, 0]) @ way > 0.999 else m.T
    go = dict(move=lambda p: p @ m.T + at, spin=lambda n: n @ m.T)
    return [part(gear['mask'], black), part(LID['shell'], shell, 0.5, **go), part(LID['peak'], peak, 0.5, **go), part(LID['frame'], frame, 0.3, **go), part(LID['strap'], frame, 0.05, **go), part(LID['lens'], lens, 0.3, **go)]


def calm(d, rounds=16, left=0.2):
    """Cloth with its smallest ripples ironed out: riders' clothes are stiffer than what the simulation thinks."""
    t = d['triangles']; e = np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]]); e = np.concatenate([e, e[:, ::-1]]); n = len(d['points']); m = csr_matrix((np.ones(len(e), np.float32), (e[:, 0], e[:, 1])), (n, n)); m = diags(1 / np.maximum(np.asarray(m.sum(1)).ravel(), 1)) @ m; p = d['points'].astype(np.float32)
    for _ in range(rounds): p = 0.5 * p + 0.5 * (m @ p)
    p = (1 - left) * p + left * d['points']; f = np.cross(p[t[:, 1]] - p[t[:, 0]], p[t[:, 2]] - p[t[:, 0]]); v = np.zeros_like(p)
    for k in range(3): np.add.at(v, t[:, k], f)
    return {**d, 'points': p, 'normals': v / np.maximum(np.linalg.norm(v, axis=1, keepdims=True), 1e-9)}


def printed(dark, pale, ink, words=None):
    """A metre of cloth in patches of two colours; with `words` across the chest, whose middle is at its left edge."""
    n = 2048; a = cv2.resize(lumps(512, [(14, 1), (5, 0.5)], 7), (n, n)); b = cv2.resize(lumps(512, [(9, 1), (4, 0.5)], 8), (n, n)); c = np.where((a > 0.35)[..., None], np.float32(pale), np.float32(dark)); c = np.where((b > 0.75)[..., None], (np.float32(pale) + np.float32(dark)) * 0.3, c).astype(np.float32)
    if words: text(c, words, (n * 0.33, n * 0.70), n * 0.085, ink, 0.15); text(c, 'HIGH AIR', (n * 0.42, n * 0.745), n * 0.035, ink, 0.15)
    c = np.roll(c, n // 2, 1) * (1 + 0.10 * cv2.resize(SCUFF, (n, n)))[..., None]; weave = np.tile(np.indices((4, 4)).sum(0) % 4 < 2, (n // 4, n // 4)); return {'color': glb.png(glb.srgb(c * (0.9 + 0.2 * weave)[..., None])), 'roughness': 0.9}


def reach(gear, to=(0.10, 0.62, -0.02)):
    """His arms made straight from the bars back past his eye, as they look to one who leans over them; `to` outwards, back and up."""
    j = gear['jacket']; rest, p, normals = j['rest'], j['points'].copy(), j['normals'].copy(); o = gear['joints']['points']; gear = dict(gear)
    def towards(a, b):
        v = np.cross(a, b); c = float(a @ b); k = np.array([[0, -v[2], v[1]], [v[2], 0, -v[0]], [-v[1], v[0], 0]]); return np.eye(3) + k + k @ k / (1 + c)
    for k, side in enumerate((1, -1)):
        arm = np.flatnonzero(rest[:, 0] * side > 0.2); q = rest[arm]; mid = q.mean(0); axis = np.linalg.svd((q - mid)[::7], full_matrices=False)[2][0]; axis *= np.sign(axis[0] * side); u = (q - mid) @ axis; u = (u - u.min()) / np.ptp(u)
        steps = np.linspace(0, 1, 15); line = np.array([p[arm][np.abs(u - c) < 0.05].mean(0) for c in steps]); fit = [np.polyfit(steps, line[:, i], 5) for i in range(3)]; at = lambda c: np.stack([np.polyval(f, c) for f in fit], -1)
        c = np.linspace(0, 1, 41); way = np.gradient(at(c), axis=0); long = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(at(c), axis=0), axis=1))]); way /= np.linalg.norm(way, axis=1, keepdims=True)
        new = -np.float64((to[0] * side, to[1], to[2])); new /= np.linalg.norm(new); wrist = at(1.0); turns = np.array([towards(w, new) for w in way]); b = np.clip((u * 40).round().astype(int), 0, 40)
        p[arm] = np.einsum('nij,nj->ni', turns[b], p[arm] - at(c)[b]) + wrist - 1.45 * (long[-1] - long[b])[:, None] * new; normals[arm] = np.einsum('nij,nj->ni', turns[b], normals[arm])
        # The fist goes about the bar with it.
        g = dict(gear[f'glove_{"LR"[k]}']); hold = (o[4 + k] + o[6 + k]) / 2; a = np.arctan2(new[2], -new[1]) - np.arctan2(way[-1][2], -way[-1][1]); m = np.array([[1, 0, 0], [0, np.cos(a), np.sin(a)], [0, -np.sin(a), np.cos(a)]])
        shift = lambda v: (v - hold) @ m.T + hold; g['points'], g['normals'] = shift(g['points']), g['normals'] @ m.T; gear[f'glove_{"LR"[k]}'] = g; p[arm] += shift(wrist) - wrist
    return {**gear, 'jacket': {**j, 'points': p.astype(np.float32), 'normals': normals.astype(np.float32)}}


def rider(name, gear, trousers, jersey, sleeves, gloves, boots, *head):
    """One who rides; without a `head` he is the one who looks, of whom only arms and legs are in the way."""
    out = lambda r: np.abs(r[:, 0]) > 0.235; raw = gear['jacket']; gear = {**gear, 'jacket': calm(gear['jacket']), 'trousers': calm(gear['trousers'])}; gear = gear if head else reach({**gear, 'jacket': calm(raw, 6, 0.5)}); front = lambda r: r[:, 1] < 0.02; wide = 1.0 if 'roughness' in sleeves else 0.06
    glb.write(f'{OUT}/{name}.glb', [part(gear['trousers'], trousers), part(gear['jacket'], sleeves, wide, keep=out)] + ([part(gear['jacket'], jersey, wide, keep=lambda r: ~out(r) & front(r), side=1), part(gear['jacket'], sleeves, wide, keep=lambda r: ~out(r) & ~front(r))] if head else []) + [q for s in 'LR' for q in (part(gear[f'glove_{s}'], gloves), part(gear[f'boot_{s}'], boots))] + (helmeted(gear, *head) if head else []))


if __name__ == '__main__':
    ski('ski_blue', made((0.05, 0.13, 0.42), 'hard', 0.28), made(BLACK, 'hard', 0.4))
    ski('ski_dark', made((0.016, 0.017, 0.02), 'hard', 0.3), made((0.4, 0.4, 0.38), 'hard', 0.4))
    ski('ski_wood', surface(f'{OUT}/../textures', 'walnut_veneer', tint=(0.62, 0.42, 0.32), gamma=1.5, rough=0.6), made(BLACK, 'hard', 0.4))
    skier = load('skier')
    pine, sage, olive, teal = made((0.012, 0.040, 0.026)), made((0.36, 0.44, 0.25)), made((0.035, 0.036, 0.018)), made((0.012, 0.21, 0.25))
    alloy = made((0.5, 0.5, 0.52), 'hard', 0.35, 1.0)
    wearer('pine', skier, pine, sage, hide, dark_metal)
    wearer('night', skier, olive, black, hide, alloy)
    hand('night_hand', skier, black, hide)
    wearer('teal', skier, black, teal, hide, alloy)
    glb.write(f'{OUT}/skier.glb', person(skier, black, teal, hide, made((0.02, 0.02, 0.022), 'hard', 0.3)) + pole_parts(skier, 'L', alloy, rubber, 0.35) + pole_parts(skier, 'R', alloy, rubber, 0.35))
    glb.write(f'{OUT}/mate.glb', person(skier, black, made((0.42, 0.012, 0.008)), hide, made((0.22, 0.23, 0.25), 'hard', 0.3)))
    m = load('sledge'); lacquer = made(BLACK, 'hard', 0.18); lamp = made((0.6, 0.6, 0.62), 'hard', 0.1, 0.6)
    glb.write(f'{OUT}/sledge.glb', [part(m['hood'], lacquer, 0.5), part(m['panel'], made((0.52, 0.10, 0.008), 'hard', 0.22), 0.5), part(m['vents'], rubber), part(m['screen'], glass, 0.5), part(m['lamps'], lamp), part(m['bar'], dark_metal), part(m['grips'], rubber), part(m['skis'], made((0.02, 0.10, 0.09), 'hard', 0.35), 0.3), part(m['arms'], steel, 0.3), part(m['seat'], hide)])
    climber = load('climber'); red, ochre = made((0.36, 0.018, 0.016)), made((0.42, 0.13, 0.012))
    glb.write(f'{OUT}/climber.glb', person(climber, black, red, hide, made((0.55, 0.06, 0.015), 'hard', 0.35)) + sack(climber, made((0.30, 0.016, 0.014)), made((0.42, 0.42, 0.43))))
    glb.write(f'{OUT}/climber_ochre.glb', person(climber, ochre, ochre, hide, made((0.7, 0.7, 0.66), 'hard', 0.35)) + sack(climber, made((0.32, 0.02, 0.03)), made((0.03, 0.03, 0.035))))
    LID = lid(); cloth = lambda *c: made(c); mirror = made((0.35, 0.16, 0.03), 'hard', 0.08, 1.0); smoke = made((0.02, 0.02, 0.03), 'hard', 0.06); white, coal = made((0.62, 0.62, 0.60), 'hard', 0.25), made((0.015, 0.015, 0.017), 'hard', 0.2)
    motorbike('night_moto', (0.020, 0.022, 0.028), (0.045, 0.05, 0.06), (0.012, 0.32, 0.30), BLACK, (0.02, 0.02, 0.022), (0.02, 0.02, 0.02), '61', 'BAGEL')
    motorbike('blue_moto', (0.012, 0.055, 0.36), (0.010, 0.012, 0.03), (0.55, 0.55, 0.52), BLACK, (0.012, 0.05, 0.30), (0.02, 0.06, 0.32), '25', 'BAGEL')
    bicycle('red_cycle', (0.42, 0.012, 0.014), (0.45, 0.012, 0.014)); bicycle('coal_cycle', (0.02, 0.021, 0.024), (0.40, 0.03, 0.02)); bicycle('ochre_cycle', (0.62, 0.15, 0.012), (0.60, 0.14, 0.012))
    stand, sit = load('standing'), load('sitting')
    camo_front, camo = (printed((0.010, 0.010, 0.012), (0.060, 0.062, 0.068), (0.55, 0.55, 0.53), w) for w in ('BAGEL', None)); pale_front, pale = (printed((0.36, 0.37, 0.38), (0.46, 0.47, 0.48), (0.012, 0.055, 0.36), w) for w in ('BAGEL', None))
    for n, g in (('leap', stand), ('seat', sit)):
        rider(f'night_{n}', g, black, camo_front, camo, made((0.20, 0.010, 0.012), 'hide', 0.75), made((0.02, 0.02, 0.022), 'hide', 0.45), coal, made((0.012, 0.16, 0.16), 'hard', 0.25), made((0.4, 0.02, 0.015), 'hard', 0.4), mirror)
    rider('blue_leap', stand, cloth(0.05, 0.055, 0.07), pale_front, pale, made((0.5, 0.5, 0.5), 'hide', 0.6), made((0.45, 0.45, 0.44), 'hide', 0.45), white, made((0.02, 0.22, 0.10), 'hard', 0.25), made((0.02, 0.02, 0.022), 'hard', 0.4), smoke)
    smoothest = {**made((0.52, 0.51, 0.48)), 'color': glb.png(glb.srgb(np.full((64, 64, 3), (0.52, 0.51, 0.48), np.float32)))}
    bone, char = cloth(0.52, 0.51, 0.48), made((0.02, 0.02, 0.022), 'hide', 0.75)
    wearer('bone', skier, bone, bone, made((0.55, 0.55, 0.53), 'hide', 0.6), None)
    rider('sand_leap', stand, black, cloth(0.50, 0.44, 0.37), cloth(0.50, 0.44, 0.37), char, char, coal, coal, black, smoke)
    rider('child_seat', sit, black, cloth(0.52, 0.27, 0.02), black, char, char, made((0.72, 0.55, 0.36), 'hard', 0.3), made((0.45, 0.12, 0.02), 'hard', 0.3), black, smoke)
    rider('night_first', sit, black, camo_front, camo, made((0.20, 0.010, 0.012), 'hide', 0.75), char)
    glb.write(f'{OUT}/night_torso.glb', [part(sit['jacket'], black, keep=lambda r: np.abs(r[:, 0]) <= 0.235)] + helmeted(sit, coal, coal, black, smoke))
    rider('ochre_first', stand, cloth(0.40, 0.11, 0.015), smoothest, smoothest, made((0.020, 0.028, 0.075), 'hide', 0.7), char)
    rider('red_first', stand, black, smoothest, smoothest, char, char)
