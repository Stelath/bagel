"""Grows long hair on a head that the tool made, each hair by itself, and writes it as a file for `.hair.groom` (../groom.zig).

    hair.py PERSON.gltf OUT.hair STYLE.json [VIEWS.json LINES.npz VIEW ...]

PERSON.gltf has long hair of the tool's own: where that grows, how thickly and how wide is kept. STYLE.json holds what differs from
`usual` below. Without pictures the hair falls to both sides of the parting as the style says. With them it lies as deep as its
outline there and goes the way of the lines traced over it: LINES.npz has for each VIEW of VIEWS.json (as compare.py takes them)
`VIEW_xy`, the points of all lines one after the other, `VIEW_n`, how many each has, and `VIEW_wall` and `VIEW_face`, where the wall
and where bare skin is seen.

Everything counts in metres from the middle between the eyes, y up, the face looking along z. A place is said as (round, up, out):
the angle about an upright line in the skull, the way along the skull over or under its top end, and how far off it."""
import json
import os
import sys

import numpy as np
from scipy import ndimage, sparse
from scipy.sparse.linalg import spsolve
from scipy.spatial import cKDTree

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import compare

usual = dict(
    seed=4, length=0.40, uneven=0.12,
    parting=0.0, volume=0.020,
    back=0.35, inward=0.0,
    open=0.80,
    curtain=0.045, swing=0.6,
    rise=0.012,
    lock=0.012, tuft=0.0045, gather=0.40, close=0.65,
    twist=3.5, over=0.16,
    lift=0.003,
    fly=0.035, line=0.007,
    locks=0.30, hairs=0.35,
    front=0.030,
)
middle = np.array([0, 0.015, -0.085])
round_top = 0.095
across, tall = 180, 130
floor = -0.38
row = (round_top * np.pi / 2 - floor) / (tall - 1)
step = 0.004


def flat(p):
    d = p - middle
    level = np.hypot(d[..., 0], d[..., 2])
    above = d[..., 1] >= 0
    return np.arctan2(d[..., 0], d[..., 2]), np.where(above, round_top * np.arctan2(d[..., 1], level), d[..., 1]), np.where(above, np.linalg.norm(d, axis=-1), level)


def solid(t, v, r):
    a = np.maximum(v, 0) / round_top
    return middle + np.stack([np.sin(t) * np.cos(a) * r, np.where(v > 0, np.sin(a) * r, v), np.cos(t) * np.cos(a) * r], -1)


def grid(f, t, v):
    at = [np.clip((v - floor) / row, 0, tall - 1).ravel(), ((t / (2 * np.pi)) % 1 * across).ravel()]
    return ndimage.map_coordinates(f, at, order=1, mode="grid-wrap").reshape(np.shape(t))


def cell(t, v):
    return np.clip(np.round((v - floor) / row).astype(int), 0, tall - 1), np.round((t / (2 * np.pi)) % 1 * across).astype(int) % across


def unit(d):
    return d / (np.linalg.norm(d, axis=-1)[..., None] + 1e-9)


def soft(x):
    x = np.clip(x, 0, 1)
    return x * x * (3 - 2 * x)


class Head:
    def __init__(s, path):
        parts, eyes = compare.read(path)
        s.eyes = eyes.mean(0)
        s.skin = parts["face"][0][np.unique(parts["face"][1])] - s.eyes
        t, v, r = flat(s.skin)
        k = (v > floor) & (np.abs(s.skin[:, 0]) < 0.26)
        s.inner = np.zeros((tall, across))
        np.maximum.at(s.inner, cell(t[k], v[k]), r[k])
        while (s.inner == 0).any():
            s.inner = np.where(s.inner == 0, ndimage.maximum_filter(s.inner, 3, mode=("nearest", "wrap")), s.inner)
        neck = int((-0.105 - floor) / row)
        s.inner[:neck] = np.minimum(s.inner[:neck], 0.115)
        s.inner = ndimage.gaussian_filter(s.inner, 1, mode=("nearest", "wrap"))
        s.bust = np.concatenate([parts[k][0][parts[k][1]].reshape(-1, 3) for k in ("body", "shirt", "jacket") if k in parts]) - s.eyes
        s.neck = s.skin[(s.skin[:, 1] < -0.115) & (np.abs(s.skin[:, 0]) < 0.02)]
        s.bust = np.concatenate([s.bust, s.skin[s.skin[:, 1] < -0.13]])
        s.roots, s.wide = roots(path)
        s.roots -= s.eyes
        s.scalp = cKDTree(s.roots)
        near = s.skin[(s.skin[:, 1] > -0.02) & (s.skin[:, 2] > -0.10)]
        s.bald = cKDTree(near[s.scalp.query(near)[0] > 0.004])

    def on(s, p):
        t, v, _ = flat(p)
        return solid(t, v, grid(s.inner, t, v))


