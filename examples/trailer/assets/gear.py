"""blender -b --factory-startup -P gear.py -- BODY_FOLDER OUT_FOLDER [name...]: people in winter clothes and what they hold,
each part an .npz of points, normals, triangles, rest points (for the weave) and material names that dress.py makes into
models. Metres, x to the wearer's left, facing -y, z up, on their feet at 0."""
import os
import sys
import bmesh
import bpy
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from body import Body

at = sys.argv.index('--') + 1
FOLDER, OUT, ONLY = sys.argv[at], sys.argv[at + 1], sys.argv[at + 2:]
B = Body(FOLDER)
BONE = B.main_bone()


def clear():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def mesh(name, points, faces):
    m = bpy.data.meshes.new(name); m.from_pydata(np.asarray(points).tolist(), [], faces); m.update()
    o = bpy.data.objects.new(name, m); bpy.context.scene.collection.objects.link(o)
    return o


def cut(group, keep):
    """The faces of `group` whose points all pass `keep`, with points renumbered, and which those are."""
    faces = [f for f in B.groups[group] if all(keep(i) for i in f)]; used = sorted({i for f in faces for i in f}); new = {i: k for k, i in enumerate(used)}
    return used, [[new[i] for i in f] for f in faces]


def evaluated(o):
    m = o.evaluated_get(bpy.context.evaluated_depsgraph_get()).to_mesh(); m.calc_loop_triangles()
    p = np.empty(len(m.vertices) * 3); m.vertices.foreach_get('co', p); n = np.empty(len(m.vertices) * 3); m.vertices.foreach_get('normal', n)
    t = np.empty(len(m.loop_triangles) * 3, np.int32); m.loop_triangles.foreach_get('vertices', t)
    return p.reshape(-1, 3), n.reshape(-1, 3), t.reshape(-1, 3)


def normals(points, faces):
    n = np.zeros_like(points)
    for f in faces:
        a = np.cross(points[f[1]] - points[f[0]], points[f[-1]] - points[f[0]])
        for i in f: n[i] += a
    return n / (np.linalg.norm(n, axis=1, keepdims=True) + 1e-9)


KEYS = 8
MOVE, SETTLE = 48, 40


def moving(name, group, keep, pose, ease, levels):
    """The body's points under `keep`, `ease(i)` outside them, going from rest into `pose`, as an object with shape keys."""
    used, faces = cut(group, keep); o = None
    for k in range(KEYS + 1):
        p = B.posed(pose, k / KEYS)[used]; p = p + normals(p, faces) * np.array([ease(i) for i in used])[:, None]
        tmp = mesh('t', p, faces); s = tmp.modifiers.new('s', 'SUBSURF'); s.levels = s.render_levels = levels
        if o is None:
            m = bpy.data.meshes.new_from_object(tmp.evaluated_get(bpy.context.evaluated_depsgraph_get())); o = bpy.data.objects.new(name, m); bpy.context.scene.collection.objects.link(o); o.shape_key_add(name='rest')
        else: keyed(o, k, evaluated(tmp)[0])
        bpy.data.objects.remove(tmp)
    straight(); return o


def keyed(o, k, points):
    """Has `o` at `points` when it is `k` of KEYS on its way."""
    key = o.shape_key_add(name=f'k{k}'); key.data.foreach_set('co', np.asarray(points).ravel())
    for j in range(1, KEYS + 1):
        key.value = 1.0 if j == k else 0.0; key.keyframe_insert('value', frame=1 + j * MOVE / KEYS)
    key.value = 0; key.keyframe_insert('value', frame=1)


def straight():
    """Shape keys go in straight lines from one to the next."""
    for action in bpy.data.actions:
        for layer in getattr(action, 'layers', []):
            for strip in layer.strips:
                for bag in strip.channelbags:
                    for curve in bag.fcurves:
                        for point in curve.keyframe_points: point.interpolation = 'LINEAR'


def collider(pose):
    bpy.context.scene.frame_start, bpy.context.scene.frame_end = 1, MOVE + SETTLE
    under = moving('body', 'helper-tights', lambda i: True, pose, lambda i: 0.004, 1)
    under.modifiers.new('c', 'COLLISION'); under.collision.thickness_outer = 0.004; under.collision.cloth_friction = 12


def garment(name, keep, pose, ease, pins, stiff, puff, levels=2, bend=0.6, mass=0.25, trims=()):
    """Cloth over the body, thrown into folds by moving into `pose`; `pins(p)` is how much of point `p` goes with the body; cut off beyond
    each of `trims`, a point at rest and the way that falls away."""
    clear(); collider(pose)
    o = moving(name, 'helper-tights', keep, pose, ease, levels)
    b = bmesh.new(); b.from_mesh(o.data)
    for at, way in trims: bmesh.ops.bisect_plane(b, geom=b.verts[:] + b.edges[:] + b.faces[:], plane_co=at, plane_no=way, dist=0.002, clear_outer=True); bmesh.ops.remove_doubles(b, verts=[v for v in b.verts if v.is_boundary], dist=0.005)
    b.to_mesh(o.data); b.free(); return draped(o, pins, stiff, puff, levels, bend, mass)


def draped(o, pins, stiff, puff, levels, bend, mass, thickness=0.005, shrink=0.0, frames=None):
    """The cloth `o` as it falls when its keys have run."""
    scene = bpy.context.scene; rest = np.array([v.co[:] for v in o.data.vertices])
    group = o.vertex_groups.new(name='pin'); held = 0
    for i, p in enumerate(rest):
        w = pins(p)
        if w > 0: group.add([i], w, 'REPLACE'); held += 1
    assert held, f'nothing holds the {o.name} up'
    c = o.modifiers.new('cloth', 'CLOTH'); s = c.settings
    s.quality = 6; s.mass = mass; s.air_damping = 2
    s.tension_stiffness = s.compression_stiffness = 30 * stiff; s.shear_stiffness = 12 * stiff; s.bending_stiffness = bend * stiff; s.bending_damping = 0.6
    s.tension_damping = s.compression_damping = 8; s.vertex_group_mass = 'pin'; s.pin_stiffness = 8
    s.shrink_min = shrink
    if puff: s.use_pressure = True; s.uniform_pressure_force = puff
    c.collision_settings.distance_min = 0.004; c.collision_settings.use_self_collision = True; c.collision_settings.self_distance_min = 0.004; c.collision_settings.collision_quality = 3
    c.point_cache.frame_start, c.point_cache.frame_end = 1, MOVE + SETTLE
    for f in range(1, (frames or MOVE + SETTLE) + 1): scene.frame_set(f)
    thick = o.modifiers.new('t', 'SOLIDIFY'); thick.thickness = thickness; thick.offset = 0
    soft = o.modifiers.new('s', 'SUBSURF'); soft.levels = soft.render_levels = 3 - levels
    p, n, t = evaluated(o)
    # Where each point was at rest, for the weave: the same modifiers on the cloth as it was cut.
    o.modifiers.remove(o.modifiers['cloth']); scene.frame_set(1); r = evaluated(o)[0]
    print(o.name, len(t), 'triangles', p.min(0).round(2), p.max(0).round(2), flush=True)
    return dict(points=p, normals=n, triangles=t, rest=r)


def remeshed(points, faces, thicker, voxel, rounds=3):
    """A closed, evened-out shell `thicker` outside a piece of body: a glove, a boot's liner."""
    clear(); points = np.asarray(points); o = mesh('r', points + normals(points, faces) * thicker, faces)
    b = bmesh.new(); b.from_mesh(o.data); bmesh.ops.holes_fill(b, edges=[e for e in b.edges if e.is_boundary], sides=0); b.to_mesh(o.data); b.free()
    r = o.modifiers.new('r', 'REMESH'); r.mode = 'VOXEL'; r.voxel_size = voxel; r.use_smooth_shade = True
    s = o.modifiers.new('s', 'SMOOTH'); s.iterations = rounds; s.factor = 0.5
    p, n, t = evaluated(o)
    return dict(points=p, normals=n, triangles=t, rest=p)


def turned(profile, steps=48):
    """A lathe about z of (radius, height) pairs."""
    a = np.linspace(0, 2 * np.pi, steps + 1)[:-1]; q = np.array(profile)
    p = np.stack([np.outer(q[:, 0], np.cos(a)), np.outer(q[:, 0], np.sin(a)), np.repeat(q[:, 1:2], steps, 1)], -1).reshape(-1, 3)
    f = [(k * steps + i, k * steps + (i + 1) % steps, (k + 1) * steps + (i + 1) % steps, (k + 1) * steps + i) for k in range(len(q) - 1) for i in range(steps)]
    return p, f


def solid(pieces, bevel=0.0, smooth=True, subdivide=0):
    """(points, faces) pairs as one part, their edges rounded."""
    clear(); ps, fs, n = [], [], 0
    for p, f in pieces: ps.append(np.asarray(p, float)); fs += [[i + n for i in q] for q in f]; n += len(p)
    o = mesh('solid', np.concatenate(ps), fs)
    for q in o.data.polygons: q.use_smooth = smooth
    if bevel: b = o.modifiers.new('b', 'BEVEL'); b.width = bevel; b.segments = 3; b.limit_method = 'ANGLE'; b.angle_limit = 0.6; b.harden_normals = False
    if subdivide: s = o.modifiers.new('s', 'SUBSURF'); s.levels = subdivide
    w = o.modifiers.new('w', 'WEIGHTED_NORMAL'); w.keep_sharp = True
    m = o.evaluated_get(bpy.context.evaluated_depsgraph_get()).to_mesh(); m.calc_loop_triangles()
    # Corner by corner: a hard edge has a normal for each side.
    p = np.empty(len(m.vertices) * 3); m.vertices.foreach_get('co', p); p = p.reshape(-1, 3)
    loops = np.empty(len(m.loops), np.int32); m.loops.foreach_get('vertex_index', loops); cn = np.array([c.vector[:] for c in m.corner_normals])
    t = np.empty(len(m.loop_triangles) * 3, np.int32); m.loop_triangles.foreach_get('loops', t)
    return dict(points=p[loops], normals=cn, triangles=t.reshape(-1, 3), rest=p[loops])


