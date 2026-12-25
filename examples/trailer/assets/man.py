"""blender -b --factory-startup -P man.py -- BODY_FOLDER OUT_FOLDER DECALS job...: the man on the bike of close.py, half a metre before the lens: `skin`, `clothes`
(thrown into folds as he sits down), `hair`; `clothes` first, as the others lie against them. For glb.py. Frames as in gear.py."""
import functools
import os
import sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bmesh
import bpy
import close as C
import gear as G
import rider as R
from baked import add, bake, stuff
import baked as K
from body import MAN, Body, rotation
from gear import blade, box, loft, pipe, smooth, turned
from mathutils import Vector
from mathutils.bvhtree import BVHTree

A, unit, ART, BODY = np.array, K.unit, C.ART, G.FOLDER
# No one's face: the project's mean of three with a longer, squarer head, a smile, his eyes narrowed by the sun.
FACE = {f'targets/{k}': v for k, v in {'head-age-incr': 0.45, 'head-rectangular': 0.5, 'nose-scale-vert-incr': 0.35, 'nose-hump-incr': 0.4, 'nose-width2-decr': 0.5, 'chin-width-incr': 0.4, 'chin-prominent-incr': 0.4, 'l-cheek-bones-incr': 0.4, 'r-cheek-bones-incr': 0.4, 'l-cheek-volume-decr': 0.3, 'r-cheek-volume-decr': 0.3, 'neck-scale-horiz-incr': 0.4, 'neck-scale-depth-incr': 0.4, 'mouth-corner-puller': 0.55, 'eye-left-slit': 0.4, 'eye-right-slit': 0.4}.items()}
SMOOTH = {**MAN, 'caucasian-male-young': 0.60, 'asian-male-young': 0.15, 'african-male-young': 0.25}
B = G.B = R.B = Body(BODY, {**SMOOTH, **FACE}); Z = B.points[:, 2]
EYES = R.EYES = np.mean([B.points[[i for q in B.groups[f'helper-{s}-eye'] for i in q]].mean(0) for s in 'lr'], 0)
rest = lambda k, tail=False: B.bones[k][1 if tail else 0]

# The bars are turned to his right by this much, and the lens stands here (in the bike's frame).
STEER, LENS, TOP = np.radians(-37.3), A([-0.741, -0.682, 1.096]), A([0, -0.353, 1.006])
AXIS = A([0, np.sin(np.radians(27)), np.cos(np.radians(27))])
TURN = rotation(AXIS, np.degrees(STEER)); steered = lambda p: TURN @ np.asarray(p, float) + TOP


def seated():
    """His pose, and how far it is to be moved: hips on the saddle, eyes where the reel's are, face to the lens, a hand on each grip and fingers over the levers."""
    rng = np.random.default_rng(3); hip, eyes = A([0.0, 0.25, 1.005]), A([-0.200, -0.030, 1.460]); X, Y, Z_ = np.eye(3)
    def spine(q): return {'root': [(X, q[0])], 'spine04': [(X, q[1]), (Z_, q[3] * 0.4)], 'spine02': [(X, q[2]), (Y, q[4]), (Z_, q[3] * 0.6)], 'neck02': [(X, q[5])]}
    def off(pose, back=0.0): return hip + [0, back, 0] - (B.joint('upperleg01.L', pose) + B.joint('upperleg01.R', pose)) / 2
    def cost(q):
        pose = spine(q); f = B.frames(pose)['head']; e = f[:, :3] @ EYES + f[:, 3] + off(pose, q[6] / 200); return 2e4 * np.sum((e - eyes) ** 2) + 0.006 * np.sum((q - goal) ** 2 * [1, 1, 1, 1.0, 0.7, 2, 1.0])
    aim, eyes = eyes, eyes.copy()
    for _ in range(4):
        goal = A([18.0, 14, 14, -24, -14, 4, 0]); q, best, step = goal.copy(), 1e9, 14.0
        for k in range(1400):
            new = q + rng.normal(size=7) * step * rng.uniform(); c = cost(new)
            if c < best: q, best = new, c
            if k % 200 == 199: step *= 0.62
        pose = spine(q); d = off(pose, q[6] / 200)
        # Face to the lens, a little past it, the head tipped to one side; that moves his eyes, so once more for where they came to.
        e = B.frames(pose)['head']; e = e[:, :3] @ EYES + e[:, 3] + d; face = unit(unit(LENS - e) + [0.06, -0.12, -0.10]); up = unit(A([0, 0, 1.0]) - face * face[2]); left = np.cross(-face, up); want = rotation(face, 7) @ np.stack([left, -face, up], 1)
        axis, angle = R.axis_turn(B.frames(pose)['neck02'][:, :3].T @ want); pose['neck02'] = pose['neck02'] + [(axis, angle * 0.35)]; pose['head'] = [R.axis_turn(B.frames(pose)['neck03'][:, :3].T @ want)]; e = B.frames(pose)['head']; e = e[:, :3] @ EYES + e[:, 3] + d; eyes += aim - e
    print('spine', q.round(1), 'eyes miss %.0f mm' % (1e3 * np.linalg.norm(aim - e)), flush=True)
    for side, s in (('L', 1), ('R', -1)):
        at, turn, out, f_, u_ = C.side(s); pose = R.holding(pose, side, steered(at(0.348)) - d, TURN @ out, 0.0172, A([1.0 * s, 0.35, 0.10]) if s < 0 else A([0.35, 0.5, -0.75]), 14, TURN @ (f_ + 0.10 * u_) if s > 0 else TURN @ (f_ + 0.35 * u_))
        lever = lambda a: steered(at(a, 0.0645, -0.005)) - d; across = TURN @ u_; ahead = TURN @ f_
        for finger, a in ((2, 0.318),) if s < 0 else ((2, 0.315), (3, 0.336), (4, 0.356), (5, 0.376)): pose = laid(pose, side, finger, lever(a) + 0.0145 * across - (0.004 if s < 0 else 0.010) * ahead, lever(a) + (0.002 * across if s < 0 else 0.0125 * across) + 0.0145 * ahead)
        foot = rest(f'foot.{side}'); peg = A([0.21 * s, 0.09, 0.382]); pose = R.reach(pose, 'leg', side, peg - d + [0, 0.10, foot[2] + 0.012], A([0.22 * s, -1, 0.3])); pose[f'foot.{side}'] = (0.08 * s, -1.0, -0.6)
    return pose, d