def roots(path):
    g = json.load(open(path))
    raw = np.memmap(path[:-4] + "bin", np.uint8)

    def get(i, kind, n):
        a = g["accessors"][i]
        v = g["bufferViews"][a["bufferView"]]
        return np.frombuffer(raw, kind, a["count"] * n, v.get("byteOffset", 0) + a.get("byteOffset", 0)).reshape(-1, n)

    for p in g["meshes"][0]["primitives"]:
        if g["materials"][p["material"]]["name"] == "hair":
            used = np.unique(get(p["indices"], "<u4", 1))
            at, uv = get(p["attributes"]["POSITION"], "<f4", 3)[used].astype(float), get(p["attributes"]["TEXCOORD_0"], "<f4", 2)[used]
            first = np.flatnonzero(uv[:, 1] == 0)[::2]
            return 0.5 * (at[first] + at[first + 1]), np.linalg.norm(at[first + 2] - at[first + 3], axis=1)
    sys.exit("nothing grows on this head: give the look long hair first")


class Pictures:
    def __init__(s, views, lines, names):
        j = json.load(open(views))
        s.lines, s.names = np.load(lines), names
        s.views = {n: compare.View(j["size"], j["fov"], j["views"][n], np.zeros(3)) for n in names}
        s.size = j["size"]

    def ray(s, n, xy):
        v, q = s.views[n], np.asarray(xy, float) + 0.5
        return unit(v.w + ((q[:, :1] - s.size[0] / 2) * v.r - (q[:, 1:] - s.size[1] / 2) * v.u) / v.f)

    def outline(s):
        out, (w, h) = [], s.size
        for n in s.names:
            wall = ndimage.binary_opening(~s.lines[n + "_wall"], iterations=2)
            rows, cols = np.flatnonzero(wall.any(1)), np.flatnonzero(wall.any(0))
            left, right, top = np.argmax(wall, 1), w - 1 - np.argmax(wall[:, ::-1], 1), np.argmax(wall, 0)
            xy = [(left[y] if left[y] > 4 else -24, y) for y in rows] + [(right[y] if right[y] < w - 5 else w + 24, y) for y in rows] + [(x, top[x]) for x in cols if top[x] > 3]
            far = np.linspace(0.3, 1.1, 1601)[:, None]
            for e in s.ray(n, np.array(xy)[::2]):
                p = s.views[n].at + far * e
                out.append(p[np.argmin(flat(p)[2])])
        return np.array(out)

    def hit(s, n, xy, outer):
        d, far = s.ray(n, xy), np.linspace(0.35, 1.05, 701)
        got = np.full(len(d), np.nan)
        for i in range(0, len(d), 4000):
            t, v, r = flat(s.views[n].at + far[None, :, None] * d[i : i + 4000, None])
            inside = (r < grid(outer, t, v)) & (v > floor + 0.01)
            got[i : i + 4000] = np.where(inside.any(1), far[np.argmax(inside, 1)], np.nan)
        return s.views[n].at + got[:, None] * d

    def bare(s, outer, cells):
        said = np.zeros((tall, across))
        q = cells.reshape(-1, 3)
        for n in s.names:
            xy = s.views[n].put(q)[:, :2]
            inside = ((xy >= 0) & (xy < np.array(s.size) - 1)).all(1)
            seen = np.zeros(len(q), bool)
            seen[inside] = np.linalg.norm(s.hit(n, xy[inside], outer) - q[inside], axis=1) < 0.012
            i = np.round(np.nan_to_num(xy)).astype(int).clip(0, np.array(s.size) - 1)
            face = ndimage.binary_erosion(s.lines[n + "_face"], iterations=5)[i[:, 1], i[:, 0]]
            said = np.where(said == 0, np.where(seen, np.where(face, -1, 1), 0).reshape(said.shape), said)
        return said < 0

    def ways(s, outer, fall):
        at, way = [], []
        for n in s.names:
            points, ends = s.hit(n, s.lines[n + "_xy"], outer), np.cumsum(s.lines[n + "_n"])
            for a, b in zip(np.r_[0, ends[:-1]], ends):
                l = points[a:b][np.isfinite(points[a:b, 0])]
                if len(l) < 20:
                    continue
                l = ndimage.gaussian_filter1d(l, 6, axis=0)
                g = np.gradient(l, axis=0)
                far = np.linalg.norm(g, axis=1)
                keep = (far > 1e-5) & (far < 0.004)
                if keep.sum() < 16 or ((np.abs(l[:, 0]) < 0.008).mean() > 0.8 and l[:, 1].min() > 0.06):
                    continue
                g, l = unit(g[keep]), l[keep]
                at.append(l[::4])
                way.append((g * (np.sign((g * fall(l)).sum()) or 1))[::4])
        return np.concatenate(at), np.concatenate(way)


