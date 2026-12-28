"""dress.py GEAR_FOLDER OUT_FOLDER: the parts gear.py made as models, in the outfits below: NAME.glb. Whole people stand on
the origin and face -z; what the wearer sees of itself (NAME_legs, NAME_left, NAME_right) is seen from the origin, his eye."""
import sys
import cv2
import numpy as np
import glb
from sculpt import surface, text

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
    mr = np.zeros((1024, 1024, 3), np.uint8); mr[..., 1] = np.clip(rough + (0.02 if metal > 0.5 else 0.05) * SCUFF, 0.05, 1) * 255; mr[..., 2] = metal * 255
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
bright_steel = made((0.62, 0.62, 0.62), 'hard', 0.22, 1.0)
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
    scuff = cv2.resize(SCUFF, (n, n)); image = worn_paint(image * np.clip(1 + 0.07 * scuff, 0.6, 1.4)[..., None]); mr = np.zeros((1024, 1024, 3), np.uint8); mr[..., 1] = np.clip(0.28 + 0.06 * SCUFF, 0.1, 0.6) * 255
    return {'color': glb.png(glb.srgb(image)), 'rough': glb.png(mr)}


def board(base, dark, bright, number, words):
    """The number plate ahead of the bars, 0.28 m square."""
    n = 1024; k = n / 0.28; image = np.zeros((n, n, 3), np.float32) + np.float32((0.62, 0.62, 0.60)); cv2.fillPoly(image, [np.int32([[0, 0], [n, 0], [n, 0.24 * n], [0.5 * n, 0.33 * n], [0, 0.24 * n]])], base, cv2.LINE_AA); cv2.fillPoly(image, [np.int32([[0, n], [n, n], [n, 0.80 * n], [0.5 * n, 0.90 * n], [0, 0.80 * n]])], bright, cv2.LINE_AA)
    text(image, words, (n * 0.31, n * 0.19), 0.026 * k, (0.7, 0.7, 0.68), 0.2); text(image, number, (n * 0.25, n * 0.74), 0.095 * k, dark, 0.1); return {'color': glb.png(glb.srgb(worn_paint(image))), 'rough': glb.png(np.full((64, 64, 3), (0, 80, 0), np.uint8))}


def fronted(d, material):
    p = d['points']; return turned_(p), turned_(d['normals']), np.stack([0.5 + p[:, 0] / 0.28, 0.5 - (p[:, 2]) / 0.28], 1), d['triangles'], material


def worn_paint(image, seed=5):
    """`image` with scratches that show the plastic paler, and the lot's dust where it gathers."""
    n = len(image); r = np.random.default_rng(seed); marks = np.zeros((n, n), np.uint8)
    for _ in range(420): a = r.uniform(0, n, 2); b = a + r.normal(size=2) * n * [0.022, 0.009]; cv2.line(marks, tuple(int(q) for q in a), tuple(int(q) for q in b), int(r.uniform(40, 210)), 1 if r.uniform() < 0.8 else 2, cv2.LINE_AA)
    marks = marks[..., None] / 255.0; image = image * (1 - 0.4 * marks) + 0.4 * marks * 0.40; dust = np.clip(0.05 + 0.12 * cv2.resize(SCUFF, (n, n)), 0, 0.35)[..., None]; return image * (1 - dust) + dust * np.float32((0.24, 0.13, 0.065))


def sided(d, material):
    """A part with a livery on it."""
    p, n, _, t, _ = part(d, material); right = d['normals'][:, 0] < 0; y, z = d['points'][:, 1], d['points'][:, 2]
    return turned_(d['points']), turned_(d['normals']), np.stack([np.where(right, 1.2 - y, 1.2 + y) / 2.4, (np.where(right, 1.2, 0) + 1.2 - z) / 2.4], 1), d['triangles'], material


turned_ = lambda p: np.stack([-p[:, 0], p[:, 2], p[:, 1]], -1)


