"""blender -b --factory-startup -P rider.py -- BODY_FOLDER OUT_FOLDER [name...]: those who ride, as parts for wear.py: clothes that
a cloth simulation has thrown into folds, hands closed round the grips of the bike they are on, and the places of heads and feet.
Metres in the bike's own frame, as gear.py has it: x to the rider's left, facing -y, z up, the ground between the wheels at 0."""
import os
import sys
import bmesh
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gear as G
from body import MAN, Body, rotation

unit = lambda v: np.asarray(v, float) / np.linalg.norm(v)
# Or, for the job `child` by itself, a boy of five or so.
CHILD = G.ONLY == ['child'] or G.ONLY == ['bare', 'child']
B = G.B = Body(G.FOLDER, {f'{q}-male-child': 0.334 for q in ('caucasian', 'asian', 'african')} if CHILD else MAN)
Z = B.points[:, 2]; TALL = Z[:13380].max() / 1.666  # the heights below are for the woman-man the mesh is without targets


def axis_turn(r):
    """The matrix `r` as (axis, degrees)."""
    a = np.array([r[2, 1] - r[1, 2], r[0, 2] - r[2, 0], r[1, 0] - r[0, 1]]); return (a, np.degrees(np.arctan2(np.linalg.norm(a), np.trace(r) - 1))) if np.linalg.norm(a) > 1e-9 else (np.array([1.0, 0, 0]), 0.0)


def closed(side, radius):
    """Hand `side` closed round a bar of `radius`, each joint bent until its bone touches: the turns of its fingers, and at rest the
    middle of the bar with the ways it runs (to the little finger), the hand points and the palm faces."""
    head, tail = (lambda k: B.bones[f'{k}.{side}'][0]), (lambda k: B.bones[f'{k}.{side}'][1])
    knuckle = [head(f'finger{f}-1') for f in (2, 3, 4, 5)]; a = unit(knuckle[3] - knuckle[0]); mid = np.mean(knuckle, 0); f = mid - head('wrist'); f = unit(f - a * (f @ a)); n = np.cross(a, f)
    if n @ (tail('finger3-3') - head('finger3-3') - tail('finger3-1') + head('finger3-1')) < 0: n = -n
    at = mid + 0.004 * f + (radius + 0.0145) * n; bend = 1 if np.cross(a, f) @ n > 0 else -1; pose = {}
    flat = lambda p: np.stack([(p - at) @ f, (p - at) @ n], -1)
    def near(p, q):
        p, q = flat(p), flat(q); t = np.clip(-(p @ (q - p)) / ((q - p) @ (q - p)), 0, 1); return np.linalg.norm(p + t * (q - p))
    for finger in (2, 3, 4, 5):
        p = head(f'finger{finger}-1'); total = 0.0
        for j, thick in ((1, 0.0105), (2, 0.0095), (3, 0.0085)):
            d = tail(f'finger{finger}-{j}') - head(f'finger{finger}-{j}')
            if j == 1: level = unit(d - a * (d @ a)); fan = axis_turn(turned_to(unit(d), level))
            d = rotation(*fan) @ d; turn = 0.0
            while turn < 105 and near(p + 1e-6 * f, p + rotation(a, bend * (total + turn)) @ d) > radius + thick: turn += 1.0
            total += turn; p = p + rotation(a, bend * total) @ d; pose[f'finger{finger}-{j}.{side}'] = ([fan] if j == 1 else []) + [(a, bend * turn)]
    # The thumb goes the other way about it, beside the first finger, as little bent as will do.
    bones = [(head(f'finger1-{j}'), tail(f'finger1-{j}')) for j in (1, 2, 3)]; index = (knuckle[0] - at) @ a; rng = np.random.default_rng(1); best = (1e9, None)
    goal = [at + (radius + 0.014) * unit(-0.75 * f + 0.66 * n) + a * (index + 0.004), at + (radius + 0.010) * unit(0.45 * f + 0.9 * n) + a * (index + 0.006)]
    def thumb(q):
        r = np.eye(3); p = bones[0][0]; out = []
        for k, (h, t) in enumerate(bones): r = r @ rotation(a, q[2 * k]) @ rotation(f, q[2 * k + 1]); p = p + r @ (t - h); out.append(p)
        return out
    def cost(q): p = thumb(q); return 1e4 * (np.sum((p[1] - goal[0]) ** 2) + 2 * np.sum((p[2] - goal[1]) ** 2)) + 2e-4 * q @ q + 1e-3 * (q[3] ** 2 + q[5] ** 2)
    q = np.zeros(6); best = cost(q); step = 25.0
    for k in range(9000):
        new = q + rng.normal(size=6) * step * rng.uniform(); c = cost(new)
        if c < best: q, best = new, c
        if k % 900 == 899: step *= 0.6
    for k in range(3): pose[f'finger1-{k + 1}.{side}'] = [(f, q[2 * k + 1]), (a, q[2 * k])]
    return pose, at, a, f, n