def box(centre, size, turn=np.eye(3)):
    c = np.array([[x, y, z] for z in (-0.5, 0.5) for y in (-0.5, 0.5) for x in (-0.5, 0.5)]) * size @ np.asarray(turn).T + centre
    return c, [(0, 2, 3, 1), (4, 5, 7, 6), (0, 1, 5, 4), (2, 6, 7, 3), (0, 4, 6, 2), (1, 3, 7, 5)]


def pipe(path, radius, steps=16):
    """A tube along `path`."""
    path = np.array(path, float); radius = np.broadcast_to(radius, len(path)); ps, side = [], None
    for i, p in enumerate(path):
        w = path[min(i + 1, len(path) - 1)] - path[max(i - 1, 0)]; w /= np.linalg.norm(w)
        side = np.cross(w, [0, 0, 1.0] if abs(w[2]) < 0.9 else [1.0, 0, 0]) if side is None else side - w * (side @ w); side /= np.linalg.norm(side); up = np.cross(w, side)
        a = np.linspace(0, 2 * np.pi, steps + 1)[:-1, None]; ps.append(p + radius[i] * (np.cos(a) * side + np.sin(a) * up))
    n = len(path); f = [(k * steps + i, k * steps + (i + 1) % steps, (k + 1) * steps + (i + 1) % steps, (k + 1) * steps + i) for k in range(n - 1) for i in range(steps)]
    return np.concatenate(ps), f + [tuple(range(steps))[::-1], tuple(range((n - 1) * steps, n * steps))]


def save(name, **parts):
    flat = {}
    for part, d in parts.items():
        for k, v in d.items(): flat[f'{part}.{k}'] = np.asarray(v, np.int32 if k == 'triangles' else np.float32)
    np.savez_compressed(f'{OUT}/{name}.npz', **flat); print('saved', name, flush=True)


# --- The people.
def limbs(i): return BONE[i].split('.')[0]


LEGS = ('pelvis', 'root', 'spine05', 'upperleg', 'lowerleg')
ARMS = ('shoulder', 'upperarm', 'lowerarm')
SKIING = {
    'root': [((1, 0, 0), 4)], 'spine04': [((1, 0, 0), 6)], 'spine02': [((1, 0, 0), 7)], 'neck02': [((1, 0, 0), 4)], 'head': [((1, 0, 0), 2)],
    'upperleg01.L': (0.02, -0.86, -0.50), 'upperleg01.R': (-0.02, -0.86, -0.50), 'lowerleg01.L': (-0.04, 0.20, -0.98), 'lowerleg01.R': (0.04, 0.20, -0.98),
    'foot.L': (0.02, -0.9, -0.42), 'foot.R': (-0.02, -0.9, -0.42),
    'upperarm01.L': (0.40, -0.40, -0.80), 'upperarm01.R': (-0.40, -0.40, -0.80), 'lowerarm01.L': (0.10, -0.96, -0.16), 'lowerarm01.R': (-0.10, -0.96, -0.16),
}
CLIMBING = {
    'root': [((1, 0, 0), 14)], 'spine03': [((1, 0, 0), 14)], 'neck02': [((1, 0, 0), -10)],
    'upperleg01.L': (0.08, -0.62, -0.78), 'upperleg01.R': (-0.07, 0.10, -0.99), 'lowerleg01.L': (0.02, 0.22, -0.97), 'lowerleg01.R': (-0.02, 0.38, -0.92),
    'foot.L': (0.02, -0.93, -0.36), 'foot.R': (-0.02, -0.80, -0.6),
    'upperarm01.L': (0.35, -0.30, -0.88), 'upperarm01.R': (-0.35, 0.10, -0.93), 'lowerarm01.L': (-0.10, -0.85, -0.45), 'lowerarm01.R': (-0.1, -0.6, -0.78),
}


def clothed(name, pose):
    """In winter clothes."""
    for side in 'LR': pose = B.fist(side, pose, 62)
    z = B.points[:, 2]
    trousers = garment('trousers', lambda i: limbs(i).startswith(LEGS) and z[i] > 0.12 and z[i] < 1.02, pose,
                       lambda i: 0.012 if z[i] > 0.93 else 0.032 if z[i] > 0.75 else 0.042, lambda p: 1.0 if p[2] > 0.915 else 0.6 if p[2] < 0.15 else 0.0, 1.6, 0.6)
    jacket = garment('jacket', lambda i: not limbs(i).startswith(('upperleg', 'lowerleg', 'foot', 'toe', 'head', 'neck03', 'neck02')) and z[i] > 0.80 and z[i] < 1.47, pose,
                     lambda i: 0.05 if limbs(i).startswith(ARMS) else 0.055, lambda p: 1.0 if p[2] > 1.40 and abs(p[0]) < 0.12 else 0.7 if abs(p[0]) > 0.415 else 0.0, 1.3, 1.2)
    parts = dict(trousers=trousers, jacket=jacket); posed = B.posed(pose)
    for side in 'LR':
        used, faces = cut('body', lambda i: BONE[i].endswith('.' + side) and BONE[i].startswith(('wrist', 'finger', 'metacarpal', 'lowerarm02')))
        glove = remeshed(posed[used], faces, 0.0075, 0.0035); parts[f'glove_{side}'] = glove
        used, faces = cut('body', lambda i: BONE[i].endswith('.' + side) and (BONE[i].startswith(('foot', 'toe')) or BONE[i].startswith('lowerleg') and z[i] < 0.32))
        parts[f'boot_{side}'] = remeshed(posed[used], faces, 0.024, 0.007, 8)
    # A helmet and goggles, over a covered face.
    used, faces = cut('body', lambda i: BONE[i] == '' or limbs(i) in ('head', 'neck03', 'neck02', 'neck01') or limbs(i).startswith(('jaw', 'oris', 'levator', 'risorius', 'temporalis', 'orbicularis', 'oculi', 'special', 'eye', 'tongue')))
    parts['mask'] = remeshed(posed[used], faces, 0.006, 0.006, 6)
    f = B.frames(pose)['head']; centre = f[:, :3] @ np.array([0, -0.022, 1.575]) + f[:, 3]; spin = f[:, :3]
    u = np.linspace(0, 2 * np.pi, 97)[:-1]; v = np.linspace(0.0, 1.0, 40); shell = []
    for q in v:
        # From the crown down to a rim that is high over the brow and low behind.
        rim = 1.62 + 0.42 * np.cos(u) ** 1 * -1 * -1; b = q * rim
        d = np.stack([np.sin(b) * np.sin(u), np.sin(b) * np.cos(u), np.cos(b)], -1); shell.append(d * np.array([0.112, 0.134, 0.125]) * (1 + 0.025 * np.exp(-((b - 0.75) / 0.12) ** 2)[:, None] * (np.abs(np.sin(u)) < 0.6)[:, None]))
    shell = np.concatenate(shell); k = len(u); faces = [(a * k + i, (a + 1) * k + i, (a + 1) * k + (i + 1) % k, a * k + (i + 1) % k) for a in range(len(v) - 1) for i in range(k)]
    clear(); o = mesh('helmet', shell @ spin.T + centre, faces); o.data.polygons.foreach_set('use_smooth', [True] * len(o.data.polygons)); t = o.modifiers.new('t', 'SOLIDIFY'); t.thickness = 0.014; t.offset = 1; b = o.modifiers.new('b', 'SUBSURF'); b.levels = 1
    p, n, tri = evaluated(o); parts['helmet'] = dict(points=p, normals=n, triangles=tri, rest=p)
    a = np.linspace(-1.15, 1.15, 33); w = np.linspace(-1, 1, 13); lens = np.array([[0.098 * np.sin(x), -0.112 * np.cos(x) - 0.018 * np.sqrt(max(0, 1 - y ** 4)), 0.012 + 0.040 * y * (1 - 0.25 * (x / 1.15) ** 2)] for y in w for x in a])
    lf = [(j * 33 + i, j * 33 + i + 1, (j + 1) * 33 + i + 1, (j + 1) * 33 + i) for j in range(12) for i in range(32)]
    parts['lens'] = solid([(lens @ spin.T + centre, lf)])
    rim = np.concatenate([lens[:33], lens[33:-33].reshape(-1, 33, 3)[:, -1], lens[-33:][::-1], lens[33:-33].reshape(-1, 33, 3)[::-1, 0]]); rim = np.concatenate([rim, rim[:1]]) * [1.02, 0.985, 1.04]
    strap = np.array([[0.121 * np.sin(x), -0.143 * np.cos(x), 0.012 - 0.01 * np.cos(x)] for x in np.linspace(1.1, 2 * np.pi - 1.1, 60)])
    parts['frame'] = solid([pipe(rim @ spin.T + centre, 0.0085, 12), pipe(strap @ spin.T + centre, 0.011, 8)])
    save(name, **parts, joints=dict(points=[B.joint('foot.L', pose), B.joint('foot.R', pose), B.joint('wrist.L', pose), B.joint('wrist.R', pose), B.joint('metacarpal2.L', pose, True), B.joint('metacarpal2.R', pose, True), B.joint('metacarpal4.L', pose, True), B.joint('metacarpal4.R', pose, True), centre, spin @ [0, -1, 0]]))