def hang(r, under=0.0):
    r = r.copy()
    for y in range(int((under - floor) / row), -1, -1):
        r[y] = np.maximum(r[y], r[y + 1] - 0.15 * row)
    return r


def shell(head, volume, points):
    goal = ndimage.gaussian_filter(head.inner, (4, 6), mode=("nearest", "wrap")) + volume
    goal = hang(goal).ravel()
    n = tall * across
    i = np.arange(n).reshape(tall, across)
    a, b = [], []
    for j in (np.roll(i, 1, 1), np.roll(i, -1, 1), i[np.clip(np.arange(tall) + 1, 0, tall - 1)], i[np.clip(np.arange(tall) - 1, 0, tall - 1)]):
        a.append(i.ravel())
        b.append(j.ravel())
    a, b = np.concatenate(a), np.concatenate(b)
    bend = sparse.csr_matrix((np.r_[np.ones(len(a)), -np.ones(len(a))], (np.r_[a, a], np.r_[b, a])), (n, n))
    known, r = sparse.csr_matrix((0, n)), np.zeros(0)
    if len(points):
        t, v, r = flat(points)
        y, x = cell(t, v)
        known = sparse.csr_matrix((np.ones(len(r)), (np.arange(len(r)), y * across + x)), (len(r), n))
    solved = spsolve((0.3 * known.T @ known + 60 * bend.T @ bend + 2e-3 * sparse.eye(n)).tocsc(), 0.3 * known.T @ r + 2e-3 * goal)
    return hang(np.maximum(solved.reshape(tall, across), head.inner + 0.005), max(v.min() + 0.01, floor) if len(points) else 0.0)


def gather(x, size, random):
    tree, own, n = cKDTree(x), np.full(len(x), -1), 0
    for i in random.permutation(len(x)):
        if own[i] < 0:
            j = np.array(tree.query_ball_point(x[i], size))
            own[j[own[j] < 0]] = n
            n += 1
    return own, n