def laid(pose, side, finger, over, tip):
    """`pose` with a finger stretched so that its last joint lies at `over` and its end at `tip`."""
    names = [f'finger{finger}-{j}.{side}' for j in (1, 2, 3)]; parent = B.frames(pose)[B.bones[names[0]][2]]; _, _, a, f, n = R.closed(side, 0.0172); rng = np.random.default_rng(finger); heads = [B.bones[k] for k in names]
    sign = 1 if np.cross(a, f) @ n > 0 else -1; turns = lambda q: ([(n, q[0]), (a, sign * q[1])], [(a, sign * q[2])], [(a, sign * q[3])])
    def ends(q):
        r = parent[:, :3]; p = r @ heads[0][0] + parent[:, 3]; out = []
        for (h, t, _), way in zip(heads, turns(q)):
            for axis, angle in way: r = r @ rotation(axis, angle) if len(way) == 1 else r
            if len(way) == 2: r = r @ rotation(*way[1]) @ rotation(*way[0])
            p = p + r @ (t - h); out.append(p)
        return out
    def cost(q): _, m, e = ends(q); return 1e4 * (np.sum((m - over) ** 2) + np.sum((e - tip) ** 2)) + 3e-4 * (q[1] - 20) ** 2 + 4e-4 * (q[2] - 30) ** 2 + 4e-4 * (q[3] - 20) ** 2 + 2e-3 * q[0] ** 2 + 0.05 * np.sum(np.minimum(q[1:], 0) ** 2)
    q, step = A([0.0, 20, 30, 20]), 25.0; best = cost(q)
    for k in range(2500):
        new = q + rng.normal(size=4) * step * rng.uniform(); c = cost(new)
        if c < best: q, best = new, c
        if k % 300 == 299: step *= 0.6
    print(side, finger, q.round(), 'miss %.1f mm' % (1e3 * max(np.linalg.norm(x - y) for x, y in zip(ends(q)[1:], (over, tip)))), flush=True); w = turns(q); return {**pose, names[0]: w[0], names[1]: w[1], names[2]: w[2]}


def corners():
    """Each face of the body and where its corners lie in a skin's picture."""
    places, name, out = [], '', []
    for l in open(f'{BODY}/base.obj'):
        t = l.split()
        if not t: continue
        if t[0] == 'vt': places.append((float(t[1]), float(t[2])))
        elif t[0] == 'g': name = t[1]
        elif t[0] == 'f' and name == 'body': q = [v.split('/') for v in t[1:]]; out.append(([int(v[0]) - 1 for v in q], [places[int(v[1]) - 1] for v in q]))
    return out


def along_arm(p, s):
    """How far round (0 to 1, from the inner side) and how many metres down his arm on side `s` places at rest are."""
    q = [rest(f'{k}.{"L" if s > 0 else "R"}') for k in ('upperarm01', 'lowerarm01', 'wrist', 'finger3-1')]; best = np.full(len(p), 1e9); u, v, m = np.zeros(len(p)), np.zeros(len(p)), 0.0
    for a, b in zip(q, q[1:]):
        w = b - a; far = np.linalg.norm(w); w = w / far; t = np.clip((p - a) @ w, 0, far); r = p - a - t[:, None] * w; d = np.linalg.norm(r, axis=1); e = unit(np.cross(w, (0, -1, 0))); c = np.cross(w, e); mine = d < best; best[mine] = d[mine]; u[mine] = np.arctan2(r[mine] @ c * s, -(r[mine] @ e)) / (2 * np.pi) + 0.5; v[mine] = m + t[mine]; m += far
    return u, v


def skin():
    """Head, neck, arms and hands with a photographed skin, pores and creases, the arms inked."""
    pose, d = seated(); p = B.posed(pose) + d; show = lambda i: G.BONE[i] == '' or abs(B.points[i, 0]) > 0.20 or Z[i] > 1.30; q = [(f, uv) for f, uv in corners() if all(show(i) for i in f) and not G.limbs(f[0]).startswith(G.LEGS)]
    used = sorted({i for f, _ in q for i in f}); new = {i: k for k, i in enumerate(used)}; inked = [k for k, (f, _) in enumerate(q) if abs(B.points[f, 0]).mean() > 0.16 and G.limbs(f[0]).startswith(('upperarm', 'lowerarm', 'wrist', 'metacarpal'))]; inked = set(inked)
    wet = dict(dust=0.03, grain=(1500, 0.00007), lumps=(260, 0.00030), scratch=0.0, round=0.0002)
    for name, own, extra in (('skin', [x for k, x in enumerate(q) if k not in inked], {}), ('inked', [q[k] for k in sorted(inked)], dict(ink=f'{ART}/ink.png'))):
        uvs = dict(art=[c for _, uv in own for c in uv])
        if extra:
            ink = []
            for f, _ in own: r = B.points[f]; s = 1 if r[:, 0].mean() > 0 else -1; u, v = along_arm(r, s); u = u[0] + (u - u[0] + 0.5) % 1 - 0.5; ink += list(zip(u + 0.37 * (s < 0), 1 - v / 0.62))
            uvs['ink'] = ink
        add(stuff(name, (1, 1, 1), 0, 0.52, image=f'{ART}/skin.png', **wet, **extra), [(p[used], [[new[i] for i in f] for f, _ in own])], subdivide=3, uvs=uvs)


class Worn:
    """A piece of clothing as thrown, on which what is sewn to it is laid by its places at rest."""
    def __init__(w, d): w.d = d; w.tree = BVHTree.FromPolygons(d['rest'].tolist(), d['triangles'].tolist()); w.now = None
    def at(w, p, way):
        """Where the cloth met first from `p` along `way` at rest lies now, and which way is out there."""
        hit, _, i, _ = w.tree.ray_cast(Vector(p), Vector(way))
        if hit is None: hit, _, i, _ = w.tree.find_nearest(Vector(p))
        t = w.d['triangles'][i]; a, b, c = w.d['rest'][t]; m = np.linalg.lstsq(np.stack([a, b, c], 1), np.array(hit), rcond=None)[0]; m = np.clip(m, 0, 1); m /= m.sum(); return m @ w.d['points'][t], unit(m @ w.d['normals'][t])
    def patch(w, corner, across, down, way, shape, lift, n, m, shift=(0.0, 0.0)):
        """A piece of cloth from `corner` by the ways `across` and `down`: `shape(u, v)` moves its grid (0 to 1) about and `lift(u, v)` is how far it stands off. Its
        edges are tucked under. With where it lies in the print."""
        U, V = np.meshgrid(np.linspace(0, 1, n), np.linspace(0, 1, m)); S, T_ = shape(U, V); H = lift(U, V); H = np.where((U == 0) | (U == 1) | (V == 0) | (V == 1), -0.0012, H); rows = []
        for j in range(m): rows.append([]); [rows[-1].append((lambda q: q[0] + q[1] * H[j, i])(w.at(A(corner) + S[j, i] * A(across) + T_[j, i] * A(down) - 0.35 * A(way), way))) for i in range(n)]
        rows = A(rows)
        for _ in range(2): rows[1:-1, 1:-1] = (rows[:-2, 1:-1] + rows[2:, 1:-1] + rows[1:-1, :-2] + rows[1:-1, 2:] + 4 * rows[1:-1, 1:-1]) / 8
        P, F = loft(rows); uv = np.stack([S * np.linalg.norm(across) + shift[0], -T_ * np.linalg.norm(down) + shift[1]], -1).reshape(-1, 2) * 1.2; return P, F, [uv[i] for f in F for i in f]


