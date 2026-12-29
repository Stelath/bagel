"""Grows long hair on a head that the tool made, each hair by itself, and writes it as a file for `.hair.groom` (../groom.zig).

    hair.py PERSON.gltf OUT.hair STYLE.json [VIEWS.json LINES.npz VIEW ...]

PERSON.gltf has long hair of the tool's own, not from such a file: where that grows and how its hairs differ in width is kept, and
there every root grows one hair, as many as a scalp has. STYLE.json holds what differs from `usual` below. Without pictures the
hair falls to both sides of the parting as the style says. With them it begins where they show it, lies as deep as its outline
there, and what lies on top goes the way of the lines traced over it: LINES.npz has for each VIEW of VIEWS.json (as compare.py takes them)
`VIEW_xy`, the points of all lines one after the other, `VIEW_n`, how many each has, and `VIEW_wall` and `VIEW_face`, where the wall
and where bare skin is seen.

Everything counts in metres from the middle between the eyes, y up, the face looking along z. A place is said as (round, up, out):
the angle about an upright line in the skull, the way along the skull over or under its top end, and how far off it."""
import json
import os
import sys
from types import SimpleNamespace

import numpy as np
from scipy import ndimage, sparse
from scipy.sparse.linalg import spsolve
from scipy.spatial import cKDTree

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import compare