def turned_to(a, b):
    v = np.cross(a, b); c = float(a @ b); k = np.array([[0, -v[2], v[1]], [v[2], 0, -v[0]], [-v[1], v[0], 0]]); return np.eye(3) + k + k @ k / (1 + c)


def reach(pose, limb, side, target, hint):
    """`pose` with the arm or leg of `side` bent so that its end lies at `target`, its middle joint out towards `hint`."""
    a, b, end = dict(arm=('upperarm01', 'lowerarm01', 'wrist'), leg=('upperleg01', 'lowerleg01', 'foot'))[limb]; joint = lambda k: B.joint(f'{k}.{side}', pose)
    root, mid, tip = joint(a), joint(b), joint(end); l1, l2 = np.linalg.norm(mid - root), np.linalg.norm(tip - mid); way = np.array(target, float) - root; d = min(np.linalg.norm(way), 0.995 * (l1 + l2)); way /= np.linalg.norm(way)
    along = (l1 ** 2 - l2 ** 2 + d ** 2) / (2 * d); out = np.array(hint, float); out -= way * (out @ way); out /= np.linalg.norm(out); knee = root + way * along + out * np.sqrt(max(l1 ** 2 - along ** 2, 0))
    return {**pose, f'{a}.{side}': tuple(knee - root), f'{b}.{side}': tuple(root + way * d - knee)}


def holding(pose, side, grip, along, radius, elbow, lift, ahead=None):
    """`pose` with hand `side` closed round the bar of `radius` whose middle there is `grip`, running `along` outwards; the back of the hand
    points `lift` degrees above the way the forearm comes, or `ahead`."""
    fingers, at, a, f, n = closed(side, radius); pose = {**pose, **fingers}; along = unit(along); wrist = B.bones[f'wrist.{side}'][0]; low, high = f'lowerarm02.{side}', f'lowerarm01.{side}'; target = np.array(grip, float) + [0, 0.09, 0.03]
    for _ in range(6):
        pose = {k: v for k, v in pose.items() if k not in (low, f'wrist.{side}')}; pose = reach(pose, 'arm', side, target, elbow)
        arm = unit(B.joint(f'wrist.{side}', pose) - B.joint(high, pose)); arm = arm if ahead is None else ahead; way = unit(arm - along * (arm @ along)); down = np.cross(along, way); down = down if down[2] < 0 else -down
        way = way * np.cos(np.radians(lift)) - down * np.sin(np.radians(lift)); down = np.cross(along, way); down = down if down[2] < 0 else -down
        hand = np.stack([along, way, down], 1) @ np.stack([a, f, n]); target = np.array(grip) - hand @ (at - wrist)
    # Half of the turn about the forearm is the forearm's own.
    before = B.frames(pose)[low][:, :3]; r = before.T @ hand; own = unit(B.bones[low][1] - B.bones[low][0]); axis, angle = axis_turn(r); twist = 2 * np.degrees(np.arctan2(np.sin(np.radians(angle / 2)) * (unit(axis) @ own), np.cos(np.radians(angle / 2))))
    pose[low] = [(own, 0.5 * twist)]; before = B.frames(pose)[low][:, :3]; pose[f'wrist.{side}'] = [axis_turn(before.T @ hand)]
    return pose