def cut_shirt():
    """A wide shirt about the body at rest, open at neck, sleeves and hem: its points, faces and the planes it ends at."""
    from numpy import cos, sin
    faces = B.groups['helper-tights']; used = sorted({i for f in faces for i in f}); new = {i: k for k, i in enumerate(used)}; near = G.remeshed(B.points[used], [[new[i] for i in f] for f in faces], 0.013, 0.008, 6)
    shoulder, elbow, neck = rest('upperarm01.L'), rest('lowerarm01.L'), rest('neck01'); hem = rest('upperleg01.L')[2] - 0.15; own = [i for i in used if not G.limbs(i).startswith(('upperarm', 'lowerarm', 'wrist')) and abs(B.points[i, 0]) < 0.20]; q = B.points[own]; rows = []
    for z in np.linspace(hem - 0.04, shoulder[2] - 0.01, 26):
        p = q[np.abs(q[:, 2] - max(z, hem + 0.09)) < 0.03][:, :2]; c = A([0, (p[:, 1].min() + p[:, 1].max()) / 2]); t = np.linspace(0, 2 * np.pi, 49)[:-1]; ways = np.stack([cos(t), sin(t)], 1); s = ((p - c) @ ways.T).max(0); r = np.min([s[(k + np.arange(-11, 12)) % 48] / cos(np.arange(-11, 12) * 2 * np.pi / 48) for k in range(48)], 1)
        r = r + 0.016 + 0.016 * smooth((shoulder[2] - 0.12 - z) / 0.12); rows.append(np.concatenate([c + ways * r[:, None], np.full((48, 1), z)], 1))
    way = unit(elbow - shoulder); end = np.linalg.norm(elbow - shoulder) - 0.030; k = 48; n = len(rows); trunk = (np.concatenate(rows), [(a * k + i, a * k + (i + 1) % k, (a + 1) * k + (i + 1) % k, (a + 1) * k + i) for a in range(n - 1) for i in range(k)] + [tuple(range(k))[::-1], tuple(range((n - 1) * k, n * k))])
    sleeves = [pipe([(shoulder + way * t) * [s, 1, 1] for t in np.linspace(0.0, end + 0.04, 9)], np.linspace(0.082, 0.078, 9), 40) for s in (1, -1)]
    G.clear(); o = K.block([(near['points'], near['triangles']), trunk] + sleeves); r = o.modifiers.new('r', 'REMESH'); r.mode = 'VOXEL'; r.voxel_size = 0.0085; s = o.modifiers.new('s', 'SMOOTH'); s.iterations = 14; s.factor = 0.5
    m = bpy.data.meshes.new_from_object(o.evaluated_get(bpy.context.evaluated_depsgraph_get())); b = bmesh.new(); b.from_mesh(m)
    planes = [(neck + [0, -0.045, 0.012], unit((0, -0.50, 0.87)), lambda x, z: z > shoulder[2] - 0.08 and abs(x) < 0.14), (A([0, 0, hem]), A([0, 0, -1.0]), lambda x, z: abs(x) < 0.3 and z < hem + 0.2)] + [((shoulder + way * end) * [s, 1, 1], way * [s, 1, 1], lambda x, z, s=s: x * s > 0.20) for s in (1, -1)]
    for at, out, mine in planes: some = {v for v in b.verts if mine(v.co.x, v.co.z)}; bmesh.ops.bisect_plane(b, geom=[*some] + [q for g in (b.edges, b.faces) for q in g if some.issuperset(q.verts)], plane_co=at, plane_no=out, dist=0.001, clear_outer=True)
    # What is left of the legs under the hem goes, and any crumbs.
    bmesh.ops.delete(b, geom=[v for v in b.verts if v.co.z < hem - 0.001], context='VERTS'); left, parts = set(b.verts), []
    while left:
        go = [left.pop()]; part = set(go)
        while go: v = go.pop(); [(left.discard(w), part.add(w), go.append(w)) for e in v.link_edges for w in [e.other_vert(v)] if w in left]
        parts.append(part)
    bmesh.ops.delete(b, geom=[v for p in sorted(parts, key=len)[:-1] for v in p], context='VERTS'); bmesh.ops.remove_doubles(b, verts=[v for v in b.verts if v.is_boundary], dist=0.004); p = A([v.co[:] for v in b.verts]); b.verts.index_update(); f = [[v.index for v in q.verts] for q in b.faces]; print('shirt', len(p), 'points', p.min(0).round(2), p.max(0).round(2), flush=True); return p, f, planes


