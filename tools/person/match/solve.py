"""Finds the head whose points fall where pictures show them, all pictures at once.

    solve.py MODELS POINTS.npz OUT.npz [--lens 2400] [--size 780x956] [--views 012] [--female 1] [--white 1 ...] [--step a|b|c|e] [--face NAME.face]
                                 [--marks MARKS.json --names front,turned,side]

MODELS holds gnm-v4/gnm_head.npz and gnm-sampler/identity_decoder_model.npz. POINTS.npz has `index`, points of the net, and for every
picture where a network saw them, `points` in pixels from its corner, and how sure it was, `variance` in square pixels. Step a frees
the cameras and where the eyes look, step b who it is and how the face is held as well, step c brings in the curves of MARKS.json (as
compare.py reads them): what is drawn of the head has the same edges, and each point of a curve pulls the nearest one across, never
along. A fifth of them only watches. Step e holds all that and moves the points of the net themselves by what the numbers cannot say,
as a skin that would rather not bend. Every term is (error / sigma)^2."""
import argparse
import json
import os
import sys

import numpy as np
from scipy import ndimage, sparse
from scipy.spatial import cKDTree

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import compare  # noqa: E402
import net  # noqa: E402


def turn(w):
    a = np.linalg.norm(w) + 1e-12
    k = np.array(w) / a
    K = np.array([[0, -k[2], k[1]], [k[2], 0, -k[0]], [-k[1], k[0], 0]])
    return np.eye(3) + np.sin(a) * K + (1 - np.cos(a)) * K @ K


def people(file, conditions, count=2000):
    """The mean and the spread of the numbers of people drawn by the model's own sampler, with what model.zig's `vary` adds."""
    z = np.load(file, allow_pickle=False)
    x = np.concatenate([np.random.default_rng(1).standard_normal((count, 64)), np.tile(conditions, (count, 1))], 1)
    for l in range(5):
        x = x @ z[f"kernel_{l}"] + z[f"bias_{l}"]
        if l < 4:
            x = np.maximum(x, 0)
    has = np.r_[np.full(30, 0.55), np.full(50, 0.82), np.ones(173)]
    return x.mean(0), np.cov(x.T) + np.diag(1 - has**2 + 1e-3)


class Places:
    """Points of the net, or between them, that belong together: `weights` makes them of the net's points; `eye` is 0 or 1 where
    they turn with the left or the right one, else -1."""

    def __init__(s, head, weights, eye=None):
        s.weights, s.rest = weights, weights @ head.rest
        s.basis = (weights @ head.basis.transpose(1, 2, 0).reshape(len(head.rest), -1)).reshape(-1, 3, len(head.basis))
        s.eye = np.full(len(s.rest), -1) if eye is None else eye