def astride(back, head, hip, bars, radius, pegs, toes, elbow=(0.9, 0.35, 0.35), knee=(0.42, -1, 0.3), lift=18):
    """One who rides: his back bent by the three angles `back` and his face turned up by `head`, his hips at `hip`; `bars` are the middle of
    the left grip and the way it runs, `pegs` what his feet are on. As a pose, and how far it is to be moved to lie in the bike's frame."""
    pose = {'root': [((1, 0, 0), back[0])], 'spine04': [((1, 0, 0), back[1])], 'spine02': [((1, 0, 0), back[2])], 'neck02': [((1, 0, 0), -head * 0.5)], 'head': [((1, 0, 0), -head * 0.5)]}
    off = np.array(hip) - (B.joint('upperleg01.L', pose) + B.joint('upperleg01.R', pose)) / 2
    for side, s in (('L', 1), ('R', -1)):
        flip = np.array([s, 1, 1]); pose = holding(pose, side, np.array(bars[0]) * flip - off, np.array(bars[1]) * flip, radius, np.array(elbow) * flip, lift)
        foot = B.bones[f'foot.{side}'][0]; sole = foot[2]  # the ankle's height over the sole
        pose = reach(pose, 'leg', side, np.array(pegs[0] if s > 0 else pegs[1]) - off + [0, 0.10, sole + 0.012], np.array(knee) * flip); pose[f'foot.{side}'] = (0.08 * s, -np.cos(toes), -np.sin(toes) - 0.55)
    return pose, off


def upright(left, right, turn=0.0):
    """One who stands about on the ground, his weight on one leg; each arm the ways its upper and lower halves go, for a left one."""
    pose = {'spine03': [((0, 0, 1), turn), ((0, 1, 0), 3)], 'head': [((0, 0, 1), turn), ((1, 0, 0), 4)], 'upperleg01.L': (-0.03, -0.03, -0.99), 'lowerleg01.L': (0.02, 0.05, -0.99), 'upperleg01.R': (0.09, 0.02, -0.99), 'lowerleg01.R': (-0.02, 0.06, -0.99)}
    for side, (upper, lower) in (('L', left), ('R', right)):
        flip = np.array([1 if side == 'L' else -1, 1, 1]); pose |= closed(side, 0.021)[0]; pose |= {f'upperarm01.{side}': tuple(np.array(upper) * flip), f'lowerarm01.{side}': tuple(np.array(lower) * flip)}
    low = min(B.joint(f'foot.{s}', pose)[2] - B.bones[f'foot.{s}'][0][2] for s in 'LR'); return pose, np.array([0, 0, -low])


def covering(points, faces, out, levels):
    """The skin of `faces` smoothed `levels` times and moved out by `out`: its points, normals and triangles."""
    G.clear(); o = G.mesh('c', np.asarray(points), faces); s = o.modifiers.new('s', 'SUBSURF'); s.levels = levels
    p, n, t = G.evaluated(o); return p + n * out, n, t


def hand_parts(pose, side, radius):
    """His glove: skin moved out, with for each point where it lies on the hand at rest: along, across to the little finger, and out of
    the back of the hand, from the middle knuckle; and the nearest finger (0 the thumb, 5 none), how far along it and round it that is."""
    used, faces = G.cut('body', lambda i: G.BONE[i].endswith('.' + side) and (G.BONE[i].startswith(('wrist', 'finger', 'metacarpal')) or G.BONE[i].startswith('lowerarm02')))
    _, at, a, f, n = closed(side, radius); r, rn, t = covering(B.points[used], faces, 0.0, 3); p, pn, t = covering(B.posed(pose)[used], faces, 0.0, 3)
    mid = B.bones[f'finger3-1.{side}'][0]; place = np.stack([(r - mid) @ f, (r - mid) @ a, -(r - mid) @ n], 1); best = np.full(len(r), 1e9); joint = np.zeros((len(r), 3), np.float32); joint[:, 0] = 5
    for finger in range(1, 6):
        q = np.array([B.bones[f'finger{finger}-{j}.{side}'][0] for j in (1, 2, 3)] + [B.bones[f'finger{finger}-3.{side}'][1]]); s0 = 0.0
        for k in range(3):
            d = q[k + 1] - q[k]; long = np.linalg.norm(d); d = d / long; s = (r - q[k]) @ d; off = r - q[k] - np.clip(s, 0, long)[:, None] * d; far = np.linalg.norm(off, axis=1)
            mine = (far < best) & (far < 0.017) & ((s > -0.004) | (k > 0)); best[mine] = far[mine]; joint[mine, 0] = finger - 1; joint[mine, 1] = k + np.clip(s[mine] / long, 0, 1); joint[mine, 2] = np.arctan2(off[mine] @ np.cross(d, n), -(off[mine] @ n))
    return dict(points=p, normals=pn, triangles=t, rest=r, place=place, joint=joint)