def settled(p, f, pose, pins, over, **k):
    """The cloth `p`, cut about the body at rest, as it hangs on him as he sits: brought there with the limbs, evened out, a little too wide for him and let fall. Thrown
    all the way from standing it creeps up his arms. `over` is what else it lies on."""
    G.clear(); s = bpy.context.scene; s.frame_start, s.frame_end = 1, G.MOVE + G.SETTLE; o = G.mesh('cut', p, f); R.follow(o, pose); s.frame_set(G.MOVE + 5); q = G.evaluated(o)[0]
    G.clear(); under = [K.block([(B.posed(pose), B.groups['helper-tights'])]), K.block([(over['points'], over['triangles'].tolist())])]; m = under[1].modifiers.new('d', 'DECIMATE'); m.ratio = 0.12; trees = []
    for u in under: u.modifiers.new('c', 'COLLISION'); u.collision.thickness_outer = 0.003; u.collision.cloth_friction = 6; v, n, t = G.evaluated(u); trees.append((BVHTree.FromPolygons(v.tolist(), t.tolist())))
    near = [set() for _ in q]; [near[x].update((y, z)) for c in f for x, y, z in zip(c, c[1:] + c[:1], c[-1:] + c[:-1])]; wide = max(map(len, near)); idx = A([(list(w) + [i] * wide)[:wide] for i, w in enumerate(near)]); held = A([min(pins(x), 1.0) for x in p])[:, None]
    for turn in range(80):
        q = q + (q[idx].mean(1) - q) * (0.5 if turn % 2 else -0.52) * (1 - held)
        if turn % 5 == 4:
            for tree in trees:
                for i, x in enumerate(q):
                    h, n, _, far = tree.find_nearest(Vector(x), 0.05)
                    if h is not None and held[i] < 0.5 and (Vector(x) - h).dot(n) < 0.007: q[i] = A(h) + A(n) * 0.007
    o = G.mesh('cloth', q, f); [setattr(w, 'use_smooth', True) for w in o.data.polygons]; lie = dict(zip(map(tuple, A([v.co[:] for v in o.data.vertices]).tolist()), p)); out = G.draped(o, lambda x: pins(lie[tuple(x.tolist())]), **k)
    # Where each point was before he sat down, for the print.
    o = G.mesh('rest', p, f); m = o.modifiers.new('t', 'SOLIDIFY'); m.thickness, m.offset = 0.0016, 0; m = o.modifiers.new('s', 'SUBSURF'); m.levels = m.render_levels = 1; out['rest'] = G.evaluated(o)[0]; return out


def throw():
    """The cloth of shirt and trousers as it falls when he sits, for `clothes`."""
    pose, d = seated(); p, f, planes = cut_shirt(); neck, nw, _ = planes[0]; leg = lambda i: G.limbs(i).startswith(G.LEGS)
    end = 0.12; z = Z / (Z[:13380].max() / 1.666); keep = lambda i: (G.limbs(i).startswith(G.LEGS) and z[i] < 1.07 or z[i] < 1.045 and abs(B.points[i, 0]) < 0.24 and not G.limbs(i).startswith(('upperarm', 'lowerarm', 'wrist', 'finger', 'metacarpal'))) and end - 0.06 < z[i]; kept = f'{G.OUT}/man_trousers.npz'
    if os.path.exists(kept): trousers = dict(np.load(kept))
    else: trousers = G.garment('trousers', keep, pose, lambda i: 0.010 + 0.030 * smooth((0.97 - z[i]) / 0.12), lambda q: smooth((q[2] / (Z[:13380].max() / 1.666) - 0.985) / 0.03), 2.2, 0.1, 2, bend=3.0, mass=0.40); np.savez(kept, **trousers)
    top = settled(p, f, pose, lambda q: float(smooth(((q - neck) @ nw + 0.030) / 0.015) * (abs(q[0]) < 0.12)), trousers, stiff=1.4, puff=0.0, levels=2, bend=25.0, mass=0.30, thickness=0.0016, shrink=-0.008, frames=45)
    for q in (top, trousers): q['points'] = q['points'] + d
    G.save('man_cloth', top=top, trousers=trousers)


def loops(d, scale=2.0, shift=(0, 0)):
    """Triangles laid on a print that repeats every half metre by the side they faced at rest."""
    r = d['rest'][d['triangles']]; axis = np.abs(np.cross(r[:, 1] - r[:, 0], r[:, 2] - r[:, 0])).argmax(1); uv = np.where((axis == 0)[:, None, None], r[..., [1, 2]] + 0.13, np.where((axis == 1)[:, None, None], r[..., [0, 2]], r[..., [0, 1]] + 0.31)); return (uv * scale + shift).reshape(-1, 2)


def pressed(d, much=0.9, turns=130):
    """The crumples of a finger's breadth taken out of thrown cloth, its folds left in."""
    t, p = d['triangles'], d['points']; a, b = np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]]).T; n = np.maximum(np.bincount(a, minlength=len(p)), 1)[:, None]; q = p
    for k in range(2 * turns): q = q + (np.stack([np.bincount(a, q[b, i], len(p)) for i in range(3)], 1) / n - q) * (-0.52 if k % 2 else 0.5)
    q = p + (q - p) * much; c = np.cross(q[t[:, 1]] - q[t[:, 0]], q[t[:, 2]] - q[t[:, 0]]); m = np.stack([sum(np.bincount(t[:, k], c[:, i], len(p)) for k in range(3)) for i in range(3)], 1); d['points'], d['normals'] = q, m / np.maximum(np.linalg.norm(m, axis=1, keepdims=True), 1e-12)