class Problem:
    """Unknown: the head's 636 numbers, then for each picture three of turning, three of place, and two for each eye."""

    def __init__(s, head, mean, spread, held, lens, size, views):
        s.head, s.lens, s.middle, s.views = head, lens, np.array(size) / 2, views
        s.n = len(head.basis)
        s.mean = np.r_[mean, np.zeros(s.n - 253)]
        s.stiff = np.zeros((s.n, s.n))
        s.stiff[:253, :253] = np.linalg.inv(spread)
        s.stiff[range(253, s.n), range(253, s.n)] = 1 / held**2
        s.x, s.off = s.mean.copy(), np.zeros_like(head.rest)
        s.R, s.t, s.gaze = [np.diag([1.0, -1, -1])] * len(views), [np.zeros(3)] * len(views), np.zeros((len(views), 2, 2))
        j = [head.joints["left_eye"], head.joints["right_eye"]]
        s.eye_rest, s.eye_basis = head.joint_rest[j], np.zeros((2, 3, s.n))
        s.eye_basis[:, :, :253] = head.joint_basis[:, j].transpose(1, 2, 0)

    def look(s, v, places, slopes=False):
        """Where places are seen on picture `v`, and their depth, or how that changes with what is unknown."""
        X, D = places.rest + places.basis @ s.x + places.weights @ s.off, places.basis
        about = []
        for e in (0, 1):
            m = places.eye == e
            if not m.any():
                continue
            J = s.eye_rest[e] + s.eye_basis[e] @ s.x
            a, b = s.gaze[v, e]
            G = turn([0, a, 0]) @ turn([b, 0, 0])
            r = X[m] - J
            X = X.copy()
            X[m] = J + r @ G.T
            if slopes:
                D = D.copy()
                D[m] = s.eye_basis[e] + np.einsum("ab,kbn->kan", G, D[m] - s.eye_basis[e])
                da = np.cross([0, 1, 0], r @ G.T)
                db = np.cross([1, 0, 0], r @ turn([b, 0, 0]).T) @ turn([0, a, 0]).T
                about.append((e, m, np.stack([da, db], 2)))
        P = X @ s.R[v].T + s.t[v]
        u = P[:, :2] / P[:, 2:]
        if not slopes:
            return s.lens * u + s.middle, P[:, 2]
        o = s.n + 10 * v
        J = np.zeros((len(P), 3, s.n + 10 * len(s.views)))
        J[:, :, : s.n] = np.einsum("ab,kbn->kan", s.R[v], D)
        for k in range(3):
            J[:, :, o + k] = np.cross(np.eye(3)[k], P - s.t[v])
            J[:, k, o + 3 + k] = 1
        for e, m, d in about:
            J[np.ix_(m, range(3), [o + 6 + 2 * e, o + 7 + 2 * e])] = np.einsum("ab,kbn->kan", s.R[v], d)
        return s.lens * u + s.middle, s.lens * (J[:, :2] - u[:, :, None] * J[:, 2:3]) / P[:, 2:, None]

    def place(s, v, places, seen, sigma):
        """A first camera: turned about the head's height by whatever fits best."""
        keep, best = places.eye < 0, None
        few = Places.__new__(Places)
        few.weights, few.rest, few.basis, few.eye = places.weights[keep], places.rest[keep], places.basis[keep], places.eye[keep]
        q, w = seen[keep], 1 / sigma[keep, None]
        for a in np.arange(-1.8, 1.81, 0.2):
            s.R[v] = np.diag([1.0, -1, -1]) @ turn([0, a, 0])
            Y = (few.rest + few.basis @ s.x) @ s.R[v].T
            far = s.lens * 0.22 / np.ptp(q[:, 1])
            s.t[v] = np.r_[((q - s.middle) / s.lens * far).mean(0) - Y[:, :2].mean(0), far - Y[:, 2].mean()]
            for _ in range(20):
                u, J = s.look(v, few, True)
                J = J[:, :, s.n + 10 * v : s.n + 10 * v + 6]
                d = np.linalg.lstsq((J * w[:, :, None]).reshape(-1, 6), ((q - u) * w).ravel(), rcond=None)[0]
                s.R[v], s.t[v] = turn(d[:3]) @ s.R[v], s.t[v] + d[3:]
            cost = (((s.look(v, few)[0] - q) * w) ** 2).sum()
            if best is None or cost < best[0]:
                best = cost, s.R[v], s.t[v]
        s.R[v], s.t[v] = best[1:]

    def round(s, terms, free):
        """One step of Gauss and Newton. `terms` gives for each view (places, where they should be, directions, sigma); with a
        direction for each only what they are off along it counts, with None both ways across the picture."""
        size = s.n + 10 * len(s.views)
        A, b = np.zeros((size, size)), np.zeros(size)
        A[: s.n, : s.n] = s.stiff
        b[: s.n] = s.stiff @ (s.mean - s.x)
        i = np.arange(s.n, size)
        A[i, i] += np.tile(np.r_[np.full(6, 1e-6), np.full(4, 1 / 0.35**2)], len(s.views))
        b[s.n :] -= np.concatenate([np.r_[np.zeros(6), g.ravel() / 0.35**2] for g in s.gaze])
        for v, some in enumerate(terms):
            for places, goal, along, sigma in some:
                u, J = s.look(v, places, True)
                r = goal - u
                if along is not None:
                    r, J = (r * along).sum(1)[:, None], np.einsum("ka,kan->kn", along, J)[:, None]
                # Whatever is off by over three sigma pulls no harder than that.
                w = 1 / sigma / np.sqrt(np.maximum(1, np.linalg.norm(r, axis=1) / sigma / 3))
                J, r = (J * w[:, None, None]).reshape(-1, size), (r * w[:, None]).ravel()
                A += J.T @ J
                b += J.T @ r
        k = np.flatnonzero(free)
        d = np.zeros(size)
        d[k] = np.linalg.solve(A[np.ix_(k, k)], b[k])
        s.x = s.x + d[: s.n]
        for v in range(len(s.views)):
            q = d[s.n + 10 * v :][:10]
            s.R[v], s.t[v] = turn(q[:3]) @ s.R[v], s.t[v] + q[3:6]
            s.gaze[v] += q[6:].reshape(2, 2)
        return np.abs(d).max()