def ski():
    long, waist = 1.86, 0.104; s = np.linspace(0, 1, 121); rows = []
    for q in s:
        y = 0.80 - long * q  # tail at +y, tip ahead at -y
        half = 0.5 * (waist + 0.034 * (2 * q - 1) ** 2 * (1.15 if q > 0.5 else 0.8))
        end = min(q / 0.045, 1) if q < 0.5 else min((1 - q) / 0.085, 1); half *= np.sqrt(max(1 - (1 - end) ** 2, 0.0004))
        lift = 0.085 * max((q - 0.80) / 0.2, 0) ** 2.1 + 0.03 * max((0.10 - q) / 0.10, 0) ** 2 + 0.004 * np.sin(np.pi * np.clip((q - 0.1) / 0.7, 0, 1))
        thick = 0.004 + 0.014 * np.sin(np.pi * np.clip(q, 0, 1)) ** 0.8
        rows.append([[-half, y, lift], [half, y, lift], [half, y, lift + 0.35 * thick], [0.86 * half, y, lift + thick], [-0.86 * half, y, lift + thick], [-half, y, lift + 0.35 * thick]])
    p = np.array(rows).reshape(-1, 3); n = len(s)
    ring = lambda js: [(k * 6 + j, k * 6 + (j + 1) % 6, (k + 1) * 6 + (j + 1) % 6, (k + 1) * 6 + j) for k in range(n - 1) for j in js]
    ends = [tuple(range(6))[::-1], tuple(range((n - 1) * 6, n * 6))]
    parts = dict(top=solid([(p, ring([3]))]), edge=solid([(p, ring([1, 2, 4, 5]) + ends)]), base=solid([(p, ring([0]))]))
    z = 0.020
    toe = [box((0, -0.175, z + 0.012), (0.075, 0.12, 0.016)), box((0, -0.205, z + 0.040), (0.066, 0.050, 0.044)), box((0.034, -0.165, z + 0.044), (0.014, 0.05, 0.022), np.array([[1, 0.4, 0], [-0.4, 1, 0], [0, 0, 1]])), box((-0.034, -0.165, z + 0.044), (0.014, 0.05, 0.022), np.array([[1, -0.4, 0], [0.4, 1, 0], [0, 0, 1]])),
           box((0, 0.165, z + 0.010), (0.062, 0.16, 0.014)), box((0, 0.195, z + 0.045), (0.056, 0.075, 0.066)), box((0, 0.232, z + 0.085), (0.030, 0.085, 0.014), np.array([[1, 0, 0], [0, 0.94, -0.34], [0, 0.34, 0.94]]))]
    parts['binding'] = solid(toe, bevel=0.004)
    parts['brake'] = solid([pipe([(x, 0.10, z + 0.01), (x * 1.32, 0.13, z + 0.02), (x * 1.34, 0.26, z + 0.050)], 0.0028, 10) for x in (-0.045, 0.045)])
    save('ski', **parts)


def pole():
    """Its grip at the origin, its tip down -z."""
    shaft = solid([pipe([(0, 0, -0.03), (0, 0, -0.70), (0, 0, -1.06)], [0.0082, 0.0082, 0.0062], 24)])
    grip = solid([turned([(0.0, 0.075), (0.012, 0.074), (0.019, 0.066), (0.020, 0.055), (0.0150, 0.040), (0.0165, 0.025), (0.0150, 0.012), (0.0168, -0.004), (0.0152, -0.018), (0.0165, -0.032), (0.0150, -0.046), (0.0170, -0.058), (0.0125, -0.075), (0.0085, -0.085)], 28)], subdivide=1)
    basket = solid([turned([(0.007, -0.995), (0.012, -1.0), (0.045, -1.006), (0.048, -1.010), (0.045, -1.013), (0.012, -1.010), (0.007, -1.03)], 36), turned([(0.0062, -1.03), (0.0055, -1.06), (0.0015, -1.085), (0, -1.086)], 16)])
    a = np.linspace(0, 1, 30); strap = np.stack([0.032 * np.sin(2 * np.pi * a), 0.012 + 0.03 * np.sin(np.pi * a), 0.06 - 0.17 * np.sin(np.pi * a) ** 0.8], -1)
    save('pole', shaft=shaft, grip=grip, basket=basket, strap=solid([pipe(strap, 0.0055, 8)]))


def loft(rows):
    """A skin through rows of as many points each."""
    n, k = len(rows), len(rows[0])
    return np.concatenate([np.asarray(r, float) for r in rows]), [(a * k + i, a * k + i + 1, (a + 1) * k + i + 1, (a + 1) * k + i) for a in range(n - 1) for i in range(k - 1)]


def blade(path, high, thick, steps=14):
    """A flat lever along `path`, `high` and `thick` at each point of it."""
    path = np.array(path, float); w = np.gradient(path, axis=0); w /= np.linalg.norm(w, axis=1, keepdims=True); up = np.array([0, 0, 1.0]) - w * w[:, 2:]; up /= np.linalg.norm(up, axis=1, keepdims=True); side = np.cross(w, up); a = np.linspace(0, 2 * np.pi, steps + 1)[:-1]
    p = path[:, None] + 0.5 * (np.array(high)[:, None, None] * up[:, None] * np.cos(a)[:, None] + np.array(thick)[:, None, None] * side[:, None] * np.sin(a)[:, None]); n = len(path)
    return p.reshape(-1, 3), [(k * steps + i, k * steps + (i + 1) % steps, (k + 1) * steps + (i + 1) % steps, (k + 1) * steps + i) for k in range(n - 1) for i in range(steps)] + [tuple(range(steps))[::-1], tuple(range((n - 1) * steps, n * steps))]


def cockpit(bar, grip, lever, thick):
    """What the hands of a bike work: levers, the clamps and pots they turn in, and ribbed grips from `grip[0]` to `grip[1]` along `bar`;
    `lever` where it is held, where it ends and how far ahead of the bar it lies."""
    out = {}; at = lambda x, y=0.0, z=0.0: bar(x) + np.array([0, y, z]); sides = (1, -1); a, b, far = lever; k = thick / 0.0175
    t = np.linspace(0, 1, 15); run = lambda s: [at(s * (a + (b - a) * q), -far * (0.72 + 0.34 * np.sin(np.pi * min(q * 1.25, 1)) - 0.10 * q), -0.003 - 0.004 * q) for q in t]
    out['levers'] = solid([blade(run(s), k * (0.0165 - 0.0045 * t + 0.0060 * np.exp(-((t - 0.965) / 0.03) ** 2)), k * (0.0085 - 0.002 * t + 0.0085 * np.exp(-((t - 0.965) / 0.03) ** 2))) for s in sides], subdivide=1)
    pots = [q for s in sides for q in (pipe([at(s * (a - 0.018)), at(s * (a + 0.006))], 0.021 * k, 20), box(at(s * (a - 0.004), -0.45 * far), (0.022 * k, 0.75 * far, 0.017 * k)), pipe([at(s * (a - 0.006), 0.020 * k, 0.010), at(s * (a - 0.006), 0.020 * k, -0.012)], 0.0035, 6), pipe([at(s * (a + 0.002), -0.76 * far, 0.013 * k), at(s * (a + 0.002), -0.76 * far, -0.016 * k)], 0.0055 * k, 12))]
    for s in sides[1:] if thick > 0.017 else sides: pots += [*([box(at(s * (a - 0.030), -0.022, 0.024 * k), (0.056 * k, 0.034 * k, 0.026 * k)), box(at(s * (a - 0.030), -0.022, 0.039 * k), (0.060 * k, 0.038 * k, 0.005))] if thick > 0.017 else [pipe([at(s * (a + 0.010 - q), -0.030 + 0.25 * max(q - 0.03, 0), 0.012 - 0.1 * q) for q in (0.0, 0.004, 0.012, 0.055, 0.075, 0.082, 0.084)], [0.007, 0.0115, 0.013, 0.013, 0.0115, 0.008, 0.004], 18)])] + [pipe([at(s * (a - 0.030 + 0.021 * e), -0.022, 0.040 * k), at(s * (a - 0.030 + 0.021 * e), -0.022, 0.0445 * k)], 0.0032, 6) for e in sides if thick > 0.017]
    if thick > 0.017: pots += [pipe([at(-0.268), at(-0.283)], 0.0275, 24), box(at(-0.276, -0.026, -0.004), (0.015, 0.030, 0.022)), box(at(0.222, 0.004, 0.006), (0.020, 0.040, 0.040)), pipe([at(0.222, 0.026, 0.012), at(0.222, 0.030, 0.012)], 0.007, 14)]
    out['pots'] = solid(pots, bevel=0.0022)
    x = np.concatenate([[grip[0], grip[0] + 0.004, grip[0] + 0.005], np.linspace(grip[0] + 0.006, grip[1] - 0.006, 130), [grip[1] - 0.005, grip[1] - 0.003, grip[1]]]); r = np.full(len(x), thick); r[3:-3] += 0.0011 * (np.mod((x[3:-3] - grip[0]) / 0.0052, 1) < 0.55) * (np.abs(x[3:-3] - np.mean(grip)) < 0.42 * np.ptp(grip)); r[:3] = [thick * 1.45, thick * 1.5, thick * 1.05]; r[-3:] = [thick * 1.12, thick * 1.2, thick * 1.1]
    out['grips'] = solid([pipe([bar(s * q) for q in x], r, 26) for s in sides]); return out


def pack():
    """A climber's sack, its back at y = 0 and its middle at 0."""
    def bag(centre, size, sag=0.0):
        u = np.linspace(0, 2 * np.pi, 49)[:-1]; v = np.linspace(0, np.pi, 25); e = 0.45; power = lambda q: np.sign(q) * np.abs(q) ** e
        p = np.array([[power(np.sin(b)) * power(np.cos(a)) * size[0] / 2, power(np.sin(b)) * power(np.sin(a)) * size[1] / 2 * (1 + sag * np.cos(b)), -power(np.cos(b)) * size[2] / 2] for b in v for a in u]) + centre
        return p, [(k * 48 + i, k * 48 + (i + 1) % 48, (k + 1) * 48 + (i + 1) % 48, (k + 1) * 48 + i) for k in range(24) for i in range(48)]
    strap = lambda x: pipe([(x, -0.03, 0.20), (x * 1.05, -0.12, 0.26), (x * 1.1, -0.26, 0.16), (x * 1.15, -0.25, -0.02), (x * 1.3, -0.06, -0.16)], 0.017, 10)
    save('pack', bag=solid([bag((0, 0.12, 0), (0.33, 0.24, 0.62), -0.15)], subdivide=1), lid=solid([bag((0, 0.12, 0.34), (0.31, 0.26, 0.14)), bag((0, 0.27, -0.06), (0.24, 0.10, 0.36))], subdivide=1),
         straps=solid([strap(0.12), strap(-0.12)] + [pipe([(x, 0.0, -0.18), (x, 0.253, -0.16), (x, 0.262, 0.0), (x, 0.255, 0.22), (x, 0.10, 0.425)], 0.008, 8) for x in (-0.10, 0.10)]), mat=solid([pipe([(-0.24, 0.14, -0.38), (0.24, 0.14, -0.38)], 0.065, 28)]))