def clothes():
    raw = np.load(f'{G.OUT}/man_cloth.npz'); part = lambda n: {k: raw[f'{n}.{k}'].astype(np.int64 if k == 'triangles' else np.float64) for k in ('points', 'normals', 'triangles', 'rest')}; top, trousers = part('top'), part('trousers'); pose, d = seated(); *_, planes = cut_shirt(); K.fresh()
    cloth = dict(dust=0.03, grain=(1800, 0.00006), lumps=(180, 0.00025), scratch=0.0, round=0.0004); camo = stuff('camo', (1, 1, 1), 0, 0.82, image=f'{ART}/camo.png', weave=420, wear=((0.16, 0.16, 0.165), 0, 0.9), worn=0.35, **cloth); twill = stuff('twill', (0.0125, 0.0125, 0.0135), 0, 0.86, weave=420, wear=((0.05, 0.05, 0.052), 0, 0.9), worn=0.4, **{**cloth, 'dust': 0.08})
    pressed(top)
    # Hems are folded double and stitched; the sleeves are set in with a seam.
    shoulder, way = rest('upperarm01.L'), unit(rest('lowerarm01.L') - rest('upperarm01.L')); r = top['rest']; move = np.zeros(len(r))
    for at, out, mine in planes[1:]: own = A([mine(x, z) for x, _, z in r]); far = -(r - at) @ out; move += own * (0.0014 * smooth((0.024 - far) / 0.003) - 0.0012 * np.exp(-((far - 0.024) / 0.003) ** 2))
    for s in (1, -1): far = (r - (shoulder - 0.012 * way) * [s, 1, 1]) @ (way * [s, 1, 1]); move += (r[:, 0] * s > 0.1) * (0.0016 * np.exp(-((far + 0.008) / 0.006) ** 2) - 0.0022 * np.exp(-(far / 0.004) ** 2))
    top['points'] = top['points'] + top['normals'] * move[:, None]; add(camo, [(top['points'], top['triangles'])], uvs=dict(art=loops(top, 1.2))); w = Worn(top); tw = Worn(trousers); add(twill, [(trousers['points'], trousers['triangles'])], uvs=dict(art=loops(trousers)))
    neck, nw, _ = planes[0]; hem = planes[1][0][2]; S = shoulder[2]; front = lambda x, z: neck[2] - (x * nw[0] + (-0.10 - neck[1]) * nw[1]) / nw[2]; high = S + 0.012; same = lambda U, V: (U, V); stitch = lambda x: 0.0005 * np.exp(-(x / 0.0011) ** 2)
    def sew(*a, material=camo, **k): P, F, uv = (k.pop('w', None) or w).patch(*a, **k); add(material, [(P, F)], uvs=dict(art=uv), thick=0.0012)
    back = A([0, 1.0, 0])
    sew(A([-0.019, -0.30, high]), (0.038, 0, 0), (0, 0, hem + 0.004 - high), back, same, lambda U, V: 0.0022 - stitch((np.abs(U - 0.5) - 0.36) * 0.038) * 1.4, 21, 190, shift=(0.21, 0.07))
    metal, black = stuff('snap', (0.05, 0.05, 0.052), 1, 0.3, dust=0.1, wear=((0.5, 0.5, 0.5), 1, 0.3), worn=0.6), stuff('snapped', (0.012, 0.012, 0.012), 0, 0.3, dust=0.1)
    def snap(p, n): add(metal, [C.lathe([(0.0046, 0.0), (0.0064, 0.0), (0.0064, 0.0014), (0.0058, 0.0020), (0.0050, 0.0016), (0.0046, 0.0010)], p, n, 28)]); add(black, [C.lathe([(0, 0.0015), (0.0035, 0.0014), (0.0050, 0.0008), (0.0050, 0), (0, 0)], p, n, 28)])
    for k in range(6): p, n = w.at((0, -0.6, high - 0.045 - 0.090 * k), back); snap(p + 0.0024 * n, n)
    for s in (1, -1):
        c, t, wide, tall = 0.092 * s, S - 0.042, 0.126, 0.142; chop = lambda U, V: (U, V + 0.0 * U - 0.13 * V * np.maximum(np.abs(U - 0.5) * 2 - 0.70, 0) / 0.30)
        edge = lambda U, V: np.minimum(np.minimum(U, 1 - U) * wide, (1 - V) * tall); sew(A([c - wide / 2, -0.30, t]), (wide, 0, 0), (0, 0, -tall), back, chop, lambda U, V: 0.0024 + 0.0016 * np.sin(np.pi * U) * np.sin(np.pi * V) - 1.3 * stitch(edge(U, V) - 0.0025) - 1.3 * stitch(edge(U, V) - 0.0085), 74, 84, shift=(0.17 + 0.2 * s, 0.33))
        point = lambda U, V: (U, V * (0.74 + 0.26 * (1 - np.abs(2 * U - 1)))); edge2 = lambda U, V: np.minimum(np.minimum(U, 1 - U) * wide, (1 - V) * 0.050); sew(A([c - wide / 2 - 0.002, -0.30, t + 0.008]), (wide + 0.004, 0, 0), (0, 0, -0.066), back, point, lambda U, V: 0.0062 + 0.0060 * V ** 2 + 0.0016 * np.sin(3 * np.pi * U) * V - 1.3 * stitch(edge2(U, V) - 0.0030), 76, 40, shift=(0.05 + 0.3 * s, 0.11)); p, n = w.at((c, -0.6, t - 0.040), back); snap(p + 0.0108 * n, n)
        # A deep pocket with its flap on the thigh.
        hip, knee = rest('upperleg01.L') * [s, 1, 1], rest('lowerleg01.L') * [s, 1, 1]; o = hip * 0.52 + knee * 0.48 + A([0.16 * s, -0.075, 0.085]); side = A([-1.0 * s, 0.25, 0])
        sew(o, (0, 0.150, 0), (0, 0, -0.185), side, same, lambda U, V: 0.0045 + 0.004 * np.sin(np.pi * U) * V - 1.5 * stitch(np.minimum(np.minimum(U, 1 - U) * 0.15, (1 - V) * 0.185) - 0.004), 50, 60, material=twill, w=tw); sew(o + [0, -0.002, 0.010], (0, 0.154, 0), (0, 0, -0.062), side, same, lambda U, V: 0.0090 + 0.004 * V - 1.5 * stitch(np.minimum(np.minimum(U, 1 - U) * 0.154, (1 - V) * 0.062) - 0.004), 50, 24, material=twill, w=tw)
    collar(w, pose, d, nw, camo); cap(pose, d); glasses(pose, d); bake(f'{G.OUT}/man_clothes.npz')