usual = dict(
    seed=4, dense=170,  # hairs a square centimetre of scalp; 133 to 163 in Thai women, 214 to 230 in Caucasians (Leerunyakul and Suchonwanit 2020)
    wide=0.00007, length=0.40, uneven=0.12,  # how wide and how long, and by what share hairs differ in length
    parting=0.0, volume=0.020,  # how far to their left it is parted; how far off the skin the outermost lies where enough grows under it
    back=0.35, inward=0.0,  # how far it is combed back from the face, and how far its ends turn in under the chin
    open=0.80,  # the angle to each side that it leaves of the face at the eyes
    curtain=0.045, swing=0.6,  # how far back from the hairline over the forehead hair lies over all other; how far that swings out by the cheek
    rise=0.012,  # behind so wide a strip of roots their hairs have lifted what lies on them most of that way
    lock=0.012, tuft=0.0045, gather=0.40, close=0.65,  # how large locks and tufts are at the root, and how far each draws together
    twist=3.5, over=0.16,  # how far locks turn aside, degrees, and lie over each other
    lift=0.003,  # how far one lock stands up more than another where it rolls over, two centimetres from its root; not at the crown
    fly=0.017, line=0.007,  # the share that flies, and how wide the hairline's thin edge is
    locks=0.30, hairs=0.35,  # how far locks and hairs differ in how dark they are, as a logarithm
    front=0.030,  # how far behind the shoulders' middle hair still falls before them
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
    """The skin under the hair, as a height over the places, and what grew there."""

    def __init__(s, path):
        parts, eyes = compare.read(path)
        s.eyes = eyes.mean(0)
        s.skin = parts["face"][0][np.unique(parts["face"][1])] - s.eyes
        s.faces = parts["face"][0][parts["face"][1].reshape(-1, 3)] - s.eyes
        t, v, r = flat(s.skin)
        k = (v > floor) & (np.abs(s.skin[:, 0]) < 0.26)
        s.inner = np.zeros((tall, across))
        np.maximum.at(s.inner, cell(t[k], v[k]), r[k])
        while (s.inner == 0).any():
            s.inner = np.where(s.inner == 0, ndimage.maximum_filter(s.inner, 3, mode=("nearest", "wrap")), s.inner)
        # The shoulders come later (`shoulders`): here hair hangs past a neck, which itself is to be passed.
        neck = int((-0.105 - floor) / row)
        s.inner[:neck] = np.minimum(s.inner[:neck], 0.115)
        s.inner = ndimage.gaussian_filter(s.inner, 1, mode=("nearest", "wrap"))
        s.bust = np.concatenate([parts[k][0][parts[k][1]].reshape(-1, 3) for k in ("body", "shirt", "jacket") if k in parts]) - s.eyes
        s.neck = s.skin[(s.skin[:, 1] < -0.115) & (np.abs(s.skin[:, 0]) < 0.02)]
        s.bust = np.concatenate([s.bust, s.skin[s.skin[:, 1] < -0.13]])
        s.roots, s.wide = roots(path)
        # A file's hairs begin where others do, in rows with holes between, and what grew from those would keep them.
        if len(np.unique(s.roots.round(5), axis=0)) < 0.9 * len(s.roots):
            sys.exit("this head's hair comes from a file: make the look once without .groom")
        s.grown(s.roots - s.eyes)

    def grown(s, roots):
        s.roots, s.scalp = roots, cKDTree(roots)
        near = s.skin[(s.skin[:, 1] > -0.02) & (s.skin[:, 2] > -0.10)]
        s.bald = cKDTree(near[s.scalp.query(near)[0] > 0.004])

    def on(s, p):
        t, v, _ = flat(p)
        return solid(t, v, grid(s.inner, t, v))


def roots(path):
    """Where the tool's own long hairs begin and how wide each is: the first two corners of a ribbon."""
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
            # The brows' hairs are in it too, from the darker end of its image.
            first = np.flatnonzero((uv[:, 1] == 0) & (uv[:, 0] > 0.18))[::2]
            # A ribbon comes out of the skin as a point: its next row is as wide as the hair.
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

    def conform(s, points, skin, rendered=None):
        """Fit the outside of the locks without sliding the roots. For a second pass, rendered maps view names to foreground masks."""
        w, h = s.size

        def field(mask):
            return ndimage.gaussian_filter(ndimage.distance_transform_edt(mask) - ndimage.distance_transform_edt(~mask), 4)

        arc = np.linalg.norm(points - points[:, :1], axis=2)
        free = soft(arc / 0.032)
        # All rendered masks measure the same groom. Changing it between cameras biases the last correction.
        correction = np.zeros_like(points) if rendered is not None else None
        for name, view in s.views.items():
            target = field(~s.lines[name + "_wall"])
            x, y, z = view.put(points.reshape(-1, 3)).T
            i = np.clip(y.astype(int), 0, h - 1), np.clip(x.astype(int), 0, w - 1)
            if rendered is None:
                inside = (x >= 0) & (x < w) & (y >= 0) & (y < h)
                mass = np.zeros((h, w))
                np.add.at(mass, i, inside.astype(float))
                # The face can form the silhouette itself, especially in profile.
                a, b = view.put(skin)[:, :2].astype(int).T
                seen = (a >= 0) & (a < w) & (b >= 0) & (b < h)
                np.add.at(mass, (b[seen], a[seen]), 1)
                current = field(ndimage.binary_fill_holes(ndimage.gaussian_filter(mass, 6) > 0.28))
            else:
                mask = np.asarray(rendered[name], bool)
                if mask.shape != (h, w) or not mask.any() or mask.all():
                    raise ValueError(f"{name}: expected foreground and background at the camera resolution")
                current = field(mask)
            gy, gx = np.gradient(current)
            edge = np.minimum(np.minimum(x, w - x), np.minimum(y, h - y))
            gap = current[i] - target[i]
            if rendered is None:
                move = 0.80 * np.clip(gap, -32, 32) * soft((85 - current[i]) / 75) * soft((edge + 20) / 22)
            else:
                move = 0.62 * np.clip(gap, -26, 26) * soft((68 - current[i]) / 59) * soft(edge / 16)
            shift = (move * z / view.f)[:, None] * (gx[i][:, None] * view.r - gy[i][:, None] * view.u)
            if rendered is None:
                points += ndimage.gaussian_filter1d(shift.reshape(points.shape), 1.1, axis=1) * free[..., None]
            else:
                correction += shift.reshape(points.shape)
        if correction is not None:
            points += ndimage.gaussian_filter1d(correction, 1, axis=1) * free[..., None]

    def outline(s):
        """The edge of the hair against the wall: of each ray along it the point nearest to the skull's upright line."""
        out, (w, h) = [], s.size
        for n in s.names:
            wall = ndimage.binary_opening(~s.lines[n + "_wall"], iterations=2)
            rows, cols = np.flatnonzero(wall.any(1)), np.flatnonzero(wall.any(0))
            left, right, top = np.argmax(wall, 1), w - 1 - np.argmax(wall[:, ::-1], 1), np.argmax(wall, 0)
            # Where it leaves the picture it is taken to go on a little.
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

    def bare(s, outer, q):
        """Which of the places `q` on a layer the first picture that sees them shows as skin."""
        said = np.zeros(len(q))
        for n in s.names:
            xy = s.views[n].put(q)[:, :2]
            inside = ((xy >= 0) & (xy < np.array(s.size) - 1)).all(1)
            seen = np.zeros(len(q), bool)
            seen[inside] = np.linalg.norm(s.hit(n, xy[inside], outer) - q[inside], axis=1) < 0.012
            i = np.round(np.nan_to_num(xy)).astype(int).clip(0, np.array(s.size) - 1)
            face = ndimage.binary_erosion(s.lines[n + "_face"], iterations=5)[i[:, 1], i[:, 0]]
            said = np.where(said == 0, np.where(seen, np.where(face, -1, 1), 0), said)
        return said < 0

    def ways(s, outer, fall):
        """Places on that layer and the way hair goes there, by the lines."""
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
                # The parting itself is no hair.
                if keep.sum() < 16 or ((np.abs(l[:, 0]) < 0.008).mean() > 0.8 and l[:, 1].min() > 0.06):
                    continue
                g, l = unit(g[keep]), l[keep]
                at.append(l[::4])
                way.append((g * (np.sign((g * fall(l)).sum()) or 1))[::4])
        return np.concatenate(at), np.concatenate(way)


def hang(r, under=0.0):
    """Below the height `under` from the widest place above straight down: hair does not follow the jaw in to the neck."""
    r = r.copy()
    for y in range(int((under - floor) / row), -1, -1):
        r[y] = np.maximum(r[y], r[y + 1] - 0.15 * row)
    return r


def shell(head, volume, points):
    """The outermost layer: a smooth height through `points`, and where there are none `volume` over the skin."""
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
    # Nor does it end where the pictures do.
    return hang(np.maximum(solved.reshape(tall, across), head.inner + 0.005), max(v.min() + 0.01, floor) if len(points) else 0.0)


def gather(x, size, random):
    """Groups of neighbours by the rows of `x`, none wider than `size`."""
    tree, own, n = cKDTree(x), np.full(len(x), -1), 0
    for i in random.permutation(len(x)):
        if own[i] < 0:
            j = np.array(tree.query_ball_point(x[i], size))
            own[j[own[j] < 0]] = n
            n += 1
    return own, n


def strew(head, dense, random):
    """Places on the scalp for `dense` hairs a square centimetre, none twice and none much nearer to the next than need be; fewer where
    the head's own hair is thinner than usual, as at the hairline."""
    near = lambda p: head.scalp.query_ball_point(p, 0.004, return_length=True, workers=-1)
    usual = np.median(near(head.roots))
    a, b, c = head.faces.transpose(1, 0, 2)
    on = head.scalp.query((a + b + c) / 3)[0] < 0.006
    a, b, c = a[on], b[on], c[on]
    area = 0.5 * np.linalg.norm(np.cross(b - a, c - a), axis=1)
    many = round(8 * dense * 1e4 * area.sum())
    k, u, v = random.choice(len(area), many, p=area / area.sum()), random.random(many), random.random(many)
    u, v = np.where(u + v > 1, 1 - u, u)[:, None], np.where(u + v > 1, 1 - v, v)[:, None]
    p = a[k] + u * (b[k] - a[k]) + v * (c[k] - a[k])
    p = p[random.random(many) < np.minimum(near(p) / usual, 1)]
    # Of two that are too near to each other the later one goes, until none are.
    pairs = cKDTree(p).query_pairs(np.sqrt(0.55 / (dense * 1e4)), output_type="ndarray")
    first, last = pairs.min(1), pairs.max(1)
    stays, open_ = np.zeros(len(p), bool), np.ones(len(p), bool)
    while open_.any():
        led = np.zeros(len(p), bool)
        led[last[open_[first] & open_[last]]] = True
        new = open_ & ~led
        stays |= new
        open_ &= led
        open_[last[new[first]]] = False
    return p[stays]


def pair(at, root, reach):
    """For each place of `at` a root within `reach` that no other gets, or -1."""
    _, i = cKDTree(root).query(at, min(48, len(root)), distance_upper_bound=reach, workers=-1)
    got, free = np.full(len(at), -1), np.r_[np.ones(len(root), bool), False]
    for near in i.T:
        ask = np.flatnonzero((got < 0) & free[near])
        who, first = np.unique(near[ask], return_index=True)
        got[ask[first]], free[who] = who, False
    return got


def shoulders(p, went, layer, bust, neck, front, lean=0.8):
    """What would fall into the shoulders lies before or behind them, and leans that way from further up; before them it leaves the
    throat bare."""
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
    # What grows behind the ears falls down the back, or it would go through the neck.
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


def attach(p, roots, went):
    """Keep the sampled skin contact while blending into the smoothed shell."""
    p += (roots - p[:, 0])[:, None] * (1 - soft(went / 0.012))[:, None]


def crown(p, parting, lift):
    """Roll over the part before falling away from it, so the two sides meet at the crest."""
    root = p[:, :1]
    height = soft((root[..., 1] - 0.070) / 0.028)
    near = np.exp(-((root[..., 0] - parting) / 0.010) ** 2)
    arc = np.linalg.norm(p - root, axis=2)
    bend = height * near * soft(arc / 0.012) * np.exp(-(arc / 0.046) ** 2)
    p[..., 0] -= (p[..., 0] - parting) * 0.48 * bend
    # Short side-to-side variation at the crest breaks up a ruler-straight slot.
    p[..., 0] += lift * np.sin(260 * root[..., 2]) * bend
    p[..., 1] += 1.6 * lift * bend


def grow(head, style, pictures=None):
    """Points from the root out for each hair, its width, and how dark it is against the others, as a factor of its pigment."""
    o = {**usual, **style}
    random = np.random.default_rng(o["seed"])
    if pictures:
        # Hair begins where they show it.
        kept = ~pictures.bare(head.inner, head.roots)
        head.wide = head.wide[kept]
        head.grown(head.roots[kept])
    root = strew(head, o["dense"], random)
    count = len(root)

    def fall(q, swing=0.0):
        # Away from the parting, then down; in and forward again near the end, if the style has it so.
        off, top = q[..., 0] - o["parting"], soft((q[..., 1] - 0.05) / 0.03)
        low = soft((0.03 - q[..., 1]) / 0.12)
        # Behind the ears it hangs.
        side = np.where(off < 0, -1, 1) * (1 - 0.85 * soft((-0.10 - q[..., 2]) / 0.05))
        # A curtain closes in on the eyes, swings out over the cheekbones and hangs from there.
        near = soft((q[..., 2] + 0.06) / 0.05)
        aside = near * swing * (1.6 * np.exp(-(((q[..., 1] + 0.030) / 0.022) ** 2)) - 0.9 * np.exp(-(((q[..., 1] - 0.035) / 0.025) ** 2)))
        return np.stack([side * (np.maximum(np.clip(np.abs(off) / 0.02, 0.8 * near, 1), top) - 0.6 * low * (1 + o["inward"]) + aside), -1 + 0.7 * top, -o["back"] * (1 - low) + o["inward"] * low], -1)

    tt, vv = np.meshgrid(np.arange(across) * 2 * np.pi / across, floor + row * np.arange(tall))
    outer = shell(head, o["volume"], pictures.outline() if pictures else np.zeros((0, 3)))
    cells = solid(tt, vv, outer)
    if pictures:
        bare = pictures.bare(outer, cells.reshape(-1, 3)).reshape(tall, across)
        known, ways = pictures.ways(outer, fall)
        tree = cKDTree(known)
    else:
        # In front, below where hair begins, there is a face, which opens from the parting down.
        bald = head.scalp.query(solid(tt, vv, head.inner))[0] > 0.012
        below = np.clip((vv[:, 0][bald[:, 0] & (vv[:, 0] > 0)].max() - vv) / 0.05, 0, 1)
        bare = bald & (np.abs(tt - np.pi) > np.pi - o["open"] * np.sqrt(below) - 0.25 * soft((-0.01 - vv) / 0.05)) & (below > 0) & (vv > -0.10)

    def way(q, d, swing):
        to = unit(fall(q, swing))
        if not pictures:
            return to
        # The parting has two sides, and neither knows of the other.
        close = (q[:, 1] > 0.05) & (np.abs(q[:, 0] - o["parting"]) < 0.012)
        q = np.where(close[:, None], np.c_[o["parting"] + np.where(q[:, 0] < o["parting"], -0.012, 0.012), q[:, 1:]], q)
        far, i = tree.query(q, 32, workers=-1)
        w = np.exp(-0.5 * (far / np.maximum(0.004, 0.5 * far[:, :1])) ** 2)
        # Where one layer lies over another both are seen: a hair goes on with the lines that go its way.
        w *= np.maximum((ways[i] * d[:, None]).sum(2), 0.3) ** 6
        w *= np.where((q[:, None, 1] > 0.05) & (np.abs(q[:, None, 0]) < 0.04) & (known[i][..., 0] * q[:, None, 0] < 0), 1e-3, 1)
        g = unit((ways[i] * w[..., None]).sum(1) + 1e-6 * d)
        lost = np.clip((far[:, 0] - 0.012) / 0.03, 0, 1)[:, None]
        return unit(g * (1 - lost) + lost * np.array([0, -1.0, 0]))

    def on_shell(q):
        t, v, _ = flat(q)
        v = np.maximum(v, floor)
        return solid(t, v, grid(outer, t, v))

    # Hair goes past the face: how far each place is from its edge, below 0 in it, and which way leads out.
    edge, out = np.zeros(cells.shape[:2]), np.zeros(cells.shape)
    for here, sign in ((~bare, 1), (bare, -1)):
        far, i = cKDTree(cells[~here]).query(cells[here])
        edge[here], out[here] = sign * far, sign * (cells[here] - cells[~here][i])
    out = np.stack([ndimage.gaussian_filter(k, 1.5, mode=("nearest", "wrap")) for k in out.transpose(2, 0, 1)])

    def march(q, steps, swing=0.0, sign=1):
        d, rows = unit(fall(q, swing)), [q]
        for k in range(steps):
            g, up = way(q, d, swing), q - middle
            up[:, 1] = np.maximum(up[:, 1], 0)
            up = unit(up)
            d = unit(d + unit(g - up * (g * up).sum(1)[:, None]))
            if sign > 0:
                t, v, _ = flat(q)
                aside = unit(np.stack([grid(k, t, v) for k in out], -1))
                near = np.clip(0.5 - grid(edge, t, v) / 0.006, 0, 1)[:, None]
                d = unit(d - near * np.minimum((d * aside).sum(1), 0)[:, None] * aside + 0.3 * near * np.where(q[:, :1] < o["parting"], -1, 1) * [1, 0, 0])
            q = on_shell(q + sign * step * d)
            rows.append(q)
        return np.stack(rows, 1)

    # Each root grows one hair, from the root on. What begins at the hairline over the forehead is a curtain, which swings out.
    steps, went = round(0.52 / step), step * np.arange(round(0.52 / step) + 1)
    front = (root[:, 1] > 0.03) & (head.bald.query(root)[0] < o["curtain"])
    path = march(on_shell(root), steps, np.where(front, o["swing"], 0.0))
    # Combed side by side only the first centimetre's hairs would reach the edge of the curtain, too few to hide a forehead: some locks
    # from further back fall forward and go on along with one from nearer to the hairline.
    far, i = head.bald.query(root)
    some, many = gather(root, 0.008, random)
    ahead = root + (head.bald.data[i] - root) * (random.random(many)[some] * np.clip(1 - 0.002 / np.maximum(far, 1e-6), 0, 1))[:, None]
    beside = lambda q: np.c_[q, 0.1 * np.sign(root[:, 0] - o["parting"])]
    _, i = cKDTree(beside(root)).query(beside(ahead), workers=-1)
    path = np.where(front[:, None, None], on_shell(path + (path[i] - path) * soft(went / 0.07)[:, None]), path)
    if pictures:
        # What the pictures show lies on top: from places all over what they show back along the lines to the scalp, where one root takes that way.
        t, v = random.uniform(-np.pi, np.pi, 8 * count), random.uniform(floor + 0.02, round_top * np.pi / 2, 8 * count)
        q = solid(t, v, grid(outer, t, v))[(random.random(8 * count) * outer.max() < grid(outer, t, v) * np.cos(np.maximum(v, 0) / round_top)) & (grid(edge, t, v) > 0)]
        q = q[tree.query(q)[0] < 0.012][: count // 2]
        on = march(q, steps)
        over = lambda p: grid(edge, *flat(p)[:2]) < -0.001
        past = over(on[:, :70]).mean(1) < 0.05
        q, on = q[past], on[past]
        back = march(q, 70, sign=-1)
        # Neither from beyond the parting nor over the face.
        under, side = head.on(back), lambda p: np.where(p[..., 1] > 0.05, np.sign(p[..., 0] - o["parting"]), 0)
        crossed = np.abs(np.diff(side(back), axis=1, prepend=side(back)[:, :1])) > 1
        can = (head.scalp.query(under)[0] < 0.004) & (np.cumsum(crossed | over(back), 1) == 0)
        own, at, spare, apart = np.full(len(q), -1), np.zeros(len(q), int), np.arange(count), lambda p: np.c_[p, 0.1 * side(p)]
        for reach in (0.012, 0.012, 0.018, 0.025):
            go = np.flatnonzero((own < 0) & can.any(1))
            # Most of what is seen comes from the parting.
            k = np.argmax(np.where(can[go], random.random(can[go].shape) ** (1 / (1 + 0.12 * np.arange(can.shape[1]))), -1), 1)
            got = pair(apart(under[go, k]), apart(root[spare]), reach)
            go, k, got = go[got >= 0], k[got >= 0], got[got >= 0]
            own[go], at[go], spare = spare[got], k, np.delete(spare, got)
        n = np.flatnonzero(own >= 0)
        k, own = np.arange(steps + 1) - at[n, None], own[n]
        line = np.where((k < 0)[..., None], back[n[:, None], np.maximum(-k, 0)], on[n[:, None], np.maximum(k, 0)])
        path[own] = on_shell(line + (path[own, :1] - line[:, :1]) * np.exp(-went / 0.03)[:, None])

    lock, locks = gather(np.c_[root, 0.5 * path[:, 25], 0.3 * path[:, 50]], o["lock"], random)
    tuft, tufts = gather(np.c_[root, 0.6 * path[:, 25], 0.4 * path[:, 50]], o["tuft"], random)
    along, up = unit(np.gradient(path, axis=1)), path - middle
    up[..., 1] = np.maximum(up[..., 1], 0)
    up = unit(up)
    aside = np.radians(random.normal(0, o["twist"], locks))[lock][:, None] * 0.10 * (1 - np.exp(-went / 0.10)) + random.normal(0, 0.0012, count)[:, None]
    t, v, _ = flat(path + np.cross(up, along) * (aside * np.clip(went / 0.02, 0, 1))[..., None])
    v = np.maximum(v, floor)
    # Hair lies on what grows beneath it: at each place the further it has come the higher, and the more hairs pass there the thicker all of it.
    block = lambda y, x: (y // 3 * across + x // 3).ravel()
    here, come = block(*cell(t, v)), (went + np.where(front, o["curtain"], 0)[:, None]).ravel()
    pass_by = np.bincount(here, minlength=tall * across)
    height = np.empty(len(here))
    height[np.lexsort((come, here))] = np.arange(len(here)) - np.repeat(np.cumsum(pass_by) - pass_by, pass_by)
    height = ndimage.gaussian_filter1d((height / pass_by[here]).reshape(t.shape), 3, axis=1) + random.normal(0, o["over"], locks)[lock][:, None]
    height = np.clip(height, 0.02, 1.05) * random.uniform(0.88, 1, count)[:, None] * np.clip(went / 0.006, 0, 1)
    size = np.bincount(block(*np.indices(outer.shape)), (outer * np.cos(np.maximum(vv, 0) / round_top)).ravel(), tall * across) * row * 2 * np.pi / across
    thick = 1 - np.exp(-pass_by * step / np.maximum(size, 1e-9) / (o["dense"] * 1e4 * o["rise"]))
    thick = ndimage.gaussian_filter(thick[block(*np.indices(outer.shape))].reshape(outer.shape), 2, mode=("nearest", "wrap"))
    skin, top = grid(head.inner, t, v) + 0.0006, grid(outer, t, v)
    skin += (grid(hang(head.inner), t, v) - grid(head.inner, t, v)) * soft(went / 0.08)
    top = skin + np.maximum(top - skin, 0) * grid(thick, t, v)
    # It is thin at the edge of the face.
    low = np.maximum(skin, top - grid(0.004 + 0.6 * np.maximum(edge - 0.004, 0), t, v))
    if pictures:
        # What is seen lies on top: a hair that goes another way than the lines there lies under them.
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
    out = 1 - np.exp(-went / 0.003)
    p = solid(t, v, np.maximum(skin, skin * (1 - out) + out * (low + (top - low) * height) + stands * height * (went / 0.018) * np.exp(1 - went / 0.018)))
    for own, k, much, spread in ((tuft, tufts, "close", 0.18), (lock, locks, "gather", 0.12)):
        c = np.bincount(own).astype(float)
        heart = np.stack([np.stack([np.bincount(own, p[:, j, a]) / c for a in range(3)], 1) for j in range(steps + 1)], 1)
        by = np.clip(random.normal(o[much], spread, k), 0, 0.85)[own]
        p += (ndimage.gaussian_filter1d(heart, 2, axis=1)[own] - p) * (by[:, None] * np.clip((went - 0.004) / 0.03, 0, 1))[..., None]
    fly = random.random(count) < o["fly"]
    phase, long = random.uniform(0, 2 * np.pi, (count, 1, 3)), random.uniform(0.05, 0.12, (count, 1, 3))
    sway = np.sin(went[None, :, None] / long * 2 * np.pi + phase) - np.sin(phase)
    p += (sway * (np.where(fly, 0.0022, 0.0005) * random.uniform(0.4, 1.3, count))[:, None, None] + up * np.where(fly, random.exponential(0.004, count), 0)[:, None, None]) * np.clip(went / 0.045, 0, 1)[None, :, None]
    p = shoulders(p, went, height.mean(1), head.bust, head.neck, o["front"] + random.normal(0, 0.02, locks)[lock])
    attach(p, root, went)

    far = np.c_[np.zeros(count), np.cumsum(np.linalg.norm(np.diff(p, axis=1), axis=2), 1)]
    long = o["length"] * np.clip(1 - o["uneven"] * np.abs(random.normal(0, 1, count)), 0.15, 1)
    # The hairline begins with single hairs, finer than the rest and shorter: from half a centimetre to all of it, by the same share over each part of the way.
    full = np.clip((head.bald.query(root)[0] - 0.004 + random.normal(0, 0.0012, count)) / o["line"], 0, 1)
    long = 0.005 * (long / 0.005) ** full
    # More samples in the first centimetre without leaving long straight segments at the tips.
    t = np.linspace(0, 1, 32)
    share = t * (1 - 0.94 * (1 - t) ** 4)
    out = np.stack([[np.interp(share * min(long[i], far[i, -1]), far[i], p[i, :, a]) for a in range(3)] for i in range(count)]).transpose(0, 2, 1)
    if pictures:
        pictures.conform(out, head.skin)
    crown(out, o["parting"], o["lift"])
    dark = np.exp(random.normal(0, o["locks"], locks)[lock] + random.normal(0, o["hairs"], count))
    wide = random.choice(head.wide, count) * (o["wide"] / np.median(head.wide))
    return out, wide * (0.45 + 0.55 * np.clip(1.6 * full, 0, 1)), dark


def write(path, points, wide, dark):
    # The hairs' image goes from e times as dark to e times as pale.
    tone = np.clip(0.5 - 0.5 * np.log(dark), 0, 1)
    q = np.round(points * 50_000)
    assert np.abs(q).max() < 32_768
    with open(path, "wb") as f:
        f.write(b"BHAR" + np.array([1, *points.shape[:2]], "<u4").tobytes() + np.c_[wide, tone].astype("<f4").tobytes() + q.astype("<i2").tobytes())


def check():
    t, v, r = np.meshgrid([0.3, 2.0, 5.0], [-0.2, 0.0, 0.1], [0.09, 0.12], indexing="ij")
    a, b, c = flat(solid(t, v, r))
    assert np.allclose(a % (2 * np.pi), t) and np.allclose(b, v) and np.allclose(c, r)
    # Hair that hangs through a box of shoulders comes to lie before it or behind it, and behind it if it grew at the back.
    y = -step * np.arange(60)
    p = np.stack([np.stack([0 * y + 0.1, y, 0 * y + z], 1) for z in (-0.03, -0.07, -0.03)])
    p[2, :10, 2] = -0.14
    box = np.stack(np.meshgrid(np.linspace(-0.2, 0.2, 90), np.linspace(-0.4, -0.12, 60), [-0.1, 0.0]), -1).reshape(-1, 3)
    out = shoulders(p, step * np.arange(60), np.ones(3), box, np.array([[0, -0.12, -0.02]]), np.zeros(3))
    assert (out[0, 32:, 2] > 0.0).all() and (out[1:, 32:, 2] < -0.1).all() and np.allclose(out[:, 0, 2], [-0.03, -0.07, -0.14])
    # A square of 4 centimetres gets as many roots as asked for, none beside another, though the head's own stand in heaps.
    random = np.random.default_rng(1)
    old = np.round(random.random((1300, 3)) * [0.04, 0.04, 0], 3)
    a, b, c, d = np.array([[0, 0, 0], [0.04, 0, 0], [0, 0.04, 0], [0.04, 0.04, 0]])
    new = strew(SimpleNamespace(roots=old, scalp=cKDTree(old), faces=np.array([[a, b, c], [b, d, c]])), 170, random)
    path = new[:, None] + np.array([[0, 0, 0.001], [0.006, 0, 0.002], [0.012, 0, 0.003]])
    attach(path, new, np.array([0, 0.006, 0.012]))
    assert np.allclose(path[:, 0], new) and np.allclose(path[:, :, 2], [0, 0.0015, 0.003])
    assert abs(len(new) / (170 * 16) - 1) < 0.1 and cKDTree(new).query(new, 2)[0][:, 1].min() > 0.0005
    # Of three that ask for two roots two get one each.
    got = pair(np.zeros((3, 3)), np.array([[0.001, 0, 0], [0.002, 0, 0], [0.5, 0, 0]]), 0.01)
    assert sorted(got) == [-1, 0, 1]
    # A wider target should pull the free ends out without shifting any root.
    view = compare.View([160, 160], 2 * np.arctan(0.08), dict(at=[0, 0, 1], way=[0, 0, -1], up=[0, 1, 0]), np.zeros(3))
    y, x = np.mgrid[:160, :160]
    wall = (abs(x - 80) > 55) | (abs(y - 80) > 50)
    photo = SimpleNamespace(size=(160, 160), views={"front": view}, lines={"front_wall": wall})
    points = np.zeros((1200, 10, 3))
    points[:, :, 0] = np.linspace(0, 0.035, 10)
    points[:, :, 1] = np.linspace(-0.045, 0.045, len(points))[:, None]
    roots = points[:, 0].copy()
    Pictures.conform(photo, points, roots)
    assert np.array_equal(points[:, 0], roots) and np.mean(points[:, -1, 0]) > 0.036
    original = points.copy()
    Pictures.conform(photo, points, roots, {"front": ~wall})
    assert np.array_equal(points, original)
    Pictures.conform(photo, points, roots, {"front": (x < 120) & ~wall})
    assert np.array_equal(points[:, 0], roots) and np.mean(points[:, -1, 0]) > np.mean(original[:, -1, 0])
    points[:, :, 1] += 0.1
    before = points.copy()
    crown(points, 0, 0.003)
    assert np.array_equal(points[:, 0], before[:, 0]) and points[600, 4, 1] > before[600, 4, 1]


if __name__ == "__main__":
    if len(sys.argv) < 4:
        check()
        sys.exit(__doc__ if len(sys.argv) > 1 else 0)
    person, out, style = sys.argv[1:4]
    pictures = Pictures(*sys.argv[4:6], sys.argv[6:]) if len(sys.argv) > 6 else None
    points, wide, dark = grow(Head(person), json.load(open(style)), pictures)
    write(out, points, wide, dark)
    print(f"{len(points)} hairs of {points.shape[1]} points, {os.path.getsize(out) / 1e6:.1f} MB")