# Which edges of the drawn head each curve is (a part and what it borders on; None: something nearer ends there), whether the first
# lies below the second on the picture, and how surely it is drawn, in pixels. Lips are shut where both lie on the line between them.
parts = ("skin", "eye", "upper lip", "lower lip")
curves = {
    "lid_up": [("eye", "skin", 1, 0.7)], "lid_low": [("eye", "skin", -1, 1.3)],
    "lip_up": [("upper lip", "skin", 1, 0.6)], "lip_low": [("lower lip", "skin", -1, 1.0)],
    "lip_line": [("upper lip", "any", -1, 0.7), ("lower lip", "any", 1, 0.7)],
    "nostril": [(None, None, 0, 1.0)], "nose_base": [(None, None, 0, 1.0)], "jaw": [(None, None, 0, 1.0)], "profile": [(None, None, 0, 0.7)], "neck": [(None, None, 0, 3.0)],
    "ear_rim": [(None, None, 0, 2.0)], "ear_lobe": [(None, None, 0, 2.0)], "ear_top": [(None, None, 0, 2.0)],
    # Under hair, drawn as far within its outline as hair is thick: a guess.
    "skull": [(None, None, 0, 6.0)],
}
corners = (4900, 580)  # of the left eye, inner and outer, points of the net


def bow(line):
    """The two peaks of an upper lip's edge and the dip between them: points of a line from one corner of the mouth to the other;
    None where there is no dip, as from the side."""
    d = line[-1] - line[0]
    up = np.abs((line - line[0]) @ [-d[1], d[0]]) / np.hypot(*d)
    middle = np.abs((line - line[0]) @ d / (d @ d) - 0.5) < 0.12
    if not middle.any():
        return None
    dip = np.flatnonzero(middle)[up[middle].argmin()]
    a, b = up[:dip].argmax(), dip + up[dip:].argmax()
    return (a, dip, b) if up[dip] + 0.02 * up.max() < min(up[a], up[b]) else None


folds = ("crease", "wing", "lip_up", "lip_low", "corner", "groove", "ridge", "brow_low", "brow_up")  # as in tools/person/face.zig
apart = 2  # pixels between two points of a curve; three of them are worth one, for they were drawn in one stroke