def collar(w, pose, d, nw, material):
    """What closes the shirt about his neck: a yoke from the cloth in to the skin, a stand on it and a leaf folded over that, longer to its points at the front."""
    F = B.frames(pose); F = F['neck01'] * 0.6 + F['spine01'] * 0.4; up = unit(F[:, :3] @ nw); mid = F[:, :3] @ (rest('neck01') + [0, -0.018, 0.030]) + F[:, 3] + d; n = 180; t = np.linspace(0, 1, n); a = np.radians(-90 + 3 + 354 * t); ends = np.minimum(t, 1 - t)
    e = unit(F[:, :3] @ A([1.0, 0, 0])); e = unit(e - up * (e @ up)); g = np.cross(up, e); way = np.cos(a)[:, None] * e + np.sin(a)[:, None] * g
    own = B.posed(pose) + d; bare = [f for f in B.groups['body'] if G.limbs(f[0]) in ('neck01', 'neck02', 'neck03', 'head', 'spine01', 'clavicle')]; skin_ = BVHTree.FromPolygons(own.tolist(), bare); r = A([(skin_.ray_cast(Vector(mid), Vector(q))[3] or 0.070) for q in way]).clip(0.045, 0.074)
    around = lambda x, k: functools.reduce(lambda x, _: np.concatenate([x[:1], (x[:-2] + 2 * x[1:-1] + x[2:]) / 4, x[-1:]]), range(k), x); out = way; foot = mid + out * (around(r, 60) + 0.007)[:, None]; now = BVHTree.FromPolygons(w.d['points'].tolist(), w.d['triangles'].tolist()); print('neck', r.min().round(3), r.max().round(3))
    def clear(p, tree, by):
        h, m, _, far = tree.find_nearest(Vector(p)); gone = (Vector(p) - h).dot(m); return p + A(m) * (by - gone) if gone < by and far < 0.03 else p
    sleep = A([A(now.find_nearest(Vector(p))[0]) for p in foot + out * 0.048 - up * 0.030]); yoke = []
    for v in np.linspace(0, 1, 14): row = sleep * (1 - v) + foot * v + up * (0.006 * np.sin(np.pi * v)); yoke.append(around(A([clear(clear(p, now, 0.0025), skin_, 0.006) for p in row]), 4))
    tall = 0.030 - 0.010 * np.exp(-(ends / 0.09) ** 2); long = 0.046 + 0.026 * np.exp(-(ends / 0.07) ** 2); fold = np.gradient(foot, axis=0); fold /= np.linalg.norm(fold, axis=1, keepdims=True); splay = np.where(t < 0.5, 1, -1) * np.exp(-(ends / 0.06) ** 2); rows = []
    bed = A(yoke).reshape(-1, 3)
    for v in np.linspace(0, 1, 9): rows.append(foot + up * (tall * v)[:, None] - out * 0.004 * v)
    for v in np.linspace(0, np.pi, 9)[1:]: rows.append(foot + up * (tall + 0.0035 * np.sin(v))[:, None] + out * (-0.004 + 0.0040 * (1 - np.cos(v))))
    for v in np.linspace(0, 1, 28)[1:]:
        row = foot + up * (tall - long * (0.86 * v - 0.10 * v ** 2))[:, None] + out * (0.004 + long * (0.52 * v + 0.10 * v ** 2))[:, None] + fold * (0.034 * v * splay)[:, None]
        for i, p in enumerate(row):
            # Over the yoke, then over the shirt.
            k = np.argmin(((bed - p) ** 2).sum(1)); q = bed[k]; m = unit(up * 0.75 + out[k % n] * 0.65); gone = (p - q) @ m; row[i] = clear(p + m * (0.0060 - gone) if gone < 0.0060 and np.linalg.norm(p - q) < 0.02 else p, now, 0.0070)
        rows.append(row)
    rows = A(rows)
    for _ in range(3): rows[18:-1, 1:-1] = (rows[17:-2, 1:-1] + rows[19:, 1:-1] + rows[18:-1, :-2] + rows[18:-1, 2:]) / 4
    # A line of stitching round the leaf's edge.
    r, c = np.meshgrid(range(len(rows)), range(n), indexing='ij'); edge = np.minimum((len(rows) - 1 - r) * 0.0021, np.minimum(c, n - 1 - c) * 0.0024); m = np.cross(np.gradient(rows, axis=1), np.gradient(rows, axis=0)); m /= np.linalg.norm(m, axis=2, keepdims=True); rows = rows - m * (0.0009 * np.exp(-((edge - 0.006) / 0.0016) ** 2) * (r > 18))[..., None]
    for q, on in ((A(yoke), 0.7), (rows, 0.4)): r, c = np.meshgrid(range(len(q)), range(n), indexing='ij'); P, F_ = loft(q); uv = np.stack([c * 0.0025, r * 0.0021 if on == 0.4 else r * 0.0040], -1).reshape(-1, 2) * 2 + on; add(material, [(P, F_)], thick=0.0024, bevel=0.0007, uvs=dict(art=[uv[i] for f in F_ for i in f]))


def head(pose, d):
    """Places about the head at rest as they are now."""
    m = B.frames(pose)['head']; return lambda p: np.asarray(p) @ m[:, :3].T + m[:, 3] + d


def cap(pose, d):
    """A cap with a high front and a flat peak, its panels sewn together, the letters stitched thick."""
    put = head(pose, d); skull = B.points[[i for i in range(13380) if G.limbs(i) == 'head' and Z[i] > EYES[2] + 0.030]]; z0 = EYES[2] + 0.030; ring = skull[np.abs(skull[:, 2] - z0 - 0.02) < 0.02]; a, f, b = np.abs(ring[:, 0]).max() + 0.006, ring[:, 1].min() - 0.007, ring[:, 1].max() + 0.007; cy, half = (f + b) / 2, (b - f) / 2; H = skull[:, 2].max() - z0 + 0.016
    q, v = np.meshgrid(np.linspace(0, 2 * np.pi, 289), np.linspace(0, 1, 70)); s = np.maximum(1 - np.clip((v - 0.30) / 0.70, 0, 1) ** 2.3, 0) ** 0.62; ahead = np.clip(np.cos(q), 0, 1) ** 1.5; s = s + 0.10 * ahead * np.sin(np.pi * np.clip(v, 0, 1)) ** 1.0 * (v < 0.999)
    back = 0.10 * (1 - np.cos(q)) / 2; h = H * (np.sin(np.clip(v, 0, 1) * np.pi / 2) ** 1.05) + 0.010 * ahead * np.sin(np.pi * v) - 0.012 * (1 - np.cos(q)) / 2 * (1 - v); seam = np.abs((q / (np.pi / 3) + 0.5) % 1 - 0.5) * np.pi / 3 * a * np.maximum(s, 0.1); groove = -0.0013 * np.exp(-(seam / 0.0012) ** 2) + 0.0006 * np.exp(-((seam - 0.0045) / 0.0012) ** 2)
    x, y, z = a * s * np.sin(q), cy - half * s * np.cos(q), z0 + h; r = np.stack([x, y, z], -1); n = np.cross(np.gradient(r, axis=1), np.gradient(r, axis=0)); n /= np.linalg.norm(n, axis=2, keepdims=True) + 1e-12; n *= np.sign((n * (r - [0, cy, z0])).sum(-1))[..., None]; r = r + n * (groove * (v < 0.97))[..., None]; r[-1] = r[-1].mean(0)
    wool = dict(dust=0.12, grain=(1700, 0.00010), lumps=(400, 0.00012), scratch=0.0, round=0.0004, wear=((0.07, 0.07, 0.072), 0, 0.9), worn=0.3); P, F = loft(r); uv = np.stack([0.5 + r[..., 0] / 0.150 * 0.98, (r[..., 2] - z0 - 0.002) / 0.150 + 0.13], -1).reshape(-1, 2); uv[r[..., 1].reshape(-1) > cy - 0.2 * half] = [0.02, 0.02]
    add(stuff('cap', (1, 1, 1), 0, 0.85, image=f'{ART}/cap.png', relief=0.0011, **wool), [(put(P), F)], thick=0.0022, uvs=dict(art=[uv[i] for f in F for i in f])); black = stuff('wool', (0.011, 0.011, 0.012), 0, 0.85, **wool)
    t, v = np.meshgrid(np.linspace(-1.12, 1.12, 121), np.linspace(-0.12, 1, 46)); x0, y0 = a * np.sin(t), cy - half * np.cos(t); reach = 0.072 * np.clip(1 - (np.abs(t) / 1.12) ** 3.2, 0, 1) ** 0.55; x = x0 * (1 + 0.10 * np.clip(v, 0, 1) * (1 - (np.abs(t) / 1.12) ** 4)); y = y0 - reach * v; z = z0 + 0.0005 - 0.55 * x ** 2 - 0.05 * reach * v; z = z + sum(-0.0006 * np.exp(-((v - k) * reach / 0.0009) ** 2) for k in (0.16, 0.30, 0.44, 0.58, 0.72, 0.86)); P, F = loft(np.stack([x, y, z], -1)); add(black, [(put(P), F)], thick=0.0034, bevel=0.0012)
    top = r[-1, 0]; add(black, [C.lathe([(0, 0.0042), (0.0045, 0.0036), (0.0072, 0.0016), (0.0075, -0.001), (0, -0.001)], put(top), put(top + [0, 0, 1]) - put(top), 28)])
    for k in (0.5, 1.5, 4.5, 5.5): j = int(k * np.pi / 3 / (2 * np.pi) * 288); at, n_ = r[38, j], n[38, j]; add(black, [C.lathe([(0.0022, -0.001), (0.0022, 0.0014), (0.0036, 0.0018), (0.0048, 0.0010), (0.0050, -0.001)], put(at), put(at + n_) - put(at), 28)]); add(stuff('hole', (0.002, 0.002, 0.002), 0, 1.0), [C.lathe([(0, 0.0002), (0.0022, 0.0002), (0.0022, -0.001), (0, -0.001)], put(at), put(at + n_) - put(at), 20)])
    add(black, [(put(p), q) for p, q in [loft([[(1.004 * a * np.sin(t), cy - 1.004 * half * np.cos(t), z0 + dz - 0.012 * (1 - np.cos(t)) / 2) for t in np.linspace(0, 2 * np.pi, 145)] for dz in (-0.0035, 0.004)])]], thick=0.0020)