def sledge():
    """A snow machine for two, its bars over the origin, its nose towards -y, the snow at 0."""
    # Half widths, heights of the top and of the lower edge, and how square it is, from the bars to the nose.
    spine = [(0.10, 0.17, 0.93, 0.62, 2.2), (-0.05, 0.25, 0.92, 0.50, 2.4), (-0.25, 0.31, 0.86, 0.40, 2.8), (-0.50, 0.335, 0.78, 0.34, 3.0), (-0.75, 0.31, 0.69, 0.30, 2.8), (-0.95, 0.25, 0.60, 0.29, 2.5), (-1.10, 0.17, 0.51, 0.30, 2.2), (-1.18, 0.06, 0.43, 0.33, 2.0)]
    y = np.linspace(0, len(spine) - 1, 60); a = np.stack([np.interp(y, range(len(spine)), [q[i] for q in spine]) for i in range(5)], 1)
    k = np.ones(7) / 7; a = np.stack([np.convolve(np.pad(a[:, i], 3, mode='edge'), k, 'valid') for i in range(5)], 1)
    def ring(row, u0, u1, out=0.0, n=41):
        u = np.linspace(u0, u1, n); yy, w, top, low, p = row; c, q = np.sin(u), np.cos(u)
        crease = 0.012 * np.exp(-((np.abs(u) - 0.42) / 0.05) ** 2) - 0.014 * np.exp(-((np.abs(u) - 0.95) / 0.09) ** 2)
        x = (w + out + crease) * np.sign(c) * np.abs(c) ** (2 / p); z = low + (top + out + crease - low) * np.maximum(q, 0) ** (2 / p)
        return np.stack([x, np.full(n, yy), z], -1)
    turned_out = lambda q: (q[0], [f[::-1] for f in q[1]])
    parts = dict(hood=solid([turned_out(loft([ring(r, -np.pi / 2, np.pi / 2) for r in a]))]))
    parts['panel'] = solid([turned_out(loft([ring(r, s0 * 1.05, s0 * 1.42, 0.006, 9)[::s0] for r in a[10:46]])) for s0 in (1, -1)] + [turned_out(loft([ring(r, -0.07 - 0.10 * (1 - i / 22), 0.07 + 0.10 * (1 - i / 22), 0.006, 11) for i, r in enumerate(a[30:52])]))], bevel=0.0)
    parts['vents'] = solid([box((x, yy, zz), (0.10, 0.035, 0.012), np.array([[1, 0, 0.2 * np.sign(x)], [0, 0.93, 0.35], [-0.2 * np.sign(x), -0.35, 0.93]])) for x in (-0.14, 0.14) for yy, zz in ((-0.28, 0.862), (-0.36, 0.838), (-0.44, 0.813))], bevel=0.004)
    u = np.linspace(-1, 1, 31)
    parts['screen'] = solid([loft([np.stack([(0.19 + 0.05 * q) * u, -0.12 + 0.16 * q - 0.13 * (1 - u ** 2), 0.90 + 0.17 * q - 0.06 * u ** 2 * q], -1) for q in np.linspace(0, 1, 12)])])
    parts['lamps'] = solid([loft([np.stack([side * (0.05 + 0.10 * v), np.full(9, -1.06 - 0.02 * q) + 0.35 * v ** 2 * 0.3, 0.585 - 0.075 * q - 0.04 * v], -1) for q in np.linspace(0, 1, 5)]) for side in (1, -1) for v in [np.linspace(0, 1, 9)]])
    bar = lambda x: (x, 0.02 + 0.10 * abs(x) ** 1.5, 1.0 + 0.05 * abs(x))
    steel = [pipe([bar(x) for x in np.linspace(-0.40, 0.40, 13)], 0.0115), pipe([(0, 0.02, 0.86), (0, 0.02, 1.0)], 0.03)]
    parts['bar'] = solid(steel + [pipe([(x * 0.27, -0.005, 1.015), (x * 0.36, -0.045, 1.01), (x * 0.40, -0.03, 1.005)], 0.0055, 8) for x in (-1, 1)])
    parts['grips'] = solid([pipe([bar(x * 0.285), bar(x * 0.405)], 0.0185) for x in (-1, 1)] + [box((x * 0.24, 0.02, 1.018), (0.05, 0.045, 0.05)) for x in (-1, 1)] + [box((0, 0.0, 1.035), (0.13, 0.05, 0.075))], bevel=0.006)
    skis = []
    for x in (-0.50, 0.50):
        rows = [[(x + q * 0.075 * min(1, (1 - t) / 0.12 + 0.35), 0.10 - 1.35 * t, 0.012 + 0.20 * max((t - 0.72) / 0.28, 0) ** 1.8 + up) for q, up in ((-1, 0), (-1, 0.02), (-0.35, 0.02), (-0.2, 0.05), (0.2, 0.05), (0.35, 0.02), (1, 0.02), (1, 0), (-1, 0))] for t in np.linspace(0, 1, 40)]
        skis += [loft(rows), pipe([(x, -1.0, 0.05), (x, -1.12, 0.20), (x, -1.24, 0.22)], 0.011, 10), box((x, -0.52, 0.09), (0.05, 0.16, 0.10))]
    parts['skis'] = solid(skis, bevel=0.004)
    parts['arms'] = solid([q for x in (-1, 1) for q in (pipe([(x * 0.49, -0.52, 0.12), (x * 0.45, -0.50, 0.40)], 0.022), pipe([(x * 0.47, -0.55, 0.20), (x * 0.20, -0.70, 0.36)], 0.014), pipe([(x * 0.47, -0.50, 0.20), (x * 0.20, -0.30, 0.36)], 0.014), pipe([(x * 0.45, -0.50, 0.36), (x * 0.18, -0.55, 0.50)], 0.013), pipe([(x * 0.40, -0.50, 0.24), (x * 0.24, -0.48, 0.58)], 0.030))])
    parts['seat'] = solid([loft([[(q * 0.17 * w, yy, 0.70 + 0.10 * up - 0.03 * abs(q) ** 3) for q in np.linspace(-1, 1, 13)] for yy, w, up in zip(np.linspace(0.12, 1.3, 14), np.linspace(0.75, 1.1, 14), np.linspace(0.0, 1.0, 14) ** 2)]), box((0, 0.72, 0.52), (0.36, 1.2, 0.30)), box((-0.31, 0.45, 0.30), (0.16, 1.3, 0.02)), box((0.31, 0.45, 0.30), (0.16, 1.3, 0.02))], bevel=0.01)
    save('sledge', **parts)


def tow():
    """An air tube in a cloth cover to be towed on, the snow at 0, its rider's hips 0.40 m ahead of the origin; and the bar he holds, its
    cords and the first 15 m of the rope."""
    a = np.linspace(0, 2 * np.pi, 361); u = np.linspace(0, 2 * np.pi, 57); r = np.random.default_rng(3)
    waves = sum(w * np.cos(k * a[:, None] + r.uniform(0, 6.3)) for k, w in zip((23, 37, 51, 64, 83, 97), r.uniform(0.6, 1.2, 6)))
    # Pulled tight over the outside and puckered where it is sewn in inside; a little longer than wide, its nose turned up.
    def skin(out, u, a, waves):
        inner = np.exp(-((u - np.pi) / 1.0) ** 2); high = 0.115 + out + 0.0016 * waves * (0.15 + 1.6 * inner) - 0.006 * np.exp(-((u - 2.2) / 0.06) ** 2)
        round_ = np.stack([np.cos(a), -np.sin(a)], -1); nose = np.maximum(np.sin(a), 0) ** 3
        c = round_ * [0.255, 0.50] + [0, -0.68]; d = np.cos(u) * high
        return np.stack([c[:, 0] + round_[:, 0] * d, c[:, 1] + round_[:, 1] * d, 0.118 + np.sin(u) * high * 0.96 + 0.07 * nose], -1)
    rows = lambda out, us, aa: loft([skin(out, v, aa, np.interp(aa, a, waves[:, 0])) for v in us])
    band = lambda m: rows(0.003, np.linspace(-0.5, 3.0, 40), np.linspace(m - 0.055, m + 0.055, 9))
    parts = dict(cover=solid([rows(0, u[::-1], a)]), trim=solid([band(m) for m in (0.35, 1.05, np.pi / 2 + 0.35, np.pi - 0.35, np.pi + 0.6, -0.6)] + [rows(0.004, np.linspace(-0.75, -0.25, 9), a)]))
    t = np.linspace(0, 2 * np.pi, 73); parts['floor'] = solid([loft([np.stack([0.25 * q * np.cos(t), -0.68 - 0.50 * q * np.sin(t), np.full(73, 0.085 + 0.05 * q ** 4)], -1) for q in np.linspace(0.02, 1, 12)])])
    left, right = np.array([0.13, -0.765, 0.626]), np.array([-0.13, -0.735, 0.554]); way = (left - right) / np.linalg.norm(left - right); mid = (left + right) / 2; end = lambda x: mid + way * x
    ahead = np.array([0.0, -1.0, -0.06]); ring = mid + 0.16 * ahead + [0.01, 0, 0.0]
    parts['bar'] = solid([pipe([end(-0.235), end(0.235)], 0.0135, 24)]); parts['tape'] = solid([pipe([end(-0.05), end(0.03)], 0.0146, 24)])
    parts['ends'] = solid([pipe([end(x * 0.205), end(x * 0.235), end(x * 0.25) + 0.012 * ahead, end(x * 0.255) + 0.035 * ahead], (0.0165, 0.017, 0.015, 0.009), 16) for x in (-1, 1)])
    knot = lambda c, size: pipe([c + [size * np.cos(q) * (1 + 0.3 * np.cos(3 * q)), size * 0.7 * np.sin(3 * q), size * np.sin(q)] for q in np.linspace(0, 6.3, 40)], 0.0028, 8)
    far = ring + 0.35 * ahead; end_ = far + 14.7 * np.array([0.0, -1.0, 0.03])
    line = [far + (end_ - far) * q + [0, 0, -0.25 * 4 * q * (1 - q)] for q in np.linspace(0, 1, 40)]
    parts['cords'] = solid([pipe([end(x * 0.253) + 0.032 * ahead, end(x * 0.12) + 0.10 * ahead, ring], 0.0026, 8) for x in (-1, 1)] + [knot(ring, 0.010), knot(ring + 0.07 * ahead, 0.012), knot(far, 0.011)]
        + [pipe([ring + [q * 0.004, 0, 0], ring + 0.10 * ahead + [q * 0.007, 0, 0], ring + 0.20 * ahead], 0.0026, 8) for q in (-1, 1)] + [pipe([ring + 0.18 * ahead, far], 0.0062, 12), pipe(line, 0.0032, 8), pipe([ring, ring + [0.03, 0.02, -0.05], ring + [0.045, 0.05, -0.12]], 0.0024, 8)])
    save('tow', **parts)