class Drawn:
    """The head as it is drawn, after two rounds of rounding, and the edges seen on it."""

    def __init__(s, head):
        s.head, skin = head, head.part("skin")
        lip = [np.sort(head.part(g), 1) for g in ("upper_lip", "lower_lip")]
        whose = np.zeros(len(skin), int)
        for i, l in enumerate(lip):
            whose[(np.sort(skin, 1)[:, None] == l[None]).all(2).any(1)] = i + 2
        whose[(np.sort(skin, 1)[:, None] == np.sort(net.ducts(head), 1)[None]).all(2).any(1)] = 1
        quads = np.concatenate([skin, head.part("eye_exteriors")])
        whose = np.r_[whose, np.ones(len(quads) - len(skin), int)]
        s.mirror = cKDTree(head.rest).query(head.rest * [-1, 1, 1])[1]
        s.corners = np.r_[corners, s.mirror[list(corners)]]
        s.of, q = np.unique(quads, return_inverse=True)
        a, q = net.finer(len(s.of), q.reshape(-1, 4))
        b, q = net.finer(a.shape[0], q)
        s.weights = (b @ a @ at(len(head.rest), s.of)).tocsr()
        s.image = s.weights @ head.image
        whose = np.repeat(whose, 16)
        s.tris = [net.triangles(q[whose == k]) for k in range(len(parts))]
        s.part = np.full(s.weights.shape[0], -1)
        for k in (1, 0, 2, 3):
            s.part[q[whose == k]] = k
        P, top = s.weights @ head.rest, np.zeros(len(s.part), bool)
        top[q[whose == 2]] = True
        rim = top.copy()
        top[:] = False
        top[q[whose == 0]] = True
        rim = np.flatnonzero(rim & top)
        rim = rim[np.argsort(P[rim, 0])]
        # Its lower end is where the lips meet.
        rim = rim[P[rim, 1] > P[rim, 1].max() - 0.004]
        s.bow = rim[list(bow(P[rim][:, :2]))]

    def draw(s, p, v):
        """Which part is seen at each sample of picture `v` and how far off, the points on it, the nearest about each sample, and which
        of the points are seen."""
        view = compare.View([int(2 * k) for k in p.middle], 2 * np.arctan(p.middle[1] / p.lens), dict(at=-p.R[v].T @ p.t[v], way=p.R[v].T @ [0, 0, 1.0], up=p.R[v].T @ [0, -1.0, 0]), np.zeros(3))
        P = s.weights @ (p.head.points(p.x) + p.off)
        seen, far = view.draw([(P, t) for t in s.tris])
        q = view.put(P)
        front = ndimage.minimum_filter(np.minimum(far, 9), 5)
        i = np.round((q[:, :2] + 0.5) * compare.fine - 0.5).astype(int)
        inside = (i >= 0).all(1) & (i < [seen.shape[1], seen.shape[0]]).all(1)
        inside[inside] = q[inside, 2] < front[i[inside, 1], i[inside, 0]] + 0.002
        return seen, far, q, front, inside

    def edges(s, p, v):
        """For each kind of edge on picture `v`: where it is seen, its direction across, and the point of the mesh it hangs on."""
        seen, far, q, front, inside = s.draw(p, v)
        near = np.minimum(far, 9)
        deep = np.c_[q[:, :2], q[:, 2] * 1000]
        out = {}
        for a, b in set(k[:2] for some in curves.values() for k in some):
            if a is None:
                _, where = compare.edges(np.minimum(seen, 0), far, 1)
                slope = np.stack([ndimage.gaussian_filter(near, 2, order=o) for o in ((0, 1), (1, 0))], 2)
                some = np.flatnonzero(inside & (s.part != 1))
            else:
                m = seen == parts.index(a)
                o = ~m if b == "any" else seen == parts.index(b)
                where = np.concatenate([(np.argwhere(x)[:, ::-1] + 0.5 + d) / compare.fine - 0.5 for x, d in (((m[1:] & o[:-1]) | (o[1:] & m[:-1]), (0, 0.5)), ((m[:, 1:] & o[:, :-1]) | (o[:, 1:] & m[:, :-1]), (0.5, 0)))])
                slope = np.stack([ndimage.gaussian_filter(m.astype(float), 2, order=o) for o in ((0, 1), (1, 0))], 2)
                some = np.flatnonzero(inside & (s.part != 1))
            if not len(where):
                continue
            j = np.round((where + 0.5) * compare.fine - 0.5).astype(int).clip(0, [seen.shape[1] - 1, seen.shape[0] - 1])
            n = slope[j[:, 1], j[:, 0]]
            z = front[j[:, 1], j[:, 0]]
            out[a, b] = where, n / (np.linalg.norm(n, axis=1)[:, None] + 1e-12), some[cKDTree(deep[some]).query(np.c_[where, z * 1000])[1]]
        return out

    def ways(s, p, views):
        """Where in the model's image each of `folds` goes, left and right, by the first picture that has it: eight places each, from
        the face's middle out or from above down."""
        out = np.full((len(folds), 2, 8, 2), np.nan)
        for v, marks in enumerate(views):
            _, _, q, _, inside = s.draw(p, v)
            near = np.flatnonzero(inside & (s.part != 1))
            tree = cKDTree(q[near, :2])
            for fold, line in told(marks):
                d, j = tree.query(compare.evenly(line, 0.5), 4)
                w = 1 / (d + 0.05)
                uv = (s.image[near[j]] * w[:, :, None]).sum(1) / w.sum(1)[:, None]
                # Marks may be named left as the picture has it; a way counts from the face's middle and the image's top.
                way = np.c_[uv[:, 0] - 0.5, 1 - uv[:, 1]]
                for side, sign in enumerate((1, -1)):
                    half = way * [sign, 1]
                    if fold == "groove":
                        half[:, 0] = 0
                    elif fold in ("lip_up", "lip_low"):
                        half = half[half[:, 0] > 0]
                    elif np.median(half[:, 0]) < 0:
                        continue
                    if len(half) < 8 or not np.isnan(out[folds.index(fold), side]).any():
                        continue
                    along = half[:, 0] if fold in ("crease", "lip_up", "lip_low", "corner", "brow_low", "brow_up") else half[:, 1]
                    half = half if along[-1] > along[0] else half[::-1]
                    if fold in ("lip_up", "lip_low"):
                        half[0, 0] = 0
                    out[folds.index(fold), side] = half[np.linspace(0, len(half) - 1, 8).round().astype(int)]
        return out

    def terms(s, p, v, marks, reach=12):
        """What the curves of one picture ask for, and what the points left out are off by."""
        found, rows, watched = s.edges(p, v), [], {}
        for name, line in marks.items():
            kind = next((k for k in curves if name == k or name[:-2] == k and name[-2:] in ("_L", "_R")), None)
            c = compare.evenly(line, apart)
            d = np.gradient(c, axis=0)
            straight = np.c_[-d[:, 1], d[:, 0]] / np.linalg.norm(d, axis=1)[:, None]
            for a, b, side, sigma in curves.get(kind, ()):
                if (a, b) not in found:
                    watched.setdefault(name, []).extend([np.inf] * len(c[2::5]))
                    continue
                where, across, hang = found[a, b]
                n = straight * np.sign(straight[:, 1:] * side + 1e-9) if side else straight
                t = cKDTree(where)
                for i, (q, e) in enumerate(zip(c, n)):
                    j = np.array(t.query_ball_point(q, {"skull": 5, "ear_top": 2.5}.get(kind, 1) * reach), int)
                    cos = across[j] @ e
                    j = j[(cos if side else np.abs(cos)) > np.cos(np.radians(40))]
                    if not len(j):
                        if i % 5 == 2:
                            watched.setdefault(name, []).append(np.inf)
                        continue
                    j = j[np.argmin(((where[j] - q) ** 2).sum(1) + 2 * ((where[j] - q) @ [-e[1], e[0]]) ** 2)]
                    off = (q - where[j]) @ e
                    if i % 5 == 2:
                        watched.setdefault(name, []).append(abs(off))
                    else:
                        rows.append((hang[j], off, e, sigma * np.sqrt(6 / apart)))
        h, off, e, sigma = [np.array(k) for k in zip(*rows)]
        places = Places(p.head, s.weights[h])
        lines = places, p.look(v, places)[0] + off[:, None] * e, e, sigma
        # Where both lids of an eye meet is a corner, and so are the upper lip's peaks and the dip between them.
        four = at(len(p.head.rest), s.corners)
        now, hung, ends = p.look(v, Places(p.head, four))[0] - 0.5, [], []
        for e in ("_L", "_R"):
            if "lid_up" + e in marks and "lid_low" + e in marks:
                a, b = (np.array(marks[k + e])[[0, -1]] for k in ("lid_up", "lid_low"))
                for x, y in zip(a, b):
                    if np.hypot(*(x - y)) < 3:
                        ends.append((x + y) / 2)
                        hung.append(four[int(np.hypot(*(now - ends[-1]).T).argmin())])
        c = compare.evenly(marks["lip_up"], 0.5) if "lip_up" in marks else np.zeros((2, 2))
        dip = bow(c)
        if dip:
            three = sorted(c[list(dip)], key=lambda q: q[0])
            ends += three
            hung += [s.weights[k] for k in (s.bow if p.look(v, Places(p.head, s.weights[s.bow]))[0][0, 0] < three[1][0] else s.bow[::-1])]
        if not ends:
            return [lines], watched
        return [lines, (Places(p.head, sparse.vstack(hung, format="csr")), np.array(ends) + 0.5, None, np.full(len(ends), 0.25))], watched


