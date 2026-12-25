"""Grows the plants of the headland and the dune, and what the tide left on the sand. Only the bark's grain comes from a
scan, Poly Haven's bark_brown_02 (CC0) under <assets>/polyhaven/textures, and without it the bark is painted too.

    blender --background --factory-startup --python-exit-code 1 --python grow_plants.py -- "<assets>/converted/places" [model...]

Writes <model>.glb, each with the one texture they share: a cell for every kind of part, painted across it and from its
base to its tip. Everything is masked with nothing to cut and two-sided, which is what the engine lights as leaves; only
wood is not. Z is up here and metres are real.
"""

import math
import os
import sys

import bpy
import numpy as np

SIZE, COLUMNS, ROWS = 1024, 8, 4
UP = np.array([0.0, 0.0, 1.0])
# sRGB at the base, the middle and the tip, then the colour of the midrib and how strongly it and the side veins show.
# A cell's neighbours are like it, so that the small mips stay clean.
CELLS = {
    "leaf": ((40, 66, 16), (104, 140, 36), (166, 184, 72), (158, 174, 86), 0.5),
    "leaf_low": ((20, 36, 12), (50, 78, 25), (84, 114, 40), (90, 116, 52), 0.4),
    "leaf_old": ((96, 108, 38), (138, 134, 52), (152, 112, 56), (160, 146, 80), 0.5),
    "stem": ((60, 78, 30), (88, 100, 44), (142, 108, 80), (88, 100, 44), 0.0),
    "blade": ((62, 82, 26), (124, 142, 54), (156, 164, 82), (136, 152, 72), 0.3),
    "straw": ((84, 88, 36), (164, 156, 82), (196, 182, 118), (176, 168, 100), 0.3),
    "wood": ((74, 64, 54), (84, 74, 62), (92, 82, 70), (60, 50, 42), 0.6),
    "weed": ((22, 18, 13), (31, 25, 18), (42, 34, 24), (20, 16, 12), 0.6),
    "petal": ((234, 138, 176), (247, 176, 206), (251, 198, 220), (236, 138, 182), 0.4),
    "petal_pale": ((244, 186, 208), (250, 198, 218), (252, 214, 228), (242, 156, 192), 0.4),
    "petal_deep": ((220, 112, 158), (238, 148, 188), (245, 170, 204), (222, 116, 164), 0.4),
    "bud": ((172, 138, 112), (182, 136, 116), (168, 136, 98), (174, 122, 108), 0.3),
    "sepal": ((168, 78, 108), (186, 84, 126), (180, 78, 118), (160, 66, 104), 0.2),
    "pod": ((176, 124, 116), (194, 138, 126), (204, 158, 136), (178, 118, 110), 0.2),
    "cream": ((188, 190, 140), (222, 220, 184), (234, 230, 204), (206, 204, 160), 0.2),
    "under": ((58, 84, 30), (70, 102, 36), (82, 116, 42), (70, 102, 36), 0.0),
    "evergreen": ((34, 46, 20), (54, 70, 32), (76, 92, 44), (84, 98, 54), 0.35),
    "bark": ((34, 32, 30), (39, 37, 35), (46, 44, 41), (26, 24, 23), 0.6),
    "needles": ((20, 32, 20), (32, 50, 31), (52, 74, 44), (38, 56, 35), 0.2),
    "shade": ((10, 13, 8), (12, 16, 9), (14, 19, 10), (12, 16, 9), 0.0),
    "evergreen_low": ((24, 36, 18), (40, 55, 27), (58, 76, 36), (48, 64, 36), 0.3),
    "boughs": ((20, 32, 21), (24, 38, 25), (28, 44, 28), (24, 38, 25), 0.0),
    "reed": ((128, 106, 74), (164, 142, 104), (150, 126, 90), (112, 92, 64), 0.5),
    "reed_grey": ((92, 82, 68), (112, 101, 84), (98, 88, 72), (76, 68, 56), 0.5),
}
NAMES = list(CELLS)
# Each material is simplified by itself, so the petals keep their share of the picture however far off they are.
MATERIALS = ("places_leaf", "places_petal", "places_wood")
PART = {"petal": 1, "petal_pale": 1, "petal_deep": 1, "wood": 2, "bark": 2, "shade": 2, "under": 2, "boughs": 2}


def scanned_grain(folder, h, w):
    """How much lighter or darker than its mean each texel of the bark scan is, for one cell; None without the scan."""
    path = os.path.join(folder, "../../polyhaven/textures/bark_brown_02/bark_brown_02_diff_2k.png")
    if not os.path.exists(path):
        return None
    image = bpy.data.images.load(os.path.abspath(path))
    px = np.empty(len(image.pixels), np.float32)
    image.pixels.foreach_get(px)
    px = px.reshape(image.size[1], image.size[0], 4)[: 4 * h, : 4 * w, :3].mean(2).reshape(h, 4, w, 4).mean((1, 3))
    bpy.data.images.remove(image)
    return px / px.mean()