def motorbike(name, base, dark, bright, seat, frame, rim, number, words):
    m, f = load('moto'), load('moto_steer'); art = livery(base, dark, bright, number, words); plain, trim = made(base, 'hard', 0.3), made(dark, 'hard', 0.3); alloy = made((0.45, 0.45, 0.46), 'hard', 0.38, 1.0); cast = made((0.16, 0.16, 0.165), 'hard', 0.5, 1.0); grip = made((0.02, 0.02, 0.022), 'hide', 0.75); bar = made(bright, 'hard', 0.3, 0.6); burnt = made((0.30, 0.22, 0.17), 'hard', 0.3, 1.0); tube = made(frame, 'hard', 0.35, 0.3); gold = made((0.50, 0.30, 0.08), 'hard', 0.25, 1.0)
    glb.write(f'{OUT}/{name}.glb', [sided(m['wings'], art), sided(m['panels'], art), part(m['tail'], plain, 0.5), part(m['tank'], trim, 0.5), part(m['seat'], made(seat, 'hide', 0.7), 0.12), part(m['frame'], tube, 0.4), part(m['arm'], alloy, 0.4), part(m['pegs'], alloy, 0.2), part(m['cases'], cast, 0.3), part(m['covers'], cast, 0.3), part(m['barrel'], cast, 0.3),
        part(m['radiators'], alloy, 0.3), part(m['hoses'], rubber, 0.1), part(m['header'], burnt, 0.3), part(m['silencer'], alloy, 0.4), part(m['spring'], bar, 0.1), part(m['shock'], cast, 0.2), part(m['chain'], gold, 0.2)])
    glb.write(f'{OUT}/{name}_steer.glb', [part(f['tubes'], made((0.6, 0.6, 0.61), 'hard', 0.13, 1.0), 0.3), part(f['legs'], gold, 0.3), part(f['clamps'], dark_metal, 0.3), part(f['guards'], trim, 0.4), part(f['bar'], bar, 0.3), part(f['mounts'], cast, 0.2), part(f['levers'], bright_steel, 0.2), part(f['pots'], dark_metal, 0.2), part(f['pad'], made(BLACK, 'hide', 0.8), 0.08), part(f['grips'], grip, 0.05), part(f['cables'], rubber, 0.05), fronted(f['plate'], board(base, dark, bright, number, words)), part(f['fender'], plain, 0.5)])
    tyre = made((0.028, 0.026, 0.025), 'hide', 0.85)
    for end in ('front', 'rear'):
        w = load(f'moto_{end}'); glb.write(f'{OUT}/{name}_{end}.glb', [part(w['tyre'], tyre, 0.1), part(w['rim'], made(rim, 'hard', 0.3, 0.5), 0.3), part(w['spokes'], steel, 0.2), part(w['hub'], made(bright, 'hard', 0.3, 0.6), 0.2), part(w['disc'], steel, 0.2)])


def bicycle(name, frame, fork):
    m, f, w = load('cycle'), load('cycle_steer'), load('cycle_wheel'); paint, alloy, grip = made(frame, 'hard', 0.22), made((0.03, 0.03, 0.032), 'hard', 0.35, 0.8), made((0.02, 0.02, 0.022), 'hide', 0.75)
    glb.write(f'{OUT}/{name}.glb', [part(m['frame'], paint, 0.5), part(m['post'], alloy, 0.3), part(m['saddle'], made(BLACK, 'hide', 0.5), 0.1), part(m['drive'], steel, 0.2), part(m['pedals'], alloy, 0.2)])
    glb.write(f'{OUT}/{name}_steer.glb', [part(f['tubes'], made((0.055, 0.050, 0.046), 'hard', 0.12, 1.0), 0.3), part(f['legs'], made(fork, 'hard', 0.25), 0.4), part(f['bar'], alloy, 0.3), part(f['levers'], alloy, 0.2), part(f['pots'], dark_metal, 0.2), part(f['grips'], grip, 0.05), part(f['cables'], rubber, 0.05)])
    glb.write(f'{OUT}/{name}_wheel.glb', [part(w['tyre'], made((0.030, 0.028, 0.026), 'hide', 0.85), 0.1), part(w['rim'], alloy, 0.3), part(w['spokes'], steel, 0.2), part(w['hub'], alloy, 0.2), part(w['disc'], steel, 0.2)])