def sheet(rows, thick=0.004, subdivide=2, folds=0.0):
    """A moulded plate through rows of points, `thick` metres."""
    clear(); p, f = loft(rows); o = mesh('sheet', p, f)
    for q in o.data.polygons: q.use_smooth = True
    s = o.modifiers.new('s', 'SUBSURF'); s.levels = subdivide; t = o.modifiers.new('t', 'SOLIDIFY'); t.thickness = thick; t.offset = 0; b = o.modifiers.new('b', 'BEVEL'); b.width = thick * 0.3; b.segments = 2; b.angle_limit = 0.8
    p, n, t = evaluated(o)
    return dict(points=p, normals=n, triangles=t, rest=p)


def both(d):
    """A part and its mirror image across x = 0."""
    flip = np.array([-1, 1, 1]); return joined([d, dict(points=d['points'] * flip, normals=d['normals'] * flip, triangles=d['triangles'][:, ::-1], rest=d['rest'] * flip)])


def joined(ds):
    at = np.cumsum([0] + [len(d['points']) for d in ds])
    return {k: np.concatenate([d[k] + (at[i] if k == 'triangles' else 0) for i, d in enumerate(ds)]) for k in ('points', 'normals', 'triangles', 'rest')}


def wheel(name, radius, width, rim, knobs, spokes, disc, hub):
    """A wheel about x at the origin: `knobs` gives a row's place across the tread (-1 to 1), its count, and a knob's size along, across and up."""
    lathe = lambda profile, steps=120: (lambda q: (q[0][:, [2, 0, 1]], q[1]))(turned(profile, steps)); wide = width / 2
    a = np.linspace(-2.45, 2.45, 25); tall = (radius - rim) * 0.5; tyre = [(rim + tall + tall * np.cos(q), wide * np.sin(q)) for q in a]
    blocks = []
    for across, count, along, side, up in knobs:
        q = across * 1.5; r = rim + tall + tall * np.cos(q); x = wide * np.sin(q); out = np.array([np.sin(q) * tall / wide, np.cos(q)]); out /= np.linalg.norm(out)
        for k in range(count):
            t = 2 * np.pi * (k + 0.5 * (abs(across) > 0.3) + 0.25 * (across > 0)) / count; radial = np.array([0, np.cos(t), np.sin(t)]); way = np.array([0, -np.sin(t), np.cos(t)])
            normal = np.array([out[0], 0, 0]) + out[1] * radial; turn = np.stack([np.cross(way, normal), way, normal], 1)
            c, f = box(np.zeros(3), (side, along, up + 0.006)); c[:, :2] *= np.where(c[:, 2:] > 0, 0.86, 1.0); blocks.append((c @ turn.T + np.array([x, 0, 0]) + r * radial + normal * (up / 2 - 0.003), f))
    parts = dict(tyre=joined([solid([lathe(tyre)]), solid(blocks)]))
    parts['rim'] = solid([lathe([(rim - 0.002, -wide * 0.62), (rim + 0.006, -wide * 0.66), (rim + 0.006, -wide * 0.55), (rim - 0.012, -wide * 0.35), (rim - 0.016, 0), (rim - 0.012, wide * 0.35), (rim + 0.006, wide * 0.55), (rim + 0.006, wide * 0.66), (rim - 0.002, wide * 0.62), (rim - 0.024, wide * 0.36), (rim - 0.028, 0), (rim - 0.024, -wide * 0.36), (rim - 0.002, -wide * 0.62)])])
    lines = []
    for k in range(spokes):
        t = 2 * np.pi * k / spokes; s = 1 if k % 2 else -1; lean = 0.55 * (1 if k % 4 < 2 else -1)
        lines.append(pipe([(s * hub[1], hub[0] * np.cos(t + lean), hub[0] * np.sin(t + lean)), (s * 0.004, (rim - 0.02) * np.cos(t), (rim - 0.02) * np.sin(t))], 0.0016 if radius > 0.34 and width > 0.07 else 0.0011, 6))
    parts['spokes'] = solid(lines)
    parts['hub'] = solid([lathe([(0.012, -hub[1] - 0.03), (hub[0], -hub[1] - 0.004), (hub[0], -hub[1] + 0.004), (hub[0] * 0.6, -hub[1] * 0.6), (hub[0] * 0.6, hub[1] * 0.6), (hub[0], hub[1] - 0.004), (hub[0], hub[1] + 0.004), (0.012, hub[1] + 0.03)], 40)])
    ring = [(disc * 0.72, -0.0015), (disc, -0.0015), (disc, 0.0015), (disc * 0.72, 0.0015), (disc * 0.72, -0.0015)]; p, f = lathe(ring, 72)
    p[:, 1:] *= (1 + 0.022 * np.cos(12 * np.arctan2(p[:, 2], p[:, 1])))[:, None]; p[:, 0] += hub[1] + 0.022
    parts['disc'] = solid([(p, f)] + [pipe([(hub[1] + 0.022, 0.4 * disc * np.cos(t), 0.4 * disc * np.sin(t)), (hub[1] + 0.022, 0.76 * disc * np.cos(t + 0.35), 0.76 * disc * np.sin(t + 0.35))], 0.004, 6) for t in np.linspace(0, 2 * np.pi, 7)[:-1]])
    save(name, **parts)


def coil(a, b, radius, thick, turns):
    a, b = np.array(a, float), np.array(b, float); w = (b - a) / np.linalg.norm(b - a); u = np.cross(w, [1.0, 0, 0]); u /= np.linalg.norm(u); v = np.cross(w, u); t = np.linspace(0, 1, turns * 14)
    return pipe([a + (b - a) * q + radius * (np.cos(2 * np.pi * turns * q) * u + np.sin(2 * np.pi * turns * q) * v) for q in t], thick, 8)


def moto_bar(x): return np.array([x, 0.055 * max(abs(x) - 0.17, 0) / 0.235, 0.105 + 0.085 * smooth((abs(x) - 0.06) / 0.14)])


def cycle_bar(x): return np.array([x, -0.04 + 0.05 * max(abs(x) - 0.06, 0) / 0.33, 0.055 + 0.03 * smooth((abs(x) - 0.04) / 0.10)])


def grip_at(bike):
    """The middle of a bike's left grip and the way it runs outwards, in the bike's frame."""
    bar, top = dict(moto=(moto_bar, (0, -0.353, 1.006)), cycle=(cycle_bar, (0, -0.372, 0.95)))[bike]; return bar(0.345) + top, bar(0.40) - bar(0.30)