def shoulders(p, went, layer, bust, neck, front, lean=0.8):
    size = 0.005
    b = bust[(bust[:, 1] > -0.42) & (np.abs(bust[:, 0]) < 0.3)]
    at = np.round(-b[:, 1] / size).astype(int).clip(0, 84), np.round((b[:, 0] + 0.3) / size).astype(int).clip(0, 120)
    before, behind = np.full((85, 121), -9.0), np.full((85, 121), 9.0)
    np.maximum.at(before, at, b[:, 2])
    np.minimum.at(behind, at, b[:, 2])
    before, behind = np.where(before < -8, ndimage.grey_closing(before, 5), before), np.where(behind > 8, ndimage.grey_opening(behind, 5), behind)
    i = np.round(-p[..., 1] / size).astype(int).clip(0, 84), np.round((p[..., 0] + 0.3) / size).astype(int).clip(0, 120)
    f, r = before[i], behind[i]
    gap = 0.002 + 0.014 * layer[:, None]
    ahead, back = f + gap - p[..., 2], p[..., 2] - r + gap
    inside = (f > -8) & (p[..., 1] < -0.09) & (ahead > 0) & (back > 0)
    k, n = np.argmax(inside, 1), np.arange(len(p))
    goes = np.where((p[n, k, 2] > 0.5 * (f[n, k] + r[n, k]) - front) & (p[:, 0, 2] > -0.12), 1, -1)
    need = np.where(inside, np.where(goes[:, None] > 0, ahead, back), 0)
    for j in range(p.shape[1] - 2, -1, -1):
        need[:, j] = np.maximum(need[:, j], need[:, j + 1] - step * lean)
    for j in range(1, p.shape[1]):
        need[:, j] = np.maximum(need[:, j], need[:, j - 1] - step * lean)
    p[..., 2] += ndimage.gaussian_filter1d(need, 3, axis=1) * goes[:, None] * np.clip(went / 0.03, 0, 1)
    aside = np.where(p[n, k, 0] < 0, -1, 1)[:, None] * p[..., 0]
    throat = np.full(85, -9.0)
    np.maximum.at(throat, np.round(-neck[:, 1] / size).astype(int).clip(0, 84), neck[:, 2])
    known = np.flatnonzero(throat > -8)
    throat = np.interp(np.arange(85), known, throat[known])
    by = soft((-0.05 - p[..., 1]) / 0.05) * soft((p[..., 2] - throat[i[0]] + 0.045) / 0.03)
    p[..., 0] += np.where(p[n, k, 0] < 0, -1, 1)[:, None] * by * 0.5 * (0.043 - aside + np.hypot(aside - 0.043, 0.02))
    return p