def told(marks):
    """The folds that a picture's curves tell of, as lines on it."""
    for name in marks:
        if name[:-2] in ("crease", "wing", "brow_low", "brow_up") or name in ("lip_up", "lip_low"):
            yield name.removesuffix("_L").removesuffix("_R"), marks[name]
    if "lip_line" in marks and "lip_up" in marks:
        line = compare.evenly(marks["lip_line"], 0.5)
        ends = np.array(marks["lip_up"])[[0, -1]]
        # The mouth goes on past the ends of the lips.
        for part, end in ((line[: len(line) // 2], ends), (line[len(line) // 2 :], ends)):
            off = np.abs(part[:, 0] - end[:, 0].mean()) - np.ptp(end[:, 0]) / 2
            if (off > -4).sum() > 8:
                yield "corner", part[off > -4]
        dip = bow(compare.evenly(marks["lip_up"], 0.5))
        holes = [np.array(marks[k]) for k in ("nostril_L", "nostril_R") if k in marks]
        if dip and len(holes) == 2 and "nose_base" in marks:
            up = compare.evenly(marks["lip_up"], 0.5)
            base = np.array(marks["nose_base"])
            yield "groove", np.array([base[base[:, 1].argmax()], up[dip[1]]])
            for hole, peak in zip(sorted(holes, key=lambda k: k[:, 0].mean()), sorted((up[dip[0]], up[dip[2]]), key=lambda k: k[0])):
                yield "ridge", np.array([hole[np.abs(hole[:, 0] - base[:, 0].mean()).argmin()], peak])


class Skin:
    """What holds the points of the net together when they move by themselves, in metres."""

    def __init__(s, head, mirror, p):
        n, g = len(head.rest), head.groups
        loose = np.max([g[k] > 0.5 for k in ("eye_exteriors", "eye_interiors", "teeth", "gums", "tongue")], 0)
        s.free = np.flatnonzero(~loose)
        q = head.quads[~loose[head.quads].any(1)]
        e = np.unique(np.sort(np.stack([q, np.roll(q, -1, 1)], 2).reshape(-1, 2), 1), axis=0)
        P = head.points(p.x)
        long = np.linalg.norm(P[e[:, 0]] - P[e[:, 1]], axis=1)
        G = at(n, e[:, 0]) - at(n, e[:, 1])
        near = sparse.csr_matrix((np.ones(2 * len(e)), (np.r_[e[:, 0], e[:, 1]], np.r_[e[:, 1], e[:, 0]])), (n, n))
        L = sparse.diags(1 / np.maximum(np.asarray(near.sum(1)).ravel(), 1)) @ near - sparse.identity(n)
        # Points may move by 3 mm, the top of the skull by half of one.
        some = np.where(P[:, 1] > P[:, 1].max() - 0.06, 0.0005, 0.003)
        # Lids, lips and wings bend more easily than cheeks do.
        soft = np.max([g[k] > 0.5 for k in ("upper_lip", "lower_lip", "left_orbital_region", "right_orbital_region", "nose_region")], 0)
        soft = np.asarray(near @ (near @ soft.astype(float))).ravel() > 0
        bend = np.where(soft, 0.0005, 0.00008)
        same = G.T @ sparse.diags(1 / (np.where(soft[e].any(1), 0.3, 0.10) * long + 1e-5) ** 2) @ G + L.T @ sparse.diags(1 / bend**2) @ L + sparse.diags(1 / some**2)
        s.hold = sparse.kron(same, sparse.identity(3), format="csr")
        # Left and right move alike, x the other way round.
        for k, sign in enumerate((-1, 1, 1)):
            one = sparse.csr_matrix(([1.0], ([k], [k])), (3, 3))
            F = sparse.identity(n) - sign * at(n, mirror)
            s.hold = s.hold + sparse.kron(F.T @ F / 0.0007**2, one, format="csr")
        # Lids slide on the eye, and lips with one line drawn between them touch.
        eyes, rows, slides = head.eyes(p.x), [], ~loose
        slides[net.ducts(head)] = False
        for c in eyes:
            d = P - c
            l = np.linalg.norm(d, axis=1)
            i = np.flatnonzero((l < np.linalg.norm(P[g["eye_exteriors"] > 0.5] - c, axis=1).min() + 0.0035) & slides)
            rows.append(sparse.csr_matrix(((d[i] / l[i, None]).ravel() / 0.0001, (np.repeat(np.arange(len(i)), 3), (3 * i[:, None] + np.arange(3)).ravel())), (len(i), 3 * n)))
        up, low = (np.flatnonzero(g[k] > 0.5) for k in ("upper_lip", "lower_lip"))
        d, j = cKDTree(P[low]).query(P[up])
        N = np.zeros((n, 3))
        a, b = P[head.quads[:, 2]] - P[head.quads[:, 0]], P[head.quads[:, 3]] - P[head.quads[:, 1]]
        for k in range(4):
            np.add.at(N, head.quads[:, k], np.cross(a, b))
        N /= np.linalg.norm(N, axis=1)[:, None] + 1e-15
        m = (d < 0.0015) & ((N[up] * N[low[j]]).sum(1) < -0.3)
        up, low = up[m], low[j[m]]
        lips = sparse.kron((at(n, up) - at(n, low)) / 0.0001, sparse.identity(3), format="csr")
        for R in rows + [lips]:
            s.hold = s.hold + R.T @ R
        s.shut = lips.T @ (-N[up] * ((P[up] - P[low]) * N[up]).sum(1)[:, None] / 0.0001).ravel()
        s.keep = (3 * s.free[:, None] + np.arange(3)).ravel()

    def round(s, p, terms):
        from scipy.sparse.linalg import splu

        A, b = s.hold, s.shut - s.hold @ p.off.ravel()
        for v, some in enumerate(terms):
            for places, goal, along, sigma in some:
                P = (places.rest + places.basis @ p.x + places.weights @ p.off) @ p.R[v].T + p.t[v]
                u = P[:, :2] / P[:, 2:]
                J = p.lens * (p.R[v][None, :2] - u[:, :, None] * p.R[v][None, 2:]) / P[:, 2:, None]
                r, k = goal - (p.lens * u + p.middle), places.eye < 0
                if along is None:
                    J, r, W, w = J[k].reshape(-1, 3), r[k].ravel(), sparse.kron(places.weights[k], np.ones((2, 1)), format="csr"), np.repeat(1 / sigma[k] / np.sqrt(np.maximum(1, np.linalg.norm(r[k], axis=1) / sigma[k] / 3)), 2)
                else:
                    r, J, W = (r * along).sum(1), np.einsum("ka,kan->kn", along, J), places.weights
                    w = 1 / sigma / np.sqrt(np.maximum(1, np.abs(r) / sigma / 3))
                D = sum(sparse.kron(sparse.diags(J[:, c] * w) @ W, sparse.csr_matrix(([1.0], ([0], [c])), (1, 3)), format="csr") for c in range(3))
                A, b = A + D.T @ D, b + D.T @ (r * w)
        d = np.zeros(p.off.size)
        d[s.keep] = splu(A[s.keep][:, s.keep].tocsc(), permc_spec="MMD_AT_PLUS_A", diag_pivot_thresh=0, options=dict(SymmetricMode=True)).solve(b[s.keep])
        p.off = p.off + d.reshape(-1, 3)


def at(count, index):
    """The matrix that picks points of the net."""
    return sparse.csr_matrix((np.ones(len(index)), (np.arange(len(index)), index)), (len(index), count))


def report(p, head, places, seen, index):
    whole = {"eyeball": places.eye >= 0}
    for n, g in (("lids", ("left_orbital_region", "right_orbital_region")), ("brows", ("left_brow_region", "right_brow_region")), ("nose", ("nose_region",)), ("lips", ("upper_lip", "lower_lip")), ("chin", ("chin_region",)), ("cheeks", ("left_cheek_region", "right_cheek_region")), ("ears", ("ears",))):
        whole[n] = np.max([head.groups[k][index] > 0.5 for k in g], 0) & (places.eye < 0)
    print("median px off: " + " ".join(f"{n:>8}" for n in ["all", *whole]) + "   eyes turned (degrees left, down): his left, his right")
    for v, name in enumerate(p.views):
        d = np.hypot(*(p.look(v, places)[0] - seen[name]).T)
        print(f"  picture {name}    " + " ".join(f"{np.median(d[m]):8.2f}" for m in [d >= 0, *whole.values()]) + "   " + "  ".join(f"{a:+.1f} {b:+.1f}" for a, b in np.degrees(p.gaze[v])))
    e = p.x[:253] - p.mean[:253]
    print(f"  numbers {np.sqrt(e @ p.stiff[:253, :253] @ e / 170):.2f} of the usual spread from the mean; face held by {np.sqrt((p.x[253:] ** 2).mean()):.3f}, most {np.abs(p.x[253:]).max():.2f}")


def scores(watched):
    return "  ".join(f"{k} {np.median(d):.1f} ({np.isfinite(d).sum()}/{len(d)} matched)" for k, d in watched.items() if d)


def check():
    """Slopes against differences, and a made head found again through three cameras."""
    assert scores({"rim": [0.4, np.inf, 0.6]}) == "rim 0.6 (2/3 matched)"
    rng = np.random.default_rng(3)
    h = net.Head.__new__(net.Head)
    h.rest = rng.normal(0, 0.05, (60, 3))
    h.basis = np.concatenate([rng.normal(0, 0.004, (253, 60, 3)) * np.exp(-np.arange(253) / 6)[:, None, None], np.zeros((2, 60, 3))])
    h.joints = {"left_eye": 0, "right_eye": 1}
    h.joint_rest, h.joint_basis = np.array([[0.03, 0, 0.03], [-0.03, 0, 0.03]]), rng.normal(0, 1e-4, (253, 2, 3))
    places = Places(h, at(60, np.arange(60)), np.r_[np.full(50, -1), np.zeros(5, int), np.ones(5, int)])
    p = Problem(h, np.zeros(253), np.eye(253), 0.5, 2400.0, (780, 956), [0, 1, 2])
    p.x, seen = np.r_[rng.normal(0, 1, 253), 0, 0], []
    for v, a in enumerate((0.0, 0.4, 1.3)):
        p.R[v], p.t[v] = np.diag([1.0, -1, -1]) @ turn([0.05, a, 0.03]), np.array([0.01, 0.02, 0.7])
        p.gaze[v] = [[0.1, -0.05], [0.12, 0.02]]
        seen.append(p.look(v, places)[0])
    u, J = p.look(1, places, True)
    for k in (0, 9, p.n + 10, p.n + 12, p.n + 15, p.n + 16, p.n + 17, p.n + 19):
        kept = p.x, list(p.R), list(p.t), p.gaze.copy()
        q, d = k - p.n - 10, 1e-6
        if q < 0:
            p.x = p.x + d * np.eye(p.n)[k]
        elif q < 3:
            p.R[1] = turn(d * np.eye(3)[q]) @ p.R[1]
        elif q < 6:
            p.t[1] = p.t[1] + d * np.eye(3)[q - 3]
        else:
            p.gaze[1].flat[q - 6] += d
        assert np.allclose((p.look(1, places)[0] - u) / d, J[:, :, k], atol=0.05 + 1e-3 * np.abs(J[:, :, k]).max()), k
        p.x, p.R, p.t, p.gaze = kept
    p.x, p.gaze = p.mean.copy(), np.zeros((3, 2, 2))
    sigma = np.full(60, 0.3)
    for v in range(3):
        p.place(v, places, seen[v], sigma)
    for _ in range(15):
        p.round([[(places, seen[v], None, sigma)] for v in range(3)], np.ones(p.n + 30, bool))
    assert max(np.abs(p.look(v, places)[0] - seen[v]).max() for v in range(3)) < 1


if __name__ == "__main__":
    c = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for n in ("models", "points", "out"):
        c.add_argument(n, nargs="?")
    c.add_argument("--lens", type=float, default=2400)
    c.add_argument("--size", default="780x956")
    c.add_argument("--views", default="012")
    c.add_argument("--step", default="b", choices="abce")
    c.add_argument("--marks")
    c.add_argument("--face")
    c.add_argument("--names", default="front,turned,side")
    for n, d in (("female", 1), ("middle_eastern", 0), ("asian", 0), ("white", 1), ("black", 0)):
        c.add_argument("--" + n, type=float, default=d)
    a = c.parse_args()
    if a.out is None:
        check()
        raise SystemExit
    file = os.path.join(a.models, "gnm-v4/gnm_head.npz")
    head, seen = net.Head(file), np.load(a.points)
    blend = np.array([a.middle_eastern, a.asian, a.white, a.black])
    mean, spread = people(os.path.join(a.models, "gnm-sampler/identity_decoder_model.npz"), np.r_[a.female, 1 - a.female, blend / blend.sum()])
    held = np.array([0.1 if "tongue" in str(n) or "pupils" in str(n) else 0.5 for n in np.load(file)["expression_names"]])
    index, views = seen["index"], [int(v) for v in a.views]
    eye = np.where(head.groups["left_eye"][index] > 0.5, 0, np.where(head.groups["right_eye"][index] > 0.5, 1, -1))
    places = Places(head, at(len(head.rest), index), eye)
    p = Problem(head, mean, spread, held, a.lens, [int(k) for k in a.size.split("x")], views)
    sigma = {v: np.sqrt(np.maximum(seen["variance"][v].mean(1), 0.5)) for v in views}
    terms = [[(places, seen["points"][v], None, sigma[v])] for v in views]
    for i, v in enumerate(views):
        p.place(i, places, seen["points"][v], sigma[v])
    free = np.ones(p.n + 10 * len(views), bool)
    free[: p.n] = False
    for _ in range(12):
        p.round(terms, free)
    print("a. cameras and eyes, on the mean of such people")
    report(p, head, places, seen["points"], index)
    if a.step != "a":
        free[:] = True
        for _ in range(25):
            p.round(terms, free)
        print("b. who it is and how the face is held")
        report(p, head, places, seen["points"], index)
    ways = np.full((len(folds), 2, 8, 2), np.nan)
    if a.step in "ce":
        marks, drawn = json.load(open(a.marks)), Drawn(head)
        names = [a.names.split(",")[v] for v in views]
        for i in range(12):
            lines = [drawn.terms(p, v, marks[n]) for v, n in enumerate(names)]
            if i in (0, 11):
                print("c. curves" + (", before" if i == 0 else "") + "; points left out, median px off")
                for n, (_, w) in zip(names, lines):
                    print(f"  {n}: " + scores(w))
            p.round([[*t, *l[0]] for t, l in zip(terms, lines)], free)
        report(p, head, places, seen["points"], index)
        if a.step == "e":
            skin = Skin(head, drawn.mirror, p)
            soft = [[(q, g, o, np.maximum(2.0, 1.5 * w)) for q, g, o, w in t] for t in terms]
            for i in range(6):
                lines = [drawn.terms(p, v, marks[n]) for v, n in enumerate(names)]
                skin.round(p, [[*t, *l[0]] for t, l in zip(soft, lines)])
            print("e. each point by itself; points left out, median px off")
            for v, n in enumerate(names):
                print(f"  {n}: " + scores(drawn.terms(p, v, marks[n])[1]))
            m = 1000 * np.linalg.norm(p.off[skin.free], axis=1)
            print("  moved, mm: middle %.2f, a tenth over %.2f, most %.2f" % tuple(np.quantile(m, [0.5, 0.9, 1])))
            report(p, head, places, seen["points"], index)
        ways = drawn.ways(p, [marks[n] for n in names])
    if a.face:
        # tools/person/face.zig
        open(a.face, "wb").write(b"BFAC\x01\0\0\0" + p.x.astype("<f4").tobytes() + np.round(p.off * 256e3).astype("<i2").tobytes() + ways.astype("<f4").tobytes())
    np.savez(a.out, ways=ways, off=p.off, x=p.x, lens=a.lens, R=np.array(p.R), t=np.array(p.t), gaze=p.gaze, views=views)