def smooth(a, b, x): x = np.clip((x - a) / (b - a), 0, 1); return x * x * (3 - 2 * x)


def dressed(name, pose, off, radius, boots, short, tight=False, puff=None):
    """The parts of one who rides, for wear.py: his trousers in `boots` or down to his shoes, his sleeves `short` or in his gloves; or,
    `tight`, in short sleeves and shorts that lie against him; or in a winged suit with `puff` of air in it."""
    end = 0.33 if boots else 0.52 if tight else 0.10; short = short or tight
    limb = G.limbs; z = Z / TALL; elbow = B.bones['lowerarm01.L'][0][0]; wrist = B.bones['wrist.L'][0][0]
    arms = ('upperarm', 'lowerarm', 'wrist', 'finger', 'metacarpal'); legs = lambda i: (limb(i).startswith(G.LEGS) and z[i] < 1.07 or z[i] < 1.045 and abs(B.points[i, 0]) < 0.24 and not limb(i).startswith(arms)) and end - 0.06 * tight < z[i]; sleeve = elbow - (0.06 if tight else 0.035)
    trunk = lambda i: not limb(i).startswith(('upperleg', 'lowerleg', 'foot', 'toe', 'head', 'neck03', 'neck02')) and 0.80 < z[i] < 1.47 and (not short or abs(B.points[i, 0]) < elbow + 0.03)
    arm = lambda i: smooth(0.19, 0.25, abs(B.points[i, 0])); cuff = lambda i: smooth(wrist - 0.075, wrist - 0.01, abs(B.points[i, 0]))
    ease_leg = lambda i: 0.008 + 0.022 * smooth(0.97, 0.80, z[i]) - 0.012 * smooth(end + 0.15, end + 0.03, z[i]) + 0.006 * smooth(0.93, 0.97, z[i])
    ease_top = lambda i: (0.007 + 0.017 * smooth(0.95, 1.1, z[i])) * (1 - arm(i)) + arm(i) * (0.025 - 0.019 * cuff(i))
    if tight: ease_leg, ease_top = (lambda i: 0.0045), (lambda i: 0.0055 + 0.004 * smooth(0.95, 1.05, z[i]) * smooth(1.25, 1.10, z[i]))
    if puff is None: trousers = G.garment('trousers', legs, pose, ease_leg, lambda p: max(smooth(0.985, 1.015, p[2] / TALL), 0.8 * smooth(end + 0.05, end + 0.02, p[2] / TALL), 0.35 if tight else 0), 1.6, 0.0 if tight else 0.15, 1, bend=3, mass=0.35, trims=[((0, 0, end * TALL), (0, 0, -1))] if tight else ())
    if puff is None: top = G.garment('top', trunk, pose, ease_top, lambda p: max(smooth(0.95, 0.92, p[2] / TALL), smooth(1.41, 1.44, p[2] / TALL) * (abs(p[0]) < 0.13), 0.35 if tight else 0 if short else 0.9 * smooth(wrist - 0.03, wrist - 0.012, abs(p[0]))), 1.3, 0.0 if tight else 0.12, 1, bend=0.4, trims=[((B.bones['lowerarm01.L'][0] - along * (elbow - sleeve) * 1.4) * [s, 1, 1], along * [s, 1, 1]) for s in (1, -1) for along in [unit(B.bones['lowerarm01.L'][0] - B.bones['upperarm01.L'][0])]] if short else ())
    parts = dict(trousers=trousers, top=top) if puff is None else dict(suit=suit(pose, puff))
    posed = B.posed(pose)
    for side in 'LR': parts[f'glove_{side}'] = hand_parts(pose, side, radius)
    used, faces = G.cut('body', lambda i: G.BONE[i] == '' or (z[i] > 1.36 and abs(B.points[i, 0]) < 0.12) or limb(i) in ('head', 'neck03', 'neck02', 'neck01') or limb(i).startswith(('jaw', 'oris', 'levator', 'risorius', 'temporalis', 'orbicularis', 'oculi', 'special', 'eye', 'tongue')))
    p, n, t = covering(posed[used], faces, 0.0, 1); parts['head'] = dict(points=p, normals=n, triangles=t, rest=covering(B.points[used], faces, 0.0, 1)[0])
    if short:
        used, faces = G.cut('body', lambda i: limb(i).startswith(('upperarm', 'lowerarm'))); p, n, t = covering(posed[used], faces, 0.0, 2); parts['arms'] = dict(points=p, normals=n, triangles=t, rest=covering(B.points[used], faces, 0.0, 2)[0])
    if tight:
        used, faces = G.cut('body', lambda i: limb(i).startswith(G.LEGS)); p, n, t = covering(posed[used], faces, 0.0, 2); parts['legs'] = dict(points=p, normals=n, triangles=t, rest=covering(B.points[used], faces, 0.0, 2)[0])
    # Frames for what is worn on them: the middle of the head between the ears with the ways left, ahead and up; the soles' middles.
    f = B.frames(pose); turn = f['head'][:, :3]; bones = {}
    bones['head'] = np.concatenate([[f['head'][:, :3] @ EYES + f['head'][:, 3] + off], turn.T])
    for side in 'LR':
        m = f[f'foot.{side}']; toes = B.points[[i for i in range(13380) if G.BONE[i].endswith('.' + side) and G.BONE[i].startswith(('foot', 'toe'))]]; mid = np.array([(toes[:, 0].min() + toes[:, 0].max()) / 2, (toes[:, 1].min() + toes[:, 1].max()) / 2, 0.0])
        way = unit([(B.bones[f'toe2-1.{side}'][1] - B.bones[f'foot.{side}'][0])[0], (B.bones[f'toe2-1.{side}'][1] - B.bones[f'foot.{side}'][0])[1], 0]); m3 = np.stack([np.cross(-way, [0, 0, 1]), -way, [0, 0, 1.0]]); bones[f'foot_{side}'] = np.concatenate([[m[:, :3] @ mid + m[:, 3] + off], m3 @ m[:, :3].T])
        shin = f[f'lowerleg02.{side}']; bones[f'shin_{side}'] = np.concatenate([[B.joint(f'foot.{side}', pose) + off], shin[:, :3].T])
    for part in parts.values(): part['points'] = part['points'] + off
    for side in 'LR': bones[f'line_{side}'] = np.stack([B.joint(f'{k}.{side}', pose) + off for k in ('upperarm01', 'lowerarm01', 'wrist', 'upperleg01', 'lowerleg01', 'foot')])
    # The limbs' own lines at rest, that patterns are laid out by.
    bones['rest'] = np.stack([B.bones[f'{k}.L'][0] for k in ('upperarm01', 'lowerarm01', 'wrist', 'upperleg01', 'lowerleg01', 'foot')] + [EYES])
    G.save(name, **parts, **{f'bone_{k}': dict(points=v) for k, v in bones.items()})