def moto():
    """A motocross bike over the origin on the ground, nose towards -y: the parts that turn with its bars apart (moto_steer), from the
    top of its steering, and its wheels about their axles (moto_front, moto_rear)."""
    knob = lambda n, l, s, u: [(0, n, l, s, u), (0.42, n, l, s * 0.8, u), (-0.42, n, l, s * 0.8, u), (0.80, n, l, s * 0.7, u), (-0.80, n, l, s * 0.7, u)]
    wheel('moto_front', 0.335, 0.082, 0.272, knob(36, 0.024, 0.017, 0.013), 36, 0.13, (0.032, 0.045)); wheel('moto_rear', 0.325, 0.116, 0.245, knob(30, 0.026, 0.026, 0.016), 36, 0.115, (0.055, 0.05))
    p = {}
    # Plastics: tank and seat in one line, wings beside the tank, panels, and the tail.
    row = lambda y, half, top, low, n=9: [(half * np.sin(q), y, low + (top - low) * max(np.cos(q), 0) ** 0.6) for q in np.linspace(-np.pi / 2, np.pi / 2, n)]
    p['seat'] = solid([loft([row(y, w, t, l)[::-1] for y, w, t, l in ((-0.26, 0.055, 0.985, 0.93), (-0.18, 0.075, 0.975, 0.90), (0.0, 0.085, 0.955, 0.88), (0.18, 0.105, 0.945, 0.86), (0.36, 0.115, 0.955, 0.86), (0.54, 0.095, 0.975, 0.89), (0.62, 0.06, 0.965, 0.91))])], subdivide=2)
    p['tank'] = solid([loft([row(y, w, t, l)[::-1] for y, w, t, l in ((-0.36, 0.07, 0.99, 0.84), (-0.30, 0.10, 1.005, 0.80), (-0.20, 0.115, 0.985, 0.78), (-0.08, 0.10, 0.955, 0.78), (0.04, 0.085, 0.92, 0.80))]), pipe([(0, -0.24, 0.98), (0, -0.24, 1.025)], 0.030, 24)], subdivide=1)
    wing = sheet([[(0.105, y0, z0) , (0.150, y1, z1), (0.178, y2, z2), (0.165, y3, z3)] for (y0, z0, y1, z1, y2, z2, y3, z3) in ((0.10, 0.90, 0.06, 0.86, 0.02, 0.82, -0.02, 0.79), (-0.08, 0.955, -0.12, 0.89, -0.16, 0.80, -0.18, 0.73), (-0.26, 0.985, -0.30, 0.90, -0.33, 0.77, -0.33, 0.65), (-0.40, 0.955, -0.43, 0.87, -0.45, 0.74, -0.43, 0.60), (-0.50, 0.89, -0.51, 0.82, -0.50, 0.72, -0.47, 0.62))])
    side = sheet([[(0.095, y, t), (0.135, y + 0.01, (t + l) / 2), (0.120, y + 0.02, l)] for y, t, l in ((0.10, 0.88, 0.62), (0.24, 0.89, 0.60), (0.40, 0.90, 0.66), (0.56, 0.915, 0.74), (0.66, 0.92, 0.82))])
    p['wings'] = both(wing); p['panels'] = both(side)
    across = [(-1, -0.045), (-0.94, -0.015), (-0.75, 0.0), (-0.52, 0.006), (-0.47, 0.001), (-0.36, 0.001), (-0.31, 0.011), (0, 0.014), (0.31, 0.011), (0.36, 0.001), (0.47, 0.001), (0.52, 0.006), (0.75, 0.0), (0.94, -0.015), (1, -0.045)]
    p['tail'] = sheet([[(w * u, y, z + up) for u, up in across] for y, z, w in ((0.44, 0.935, 0.11), (0.60, 0.945, 0.115), (0.78, 0.965, 0.10), (0.94, 0.995, 0.085), (1.05, 1.03, 0.06))])
    # Frame, swing arm, pegs.
    p['frame'] = solid([q for s in (1, -1) for q in (pipe([(0.035 * s, -0.37, 0.93), (0.115 * s, -0.20, 0.80), (0.125 * s, 0.0, 0.66), (0.115 * s, 0.14, 0.50), (0.10 * s, 0.14, 0.36)], [0.03, 0.034, 0.03, 0.03, 0.022], 12), pipe([(0.03 * s, -0.37, 0.86), (0.05 * s, -0.27, 0.52), (0.09 * s, -0.20, 0.28), (0.10 * s, 0.14, 0.27), (0.10 * s, 0.16, 0.40)], 0.016, 12),
        pipe([(0.07 * s, 0.05, 0.80), (0.08 * s, 0.40, 0.86), (0.06 * s, 0.66, 0.90)], 0.012, 10), pipe([(0.10 * s, 0.14, 0.45), (0.08 * s, 0.45, 0.83)], 0.011, 10))] + [pipe([(0, -0.385, 0.82), (0, -0.355, 1.0)], 0.036, 20)])
    p['arm'] = solid([q for s in (1, -1) for q in (loft([[(x * s, y, z)[:3] for x, z in ((a - w, c - h), (a + w, c - h), (a + w, c + h), (a - w, c + h), (a - w, c - h))][::s] for y, a, c, w, h in ((0.12, 0.085, 0.42, 0.018, 0.045), (0.35, 0.095, 0.39, 0.016, 0.040), (0.60, 0.098, 0.35, 0.014, 0.032), (0.80, 0.098, 0.33, 0.014, 0.028))]), box((0.098 * s, 0.76, 0.33), (0.034, 0.10, 0.07)))] + [box((0, 0.24, 0.42), (0.17, 0.09, 0.06))], bevel=0.004)
    p['pegs'] = solid([q for s in (1, -1) for q in ([box((0.21 * s, 0.10, 0.375), (0.10, 0.052, 0.012)), pipe([(0.12 * s, 0.10, 0.36), (0.16 * s, 0.10, 0.37)], 0.012, 10)] + [box((0.21 * s + dx, 0.10 + dy, 0.386), (0.006, 0.006, 0.014)) for dx in np.linspace(-0.042, 0.042, 6) for dy in (-0.023, 0.023)])] + [pipe([(-0.13, 0.05, 0.36), (-0.15, -0.10, 0.34), (-0.17, -0.12, 0.345)], 0.007, 8), pipe([(0.13, 0.05, 0.37), (0.145, -0.09, 0.36), (0.17, -0.10, 0.365)], 0.007, 8)])
    # The engine: cases with round covers, a finned barrel, hoses, radiators.
    turn_x = lambda q, at: (q[0][:, [2, 0, 1]] + at, q[1])
    p['cases'] = solid([box((0, -0.02, 0.38), (0.20, 0.34, 0.20)), box((0, 0.06, 0.48), (0.16, 0.18, 0.12))], bevel=0.03, subdivide=1)
    p['covers'] = solid([turn_x(turned([(0.0, 0.040), (0.075, 0.040), (0.085, 0.032), (0.09, 0.0), (0.0, 0.0)], 40), (0.10, -0.07, 0.38)), turn_x(turned([(0.0, -0.045), (0.085, -0.045), (0.098, -0.035), (0.10, 0.0), (0.0, 0.0)], 40), (-0.10, 0.0, 0.38))] + [turn_x(turned([(0, 0.006), (0.006, 0.006), (0.0075, 0), (0, 0)], 6), (0.10 + 0.034, -0.07 + 0.078 * np.cos(a), 0.38 + 0.078 * np.sin(a))) for a in np.linspace(0, 2 * np.pi, 9)[:-1]])
    lean = np.array([[1, 0, 0], [0, np.cos(0.12), np.sin(0.12)], [0, -np.sin(0.12), np.cos(0.12)]])
    p['barrel'] = solid([box(np.array([0, -0.09, 0.52]) + lean @ np.array([0, 0, 0.022 * k]), (0.15, 0.17, 0.010), lean) for k in range(6)] + [box((0, -0.095, 0.57), (0.12, 0.14, 0.15), lean), box((0, -0.11, 0.69), (0.14, 0.17, 0.09), lean), box((0, -0.115, 0.745), (0.10, 0.13, 0.03), lean)], bevel=0.005)
    p['radiators'] = solid([q for s in (1, -1) for q in [box((0.115 * s, -0.31, 0.76), (0.080, 0.030, 0.25))] + [box((0.115 * s, -0.328, 0.645 + 0.012 * k), (0.078, 0.008, 0.003)) for k in range(20)]])
    p['hoses'] = solid([pipe([(0.10, -0.32, 0.88), (0.05, -0.30, 0.90), (-0.05, -0.30, 0.90), (-0.10, -0.32, 0.88)], 0.013, 12), pipe([(0.12, -0.31, 0.64), (0.11, -0.22, 0.55), (0.09, -0.14, 0.42)], 0.013, 12), pipe([(-0.02, 0.02, 0.60), (-0.02, 0.12, 0.62), (0, 0.22, 0.70)], 0.024, 14)])
    bend = lambda pts, n=40: (lambda q, t: np.stack([np.interp(t, np.linspace(0, 1, len(q)), q[:, i]) for i in range(3)], 1))(np.array(pts, float), np.linspace(0, 1, n))
    def round_(pts, n=48, times=6):
        q = bend(pts, n)
        for _ in range(times): q[1:-1] = (q[:-2] + q[1:-1] + q[2:]) / 3
        return q
    p['header'] = solid([pipe(round_([(-0.02, -0.19, 0.70), (-0.05, -0.27, 0.66), (-0.12, -0.28, 0.56), (-0.155, -0.18, 0.52), (-0.15, 0.0, 0.58), (-0.14, 0.18, 0.66), (-0.145, 0.32, 0.72)]), 0.021, 18)])
    way = np.array([0, 0.94, 0.33]); a, b = np.array([-0.15, 0.30, 0.71]), np.array([-0.15, 0.80, 0.885]); p['silencer'] = solid([pipe([a, a + 0.05 * (b - a), a + 0.9 * (b - a), b], [0.026, 0.052, 0.052, 0.034], 28), pipe([b, b + 0.03 * way], 0.016, 16)])
    p['spring'] = solid([coil((0, 0.20, 0.52), (0, 0.10, 0.82), 0.033, 0.0062, 8)]); p['shock'] = solid([pipe([(0, 0.21, 0.45), (0, 0.09, 0.86)], 0.017, 16), pipe([(0, 0.10, 0.82), (0, 0.08, 0.88)], 0.030, 16), pipe([(0.06, 0.11, 0.80), (0.06, 0.16, 0.66)], 0.022, 16)])
    # A chain of links over its two sprockets, on the left.
    c, r = np.array([[0.02, 0.38], [0.74, 0.325]]), (0.030, 0.10); run = np.concatenate([[c[1] + r[1] * np.array([np.sin(q), np.cos(q)]) for q in np.linspace(0, np.pi, 30)], [c[0] + r[0] * np.array([np.sin(q), np.cos(q)]) for q in np.linspace(np.pi, 2 * np.pi, 10)]]); run = np.concatenate([run, run[:1]])
    d = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(run, axis=0), axis=1))]); at = np.arange(0, d[-1], 0.0159); y, z = np.interp(at, d, run[:, 0]), np.interp(at, d, run[:, 1]); g = np.arctan2(np.roll(z, -1) - z, np.roll(y, -1) - y)
    p['chain'] = solid([box((0.062 + (0.004 if k % 2 else 0.007) * s, yy, zz), (0.0018, 0.019, 0.011), np.array([[1, 0, 0], [0, np.cos(q), -np.sin(q)], [0, np.sin(q), np.cos(q)]])) for k, (yy, zz, q) in enumerate(zip(y, z, g)) for s in (1, -1)] + [turn_x(turned([(0.05, -0.002), (0.098, -0.002), (0.098, 0.002), (0.05, 0.002), (0.05, -0.002)], 48), (0.062, 0.74, 0.325))])
    save('moto', **p)
    # From the top of the steering at 0, straight ahead: the fork leans back 27 degrees; its axle is 0.38 on and 0.665 below.
    s_, c_ = np.sin(np.radians(27)), np.cos(np.radians(27)); down = np.array([0, -s_, -c_]); fwd = np.array([0, -c_, s_]); q = {}
    leg = [np.array([0.097 * s, 0, 0]) + 0.045 * fwd for s in (1, -1)]
    q['tubes'] = solid([pipe([l + e * down for e in (-0.055, -0.052, 0.03, 0.031, 0.15, 0.151, 0.44, 0.441, 0.462, 0.463, 0.50)], [0.0265, 0.0285, 0.0285, 0.0275, 0.0275, 0.0285, 0.0285, 0.031, 0.031, 0.029, 0.029], 28) for l in leg] + [pipe([l + e * down for e in (-0.066, -0.055)], [0.018, 0.019], 6) for l in leg]); q['legs'] = solid([pipe([l + 0.44 * down, l + 0.755 * down], 0.0245, 24) for l in leg])
    face = np.stack([[1, 0, 0], -fwd, -down], 1)
    q['clamps'] = solid([box(0.03 * fwd + d * down, (0.19, 0.055, 0.030), face) for d in (0.0, 0.17)] + [pipe([l + (d - 0.018) * down, l + (d + 0.018) * down], 0.037, 24) for l in leg for d in (0.0, 0.17)] + [pipe([l + d * down + [e * 0.013, 0, 0] + 0.036 * fwd, l + d * down + [e * 0.013, 0, 0] + 0.043 * fwd], 0.0045, 6) for l in leg for d in (0.0, 0.16, 0.18) for e in (1, -1)] + [pipe([0.02 * down, -0.028 * down], 0.017, 6)] + [box(l + 0.765 * down, (0.045, 0.06, 0.05), face) for l in leg] + [pipe([(-0.12, *(leg[0] + 0.765 * down)[1:]), (0.12, *(leg[0] + 0.765 * down)[1:])], 0.011, 14)], bevel=0.004)
    q['guards'] = solid([box(l + 0.60 * down + 0.034 * fwd, (0.062, 0.010, 0.36), np.stack([[1, 0, 0], -fwd, -down], 1)) for l in leg], bevel=0.004, subdivide=1)
    bar = moto_bar
    q['bar'] = solid([pipe([bar(x) for x in np.linspace(-0.40, 0.40, 61)], 0.0135, 20), pipe([bar(-0.13) + [0, 0, 0.004], bar(0.13) + [0, 0, 0.004]], 0.0065, 12)])
    q['mounts'] = solid([box((s * 0.045, 0, 0.055), (0.030, 0.042, 0.080)) for s in (1, -1)] + [box((s * 0.045, 0, 0.112), (0.034, 0.046, 0.022)) for s in (1, -1)] + [pipe([(s * 0.045 + e * 0.010, f * 0.017, 0.12), (s * 0.045 + e * 0.010, f * 0.017, 0.1275)], 0.0036, 6) for s in (1, -1) for e in (1, -1) for f in (1, -1)], bevel=0.003)
    q |= cockpit(bar, (0.286, 0.410), (0.258, 0.420, 0.060), 0.0175); q['pad'] = solid([box((0, -0.004, 0.170), (0.215, 0.062, 0.062))], bevel=0.021, subdivide=1)
    q['cables'] = solid([pipe(round_(pts), 0.0042, 8) for pts in ([(-0.26, 0.0, 0.18), (-0.20, -0.10, 0.20), (-0.06, -0.15, 0.10), (0.03, -0.05, -0.10), (0.05, 0.10, -0.20)], [(-0.27, 0.01, 0.185), (-0.24, -0.14, 0.18), (-0.13, -0.16, 0.0), (-0.11, -0.13, -0.3), (-0.10, -0.30, -0.62)], [(0.26, 0.0, 0.18), (0.18, -0.11, 0.19), (0.05, -0.13, 0.05), (-0.04, 0.02, -0.15), (-0.05, 0.12, -0.25)])])
    q['plate'] = sheet([[(-w, -0.105 - 0.02 * v, 0.12 - 0.26 * v), (-w * 0.6, -0.135 - 0.02 * v, 0.125 - 0.265 * v), (0, -0.15 - 0.02 * v, 0.13 - 0.27 * v), (w * 0.6, -0.135 - 0.02 * v, 0.125 - 0.265 * v), (w, -0.105 - 0.02 * v, 0.12 - 0.26 * v)] for v, w in ((0, 0.085), (0.33, 0.115), (0.7, 0.10), (1, 0.07))])
    # A raised middle between two pressed lines, and edges turned down.
    across = [(-1, -0.036), (-0.93, -0.012), (-0.72, 0.0), (-0.50, 0.007), (-0.46, 0.002), (-0.38, 0.002), (-0.33, 0.015), (0, 0.021), (0.33, 0.015), (0.38, 0.002), (0.46, 0.002), (0.50, 0.007), (0.72, 0.0), (0.93, -0.012), (1, -0.036)]
    q['fender'] = sheet([[(w * u, y - 0.015 * u * u * (y < -0.7), z + up) for u, up in across] for y, z, w in ((0.02, -0.235, 0.075), (-0.16, -0.205, 0.095), (-0.36, -0.20, 0.10), (-0.56, -0.225, 0.092), (-0.72, -0.275, 0.07), (-0.80, -0.31, 0.045))])
    save('moto_steer', **q)