def road_bicycle(name, frame):
    m, f, w = load('road_bike'), load('road_bike_steer'), load('road_bike_wheel'); paint, black, tape, metal = made(frame, 'hard', 0.16), made((0.02, 0.02, 0.022), 'hard', 0.32), made((0.022, 0.022, 0.024), 'hide', 0.8), made((0.45, 0.45, 0.46), 'hard', 0.28, 1.0)
    glb.write(f'{OUT}/{name}.glb', [part(m['frame'], paint, 0.5), part(m['post'], black, 0.3), part(m['saddle'], made((0.03, 0.03, 0.03), 'hide', 0.55), 0.1), part(m['drive'], metal, 0.2), part(m['pedals'], black, 0.2)])
    glb.write(f'{OUT}/{name}_steer.glb', [part(f['legs'], paint, 0.4), part(f['stem'], black, 0.3), part(f['bar'], tape, 0.05), part(f['hoods'], rubber, 0.05), part(f['levers'], metal, 0.2), part(f['cables'], rubber, 0.05)])
    glb.write(f'{OUT}/{name}_wheel.glb', [part(w['tyre'], made((0.022, 0.022, 0.023), 'hide', 0.75), 0.1), part(w['rim'], black, 0.3), part(w['spokes'], metal, 0.2), part(w['hub'], black, 0.2), part(w['disc'], metal, 0.2)])


if __name__ == '__main__':
    if sys.argv[3:]: every = glb.write; glb.write = lambda path, parts: every(path, parts) if any(n in path.rsplit('/', 1)[1] for n in sys.argv[3:]) else None
    road_bicycle('road_bike', (0.45, 0.010, 0.012))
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
    m = load('tow_tube'); wet = made((0.30, 0.004, 0.012), rough=0.42)
    glb.write(f'{OUT}/tow_tube.glb', [part(m['cover'], wet), part(m['trim'], made((0.016, 0.016, 0.018), rough=0.55)), part(m['floor'], made((0.05, 0.046, 0.04), rough=0.8))])
    m = load('tow_bar'); glb.write(f'{OUT}/tow_bar.glb', [part(m['bar'], made((0.012, 0.012, 0.013), 'hide', 0.45), 0.1), part(m['tape'], made((0.42, 0.40, 0.38), rough=0.7), 0.05), part(m['ends'], rubber), part(m['cords'], made((0.05, 0.055, 0.075), rough=0.7), 0.02)])
    m = load('sledge'); lacquer = made(BLACK, 'hard', 0.18); lamp = made((0.6, 0.6, 0.62), 'hard', 0.1, 0.6)
    glb.write(f'{OUT}/sledge.glb', [part(m['hood'], lacquer, 0.5), part(m['panel'], made((0.52, 0.10, 0.008), 'hard', 0.22), 0.5), part(m['vents'], rubber), part(m['screen'], glass, 0.5), part(m['lamps'], lamp), part(m['bar'], dark_metal), part(m['grips'], rubber), part(m['skis'], made((0.02, 0.10, 0.09), 'hard', 0.35), 0.3), part(m['arms'], steel, 0.3), part(m['seat'], hide)])
    climber = load('climber'); red, ochre = made((0.36, 0.018, 0.016)), made((0.42, 0.13, 0.012))
    glb.write(f'{OUT}/climber.glb', person(climber, black, red, hide, made((0.55, 0.06, 0.015), 'hard', 0.35)) + sack(climber, made((0.30, 0.016, 0.014)), made((0.42, 0.42, 0.43))))
    glb.write(f'{OUT}/climber_ochre.glb', person(climber, ochre, ochre, hide, made((0.7, 0.7, 0.66), 'hard', 0.35)) + sack(climber, made((0.32, 0.02, 0.03)), made((0.03, 0.03, 0.035))))
    motorbike('night_moto', (0.020, 0.022, 0.028), (0.045, 0.05, 0.06), (0.012, 0.32, 0.30), BLACK, (0.02, 0.02, 0.022), (0.02, 0.02, 0.02), '61', 'BAGEL')
    motorbike('blue_moto', (0.012, 0.055, 0.36), (0.010, 0.012, 0.03), (0.55, 0.55, 0.52), BLACK, (0.012, 0.05, 0.30), (0.02, 0.06, 0.32), '25', 'BAGEL')
    bicycle('red_cycle', (0.42, 0.012, 0.014), (0.45, 0.012, 0.014)); bicycle('coal_cycle', (0.02, 0.021, 0.024), (0.40, 0.03, 0.02)); bicycle('ochre_cycle', (0.62, 0.15, 0.012), (0.60, 0.14, 0.012))
    bone = made((0.52, 0.51, 0.48))
    wearer('bone', skier, bone, bone, made((0.55, 0.55, 0.53), 'hide', 0.6), None)