def follow(o, pose):
    """Has what is cut about the body at rest, `o`, go with the limbs into `pose`."""
    p = np.array([v.co[:] for v in o.data.vertices]); own = [i for i in range(13380) if not G.limbs(i).startswith(('head', 'finger', 'metacarpal', 'toe'))]; limb = np.array([G.limbs(i).startswith(('upperarm', 'lowerarm', 'wrist')) + 2 * G.limbs(i).startswith(G.LEGS) for i in own]) * np.sign(B.points[own, 0] + 1e-9)
    # Each point goes with the nearest of every limb and the trunk, the nearer the more.
    kinds = [np.array(own)[limb == k] for k in np.unique(limb)]; who, share = [], []
    for k in kinds:
        far = np.concatenate([np.linalg.norm(q[:, None] - B.points[k], axis=2) for q in np.array_split(p, 40)]); who.append(k[far.argmin(1)]); share.append(1 / (far.min(1) + 0.004) ** 4)
    share = np.array(share) / sum(share); o.shape_key_add(name='rest')
    for k in range(1, G.KEYS + 1): m = B.moves(pose, k / G.KEYS); m = sum(s[:, None, None] * m[w] for s, w in zip(share, who)); G.keyed(o, k, np.einsum('nij,nj->ni', m[:, :, :3], p) + m[:, :, 3])
    G.straight()