def smooth(t): t = np.clip(t, 0, 1); return t * t * (3 - 2 * t)


def cycle():
    """A mountain bike the same way: cycle, cycle_steer, cycle_wheel."""
    wheel('cycle_wheel', 0.372, 0.062, 0.302, [(0, 58, 0.016, 0.010, 0.0045), (0.3, 58, 0.013, 0.008, 0.0045), (-0.3, 58, 0.013, 0.008, 0.0045), (0.62, 58, 0.016, 0.009, 0.005), (-0.62, 58, 0.016, 0.009, 0.005)], 28, 0.09, (0.024, 0.045))
    p = {}; head, low, crank, seat = np.array([0, -0.375, 0.93]), np.array([0, -0.40, 0.83]), np.array([0, 0.06, 0.34]), np.array([0, 0.27, 0.86])
    p['frame'] = solid([pipe([head, head * 0.5 + [0, 0.02, 0.41], [0, 0.20, 0.72]], [0.026, 0.024, 0.022], 20), pipe([low, (low + crank) / 2 + [0, -0.015, -0.01], crank], [0.030, 0.034, 0.030], 20), pipe([crank, [0, 0.21, 0.73]], 0.021, 18), pipe([head + [0, -0.004, 0.012], low + [0, 0.004, -0.012]], 0.031, 22), pipe([[-0.045, 0.06, 0.34], [0.045, 0.06, 0.34]], 0.026, 18)]
        + [q for s in (1, -1) for q in (pipe([[0.035 * s, 0.09, 0.36], [0.055 * s, 0.25, 0.37], [0.072 * s, 0.56, 0.375]], [0.014, 0.013, 0.011], 12), pipe([[0.03 * s, 0.17, 0.68], [0.058 * s, 0.32, 0.58], [0.072 * s, 0.56, 0.385]], [0.013, 0.012, 0.010], 12))])
    p['post'] = solid([pipe([[0, 0.21, 0.73], seat], 0.0155, 16), pipe([[0, 0.17, 0.56], [0, 0.08, 0.60]], 0.02, 14)] + [pipe([[0.025 * s, 0.17, 0.885], [0.025 * s, 0.36, 0.885]], 0.0035, 8) for s in (1, -1)])
    p['saddle'] = solid([loft([[(w * np.sin(q), y, z + 0.035 * max(np.cos(q), 0) ** 0.7) for q in np.linspace(-np.pi / 2, np.pi / 2, 9)][::-1] for y, w, z in ((0.12, 0.018, 0.885), (0.16, 0.024, 0.888), (0.24, 0.035, 0.888), (0.32, 0.062, 0.89), (0.37, 0.07, 0.895), (0.395, 0.055, 0.893))])], subdivide=1)
    turn_x = lambda q, at: (q[0][:, [2, 0, 1]] + at, q[1]); plate = lambda r, x, y, z, n=48: turn_x(turned([(r * 0.7, -0.0015), (r, -0.0015), (r, 0.0015), (r * 0.7, 0.0015), (r * 0.7, -0.0015)], n), (x, y, z))
    p['drive'] = solid([plate(0.066, -0.052, 0.06, 0.34)] + [plate(0.022 + 0.0062 * k, -0.062 + 0.0036 * k, 0.56, 0.38) for k in range(10)] + [pipe([[-0.065, 0.06, 0.34], [-0.075, 0.06 - 0.17, 0.34 - 0.02]], 0.011, 12), pipe([[0.065, 0.06, 0.34], [0.075, 0.06 + 0.17, 0.34 + 0.02]], 0.011, 12), pipe([[-0.055, 0.58, 0.33], [-0.06, 0.60, 0.25]], 0.014, 10), pipe([[-0.055, 0.06, 0.405], [-0.05, 0.56, 0.42]], 0.0035, 6), pipe([[-0.055, 0.06, 0.275], [-0.055, 0.58, 0.245]], 0.0035, 6)])
    p['pedals'] = solid([box((0.135 * s, 0.06 + 0.17 * s, 0.34 + 0.02 * s), (0.10, 0.10, 0.016)) for s in (1, -1)], bevel=0.003)
    save('cycle', **p)
    s_, c_ = np.sin(np.radians(24)), np.cos(np.radians(24)); down = np.array([0, -s_, -c_]); fwd = np.array([0, -c_, s_]); q = {}; legs = [np.array([0.068 * s, 0, 0]) + 0.03 * fwd for s in (1, -1)]
    q['tubes'] = solid([pipe([l + 0.15 * down, l + 0.40 * down], 0.0175, 16) for l in legs]); q['legs'] = solid([pipe([l + 0.34 * down, l + 0.36 * down, l + 0.64 * down], [0.027, 0.025, 0.021], 18) for l in legs] + [pipe([l + 0.42 * down + 0.02 * fwd for l in legs][:1] + [0.40 * down + 0.075 * fwd] + [legs[1] + 0.42 * down + 0.02 * fwd], 0.016, 14)] + [loft([[np.array([x, 0, 0]) + (0.145 - 0.012 * np.cos(x * 23)) * down + (0.030 * smooth(abs(x) / 0.06) - 0.004) * fwd + a * np.cos(q) * fwd + b * np.sin(q) * down for q in np.linspace(0, 2 * np.pi, 17)] for x, a, b in ((-0.092, 0.012, 0.012), (-0.088, 0.024, 0.021), (-0.068, 0.029, 0.025), (-0.045, 0.024, 0.021), (-0.02, 0.026, 0.020), (0.02, 0.026, 0.020), (0.045, 0.024, 0.021), (0.068, 0.029, 0.025), (0.088, 0.024, 0.021), (0.092, 0.012, 0.012))])], bevel=0.0, subdivide=1)
    bar = cycle_bar
    q['bar'] = solid([pipe([bar(x) for x in np.linspace(-0.395, 0.395, 41)], [0.0165 - 0.0055 * smooth((abs(x) - 0.03) / 0.10) for x in np.linspace(-0.395, 0.395, 41)], 16), pipe([(0, 0.0, 0.0), (0, 0.0, 0.05)], 0.020, 16), box((0, -0.02, 0.052), (0.05, 0.075, 0.042))], bevel=0.003)
    q |= cockpit(bar, (0.264, 0.396), (0.236, 0.345, 0.046), 0.0155)
    t = np.linspace(0, 1, 40)[:, None]; line = lambda a, b, c, d: (1 - t) ** 3 * a + 3 * (1 - t) ** 2 * t * b + 3 * (1 - t) * t ** 2 * c + t ** 3 * d; A = np.array
    q['cables'] = solid([pipe(line(A([s * 0.24, -0.06, 0.07]), A([s * 0.15, -0.20, 0.10]), A([s * 0.02 - 0.03, -0.20, -0.02]), A([0.02 * s, 0.03, -0.09])), 0.0028, 8) for s in (1, -1)])
    save('cycle_steer', **q)