def grow(head, style, pictures=None):
    o = {**usual, **style}
    random = np.random.default_rng(o["seed"])
    count = len(head.roots)

    def fall(q, swing=0.0):
        off, top = q[..., 0] - o["parting"], soft((q[..., 1] - 0.05) / 0.03)
        low = soft((0.03 - q[..., 1]) / 0.12)
        side = np.where(off < 0, -1, 1) * (1 - 0.85 * soft((-0.10 - q[..., 2]) / 0.05))
        near = soft((q[..., 2] + 0.06) / 0.05) * swing
        aside = near * (1.6 * np.exp(-(((q[..., 1] + 0.030) / 0.022) ** 2)) - 0.9 * np.exp(-(((q[..., 1] - 0.035) / 0.025) ** 2)))
        return np.stack([side * (np.maximum(np.clip(np.abs(off) / 0.02, 0, 1), top) - 0.6 * low * (1 + o["inward"]) + aside), -1 + 0.7 * top, -o["back"] * (1 - low) + o["inward"] * low], -1)

    tt, vv = np.meshgrid(np.arange(across) * 2 * np.pi / across, floor + row * np.arange(tall))
    outer = shell(head, o["volume"], pictures.outline() if pictures else np.zeros((0, 3)))
    flat_top = 1 - 0.7 * soft((vv - 0.05) / 0.02) * (1 - soft(np.abs(solid(tt, vv, head.inner)[..., 0] - o["parting"]) / 0.025))
    outer = head.inner + (outer - head.inner) * flat_top
    cells = solid(tt, vv, outer)
    if pictures:
        bare = pictures.bare(outer, cells)
        known, ways = pictures.ways(outer, fall)
        tree = cKDTree(known)
    else:
        on = solid(tt, vv, head.inner)
        bare = (head.scalp.query(on)[0] > 0.012) & (np.abs(tt - np.pi) > np.pi - o["open"] - 0.25 * soft((-0.01 - vv) / 0.05)) & (vv > -0.10)

    def way(q, d, swing):
        to = unit(fall(q, swing))
        if not pictures:
            return to
        close = (q[:, 1] > 0.05) & (np.abs(q[:, 0] - o["parting"]) < 0.012)
        q = np.where(close[:, None], np.c_[o["parting"] + np.where(q[:, 0] < o["parting"], -0.012, 0.012), q[:, 1:]], q)
        far, i = tree.query(q, 32, workers=-1)
        w = np.exp(-0.5 * (far / np.maximum(0.004, 0.5 * far[:, :1])) ** 2) 
        w *= np.maximum((ways[i] * d[:, None]).sum(2), 0.3) ** 6
        w *= np.where((q[:, None, 1] > 0.05) & (np.abs(q[:, None, 0]) < 0.04) & (known[i][..., 0] * q[:, None, 0] < 0), 1e-3, 1)
        g = unit((ways[i] * w[..., None]).sum(1) + 1e-6 * d)
        lost = np.clip((far[:, 0] - 0.012) / 0.03, 0, 1)[:, None]
        return unit(g * (1 - lost) + lost * np.array([0, -1.0, 0]))

    def on_shell(q):
        t, v, _ = flat(q)
        v = np.maximum(v, floor)
        return solid(t, v, grid(outer, t, v))

    def march(q, sign, steps, swing=0.0):
        d, rows, live = unit(fall(q, swing)), [q], np.ones(len(q), bool)
        for k in range(steps):
            g, up = way(q, d, swing), q - middle
            up[:, 1] = np.maximum(up[:, 1], 0)
            up = unit(up)
            d = unit(d + unit(g - up * (g * up).sum(1)[:, None]))
            to = on_shell(q + sign * step * d)
            if sign < 0:
                crossed = ((to[:, 0] - o["parting"]) * (q[:, 0] - o["parting"]) <= 0) & (to[:, 1] > 0.05)
                live = live & ~crossed & ((head.scalp.query(head.on(to))[0] < 0.012) | ((to[:, 1] < 0.03) & (k < 60)))
            q = np.where(live[:, None], to, q)
            rows.append(np.where(live[:, None], q, np.nan) if sign < 0 else q)
        return np.stack(rows, 1)

    many = 720_000
    t, v = random.uniform(-np.pi, np.pi, many), random.uniform(floor + 0.02, round_top * np.pi / 2, many)
    area = grid(outer, t, v) * np.cos(np.maximum(v, 0) / round_top)
    q = solid(t, v, grid(outer, t, v))[(random.random(many) < area / area.max()) & (grid(bare.astype(float), t, v) < 0.3) & (v > -0.2)][:90_000]
    b = march(q, -1, 70)
    under = head.on(np.nan_to_num(b))
    can = np.isfinite(b[..., 0]) & (head.scalp.query(under)[0] < 0.004)
    q, b, under, can = (x[can.any(1)] for x in (q, b, under, can))
    at = np.argmax(np.where(can, random.random(can.shape) ** (1 / (1 + 0.12 * np.arange(can.shape[1]))), -1), 1)
    n = np.arange(len(b))
    steps = round(0.52 / step)
    on, k = march(q, 1, steps), np.arange(steps + 1) - at[:, None]
    path, root = np.where((k < 0)[..., None], b[n[:, None], np.clip(-k, 0, b.shape[1] - 1)], on[n[:, None], np.maximum(k, 0)]), under[n, at]
    t, v, _ = flat(path[:, :90])
    stay = (grid(bare.astype(float), t, v) > 0.5).mean(1) < 0.05
    path, root = path[stay], root[stay]

    def even(path, root, n):
        t, v, _ = flat(path[:, :75])
        y, x = cell(t, v)
        _, i = np.unique(y // 2 * across + x // 2, return_inverse=True)
        i = i.reshape(t.shape)
        size = np.bincount(i.ravel(), (grid(outer, t, v) * np.cos(np.maximum(v, 0) / round_top)).ravel()) / np.bincount(i.ravel())
        w = np.ones(len(path))
        for _ in range(40):
            dense = np.bincount(i.ravel(), np.repeat(w, i.shape[1])) / size
            w *= np.sqrt((1 / np.maximum(dense / np.median(dense), 0.02))[i].mean(1))
            w = np.minimum(w / w.mean(), 5)
        pick = random.choice(len(path), n, True, w / w.sum())
        return path[pick], root[pick]

    before = head.roots[(head.roots[:, 1] > 0.03) & (head.bald.query(head.roots)[0] < o["curtain"])]
    hung = march(on_shell(before), 1, steps, o["swing"])
    t, v, _ = flat(hung[:, :90])
    stay = (grid(bare.astype(float), t, v) > 0.5).mean(1) < 0.05
    many = min(stay.sum(), count // 2)
    (path, root), (hung, before) = even(path, root, count - many), even(hung[stay], before[stay], many)
    path, root = np.r_[path, hung], np.r_[root, before]

    off = np.hypot(root[:, 0] - o["parting"], 0.5 * np.minimum(root[:, 1] - 0.09, 0)) - np.where(np.arange(count) < count - many, 0, 1)
    rank = 1 - np.argsort(np.argsort(off)) / count
    lock, locks = gather(np.c_[root, 0.5 * path[:, 25], 0.3 * path[:, 50]], o["lock"], random)
    tuft, tufts = gather(np.c_[root, 0.6 * path[:, 25], 0.4 * path[:, 50]], o["tuft"], random)
    layer = np.clip(rank + random.normal(0, o["over"], locks)[lock], 0.05, 1.05) * random.uniform(0.88, 1, count)
    went = step * np.arange(steps + 1)
    along, up = unit(np.gradient(path, axis=1)), path - middle
    up[..., 1] = np.maximum(up[..., 1], 0)
    up = unit(up)
    aside = np.radians(random.normal(0, o["twist"], locks))[lock][:, None] * 0.10 * (1 - np.exp(-went / 0.10)) + random.normal(0, 0.0012, count)[:, None]
    t, v, _ = flat(path + np.cross(up, along) * (aside * np.clip(went / 0.02, 0, 1))[..., None])
    v = np.maximum(v, floor)
    skin, top = grid(head.inner, t, v) + 0.0006, grid(outer, t, v)
    skin += (grid(hang(head.inner), t, v) - grid(head.inner, t, v)) * soft(went / 0.08)
    edge = cKDTree(cells[bare]).query(cells)[0]
    low = np.maximum(skin, top - grid(0.004 + 0.6 * np.maximum(edge - 0.004, 0), t, v))
    rise = 1 - np.exp(-went / (o["rise"] * (0.25 + 0.75 * np.clip((np.abs(root[:, 0] - o["parting"]) - 0.004) / 0.026, 0, 1)))[:, None])
    height = np.repeat(layer[:, None], steps + 1, 1)
    if pictures:
        c = cells.reshape(-1, 3)
        far, i = tree.query(c, 24, workers=-1)
        w = np.exp(-0.5 * (far / 0.004) ** 2)
        g = (ways[i] * (w * np.where((ways[i] * fall(c)[:, None]).sum(2) < 0, -1, 1))[..., None]).sum(1)
        much = np.linalg.norm(g, axis=1)
        sure = np.clip((0.012 - far[:, 0]) / 0.006, 0, 1) * np.clip((much / (w.sum(1) + 1e-9) - 0.8) / 0.15, 0, 1)
        g = unit(np.stack([grid(k.reshape(tall, across), t, v) for k in unit(g).T], -1))
        same = np.abs((g * along).sum(2))
        height *= 1 - 0.9 * ndimage.gaussian_filter1d(grid(sure.reshape(tall, across), t, v) * np.clip((0.97 - same) / 0.12, 0, 1), 4, axis=1)
    stands = (o["lift"] * np.clip(random.normal(0, 1, locks), -2, 2)[lock] + 0.4 * o["lift"] * random.normal(0, 1, tufts)[tuft])[:, None] * soft((root[:, 2:] + 0.10) / 0.05)
    p = solid(t, v, np.maximum(skin, skin * (1 - rise) + rise * (low + (top - low) * height) + stands * (went / 0.018) * np.exp(1 - went / 0.018)))
    for own, k, much, spread in ((tuft, tufts, "close", 0.18), (lock, locks, "gather", 0.12)):
        c = np.bincount(own).astype(float)
        heart = np.stack([np.stack([np.bincount(own, p[:, j, a]) / c for a in range(3)], 1) for j in range(steps + 1)], 1)
        by = np.clip(random.normal(o[much], spread, k), 0, 0.85)[own]
        p += (ndimage.gaussian_filter1d(heart, 2, axis=1)[own] - p) * (by[:, None] * np.clip((went - 0.004) / 0.03, 0, 1))[..., None]
    fly = random.random(count) < o["fly"]
    phase, long = random.uniform(0, 2 * np.pi, (count, 1, 3)), random.uniform(0.05, 0.12, (count, 1, 3))
    sway = np.sin(went[None, :, None] / long * 2 * np.pi + phase) - np.sin(phase)
    p += (sway * (np.where(fly, 0.0022, 0.0005) * random.uniform(0.4, 1.3, count))[:, None, None] + up * np.where(fly, random.exponential(0.004, count), 0)[:, None, None]) * np.clip(went / 0.045, 0, 1)[None, :, None]
    p = shoulders(p, went, layer, head.bust, head.neck, o["front"] + random.normal(0, 0.02, locks)[lock])

    far = np.c_[np.zeros(count), np.cumsum(np.linalg.norm(np.diff(p, axis=1), axis=2), 1)]
    long = o["length"] * np.clip(1 - o["uneven"] * np.abs(random.normal(0, 1, count)), 0.15, 1)
    full = np.clip((head.bald.query(root)[0] - 0.004 + random.normal(0, 0.0012, count)) / o["line"], 0, 1)
    show = np.flatnonzero(random.random(count) < 0.25 + 0.75 * full)
    share = np.linspace(0, 1, 32) ** 1.2
    out = np.stack([[np.interp(share * min(long[i], far[i, -1]), far[i], p[i, :, a]) for a in range(3)] for i in show]).transpose(0, 2, 1)
    dark = np.exp(random.normal(0, o["locks"], locks)[lock] + random.normal(0, o["hairs"], count))
    return out, (head.wide[random.permutation(count)] * (0.45 + 0.55 * np.clip(1.6 * full, 0, 1)))[show], dark[show]


def write(path, points, wide, dark):
    tone = np.clip(0.5 - 0.5 * np.log(dark), 0, 1)
    q = np.round(points * 50_000)
    assert np.abs(q).max() < 32_768
    with open(path, "wb") as f:
        f.write(b"BHAR" + np.array([1, *points.shape[:2]], "<u4").tobytes() + np.c_[wide, tone].astype("<f4").tobytes() + q.astype("<i2").tobytes())


def check():
    t, v, r = np.meshgrid([0.3, 2.0, 5.0], [-0.2, 0.0, 0.1], [0.09, 0.12], indexing="ij")
    a, b, c = flat(solid(t, v, r))
    assert np.allclose(a % (2 * np.pi), t) and np.allclose(b, v) and np.allclose(c, r)
    y = -step * np.arange(60)
    p = np.stack([np.stack([0 * y + 0.1, y, 0 * y + z], 1) for z in (-0.03, -0.07, -0.03)])
    p[2, :10, 2] = -0.14
    box = np.stack(np.meshgrid(np.linspace(-0.2, 0.2, 90), np.linspace(-0.4, -0.12, 60), [-0.1, 0.0]), -1).reshape(-1, 3)
    out = shoulders(p, step * np.arange(60), np.ones(3), box, np.array([[0, -0.12, -0.02]]), np.zeros(3))
    assert (out[0, 32:, 2] > 0.0).all() and (out[1:, 32:, 2] < -0.1).all() and np.allclose(out[:, 0, 2], [-0.03, -0.07, -0.14])


if __name__ == "__main__":
    if len(sys.argv) < 4:
        check()
        sys.exit(__doc__ if len(sys.argv) > 1 else 0)
    person, out, style = sys.argv[1:4]
    pictures = Pictures(*sys.argv[4:6], sys.argv[6:]) if len(sys.argv) > 6 else None
    points, wide, dark = grow(Head(person), json.load(open(style)), pictures)
    write(out, points, wide, dark)
    print(f"{len(points)} hairs of {points.shape[1]} points, {os.path.getsize(out) / 1e6:.1f} MB")