def glasses(pose, d):
    """Dark glasses that wrap round, one lens an eye in a black frame."""
    put = head(pose, d); face = B.points[:13380]; frame = stuff('frame', (0.012, 0.012, 0.013), 0, 0.22, dust=0.04, scratch=0.3); lens = stuff('lens', (0.010, 0.0085, 0.0075), 0, 0.03, dust=0.03, scratch=0.15); cy = EYES[1] + 0.062
    def on(t, z): return A([0.0745 * np.sin(t), cy - 0.0905 * np.cos(t) - 0.004, EYES[2] + z])
    for s in (1, -1):
        t = np.linspace(0, 2 * np.pi, 81); u, v = np.cos(t), np.sin(t); u, v = np.sign(u) * np.abs(u) ** 0.75, np.sign(v) * np.abs(v) ** 0.8; T_ = s * (0.50 + 0.375 * u); Z_ = 0.0005 + 0.0195 * v * (1 - 0.13 * u) + 0.0030 * u - 0.0045 * np.exp(-((u + 1) / 0.35) ** 2) * (v < 0); rim = A([on(a, b) for a, b in zip(T_, Z_)]); mid = on(s * 0.50, 0.0005)
        add(lens, [(put(p), f) for p, f in [loft([[on(s * 0.50 + (a - s * 0.50) * k, 0.0005 + (b - 0.0005) * k) for a, b in zip(T_, Z_)] for k in np.linspace(0.001, 0.99, 14)])]], thick=0.0016); add(frame, [(put(p), f) for p, f in [pipe(rim, 0.0019, 12)]])
        hinge = on(s * 0.88, 0.006); ear = A([s * 0.0775, cy + 0.030, EYES[2] + 0.004]); arm = C.line([hinge, hinge * 0.55 + ear * 0.45 + [s * 0.003, 0, 0.001], ear, ear + [-s * 0.001, 0.018, -0.012], ear + [-s * 0.002, 0.030, -0.030]], 50, 8); add(frame, [(put(p), f) for p, f in [blade(arm, np.interp(np.linspace(0, 1, 50), (0, 0.6, 1), (0.0105, 0.0058, 0.0050)), np.full(50, 0.0030), 16)]])
    add(frame, [(put(p), f) for p, f in [pipe([on(t, 0.006 + 0.002 * np.cos(t * 9)) for t in np.linspace(-0.15, 0.15, 21)], 0.0022, 14)]])