def road_bar(t):
    """The left half of a drop bar at `t`, 0 in the middle to 1 at its end, from the stem's clamp."""
    p = np.array([(0, 0, 0), (0.15, 0, 0), (0.185, -0.012, 0), (0.203, -0.045, -0.004), (0.208, -0.080, -0.026), (0.210, -0.090, -0.066), (0.212, -0.066, -0.108), (0.214, -0.010, -0.124), (0.215, 0.045, -0.126)]); d = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(p, axis=0), axis=1))]); return np.array([np.interp(t * d[-1], d, p[:, k]) for k in range(3)])


def road():
    """A road bike the same way: road_bike, road_bike_steer, road_bike_wheel; its steering's top at 0.93 m, its bar 9 cm ahead of that."""
    wheel('road_bike_wheel', 0.345, 0.036, 0.306, [(a, 110, 0.006, 0.0035, 0.0014) for a in (-0.75, -0.45, 0.45, 0.75)], 24, 0.08, (0.022, 0.040))
    p = {}; head, low, crank, seat = np.array([0, -0.374, 0.885]), np.array([0, -0.412, 0.765]), np.array([0, 0.0, 0.27]), np.array([0, 0.155, 0.76]); end = np.array([0.064, 0.42, 0.345])
    p['frame'] = solid([pipe([head, (head + seat) / 2 + [0, 0, -0.004], seat], [0.021, 0.018, 0.016], 20), pipe([low, (low + crank) / 2, crank], [0.027, 0.029, 0.027], 22), pipe([crank, seat, seat + [0, 0.012, 0.05]], [0.022, 0.017, 0.017], 18), pipe([head + [0, -0.008, 0.024], low + [0, 0.008, -0.024]], [0.024, 0.029], 24), pipe([[-0.042, 0, 0.27], [0.042, 0, 0.27]], 0.024, 18)]
        + [q for s in (1, -1) for q in (pipe([[0.022 * s, 0.03, 0.272], [0.034 * s, 0.10, 0.28], end * [s, 1, 1]], [0.013, 0.012, 0.008], 12), pipe([[0.014 * s, 0.15, 0.70], [0.036 * s, 0.22, 0.61], end * [s, 1, 1]], [0.009, 0.008, 0.007], 12))])
    p['post'] = solid([pipe([seat, [0, 0.185, 0.925]], 0.0136, 16)] + [pipe([[0.02 * s, 0.10, 0.935], [0.02 * s, 0.27, 0.935]], 0.0035, 8) for s in (1, -1)])
    p['saddle'] = solid([loft([[(w * np.sin(q), y, z + 0.030 * max(np.cos(q), 0) ** 0.7) for q in np.linspace(-np.pi / 2, np.pi / 2, 9)][::-1] for y, w, z in ((0.03, 0.016, 0.935), (0.07, 0.020, 0.938), (0.15, 0.030, 0.938), (0.23, 0.060, 0.94), (0.28, 0.070, 0.945), (0.30, 0.055, 0.943))])], subdivide=1)
    turn_x = lambda q, at: (q[0][:, [2, 0, 1]] + at, q[1]); plate = lambda r, x, y, z, n=48: turn_x(turned([(r * 0.75, -0.0012), (r, -0.0012), (r, 0.0012), (r * 0.75, 0.0012), (r * 0.75, -0.0012)], n), (x, y, z))
    p['drive'] = solid([plate(0.100, -0.045, 0, 0.27, 72), plate(0.076, -0.039, 0, 0.27)] + [plate(0.022 + 0.0030 * k, -0.052 + 0.0034 * k, 0.42, 0.345) for k in range(10)] + [pipe([[-0.055, 0, 0.27], [-0.072, -0.17, 0.265]], [0.013, 0.010], 14), pipe([[0.055, 0, 0.27], [0.072, 0.17, 0.275]], [0.013, 0.010], 14), pipe([[-0.050, 0.44, 0.30], [-0.052, 0.45, 0.235]], 0.011, 10), pipe([[-0.045, 0.0, 0.368], [-0.044, 0.42, 0.378]], 0.003, 6), pipe([[-0.045, 0.0, 0.172], [-0.047, 0.45, 0.225]], 0.003, 6)] + [pipe([[-0.045, 0, 0.27], [-0.045, 0.085 * np.cos(t), 0.27 + 0.085 * np.sin(t)]], 0.006, 8) for t in np.linspace(0, 2 * np.pi, 6)[:-1]])
    p['pedals'] = solid([box((0.115 * s, 0.17 * s, 0.27 + 0.005 * s), (0.065, 0.06, 0.014)) for s in (1, -1)], bevel=0.003); save('road_bike', **p)
    s_, c_ = np.sin(np.radians(17.5)), np.cos(np.radians(17.5)); down, fwd = np.array([0, -s_, -c_]), np.array([0, -c_, s_]); q = {}; side = lambda s: np.array([s, 0, 0])
    q['legs'] = solid([pipe([0.175 * down, 0.215 * down + side(0.020 * s), 0.265 * down + side(0.041 * s) + 0.004 * fwd, 0.42 * down + side(0.048 * s) + 0.012 * fwd, 0.627 * down + side(0.050 * s) + 0.045 * fwd], [0.026, 0.019, 0.015, 0.012, 0.008], 18) for s in (1, -1)], subdivide=1)
    clamp = np.array([0, -0.09, 0.010]); q['stem'] = solid([pipe([[0, 0, -0.055], [0, 0, 0.022]], 0.0165, 18), pipe([[0, 0, 0.005], clamp], [0.017, 0.015], 16), pipe([clamp - side(0.022), clamp + side(0.022)], 0.0195, 18), box(clamp + [0, -0.012, 0.030], (0.050, 0.075, 0.013))], bevel=0.002)
    q['bar'] = solid([pipe([clamp + road_bar(abs(t)) * [np.sign(t), 1, 1] for t in np.linspace(-1, 1, 121)], [0.0160 + 0.0009 * np.sin(abs(t) * 210) - 0.0025 * (abs(t) < 0.11) for t in np.linspace(-1, 1, 121)], 18)])
    hood = np.array([(0.204, -0.052, -0.004), (0.207, -0.082, 0.002), (0.208, -0.112, 0.012), (0.207, -0.132, 0.030), (0.206, -0.138, 0.048)]); q['hoods'] = solid([pipe([clamp + h * [s, 1, 1] for h in hood], [0.0185, 0.0185, 0.0175, 0.0155, 0.009], 18) for s in (1, -1)], subdivide=1)
    t = np.linspace(0, 1, 9); lever = np.stack([0.208 + 0.012 * t, -0.128 + 0.010 * t - 0.018 * np.sin(np.pi * t), 0.020 - 0.115 * t], 1); q['levers'] = solid([blade([clamp + h * [s, 1, 1] + [0, 0, 0] for h in lever], np.full(9, 0.012), np.full(9, 0.007)) for s in (1, -1)], subdivide=1)
    u = np.linspace(0, 1, 30)[:, None]; line = lambda a, b, c, d: (1 - u) ** 3 * a + 3 * (1 - u) ** 2 * u * b + 3 * (1 - u) * u ** 2 * c + u ** 3 * d; A = np.array; q['cables'] = solid([pipe(line(A([s * 0.05, -0.10, 0.0]), A([s * 0.05, -0.16, -0.06]), A([s * 0.03, -0.12, -0.14]), A([0.02 * s, -0.04, -0.17])), 0.0025, 8) for s in (1, -1)]); save('road_bike_steer', **q)


JOBS = dict(road=road, pack=pack, sledge=sledge, tow=tow, skier=lambda: clothed('skier', SKIING), climber=lambda: clothed('climber', CLIMBING), ski=ski, pole=pole, moto=moto, cycle=cycle)
if __name__ == '__main__':
    for job in ONLY or JOBS: JOBS[job]()