def suit(pose, puff):
    """suit.py's suit on one in `pose`, blown up by `puff`: held at neck, wrists and ankles, and for the rest thrown about by the limbs in it."""
    cut = np.load(f'{G.OUT}/suit_cut.npz'); G.clear(); G.collider(pose); o = G.mesh('suit', cut['points'], cut['triangles']); wrist, way = cut['cuff']; way = unit(way); neck, hem = float(cut['neck']), float(cut['hem'])
    b = bmesh.new(); b.from_mesh(o.data); bmesh.ops.join_triangles(b, faces=b.faces[:], angle_face_threshold=0.7, angle_shape_threshold=0.7)
    # The planes across the wrists would go through the legs as well.
    for at, out, mine in [((0, 0, neck), (0, 0, 1), lambda x: True), ((0, 0, hem), (0, 0, -1), lambda x: True)] + [(wrist * [s, 1, 1], way * [s, 1, 1], lambda x, s=s: x * s > wrist[0] - 0.12) for s in (1, -1)]:
        some = {v for v in b.verts if mine(v.co.x)}; bmesh.ops.bisect_plane(b, geom=[*some] + [q for g in (b.edges, b.faces) for q in g if some.issuperset(q.verts)], plane_co=at, plane_no=out, dist=0.003, clear_outer=True)
    b.to_mesh(o.data); b.free()
    for q in o.data.polygons: q.use_smooth = True
    follow(o, pose)
    cuff = lambda q: (np.abs(q[0]) * way[0] + q[2] * way[2]) - (wrist[0] * way[0] + wrist[2] * way[2])
    return G.draped(o, lambda q: max(smooth(neck - 0.05, neck - 0.02, q[2]), smooth(hem + 0.05, hem + 0.015, q[2]), smooth(-0.05, -0.015, cuff(q))), 1.5, puff, 2, 0.25, 0.18)


EYES = np.mean([B.points[[i for q in B.groups[f'helper-{s}-eye'] for i in q]].mean(0) for s in 'lr'], 0)
print('height', Z[:13380].max().round(3))
# The middle of each bike's left grip and the way it runs outwards, its pegs, and how thick its grips are, as gear.py makes them.
MOTO, CYCLE = dict(bars=G.grip_at('moto'), radius=0.0185, pegs=((0.21, 0.09, 0.382), (-0.21, 0.09, 0.382))), dict(bars=G.grip_at('cycle'), radius=0.0165, pegs=((0.135, 0.23, 0.369), (-0.135, -0.11, 0.329)))
ROAD = dict(bars=(np.array([0.155, -0.452, 0.941]), np.array([1, 0.06, 0.0])), radius=0.0172, elbow=(0.45, 0.55, -0.72))
POSES = dict(
    road_ride=(((30, 14, 12), 42, (0, 0.17, 1.035)), ROAD | dict(pegs=((0.115, 0.17, 0.283), (-0.115, -0.17, 0.273)))),
    # Stood over the frame, his weight on the foot that is down, the other on its pedal.
    road_stand=(((9, 6, 4), 8, (0.05, 0.04, 0.90)), ROAD | dict(pegs=((0.27, -0.06, 0.0), (-0.115, -0.17, 0.273)), knee=(0.12, -1, 0.3))),
    moto_up=(((26, 16, 14), 40, (0, 0.24, 1.11)), MOTO),
    moto_sat=(((8, 9, 9), 16, (0, 0.10, 1.035)), MOTO | dict(elbow=(0.8, 0.6, -0.1))),
    # Sat or stood further back, arms long: for shots from his own head, which wear.py leaves out.
    moto_back=(((9, 9, 9), 14, (0, 0.41, 1.035)), MOTO),
    cycle_back=(((22, 12, 10), 30, (0, 0.57, 1.00)), CYCLE),
    cycle_up=(((30, 15, 13), 42, (0, 0.26, 1.01)), CYCLE),
    cycle_tee=(((20, 10, 8), 26, (0, 0.32, 1.02)), CYCLE),
    # Sat in a sled that is towed, his feet up in its nose, both hands on the bar at the end of the rope; the snow under his seat at 0.
    sled_sat=(((-14, 13, 13), 14, (0, 0.05, 0.17)), dict(bars=((0.130, -0.79, 0.64), (1, 0, 0)), radius=0.014, pegs=((0.055, -0.95, 0.36), (-0.055, -0.95, 0.36)), toes=-1.15, elbow=(0.7, 0.5, -0.5), knee=(0.30, -0.2, 1))),
    # He sits on the frame before the man and holds on to the bars' middle.
    child=(((10, 8, 6), 14, (0, -0.05, 0.77)), dict(bars=((0.125, -0.40, 1.034), (1, 0.05, 0.02)), radius=0.0150, pegs=((0.10, -0.22, 0.50), (-0.10, -0.22, 0.50)), knee=(0.7, -1, 0.3))))