def paint(folder):
    rng = np.random.default_rng(5)
    h, w = SIZE // ROWS, SIZE // COLUMNS
    out = np.full((SIZE, SIZE, 4), (0.1, 0.12, 0.08, 1), np.float32)
    t = np.linspace(0, 1, h)[:, None]
    side = np.abs(np.linspace(-1, 1, w))[None]
    bark = scanned_grain(folder, h, w)
    for k, (name, (base, middle, tip, rib, strength)) in enumerate(CELLS.items()):
        c = np.stack([np.interp(t, [0, 0.5, 1], [base[i], middle[i], tip[i]]) * np.ones_like(side) for i in range(3)], 2)
        # Side veins slant off a leaf's midrib; a petal's run along it.
        phase = side * 3.5 if 8 <= k < 16 else (t - 0.10 * side) * 11
        veins = 0.35 * np.exp(-(((phase - np.round(phase)) / 0.10) ** 2)) + np.exp(-((side / 0.07) ** 2))
        grain = np.kron(rng.normal(0, 1, (h // 4, w // 4)), np.ones((4, 4)))
        if name in ("wood", "bark") and bark is not None:
            c *= bark[..., None]
        else:
            c += (np.array(rib) - c) * np.clip(strength * veins, 0, 1)[..., None]
        c *= (1 + 0.045 * grain)[..., None]
        x, y = k % COLUMNS * w, k // COLUMNS * h
        out[y : y + h, x : x + w, :3] = np.clip(c, 0, 255) / 255
    image = bpy.data.images.new("places_plants", SIZE, SIZE, alpha=True)
    image.pixels.foreach_set(out.ravel())
    image.pack()
    return image


def unit(v):
    return v / max(np.linalg.norm(v), 1e-9)


def flat(turn):
    return np.array([math.cos(turn), math.sin(turn), 0.0])


def uv(cell, across, along):
    """`across` from -1 to 1, `along` from 0 at the base to 1."""
    k = NAMES.index(cell)
    return ((k % COLUMNS + 0.5 + 0.46 * across) / COLUMNS, (k // COLUMNS + 0.02 + 0.96 * along) / ROWS)


class Plant:
    def __init__(self, seed):
        self.rng = np.random.default_rng(seed)
        self.u = self.rng.uniform
        self.p, self.t, self.f, self.part = [], [], [], []

    def add(self, points, uvs, faces, cell):
        at = len(self.p)
        self.p += list(points)
        self.t += uvs
        self.f += [tuple(at + i for i in f) for f in faces]
        self.part += [PART.get(cell, 0)] * len(faces)

    def tube(self, path, radii, cell, sides=3, along=(0, 1)):
        points, uvs = [], []
        for k, q in enumerate(path):
            axis = unit(path[min(k + 1, len(path) - 1)] - path[max(k - 1, 0)])
            a = unit(np.cross(axis, (0.31, 0.95, 0.1)))
            b = np.cross(axis, a)
            v = along[0] + (along[1] - along[0]) * k / (len(path) - 1)
            for s in range(sides + 1):
                w = math.tau * s / sides
                points.append(q + (a * math.cos(w) + b * math.sin(w)) * radii[k])
                uvs.append(uv(cell, 2 * s / sides - 1, v))
        n = sides + 1
        self.add(points, uvs, [(k * n + s, k * n + s + 1, (k + 1) * n + s + 1, (k + 1) * n + s) for k in range(len(path) - 1) for s in range(sides)], cell)

    def leaf(self, root, out, rise, length, width, bend, cell, fold=0.3, segments=3, twist=0.0, along=(0, 1)):
        """A leaf folded along its midrib: it leaves `root` towards `out`, `rise` radians above level, and turns down by
        `bend` on its way to the tip."""
        across = np.array([-out[1], out[0], 0])
        points, uvs, faces, q = [], [], [], np.array(root, float)
        for k in range(segments + 1):
            t = k / segments
            a = rise - bend * t
            way, up = out * math.cos(a) + UP * math.sin(a), UP * math.cos(a) - out * math.sin(a)
            side = across * math.cos(twist * t) + up * math.sin(twist * t)
            v = along[0] + (along[1] - along[0]) * t
            if k == segments:
                points.append(q)
                uvs.append(uv(cell, 0, v))
            else:
                half = 0.5 * width * math.sin(math.pi * min(1, 0.16 + 0.80 * t)) ** 0.8
                lift = up * half * fold
                points += [q - side * half + lift, q, q + side * half + lift]
                uvs += [uv(cell, x, v) for x in (-0.9, 0, 0.9)]
                q = q + way * length / segments
        for k in range(segments - 1):
            faces += [(3 * k, 3 * k + 1, 3 * k + 4, 3 * k + 3), (3 * k + 1, 3 * k + 2, 3 * k + 5, 3 * k + 4)]
        k = 3 * segments
        self.add(points, uvs, faces + [(k - 3, k - 2, k), (k - 2, k - 1, k)], cell)

    def small_leaf(self, root, out, length, width, cell):
        """A leaf of four triangles, folded along its midrib and rolled a little about it."""
        side = unit(np.cross(out, UP + 0.01) + self.rng.normal(0, 0.35, 3))
        up = np.cross(side, out)
        half, droop = side * width / 2, up * length * self.u(-0.2, 0.05)
        points, uvs = [root, root + out * length + droop], [uv(cell, 0, 0), uv(cell, 0, 1)]
        for t, w in ((0.32, 0.92), (0.68, 0.8)):
            for x in (-1, 1):
                points.append(root + out * length * t + droop * t * t + half * x * w + up * width * 0.14)
                uvs.append(uv(cell, 0.9 * x * w, t))
        self.add(points, uvs, [(0, 1, 4), (0, 4, 2), (0, 3, 5), (0, 5, 1)], cell)

    def sliver(self, root, tip, width, cell, along=(0, 1)):
        """Two crossed thin leaves in the outline of a spindle, for buds and pods."""
        way = unit(tip - root)
        a = unit(np.cross(way, (0.31, 0.95, 0.1)))
        middle = root + (tip - root) * 0.45
        v = [along[0], along[0] + 0.45 * (along[1] - along[0]), along[1]]
        for side in (a, np.cross(way, a)):
            side = side * width / 2
            self.add([root, middle - side, middle + side, tip], [uv(cell, 0, v[0]), uv(cell, -0.8, v[1]), uv(cell, 0.8, v[1]), uv(cell, 0, v[2])], [(0, 2, 1), (1, 2, 3)], cell)

    def core(self, middle, half, cell="shade"):
        """A dark lump inside a crown, so that neither the light nor the sky shows through where its leaves are thin."""
        points, uvs = [], []
        for i in range(5):
            for k in range(9):
                a, b = math.pi * i / 4, math.tau * k / 8
                points.append(middle + np.array([math.sin(a) * math.cos(b), math.sin(a) * math.sin(b), -math.cos(a)]) * half)
                uvs.append(uv(cell, k / 4 - 1, i / 4))
        self.add(points, uvs, [(i * 9 + k, i * 9 + k + 1, i * 9 + k + 10, i * 9 + k + 9) for i in range(4) for k in range(8)], cell)

    def flower(self, at, out, size, cells):
        """Four broad petals, cupped, before four narrow dark sepals; it looks towards `out`."""
        u = self.u
        a = unit(np.cross(out, UP + 0.01))
        b = np.cross(out, a)
        turn = u(0, math.tau)
        for k in range(4):
            w = turn + k * math.pi / 2 + u(-0.15, 0.15)
            way, side = a * math.cos(w) + b * math.sin(w), b * math.cos(w) - a * math.sin(w)
            open_ = u(0.05, 0.45)
            long, wide = 0.5 * size * u(0.9, 1.1), 0.23 * size * u(0.9, 1.15)
            shoulder = at + way * long * 0.62 + out * long * 0.10
            tip = at + way * long + out * long * open_
            cell = cells[int(u(0, len(cells)))]
            self.add([at, shoulder - side * wide, shoulder + side * wide, tip - side * wide * 0.55, tip + side * wide * 0.55],
                     [uv(cell, 0, 0), uv(cell, -0.8, 0.6), uv(cell, 0.8, 0.6), uv(cell, -0.45, 1), uv(cell, 0.45, 1)], [(0, 2, 1), (1, 2, 4, 3)], cell)
            w += math.pi / 4
            way, side = a * math.cos(w) + b * math.sin(w), b * math.cos(w) - a * math.sin(w)
            self.add([at - side * 0.0022, at + side * 0.0022, at + way * long * 0.95 - out * 0.002], [uv("sepal", -0.5, 0), uv("sepal", 0.5, 0), uv("sepal", 0, 1)], [(0, 1, 2)], "sepal")

    def save(self, folder, name, materials):
        p = np.array(self.p)
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(p.tolist(), [], self.f)
        loops = np.empty(len(mesh.loops), np.int32)
        mesh.loops.foreach_get("vertex_index", loops)
        mesh.uv_layers.new(name="UVMap").data.foreach_set("uv", np.array(self.t, np.float32)[loops].ravel())
        used = sorted(set(self.part))
        for k in used:
            mesh.materials.append(materials[k])
        mesh.polygons.foreach_set("material_index", np.array([used.index(k) for k in self.part], np.int32))
        mesh.shade_smooth()
        thing = bpy.data.objects.new(name, mesh)
        bpy.context.collection.objects.link(thing)
        bpy.ops.object.select_all(action="DESELECT")
        thing.select_set(True)
        path = os.path.join(folder, name + ".glb")
        bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_yup=True)
        triangles = sum(len(f) - 2 for f in self.f)
        assert np.isfinite(p).all() and p[:, 2].min() > -0.5 and triangles < 220000, (name, triangles, p[:, 2].min())
        print(f"{name}: {triangles} triangles, {p[:, 2].max():.2f} m tall, {np.ptp(p[:, 0]):.2f} m wide")


def fireweed(g, foot, height, lean, flowers=44, pods=0, buds=30, bare=0.0):
    """One stem. `flowers` open in a dense head, `pods` and a few last flowers under it, buds in a thin spire above; `bare`
    is the share of the stem without leaves, at the foot, where neighbours keep the light off."""
    u = g.u
    way = flat(u(0, math.tau)) * lean
    at = lambda t: foot + UP * height * t + way * height * t * t
    g.tube([at(t) for t in np.linspace(0, 1, 7)], np.linspace(0.0048, 0.0010, 7), "stem", along=(0.05, 0.95))
    count = pods + flowers + buds
    # Metres of stem from one pod, flower and bud to the next.
    apart = np.array([0.0052] * pods + [0.0023] * flowers + [0.0046] * buds) * u(0.85, 1.15)
    top = 1 - apart.sum() / height if count else 0.985
    turn = u(0, math.tau)
    leaves = int(height * top * 112)
    for k in range(leaves):
        t = bare + (top - bare) * (k + u(0, 0.8)) / leaves
        turn += 2.39996 + u(-0.25, 0.25)
        up = t / top
        # They arch over and hang, so a stem is a feathered column; the top ones are short, steep and close together.
        long = height * 0.078 * (0.60 + 0.70 * math.sin(math.pi * min(1, 0.22 + 0.66 * up))) * u(0.8, 1.2)
        cell = "leaf_low" if up < 0.62 + u(-0.16, 0.12) else "leaf_old" if u() < 0.015 else "leaf"
        g.leaf(at(t), flat(turn), u(0.45, 0.80) + 0.5 * up ** 4, long, long * u(0.080, 0.115), u(1.1, 1.9), cell, fold=u(0.2, 0.5), segments=3)
    # One plant's flowers are of one shade, more or less.
    cells = (("petal", "petal", "petal_pale"), ("petal", "petal_pale", "petal_deep"), ("petal", "petal_deep", "petal_deep"))[int(u(0, 3))]
    t = top
    for k in range(count):
        t += apart[k] / height
        turn += 2.39996 + u(-0.3, 0.3)
        out, q = flat(turn), at(t)
        last = k < pods and flowers > 5 and u() < 0.16
        if k < pods and not last:
            tip = q + unit(out * u(0.5, 1.1) + UP) * height * u(0.034, 0.050)
            g.sliver(q, tip, 0.0036, "pod")
        elif k < pods + flowers:
            # From the oldest up: the lowest stand off the stem and hang, the youngest crowd against it.
            f = max(k - pods, 0) / max(flowers, 1)
            stalk = 0.057 * (1 - 0.66 * f ** 1.6) * u(0.40, 1.2)
            hang = -0.55 * (1 - f) ** 3 + 0.25 * f
            head = q + unit(out + UP * (hang + u(-0.25, 0.25))) * stalk
            g.sliver(q, head, 0.0022, "sepal")
            g.flower(head, unit(out + UP * (hang + u(-0.5, 0.5)) + flat(u(0, math.tau)) * 0.4), 0.030 * (1.15 - 0.4 * f) * u(0.8, 1.2), cells)
        else:
            b = (k - pods - flowers) / max(buds, 1)
            foot_ = q + out * 0.012 * (1 - b)
            g.sliver(foot_, foot_ + unit(out + UP * (2.2 * b - 0.7)) * 0.027 * (1 - 0.68 * b), 0.0068 * (1 - 0.55 * b), "bud")


def stand(seed, count, radius, low, high, bloom):
    """Stems of one root, as they stand together: `bloom` gives each one's flowers, pods and buds."""
    g = Plant(seed)
    for k in range(count):
        r = radius * math.sqrt((k + 0.5) / count)
        a = 2.39996 * k + g.u(-0.4, 0.4)
        flowers, pods, buds = bloom(g.u)
        fireweed(g, flat(a) * r, g.u(low, high) * (1 if flowers or bloom is none else 0.84), g.u(0.01, 0.09), flowers, pods, buds, bare=0.10)
    return g


def full(u):
    return int(u(44, 72)), int(u(0, 9)), int(u(26, 46))


def late(u):
    return int(u(8, 24)), int(u(14, 30)), int(u(8, 18))


def young(u):
    return int(u(9, 24)), 0, int(u(14, 26))


def none(_):
    return 0, 0, 0


def some(*shares):
    """A stem in full flower, late, just opening or without flowers, by their shares of a stand."""
    return lambda u: (full, late, young, none)[int(np.searchsorted(np.cumsum(shares), u()))](u)


def tuft(seed, straw, count=110, height=0.5):
    g = Plant(seed)
    u = g.u
    for k in range(count):
        out = (k + 0.5) / count
        a = 2.39996 * k + u(-0.5, 0.5)
        long = height * u(0.75, 1.35)
        g.leaf(flat(a) * 0.17 * math.sqrt(out), flat(a + u(-0.6, 0.6)), 1.5 - 0.40 * out + u(-0.1, 0.1), long, u(0.004, 0.007), u(0.4, 1.5), "straw" if u() < straw else "blade", fold=0.15, segments=5, twist=u(-1, 1))
    return g


def umbel(seed):
    g = Plant(seed)
    u = g.u
    for k in range(3):
        foot = flat(2.1 * k) * u(0.05, 0.22)
        height, way = u(0.55, 0.85), flat(u(0, 6.3)) * u(0.03, 0.12)
        path = [foot + UP * height * t + way * t * t for t in np.linspace(0, 1, 5)]
        g.tube(path, np.linspace(0.006, 0.003, 5), "blade", along=(0.2, 0.8))
        for j in range(16):
            r = math.sqrt((j + 0.5) / 16)
            tip = path[-1] + flat(2.39996 * j) * 0.085 * r + UP * (0.05 - 0.022 * r * r)
            g.sliver(path[-1], tip, 0.002, "blade", (0.5, 0.9))
            for n in range(6):
                a = n * math.tau / 6 + u(0, 1)
                g.leaf(tip, flat(a), u(0.0, 0.5), 0.016, 0.013, 0.3, "cream", fold=0.1, segments=1)
        for j in range(9):
            g.leaf(path[j % 3], flat(2.39996 * j), u(0.2, 0.8), u(0.16, 0.28), u(0.05, 0.08), 1.0, "leaf", fold=0.3, segments=3)
    return g


def branch(g, root, way, length, radius, depth, sweep, leafy):
    """A bough and all it carries; `sweep` is the way the sea wind has trained it."""
    u = g.u
    steps = 5 if depth > 1 else 3
    path, w = [root], unit(way)
    for _ in range(steps):
        w = unit(w + g.rng.normal(0, 0.13, 3) + 0.16 * UP + 0.05 * sweep)
        path.append(path[-1] + w * length / steps)
    g.tube(path, np.maximum(np.linspace(radius, radius * 0.6, steps + 1), 0.006), "bark", 5 if depth > 3 else 3)
    if depth == 0:
        if leafy > u():
            for k in range(7):
                g.leaf(path[-1] - w * 0.03 * k, flat(u(0, 6.3)), u(-0.2, 0.9), u(0.07, 0.11), u(0.035, 0.05), 0.6, "leaf_low", segments=2)
        return
    for k in range(4 if depth > 1 else 5):
        t = 0.35 + 0.65 * (k + u(0, 1)) / 4 if k else 1
        f = min(t, 0.999) * steps
        i = int(f)
        off = unit(np.cross(w, unit(g.rng.normal(0, 1, 3))))
        branch(g, path[i] + (path[i + 1] - path[i]) * (f - i), unit(w + off * u(0.35, 0.8)), length * u(0.55, 0.78), radius * (0.62 if k else 0.6), depth - 1, sweep, leafy)


def spray(g, root, way, long, leaves, length, width, cells, spread=0.9):
    """A twig with leaves by turns down both sides, smaller towards its tip, and one at the end."""
    if root[2] < 0.12:
        return
    u = g.u
    mid = root + way * long * 0.5
    tip = root + unit(way + UP * u(-0.05, 0.25)) * long
    g.tube([root, mid, tip], [0.0035, 0.0028, 0.0015], "bark")
    turn = u(0, math.tau)
    a = unit(np.cross(way, (0.31, 0.95, 0.1)))
    b = np.cross(way, a)
    for k in range(leaves):
        t = 0.12 + 0.88 * (k + 0.5) / leaves
        w = turn + 2.4 * k + u(-0.3, 0.3)
        out = unit(way * (0.45 + 0.9 * t) + (a * math.cos(w) + b * math.sin(w)) * spread)
        q = root + (mid - root) * 2 * t if t < 0.5 else mid + (tip - mid) * (2 * t - 1)
        size = (1.1 - 0.45 * t) * u(0.75, 1.2)
        g.small_leaf(q, out, length * size, width * size, cells[int(u(0, len(cells)))])


def scrub(seed, cells, inside, height=3.4):
    """A dense bush of small broad evergreen leaves: rounded masses heaped up and leaning with the wind, each a head of
    boughs that end in leafy twigs, with darker leaves and then none behind them."""
    g = Plant(seed)
    u = g.u
    masses = []
    for k in range(15):
        r = math.sqrt((k + 0.5) / 15)
        c = flat(2.39996 * k) * 1.55 * r + UP * height * (0.60 - 0.36 * r * r) * u(0.8, 1.15)
        masses.append((c + np.array([0.18 * c[2], 0, 0]), u(0.62, 1.05)))
    squat = np.array([1, 1, 0.8])

    def hidden(q, size):
        return q[2] < 0.05 or any(np.linalg.norm((q - d) / e) < 0.62 for d, e in masses if e != size)

    for c, size in masses:
        g.tube([c * [0.15, 0.15, 0], c * 0.6, c], [0.05, 0.03, 0.012], "bark")
        g.core(c, size * 0.5 * squat, inside)
        for k in range(300):
            out = unit(g.rng.normal(0, 1, 3) + UP * 0.3)
            q = c + out * size * squat * u(0.5, 0.74)
            if not hidden(q, size):
                g.leaf(q, flat(u(0, math.tau)), u(-0.4, 0.9), u(0.13, 0.2), u(0.08, 0.12), u(0.2, 0.9), cells[1], segments=2)
        for k in range(int(46 * size * size / 0.7)):
            out = unit(g.rng.normal(0, 1, 3) + UP * 0.5)
            reach = size * squat * u(0.78, 1.04) * (1.22 if u() < 0.12 else 1)
            foot, end = c + out * size * squat * 0.42, c + out * reach
            if hidden(c + out * size * squat * 0.85, size):
                continue
            g.tube([foot, foot + (end - foot) * 0.55 + g.rng.normal(0, 0.02, 3), end], [0.009, 0.006, 0.003], "bark")
            for j in range(8):
                t = 0.35 + 0.65 * (j + u(0, 1)) / 7 if j < 7 else 1
                way = unit(out + g.rng.normal(0, 0.55, 3) + UP * 0.2) if j < 7 else out
                spray(g, foot + (end - foot) * min(t, 1), way, u(0.12, 0.24), int(u(8, 13)), 0.062, 0.028, cells if out[2] > -0.1 else cells[1:])
    return g


def plume(seed, height=3.6):
    """A feathery evergreen: many stems fanning up, thick with short shoots of small narrow leaves."""
    g = Plant(seed)
    u = g.u
    g.core(UP * height * 0.32 + np.array([0.2, 0, 0]), np.array([0.5, 0.5, height * 0.28]))
    for k in range(44):
        r = math.sqrt((k + 0.5) / 44)
        long = height * (1.05 - 0.40 * r) * u(0.75, 1.1)
        way = unit(UP + flat(2.39996 * k) * 0.75 * r + np.array([0.18, 0, 0]))
        path = [flat(2.39996 * k) * 0.5 * r + way * long * t + flat(2.39996 * k) * 0.35 * r * t * t for t in np.linspace(0, 1, 5)]
        g.tube(path, np.linspace(0.025, 0.004, 5), "bark")
        for j in range(74):
            t = 0.12 + 0.88 * math.sqrt((j + u()) / 74)
            i = min(int(t * 4), 3)
            q = path[i] + (path[i + 1] - path[i]) * (t * 4 - i)
            off = unit(way * u(0.5, 1.2) + flat(u(0, math.tau)))
            spray(g, q, off, u(0.16, 0.32) * (1.25 - 0.6 * t), int(u(7, 11)), 0.058, 0.016, ("evergreen", "evergreen_low"), 0.6)
        spray(g, path[-1] - way * 0.05, way, 0.16, 9, 0.05, 0.015, ("evergreen",), 0.6)
    return g


def spruce(seed, height=7.8):
    """A dark spruce of an open coast, its boughs close together and short on the weather side."""
    g = Plant(seed)
    u = g.u
    g.tube([UP * height * t for t in np.linspace(0, 1, 9)], np.linspace(0.16, 0.012, 9), "bark", 6)
    for t, r in ((0.34, 1.4), (0.47, 1.1), (0.62, 0.7)):
        g.core(UP * height * t, np.array([r, r, height * 0.17]), "boughs")
    for k in range(290):
        t = 0.17 + 0.82 * (k / 290) ** 0.85
        a = 2.39996 * k + u(-0.3, 0.3)
        out = flat(a)
        long = (4.7 * (1 - t) ** 0.75 + 0.10) * u(0.72, 1.18) * (1 + 0.22 * out[0])
        steps, q, rise, path = 6, UP * height * t, 0.25 + 0.5 * t, []
        for j in range(steps + 1):
            path.append(q)
            # A bough sinks under its own weight and lifts again at the end.
            s = j / steps
            q = q + (out * math.cos(rise) + UP * math.sin(rise)) * long / steps
            rise += (-0.32 if s < 0.5 else 0.22) * (1 - 0.6 * t)
        g.tube(path, np.linspace(0.022, 0.004, steps + 1) * (1.1 - 0.6 * t), "bark")
        shoots = int(5 + long * 7)
        for j in range(shoots):
            f = 0.12 + 0.88 * (j + u(0, 1)) / shoots
            i = min(int(f * steps), steps - 1)
            root = path[i] + (path[i + 1] - path[i]) * (f * steps - i)
            side = (0.9 if j % 2 else -0.9) * (1 - 0.55 * f) + u(-0.25, 0.25)
            g.leaf(root, flat(a + side), u(-0.45, 0.15), u(0.42, 0.7) * (1.1 - 0.45 * f), u(0.17, 0.26), u(-0.7, 0.4), "needles", fold=-0.3, segments=2)
        g.leaf(path[-1] - out * 0.05, out, rise, 0.22, 0.06, 0.0, "needles", segments=2)
    return g


def bare_tree(seed, leafy, depth=4):
    g = Plant(seed)
    sweep = np.array([1.0, 0, 0])
    for k in range(3):
        branch(g, flat(2.1 * k) * 0.08, UP + 0.42 * flat(2.1 * k + 0.5) + 0.12 * sweep, 1.5 * g.u(0.8, 1.1), 0.055, depth, sweep, leafy * (1.6 if k == 0 else 0.25))
    return g


def stick(seed, length, radius, forks):
    g = Plant(seed)
    way, q, path = np.array([1.0, 0, 0]), np.array([-length / 2, 0, radius * 0.6]), []
    for _ in range(8):
        path.append(q.copy())
        way = unit(way + g.rng.normal(0, 0.10, 3) * [1, 1, 0.35])
        q = q + way * length / 7
        q[2] = max(q[2], radius * 0.4)
    g.tube(path, radius * np.linspace(1, 0.45, 8), "wood", 7)
    for k in range(forks):
        i = 2 + k * 2
        side = 1 if k % 2 else -1
        end = path[i] + np.array([0.7, side * g.u(0.4, 0.9), 0.25]) * length * g.u(0.12, 0.2)
        g.tube([path[i], (path[i] + end) / 2 + UP * 0.01, end], [radius * 0.5, radius * 0.4, radius * 0.2], "wood", 5)
    return g


def weed(seed, count, reach):
    """A mat of dry weed and reed, flat on the sand and combed one way by the water."""
    g = Plant(seed)
    u = g.u
    for k in range(count):
        r = math.sqrt(u())
        root = flat(u(0, math.tau)) * reach * r * [1.0, 0.42, 0] + UP * u(0.004, 0.045) * (1 - r * r)
        a = g.rng.normal(0, 0.5) + (math.pi if u() < 0.5 else 0)
        if k % 5 == 0:
            tip = root + flat(a) * u(0.1, 0.28) + UP * u(-0.004, 0.02)
            g.tube([root, tip], [0.003, 0.002], "reed" if k % 10 == 0 else "reed_grey", 4)
        else:
            g.leaf(root, flat(a), u(0.0, 0.35), u(0.06, 0.2), u(0.008, 0.022), u(0.1, 0.7), "weed", fold=0.3, segments=3, twist=u(-1.5, 1.5))
    return g


def reeds(seed, count, long, wide):
    """Dead stems of a salt marsh's reeds, washed up in a tangle combed one way: broken short, bent, half in the sand, with
    the thin dry blades that came off them curled in between."""
    g = Plant(seed)
    u = g.u
    for k in range(count):
        a = g.rng.normal(0, 0.28) if u() < 0.8 else u(0, math.tau)
        length = 0.05 + 0.5 * u() ** 2.2
        thick = 0.0007 + 0.0021 * u() ** 2
        out = math.sqrt(u())
        q = flat(u(0, math.tau)) * out * [long / 2, wide / 2, 0] - flat(a) * length / 2 + UP * (thick * u(-0.6, 1) + 0.02 * u() * (1 - out))
        if k % 3 == 0:
            g.leaf(q, flat(a), u(-0.02, 0.10), 0.5 * length + 0.04, u(0.0025, 0.006), u(-0.15, 0.35), "reed_grey" if k % 2 else "reed", fold=0.5, segments=6, twist=u(-3, 3))
            continue
        bend, path = g.rng.normal(0, 0.12), []
        kink = u(-0.9, 0.9) if u() < 0.3 else 0
        for j in range(8):
            path.append(q.copy())
            a += bend + (kink if j == 3 else 0)
            q = q + flat(a) * length / 7
            q[2] = max(-thick, q[2] + u(-0.004, 0.003))
        g.tube(path, np.linspace(1, 0.35, 8) * thick, "reed_grey" if k % 5 == 0 else "reed", 5)
    return g


def flecks(seed, count, reach):
    """Bits of stem and shreds of blade strewn over the sand, most of them no longer than a fingernail."""
    g = Plant(seed)
    u = g.u
    for k in range(3 * count):
        root = flat(u(0, math.tau)) * reach * math.sqrt(u()) * [1.0, 0.7, 0] + UP * 0.0006
        a = g.rng.normal(0, 0.9)
        size = 0.006 + 0.07 * u() ** 4
        cell = "weed" if k % 3 == 0 else "reed" if k % 2 == 0 else "reed_grey"
        if k % 2:
            g.leaf(root, flat(a), u(0, 0.12), size, min(0.005, size * u(0.12, 0.3)), u(-0.2, 0.5), cell, fold=0.5, segments=4, twist=u(-2, 2))
        else:
            turn, path = g.rng.normal(0, 0.25), [root]
            for _ in range(3):
                a += turn
                path.append(path[-1] + flat(a) * size * 0.45 + UP * u(-0.0006, 0.0008))
            g.tube(path, np.linspace(1, 0.45, 4) * u(0.0005, 0.0013), cell, 4)
    return g


def log(seed, length, height):
    """A long low hump of old timber under a skin of dark weed."""
    g = Plant(seed)
    n, sides = 14, 11
    phase = g.u(0, 6, 8)
    points, uvs = [], []
    for i in range(n + 1):
        t = i / n
        swell = math.sin(math.pi * min(1, max(0.02, t))) ** 0.35 * (0.8 + 0.25 * math.sin(5 * t + phase[0]) + 0.12 * math.sin(13 * t + phase[1]))
        for s in range(sides + 1):
            a = math.pi * s / sides
            rough = 1 + 0.10 * math.sin(3 * a + 7 * t + phase[2]) + 0.07 * math.sin(7 * a - 17 * t + phase[3])
            points.append(np.array([(t - 0.5) * length, math.cos(a) * height * 1.5 * swell * rough, math.sin(a) * height * swell * rough - 0.02]))
            uvs.append(uv("wood", 2 * s / sides - 1, t))
    m = sides + 1
    g.add(points, uvs, [(i * m + s, i * m + s + 1, (i + 1) * m + s + 1, (i + 1) * m + s) for i in range(n) for s in range(sides)], "wood")
    for k in range(260):
        i = int(g.u(0, len(points)))
        a = g.u(0, math.tau)
        g.leaf(points[i], flat(a), g.u(-0.3, 0.5), g.u(0.08, 0.2), g.u(0.015, 0.035), g.u(0.4, 1.2), "weed", segments=2)
    return g


MODELS = {
    "fireweed_tall": lambda: stand(1, 1, 0.0, 1.42, 1.5, full),
    "fireweed_late": lambda: stand(2, 1, 0.0, 1.3, 1.4, late),
    "fireweed_young": lambda: stand(10, 1, 0.0, 1.15, 1.25, young),
    "fireweed_seed": lambda: stand(3, 1, 0.0, 1.3, 1.4, lambda u: (3, 40, 6)),
    "fireweed_leafy": lambda: stand(4, 1, 0.0, 1.1, 1.2, none),
    "fireweed_stand_a": lambda: stand(5, 13, 0.47, 1.1, 1.5, some(0.86, 0.04, 0.07, 0.03)),
    "fireweed_stand_b": lambda: stand(6, 12, 0.48, 1.0, 1.5, some(0.62, 0.12, 0.16, 0.10)),
    "fireweed_stand_c": lambda: stand(7, 10, 0.48, 1.0, 1.45, some(0.18, 0.16, 0.22, 0.44)),
    "fireweed_green_a": lambda: stand(8, 9, 0.44, 0.85, 1.3, none),
    "fireweed_green_b": lambda: stand(9, 9, 0.47, 0.8, 1.35, none),
    "tuft_green": lambda: tuft(11, 0.2),
    "tuft_straw": lambda: tuft(12, 0.7),
    "umbel": lambda: umbel(13),
    "bush": lambda: scrub(14, ("leaf", "leaf_low"), "under"),
    "spruce": lambda: spruce(15),
    "scrub_a": lambda: scrub(16, ("evergreen", "evergreen_low"), "shade"),
    "scrub_b": lambda: plume(17),
    "bare_tree_a": lambda: bare_tree(21, 0.5),
    "bare_tree_b": lambda: bare_tree(22, 0.0),
    "wrack_stick_a": lambda: stick(31, 0.9, 0.013, 2),
    "wrack_stick_b": lambda: stick(32, 0.6, 0.009, 0),
    "wrack_weed": lambda: weed(33, 170, 0.32),
    "wrack_log": lambda: log(34, 2.2, 0.17),
    "wrack_reed_a": lambda: reeds(35, 44, 1.0, 0.35),
    "wrack_reed_b": lambda: reeds(36, 150, 1.3, 0.5),
    "wrack_flecks_a": lambda: flecks(37, 46, 1.1),
    "wrack_flecks_b": lambda: flecks(38, 26, 1.3),
}


def main():
    folder, *names = sys.argv[sys.argv.index("--") + 1 :]
    os.makedirs(folder, exist_ok=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    image, materials = paint(folder), []
    for name in MATERIALS:
        m = bpy.data.materials.new(name)
        m.use_nodes = True
        leaf = name != "places_wood"
        m.use_backface_culling = not leaf
        nodes, links = m.node_tree.nodes, m.node_tree.links
        shader = nodes["Principled BSDF"]
        shader.inputs["Roughness"].default_value = 1.0
        texture = nodes.new("ShaderNodeTexImage")
        texture.image = image
        links.new(texture.outputs["Color"], shader.inputs["Base Color"])
        if leaf:
            # The exporter writes a mask for an alpha rounded to 0 or 1.
            rounded = nodes.new("ShaderNodeMath")
            rounded.operation = "ROUND"
            links.new(texture.outputs["Alpha"], rounded.inputs[0])
            links.new(rounded.outputs[0], shader.inputs["Alpha"])
        materials.append(m)
    for name in names or MODELS:
        MODELS[name]().save(folder, name, materials)


main()