def hair():
    """What shows under the cap: locks that curl from his temples, over his ears and from his nape, each of some thirty hairs that part towards their ends; and the
    stubble on his jaw. Strips of their own, as nothing is baked: a hair's picture runs from root to tip and is a little other for each."""
    pose, d = seated(); put = head(pose, d); r = np.random.default_rng(23); faces = [f for f in B.groups['body'] if G.limbs(f[0]) in ('head', 'neck03', 'neck02') and max(f) < 13380]; tree = BVHTree.FromPolygons(B.points.tolist(), faces); rows, wides, tints = [], [], []
    turn = B.frames(pose)['head'][:, :3]; down = turn.T @ A([0.12, 0.10, -1.0]); middle = A([0, EYES[1] + 0.085, EYES[2] + 0.02]); steps = 22
    def lay(root, n, long, curl, wave, count, spread, wide):
        """A lock from `root`: out, over and down, wound about its own line."""
        side = unit(np.cross(n, down)); line, way = [root], unit(n * 0.9 + 0.5 * down + side * r.normal(0, 0.25)); far = long / (steps - 1)
        for _ in range(steps - 1): way = unit(way + 0.17 * down + r.normal(0, 0.05, 3)); line.append(line[-1] + way * far)
        line = A(line); t = np.linspace(0, 1, steps)[:, None]; e = unit(np.cross(line[-1] - line[0], n)); g = unit(np.cross(e, line[-1] - line[0])); w = 2 * np.pi * long / wave * t + r.uniform(0, 6.28); line = line + curl * np.minimum(t * 3, 1) * (np.cos(w) * e + np.sin(w) * g) * (0.6 + 0.6 * t)
        for _ in range(count):
            o = r.normal(size=3) * spread; phase = r.normal(0, 0.35); own = line + o * (0.5 + 0.9 * t ** 1.5) + 0.25 * curl * (np.cos(w + phase) * e - np.cos(w) * e) + 0.0012 * np.sin(9 * t + r.uniform(0, 6)) * g; cut = r.uniform(0.72, 1.0); own = A([np.interp(np.linspace(0, cut, steps), t[:, 0], own[:, k]) for k in range(3)]).T
            for i in range(1, steps):
                h, m, _, _ = tree.find_nearest(Vector(own[i])); under = (Vector(own[i]) - h).dot(m)
                if under < 0.0015: own[i] = A(h) + A(m) * 0.0015
            rows.append(own); wides.append(wide * r.uniform(0.7, 1.2)); tints.append(r.uniform())
    skull = [(B.points[f].mean(0), unit(np.cross(B.points[f[1]] - B.points[f[0]], B.points[f[-1]] - B.points[f[0]])), np.linalg.norm(np.cross(B.points[f[1]] - B.points[f[0]], B.points[f[-1]] - B.points[f[0]]))) for f in faces]
    behind = lambda p: p[1] - EYES[1]; grown = [(p, n, a) for p, n, a in skull if (behind(p) > 0.048 and abs(p[0]) > 0.055 and -0.012 < p[2] - EYES[2] < 0.045 and not (0.070 < behind(p) < 0.110 and p[2] < EYES[2] + 0.018)) or (behind(p) > 0.125 and -0.065 < p[2] - EYES[2] < 0.045)]; weight = A([a for *_, a in grown]); weight /= weight.sum(); print('hair grows on', len(grown), 'faces', flush=True)
    for k in r.choice(len(grown), 330, p=weight):
        p, n, _ = grown[k]; p = p + r.normal(0, 0.003, 3); n = unit(n + r.normal(0, 0.15, 3)); front = behind(p) < 0.075; lay(A(tree.find_nearest(Vector(p))[0]), n, r.uniform(0.035, 0.060) if front else r.uniform(0.055, 0.095), r.uniform(0.003, 0.0065), r.uniform(0.026, 0.044), 26, 0.0016, 0.00024)
    jaw = [(p, n, a) for p, n, a in skull if n[1] < 0.55 and behind(p) < 0.085 and EYES[2] - 0.135 < p[2] < EYES[2] - 0.028 - 0.35 * max(0.045 - abs(p[0]), 0) and not (abs(p[0]) < 0.030 and abs(p[2] - EYES[2] + 0.073) < 0.010)]; weight = A([a for *_, a in jaw]); weight /= weight.sum(); steps = 5
    for k in r.choice(len(jaw), 5200, p=weight): p, n, _ = jaw[k]; p = p + r.normal(0, 0.004, 3); p = A(tree.find_nearest(Vector(p))[0]); way = unit(n * 0.6 + 0.8 * down + r.normal(0, 0.25, 3)); long = r.uniform(0.0012, 0.0032); rows.append(p + way * np.linspace(-0.0004, long, 5)[:, None]); wides.append(0.00013); tints.append(r.uniform())
    P, N, U, T_ = [], [], [], []; n = 0
    for own, wide, tint in zip(rows, wides, tints):
        # Three sides round, so that it is as wide from everywhere.
        own = put(own); own = own[np.r_[True, np.linalg.norm(np.diff(own, axis=0), axis=1) > 1e-6]]; t = np.gradient(own, axis=0); t /= np.linalg.norm(t, axis=1, keepdims=True) + 1e-9; e = np.cross(t, (0.31, 0.2, 0.93)); e /= np.linalg.norm(e, axis=1, keepdims=True) + 1e-9; g = np.cross(t, e); m = len(own)
        if not np.isfinite(e).all(): continue
        v = np.linspace(0, 1, m); w = (wide * np.minimum(1.0, 2.6 * (1 - v) + 0.15))[:, None]
        for a in (0, 2.0944, 4.18879): o = np.cos(a) * e + np.sin(a) * g; P.append(own + o * w); N.append(o); U.append(np.stack([np.full(m, 0.02 + 0.96 * tint), 0.02 + 0.96 * v], 1))
        i = np.arange(m - 1); T_ += [np.stack(q, 1) + n for a in range(3) for b in [(a + 1) % 3] for q in ((a * m + i, b * m + i, b * m + i + 1), (a * m + i, b * m + i + 1, a * m + i + 1))]; n += 3 * m
    P, N, U, T_ = map(np.concatenate, (P, N, U, T_)); f = np.cross(P[T_[:, 1]] - P[T_[:, 0]], P[T_[:, 2]] - P[T_[:, 0]]); T_ = T_[:, ::-1] if (f * N[T_[:, 0]]).sum() < 0 else T_; print('hair', len(rows), 'hairs', len(T_), 'triangles', flush=True)
    v, u = np.mgrid[0:256, 0:256] / 255; c = A([0.030, 0.0165, 0.0095]) * (0.65 + 0.7 * r.uniform(size=(1, 256, 1))) * (0.6 + 1.0 * v[..., None] ** 1.5) + A([0.030, 0.012, 0.004]) * v[..., None] ** 2; colour = (np.where(c < 0.0031308, 12.92 * c, 1.055 * c ** (1 / 2.4) - 0.055) * 255).astype(np.uint8); flat = lambda *q: np.full((256, 256, 3), q, np.uint8)
    turned_ = lambda q: np.stack([-q[:, 0], q[:, 2], q[:, 1]], -1).astype(np.float32); np.savez(f'{G.OUT}/man_hair.npz', position=turned_(P), normal=turned_(N), uv=U.astype(np.float32), index=T_, the_color=colour, the_rough=flat(255, 105, 0), the_normal=flat(128, 128, 255))


def bare():
    pose, d = seated(); K.fresh(); p = B.posed(pose) + d; add(stuff('bare', (0.4, 0.25, 0.17), 0, 0.5), [(p, B.groups['body'])], subdivide=1); np.savez(f'{G.OUT}/man_pose.npz', d=d); bake(f'{G.OUT}/man_bare.npz', 512)


def skins(): K.fresh(); skin(); bake(f'{G.OUT}/man_skins.npz')


if __name__ == '__main__':
    for job in C.JOBS: globals()[job]()