DOWN, HIP, HELD = ((0.20, 0.05, -0.97), (0.05, -0.28, -0.95)), ((0.62, 0.30, -0.72), (-0.68, -0.42, -0.50)), ((0.42, -0.62, 0.66), (-0.05, -0.30, 0.95))
def free(upper, lower, leg, toes, head):
    """One whose limbs go the ways given, for his left ones, his face turned up by `head`."""
    pose = {'neck02': [((1, 0, 0), -head * 0.5)], 'head': [((1, 0, 0), -head * 0.5)]}
    for side in 'LR':
        flip = np.array([1 if side == 'L' else -1, 1, 1]); pose |= closed(side, 0.019)[0]; pose |= {f'upperarm01.{side}': tuple(np.array(upper) * flip), f'lowerarm01.{side}': tuple(np.array(lower) * flip), f'upperleg01.{side}': tuple(np.array(leg) * flip), f'lowerleg01.{side}': tuple(np.array(leg) * flip), f'foot.{side}': tuple(np.array(toes) * flip)}
    return pose, np.zeros(3)


FREE = dict(suit_fly=((0.80, 0.06, -0.60), (0.84, -0.04, -0.54), (0.27, 0.02, -0.96), (0.10, -0.45, -0.9), 58), suit_stand=((0.36, 0.16, -0.90), (-0.05, -0.42, -0.90), (-0.045, -0.02, -0.99), (0.20, -1, -0.45), -22), hung=((0.42, -0.52, -0.74), (-0.72, -0.52, 0.34), (-0.03, 0.0, -1.0), (0.1, -1, -0.5), 10))
STANDING = dict(stand_down=(DOWN, DOWN, 8.0), stand_hip=(HIP, DOWN, -14.0), stand_up=(DOWN, HELD, 4.0), stand_both=(HELD, HELD, 0.0))
if __name__ == '__main__':
    bare = 'bare' in G.ONLY  # no clothes: a look at the poses
    for job in [n for n in G.ONLY if n != 'bare'] or [n for n in POSES if n != 'child'] + list(STANDING) + list(FREE):
        body, bike = POSES[job] if job in POSES else (None, dict(radius=0.021)); pose, off = astride(*body, **dict(toes=0.05) | bike) if body else free(*FREE[job]) if job in FREE else upright(*STANDING[job]); print(job, 'eyes', (B.frames(pose)['head'][:, :3] @ EYES + B.frames(pose)['head'][:, 3] + off).round(3), flush=True)
        # Arms crossed, he holds on to the straps of his harness.
        if job == 'hung':
            for side, s in (('L', 1), ('R', -1)): pose = holding(pose, side, (-0.075 * s, -0.215 - 0.035 * (s < 0), 1.355 - 0.03 * s), (0, -0.1, -1), 0.012, (0.8 * s, -0.1, -0.6), 0)
        if bare: used, faces = G.cut('body', lambda i: True); p, n, t = covering(B.posed(pose)[used], faces, 0, 0); G.save(f'bare_{job}', body=dict(points=p + off, normals=n, triangles=t, rest=p))
        else: dressed(job, pose, off, bike['radius'], job.startswith('moto'), job == 'cycle_tee', job.startswith('road'), dict(suit_fly=6.0, suit_stand=0.0).get(job))
