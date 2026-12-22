"""Grows the plants of the falls that no scan has, from numbers alone; but for a maple leaf and the dead
trunk's bark, which are scans.

    blender --background --factory-startup --python-exit-code 1 --python grow_falls.py -- <assets folder> [plant...]

Writes converted/places/<plant>.glb, and converted/places/maple_atlas, a set of single maple leaves that the forest's
grow_tree.py makes trees of (grow_falls.sh). Blender's axes: x right, y ahead, z up. A plant that hangs has its lip at
x along it, y = 0 and z = LIP, and falls towards -y: above its origin, since the wind moves only what is.
"""

import math
import os
import sys

import bpy
import numpy as np

SIZE = 1024
LIP = 3.0
UP = np.array([0.0, 0.0, 1.0])
# sRGB from a strip's foot to its tip. The lit outside of a tussock, its shaded inside, and what has died on it.
COLUMNS = {
    "green": ("#1d2e11", "#67803a", "#a3a865"),
    "deep": ("#101c0a", "#2c4a1a", "#4f6e2a"),
    "lime": ("#2c4315", "#8d9f49", "#c4c078"),
    "straw": ("#3f421c", "#a09757", "#d2c08a"),
    "rust": ("#434420", "#a5824c", "#cb9f6c"),
    "dead": ("#54452a", "#93805a", "#b9a67e"),
    "gold": ("#4c4a1c", "#aa9b4a", "#d3bf78"),
    "stem": ("#33421a", "#5c7030", "#7f9040"),
    "twig": ("#3a2f20", "#5b4b33", "#6d6440"),
    "bark": ("#4d463b", "#6a6154", "#7d7465"),
    "needle": ("#141d10", "#22301a", "#36492a"),
    "pink": ("#8a5a55", "#b98383", "#d3a7a0"),
    "russet": ("#332c22", "#5a4d3b", "#74654f"),
}
NAMES = list(COLUMNS)
# Leaf, its veins, and what its edge fades to.
MAPLES = [("#93a82a", "#c0c96a", "#b0a838"), ("#37602a", "#6f9150", "#4c6e30"), ("#18301a", "#3d5c33", "#223b1e"), ("#87992c", "#bcc064", "#b9772c")]
OVALS = [("#2a421d", "#4c6535"), ("#3d5825", "#667f43"), ("#7d8b2e", "#a8ac5c"), ("#96962f", "#b9b35f"), ("#1a2d14", "#304724"), ("#566c2e", "#83934f"), ("#a89a36", "#c6b766"), ("#324c25", "#5a7440")]


def rgb(h):
    return np.array([int(h[i:i + 2], 16) / 255 for i in (1, 3, 5)])


def unit(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-9)


def smooth(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def noise(rng, side, cells):
    g = rng.uniform(-1, 1, (cells + 1, cells + 1))
    x = np.linspace(0, cells - 1e-6, side)
    i, f = x.astype(int), x % 1
    f = f * f * (3 - 2 * f)
    rows = g[i] * (1 - f)[:, None] + g[i + 1] * f[:, None]
    return rows[:, i] * (1 - f) + rows[:, i + 1] * f


# The way each of the maple's lobes points, degrees from the middle one.
LOBES = (-96, -47, 0, 47, 96)


def picture(path, side):
    """An image file as (side, side, 3) floats as stored, top row first."""
    image = bpy.data.images.load(path)
    image.colorspace_settings.name = "Non-Color"
    image.scale(side, side)
    px = np.empty(side * side * 4, np.float32)
    image.pixels.foreach_get(px)
    bpy.data.images.remove(image)
    return px.reshape(side, side, 4)[::-1, :, :3]


class Maple:
    """The greenest leaf of a scanned set (ambientCG's LeafSet027): its outline, and its veins without their colour."""

    def __init__(self, folder):
        cut = (slice(690, 1360), slice(730, 1290))
        there = picture(os.path.join(folder, "LeafSet027_2K-JPG_Opacity.jpg"), 2048)[cut][..., 0] > 0.5
        grey = picture(os.path.join(folder, "LeafSet027_2K-JPG_Color.jpg"), 2048)[cut].mean(2)
        soft = grey
        for axis in (0, 1):
            soft = np.apply_along_axis(lambda line: np.convolve(np.pad(line, 20, "edge"), np.ones(41) / 41, "valid"), axis, soft)
        self.detail = np.clip(grey / soft, 0.6, 1.5)
        # The blade ends where the stalk's width begins.
        foot = np.nonzero(there.sum(1) > 60)[0].max()
        self.foot = np.array([np.nonzero(there[foot + 14])[0].mean(), foot - 6.0])
        a = np.radians(np.arange(-165, 165.5, 1.5))
        r = np.arange(0, 600)
        x = (self.foot[0] + np.sin(a)[:, None] * r).astype(int).clip(0, there.shape[1] - 1)
        y = (self.foot[1] - np.cos(a)[:, None] * r).astype(int).clip(0, there.shape[0] - 1)
        reach = np.maximum(np.where(there[y, x], r, 0).max(1), 8.0)
        self.long = reach[np.abs(a) < 0.3].max()
        self.outline = np.c_[a, reach / self.long]

    def edge(self, slack):
        """The outline's corners, as angle and radius, that keep it within `slack` of the leaf's length."""
        p = np.stack([np.sin(self.outline[:, 0]), np.cos(self.outline[:, 0])], 1) * self.outline[:, 1:]
        keep, spans = {0, len(p) - 1}, [(0, len(p) - 1)]
        while spans:
            i, k = spans.pop()
            d = p[k] - p[i]
            off = np.abs(d[0] * (p[i:k + 1, 1] - p[i, 1]) - d[1] * (p[i:k + 1, 0] - p[i, 0])) / max(np.hypot(*d), 1e-9)
            m = i + int(off.argmax())
            if off.max() > slack:
                keep.add(m)
                spans += [(i, m), (m, k)]
        return self.outline[sorted(keep)]

    def paint(self, side, colours, rng):
        """The leaf in new colours, standing on its stalk in a square, and whether it is there."""
        leaf, vein, edge = (rgb(c) for c in colours)
        y, x = np.mgrid[0:side, 0:side] / side + 0.5 / side
        x, y = (x - 0.5) / 0.60, (0.70 - y) / 0.60
        r, a = np.hypot(x, y), np.arctan2(x, y)
        reach = np.interp(a, self.outline[:, 0], self.outline[:, 1], left=0.02, right=0.02)
        h, w = self.detail.shape
        d = self.detail[(self.foot[1] - y * self.long).astype(int).clip(0, h - 1), (self.foot[0] + x * self.long).astype(int).clip(0, w - 1)]
        d = np.where(r < reach, d, 1)
        lines = smooth(1.05, 1.30, d)[..., None]
        blotch = noise(rng, side, 6)
        rim = (smooth(0.72, 1.0, r / reach) * (0.6 + 0.4 * blotch))[..., None]
        c = leaf * (1 - lines) + vein * lines
        c = c * (1 - rim) + edge * rim
        return np.clip(c * ((0.4 + 0.6 * d) * (1 + 0.10 * blotch))[..., None], 0, 1), r < reach


def atlas(maple):
    """Four maple leaves, then eight pointed ones, then a column for each strip's colours, foot down."""
    rng = np.random.default_rng(3)
    px = np.ones((SIZE, SIZE, 4), np.float32)
    for k, colours in enumerate(MAPLES):
        px[:256, 256 * k:256 * k + 256, :3] = maple.paint(256, colours, rng)[0]
    v, u = np.mgrid[0:256, 0:128] / [[[256]], [[128]]]
    for k, (leaf, vein) in enumerate(OVALS):
        off = np.abs(u - 0.5) * 2
        phase = (1 - v - 0.35 * off) * 8
        lines = np.maximum(np.exp(-((off / 0.06) ** 2)), 0.4 * np.exp(-(((phase - np.round(phase)) / 0.09) ** 2)))[..., None]
        c = rgb(leaf) * (1 - lines) + rgb(vein) * lines
        px[256:512, 128 * k:128 * k + 128, :3] = np.clip(c * (0.72 + 0.4 * (1 - v))[..., None] * (1 + 0.1 * noise(rng, 256, 9)[:, :128, None]), 0, 1)
    wide = SIZE // 16
    t = np.linspace(1, 0, SIZE // 2)[:, None]
    for k, name in enumerate(NAMES):
        a, b, c = (rgb(h) for h in COLUMNS[name])
        px[512:, wide * k:wide * k + wide, :3] = np.where(t < 0.5, a + (b - a) * 2 * t, b + (c - b) * (2 * t - 1))[:, None]
    image = bpy.data.images.new("falls_leaves", SIZE, SIZE)
    image.pixels.foreach_set(px[::-1].ravel())
    image.pack()
    return image


class Plant:
    """Triangles in numpy batches; texture coordinates count up from the picture's foot."""

    def __init__(self, seed):
        self.rng = np.random.default_rng(seed)
        self.p, self.n, self.uv, self.f, self.wood = [], [], [], [], []

    def add(self, p, n, uv, f, wood=False):
        at = sum(len(x) for x in self.p)
        self.p.append(p.reshape(-1, 3))
        self.n.append(unit(np.broadcast_to(n, p.shape).reshape(-1, 3)))
        self.uv.append(uv.reshape(-1, 2))
        self.f.append(f.reshape(-1, 3) + at)
        self.wood.append(np.full(len(self.f[-1]), wood))

    def strips(self, path, across, width, column, normal, v=None):
        """Strips of (count, points, 3), each closing to its last point; `column` names one for each, or for all."""
        n, m = path.shape[:2]
        column = np.broadcast_to([NAMES.index(c) for c in np.atleast_1d(column)], n)
        v = np.broadcast_to(np.linspace(0.02, 0.98, m) if v is None else v, (n, m))
        side = across * width[..., None] / 2
        p = np.concatenate([np.stack([path[:, :-1] - side[:, :-1], path[:, :-1] + side[:, :-1]], 2).reshape(n, -1, 3), path[:, -1:]], 1)
        normal = np.broadcast_to(normal, path.shape)
        both = lambda x: np.concatenate([np.repeat(x[:, :-1], 2, 1), x[:, -1:]], 1)
        uv = np.stack([np.repeat((column[:, None] + 0.5) / 16, 2 * m - 1, 1), both(v) / 2], 2)
        one = [t for k in range(m - 2) for t in ((2 * k, 2 * k + 1, 2 * k + 3), (2 * k, 2 * k + 3, 2 * k + 2))] + [(2 * m - 4, 2 * m - 3, 2 * m - 2)]
        self.add(p, both(normal), uv, np.arange(n)[:, None, None] * (2 * m - 1) + np.array(one))

    def tube(self, path, radius, column="stem", sides=3, wood=True):
        path = np.asarray(path, float)
        m = len(path)
        axis = unit(np.gradient(path, axis=0))
        a = unit(np.cross(axis, [0.31, 0.23, 0.12]))
        b = np.cross(axis, a)
        turn = np.arange(sides) * math.tau / sides
        n = np.cos(turn)[None, :, None] * a[:, None] + np.sin(turn)[None, :, None] * b[:, None]
        p = path[:, None] + n * np.broadcast_to(radius, m)[:, None, None]
        v = np.linspace(0.02, 0.98, m)[:, None] / 2
        uv = np.stack([np.full((m, sides), (NAMES.index(column) + 0.5) / 16), np.repeat(v, sides, 1)], 2)
        k, s = np.meshgrid(np.arange(m - 1) * sides, np.arange(sides), indexing="ij")
        q = (s + 1) % sides
        self.add(p, n, uv, np.stack([k + s, k + q, k + sides + q, k + s, k + sides + q, k + sides + s], 2), wood)

    def leaves(self, shape, root, way, up, size, cell, soft=None):
        """A leaf `size` long at each root, along `way`, its upper face towards `up`; `soft` pulls the normals together."""
        p, uv, f = shape
        way = unit(way)
        across = unit(np.cross(way, up))
        up = np.cross(across, way)
        size = np.broadcast_to(size, len(root))[:, None, None]
        q = root[:, None] + size * (p[None, :, :1] * across[:, None] + p[None, :, 1:2] * way[:, None] + p[None, :, 2:] * up[:, None])
        n = np.repeat(up[:, None], len(p), 1)
        n = n + across[:, None] * p[None, :, :1] * 0.9 + (0 if soft is None else soft[:, None])
        cell = np.asarray(cell)[:, None]
        big = shape is not OVAL and shape is not LANCE
        x = (np.broadcast_to(cell, (len(root), 1)) + uv[None, :, 0]) / (4 if big else 8)
        y = np.broadcast_to((0.75 if big else 0.5) + uv[None, :, 1] / 4, x.shape)
        self.add(q, n, np.stack([x, y], 2), np.arange(len(root))[:, None, None] * len(p) + f)

    def save(self, folder, name, materials):
        p, n, uv, f, wood = (np.concatenate(x) for x in (self.p, self.n, self.uv, self.f, self.wood))
        assert np.isfinite(p).all() and np.isfinite(n).all() and uv.min() >= 0 and f.max() < len(p), name
        # A face's front is the side its normals are on.
        back = (np.cross(p[f[:, 1]] - p[f[:, 0]], p[f[:, 2]] - p[f[:, 0]]) * n[f].sum(1)).sum(1) < 0
        f[back] = f[back][:, ::-1]
        export(folder, name, p, n, uv, f, materials, wood.astype(np.int32))


def export(folder, name, p, n, uv, f, materials, which):
    mesh = bpy.data.meshes.new(name)
    mesh.vertices.add(len(p))
    mesh.vertices.foreach_set("co", p.astype(np.float32).ravel())
    mesh.loops.add(3 * len(f))
    mesh.loops.foreach_set("vertex_index", f.astype(np.int32).ravel())
    mesh.polygons.add(len(f))
    mesh.polygons.foreach_set("loop_start", np.arange(0, 3 * len(f), 3, dtype=np.int32))
    mesh.uv_layers.new().data.foreach_set("uv", uv[f.ravel()].astype(np.float32).ravel())
    for m in materials:
        mesh.materials.append(m)
    mesh.polygons.foreach_set("material_index", which)
    mesh.polygons.foreach_set("use_smooth", np.ones(len(f), bool))
    mesh.update(calc_edges=True)
    mesh.normals_split_custom_set_from_vertices(n.tolist())
    thing = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(thing)
    bpy.ops.object.select_all(action="DESELECT")
    thing.select_set(True)
    path = os.path.join(folder, name + ".glb")
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_yup=True)
    low, high = p.min(0), p.max(0)
    print(f"{name}: {len(f)} triangles, x {low[0]:.2f}..{high[0]:.2f}, y {low[1]:.2f}..{high[1]:.2f}, z {low[2]:.2f}..{high[2]:.2f}")


def maple_leaf(edge, rings):
    """A leaf as a fan of `rings` about the end of its stalk, cupped, its tips bent down."""
    xy = [np.zeros((1, 2))] + [np.stack([np.sin(edge[:, 0]), np.cos(edge[:, 0])], 1) * edge[:, 1:] * r for r in rings]
    xy = np.concatenate(xy)
    r, a = np.hypot(*xy.T), np.arctan2(*xy.T)
    # The lobes' own veins are its valleys.
    rib = np.min([np.abs(a - math.radians(w)) for w in LOBES], 0)
    z = 0.10 * r * np.sin(np.clip(rib / 0.45, 0, 1) * math.pi / 2) - 0.20 * r * r
    k = np.arange(len(edge) - 1)
    f = [np.stack([0 * k, 1 + k, 2 + k], 1)]
    if len(rings) == 2:
        m = len(edge)
        f += [np.stack([1 + k, 1 + m + k, 2 + m + k], 1), np.stack([1 + k, 2 + m + k, 2 + k], 1)]
    return np.c_[xy, z], np.c_[0.5 + 0.60 * xy[:, 0], 0.30 + 0.60 * xy[:, 1]].clip(0.02, 0.98), np.concatenate(f)


def oval_leaf(wide):
    """A pointed oval leaf folded along its midrib, twelve triangles: its foot, three rows of edge, midrib, edge, its tip."""
    y = np.r_[0, np.repeat([0.17, 0.45, 0.76], 3), 1]
    w = np.r_[0, np.outer([0.74, 1, 0.56], [-1, 0, 1]).ravel(), 0]
    z = np.r_[0, np.outer([1, 1, 1], [0.13, 0.05, 0.13]).ravel() * np.repeat([0.7, 1, 0.3], 3), -0.10]
    f = [(0, 2, 1), (0, 3, 2), (7, 8, 10), (8, 9, 10)]
    f += [t for k in (1, 4) for t in ((k, k + 1, k + 3), (k + 1, k + 4, k + 3), (k + 1, k + 2, k + 4), (k + 2, k + 5, k + 4))]
    return np.c_[w * wide / 2, y, z], np.c_[0.5 + 0.42 * w, 0.03 + 0.94 * y], np.array(f)


OVAL, LANCE = oval_leaf(0.62), oval_leaf(0.30)


def mane(seed, wide, long, blades, locks, colours, thick=0.0105, reach=1.5, lip=LIP, plumes=0.18):
    """Grass that grows out over an edge and hangs in locks that draw to a point, long as `long`."""
    g = Plant(seed)
    u = g.rng.uniform
    middle = np.linspace(-wide / 2, wide / 2, locks) + u(-0.5, 0.5, locks) * wide / locks
    own = long * u(0.45, 1.0, locks) * (1 - 0.35 * (np.abs(middle) / (wide / 2)) ** 2)
    drift, depth = u(-0.25, 0.25, locks), u(-0.12, 0.12, locks)
    k = g.rng.integers(0, locks, blades)
    off = g.rng.normal(0, 0.55 * wide / locks, blades)
    m = 7
    t = np.linspace(0, 1, m)[None]
    length = own[k] * np.sqrt(u(0.12, 1, blades))
    layer = u(0, 1, blades)  # 0 against the rock, 1 the outermost
    rise = u(0.1, 0.5, blades) + 0.9 * layer
    fall = -1.46 + 0.5 * u(0, 1, blades) ** 3
    turn = off / (0.55 * wide / locks) * 0.22 + g.rng.normal(0, 0.18, blades)
    angle = rise[:, None] + (fall - rise)[:, None] * smooth(0, 1, t / (0.30 + 0.45 * np.clip(0.7 * reach / length, 0.1, 1))[:, None])
    step = (length / (m - 1))[:, None]
    mid = (angle[:, 1:] + angle[:, :-1]) / 2
    run = lambda a: np.concatenate([np.zeros((blades, 1)), np.cumsum(a * step, 1)], 1)
    out, up = run(np.cos(mid)), run(np.sin(mid))
    gather = 1 - 0.5 * smooth(0.2, 1, t) * u(0.5, 1.15, blades)[:, None]
    x = middle[k][:, None] + off[:, None] * gather + drift[k][:, None] * t * t * own[k][:, None] + np.sin(turn)[:, None] * out * 0.6
    x = x + 0.045 * np.sin(u(5, 11, blades)[:, None] * t + u(0, 6.28, blades)[:, None]) * t * np.minimum(length, 1.5)[:, None]
    y = 0.25 * u(0, 1, blades)[:, None] + depth[k][:, None] - out * (0.55 + 0.45 * layer)[:, None]
    path = np.stack([x, y, lip + u(-0.12, 0.05, blades)[:, None] + up], 2)
    way = np.gradient(path, axis=1)
    out_way = np.array([0, -1.0, 0]) + 0.9 * np.clip(off / (0.55 * wide / locks), -1.6, 1.6)[:, None] * [[1, 0, 0]]
    face = unit(np.cross(np.cross(way, UP + [0, -0.8, 0]), way))
    normal = unit(0.7 * face + unit(out_way)[:, None] * 0.8 + 0.25 * UP + g.rng.normal(0, 0.16, (blades, 1, 3)))
    across = unit(np.cross(unit(way), unit(out_way)[:, None] + g.rng.normal(0, 0.35, (blades, 1, 3))))
    width = thick * u(0.7, 1.35, blades)[:, None] * np.sin(math.pi * np.clip(0.25 + 0.75 * t, 0, 1)) ** 0.7
    names, share = zip(*colours)
    lock = g.rng.choice(len(names), locks, p=share)
    pick = np.where(g.rng.random(blades) < 0.62, lock[k], g.rng.choice(len(names), blades, p=share))
    column = np.array(names)[pick]
    column[layer < 0.22] = "deep"
    g.strips(path, across, width, column, normal)
    # Loose plumes and side blades roughen the outline.
    some = np.nonzero((g.rng.random(blades) < plumes) & (layer > 0.4))[0]
    for at in (3, 4, 5) if len(some) else ():
        for side in (-1, 1):
            root = path[some, at] + (path[some, at + 1] - path[some, at]) * u(0, 1, len(some))[:, None]
            along = unit(path[some, at + 1] - path[some, at])
            w = unit(along + side * across[some, at] * u(0.15, 0.5, len(some))[:, None] + g.rng.normal(0, 0.14, (len(some), 3)) + 0.25 * unit(out_way[some]))
            size = u(0.07, 0.16, len(some)) * min(1, long)
            tip = root + w * size[:, None] - UP * 0.25 * size[:, None]
            short = np.stack([root, (root + tip) / 2 + UP * 0.05 * size[:, None], tip], 1)
            g.strips(short, unit(np.cross(w, normal[some, at]))[:, None], np.repeat((thick * np.array([0.5, 0.8, 0]))[None], len(some), 0), column[some], normal[some, at][:, None], np.array([0.5, 0.75, 0.97]))
    return g


def stalk(g, root, yaw, pitch, length, bend, points):
    """A path from `root`, `pitch` above level at its foot and `bend` less at its tip."""
    a = pitch - bend * (np.arange(points - 1) + 0.5) / (points - 1)
    out = np.array([math.cos(yaw), math.sin(yaw), 0])
    step = (np.cos(a)[:, None] * out + np.sin(a)[:, None] * UP) * length / (points - 1)
    return np.concatenate([[root], root + np.cumsum(step, 0)])


def along(path, t):
    f = np.clip(t, 0, 0.9999) * (len(path) - 1)
    i = f.astype(int)
    return path[i] + (path[i + 1] - path[i]) * (f - i)[:, None], unit(path[i + 1] - path[i])


def leafy(g, path, gap, size, shape, cells, spread=0.9, sky=0.6, start=0.12, middle=None, taper=0.5, dark=None):
    """Leaves in pairs along a stem, each pair square to the last; those within `dark` metres of `middle` are shaded ones."""
    total = np.linalg.norm(np.diff(path, axis=0), axis=1).sum()
    count = max(2, int(total * (1 - start) / gap))
    t = np.repeat(start + (1 - start) * (np.arange(count) + 0.6) / count, 2)
    at, axis = along(path, t)
    a = unit(np.cross(axis, [0.21, 0.13, 0.35]))
    b = np.cross(axis, a)
    turn = np.repeat(np.arange(count) % 2, 2) * math.pi / 2 + np.tile([0, math.pi], count) + g.rng.normal(0, 0.35, 2 * count)
    side = np.cos(turn)[:, None] * a + np.sin(turn)[:, None] * b
    way = side + axis * (1 - spread) + g.rng.normal(0, 0.22, side.shape)
    up = unit(UP * sky + axis * 0.4 + g.rng.normal(0, 0.25, side.shape))
    soft = None if middle is None else unit(at - middle) * 0.9
    s = size * g.rng.uniform(0.75, 1.2, 2 * count) * (1 - taper * t)
    pick = g.rng.choice(cells, 2 * count)
    if dark is not None:
        pick[np.linalg.norm((at - middle) / dark, axis=1) < g.rng.uniform(0.75, 1.05, 2 * count)] = 4
    g.leaves(shape, at, way, up, s, pick, soft)


def herb(seed, stems, height, cells, pink=False):
    """Tall soft herbs of a wet edge, leafy to the top."""
    g = Plant(seed)
    for k in range(stems):
        r, yaw = 0.42 * math.sqrt((k + 0.5) / stems), k * 2.4 + g.rng.uniform(-0.3, 0.3)
        root = np.array([r * math.cos(yaw), r * math.sin(yaw), -0.05])
        path = stalk(g, root, yaw, 1.45 - 0.5 * r, height * g.rng.uniform(0.65, 1.1), g.rng.uniform(0.1, 0.7), 6)
        g.tube(path, np.linspace(0.006, 0.002, 6))
        leafy(g, path, 0.058, 0.135, LANCE, cells, middle=np.array([0, 0, height * 0.3]))
        if pink:
            n = 46
            a, q = g.rng.uniform(0, math.tau, n), 0.085 * np.sqrt(g.rng.random(n))
            at = path[-1] + np.c_[q * np.cos(a), q * np.sin(a), 0.05 - 3 * q * q + g.rng.uniform(-0.012, 0.012, n)]
            w = g.rng.normal(0, 1, (n, 3)) * [1, 1, 0.3]
            g.strips(np.stack([at - unit(w) * 0.013, at, at + unit(w) * 0.013], 1), unit(np.cross(w, UP))[:, None], np.repeat([[0.012, 0.022, 0]], n, 0), "pink", UP + 0.4 * unit(w)[:, None])
    return g


def spill(seed, stems, long, cells=(0, 1, 4, 7, 7, 1)):
    """Shrubs and ivy that grow over the edge and hang."""
    g = Plant(seed)
    u = g.rng.uniform
    for k in range(stems):
        root = np.array([u(-0.9, 0.9), u(0.0, 0.5), LIP - 0.05])
        path = stalk(g, root, -math.pi / 2 + g.rng.normal(0, 0.5), u(0.3, 1.2), long * u(0.4, 1.0), u(1.9, 2.7), 9)
        g.tube(path, np.linspace(0.007, 0.002, 9), "twig")
        leafy(g, path, 0.062, 0.095, OVAL, cells, sky=0.8, start=0.05, middle=root + [0, 0.6, -0.9], taper=0.2)
    return g


def bush(seed, stems, height, size, cells, wide=0.75):
    """A bush of thin arching stems, each with side twigs of small leaves."""
    g = Plant(seed)
    u = g.rng.uniform
    centre = np.array([0, 0, 0.35 * height])
    for k in range(stems):
        out = math.sqrt((k + 0.5) / stems)
        yaw = k * 2.39996 + u(-0.3, 0.3)
        path = stalk(g, np.array([0.2 * out * math.cos(yaw), 0.2 * out * math.sin(yaw), -0.05]), yaw, 1.5 - wide * out, height * u(0.7, 1.15), 0.5 * out, 6)
        g.tube(path, np.linspace(0.008, 0.002, 6), "twig")
        leafy(g, path, 0.05, size, OVAL, cells, start=0.3, middle=centre, dark=0.5 * height)
        for t in np.arange(0.28, 0.95, 0.085):
            at, axis = along(path, np.array([t]))
            twig = stalk(g, at[0], yaw + u(-1.6, 1.6), u(0.3, 1.2), height * u(0.14, 0.30) * (1.2 - 0.6 * t), u(-0.2, 0.5), 4)
            g.tube(twig, np.linspace(0.003, 0.0012, 4), "twig")
            leafy(g, twig, 0.034, size, OVAL, cells, start=0.1, middle=centre, dark=0.5 * height)
    return g


def shoot(seed, height, size, cells, sides, shape):
    """A young maple: one straight stem, short side shoots, broad leaves hanging off long stalks."""
    g = Plant(seed)
    u = g.rng.uniform
    main = stalk(g, np.array([0, 0, -0.05]), u(0, 6), 1.5, height, 0.1, 8)
    stems = [main]
    for k in range(sides):
        at, _ = along(main, np.array([0.22 + 0.62 * k / sides]))
        stems.append(stalk(g, at[0], k * 2.4, 0.75, height * u(0.16, 0.26), -0.4, 5))
    for s, path in enumerate(stems):
        g.tube(path, np.linspace(0.011 if s == 0 else 0.005, 0.003, len(path)), "twig", 5 if s == 0 else 3)
        total = np.linalg.norm(np.diff(path, axis=0), axis=1).sum()
        count = int(total / 0.105)
        for k in range(count):
            t = (0.18 if s == 0 else 0.05) + 0.82 * (k + 0.5) / count
            at, _ = along(path, np.array([t]))
            for side in (0, math.pi):
                yaw = k * math.pi / 2 + side + u(-0.4, 0.4) + s
                petiole = stalk(g, at[0], yaw, u(0.3, 0.9), size * u(0.5, 0.95) * (1.1 - 0.6 * t), 0.7, 4)
                g.tube(petiole, 0.0016, "rust", wood=False)
                way = np.array([[math.cos(yaw), math.sin(yaw), u(-1.3, -0.1)]])
                young = t > 0.86 and s == 0
                g.leaves(shape, petiole[-1:], way, UP + 0.4 * way + g.rng.normal(0, 0.2, (1, 3)), size * u(0.7, 1.1) * (0.5 if young else 1), [0 if young else g.rng.choice(cells)])
    return g


# The leaves before the lens, as the picture has them: across and down it (0 to 1), width over the picture's, degrees
# its middle lobe turns from up (clockwise), which of MAPLES, and how far its face turns from the lens towards the sky.
FRONT = [
    (0.292, 0.497, 0.060, -75, 0, 1.0), (0.342, 0.485, 0.050, 70, 0, 1.0), (0.365, 0.540, 0.068, 80, 0, 0.8), (0.342, 0.530, 0.035, -20, 1, 0.6),
    (0.014, 0.490, 0.070, -10, 1, 0.5), (0.036, 0.515, 0.040, 60, 0, 0.9), (0.088, 0.605, 0.095, 95, 1, 0.6), (0.185, 0.710, 0.095, 100, 1, 0.7),
    (0.020, 0.680, 0.070, 60, 2, 0.5), (0.265, 0.712, 0.070, 85, 2, 1.0), (0.318, 0.655, 0.075, 40, 0, 0.9), (0.356, 0.668, 0.045, 75, 0, 1.1),
    (0.362, 0.700, 0.095, -110, 2, 0.6), (0.440, 0.690, 0.092, 120, 2, 0.4), (0.520, 0.655, 0.095, 75, 2, 0.8), (0.602, 0.680, 0.092, 80, 1, 0.8),
    (0.556, 0.732, 0.100, 110, 0, 0.7), (0.582, 0.830, 0.150, 150, 2, 0.2), (0.270, 0.838, 0.110, -115, 2, 0.9), (0.385, 0.900, 0.130, -80, 2, 0.4),
    (0.440, 0.828, 0.060, 60, 0, 0.8), (0.476, 0.858, 0.050, 85, 3, 0.8), (0.318, 0.985, 0.070, 10, 0, 0.6), (0.482, 0.985, 0.068, -30, 0, 0.6),
    (0.045, 0.885, 0.115, -60, 2, 0.4), (0.165, 0.965, 0.100, 130, 2, 0.5), (0.480, 0.930, 0.065, 95, 1, 0.8), (0.420, 0.770, 0.060, -50, 2, 0.7),
    (0.120, 0.800, 0.075, 20, 2, 0.8), (0.075, 0.750, 0.050, -70, 1, 0.9), (0.225, 0.930, 0.060, 60, 2, 0.6), (0.590, 0.945, 0.050, 70, 1, 0.8),
    (0.205, 0.860, 0.085, 105, 2, 0.6), (0.300, 0.900, 0.095, 60, 2, 0.6), (0.405, 0.735, 0.085, 70, 2, 0.8), (0.340, 0.945, 0.090, 140, 2, 0.5),
    (0.505, 0.770, 0.080, -40, 2, 0.6), (0.090, 0.690, 0.085, -100, 1, 0.8), (0.235, 0.770, 0.070, -60, 1, 0.9), (0.050, 0.790, 0.090, 80, 2, 0.7),
    (0.012, 0.960, 0.090, 40, 2, 0.5), (0.415, 0.985, 0.090, 100, 2, 0.6), (0.250, 0.985, 0.080, -30, 2, 0.6), (0.300, 0.760, 0.055, 100, 0, 0.9),
    (0.540, 0.700, 0.070, -70, 1, 0.9), (0.110, 0.880, 0.060, 30, 0, 0.8), (0.345, 0.805, 0.070, 85, 2, 0.8), (0.395, 0.660, 0.060, 30, 1, 0.9),
]
# Their stems: points across and down the picture, metres ahead.
STEMS = [
    [(0.10, 1.25, 1.7), (0.115, 0.95, 1.7), (0.10, 0.75, 1.65), (0.085, 0.62, 1.6)], [(0.03, 1.2, 1.6), (0.03, 0.8, 1.6), (0.02, 0.50, 1.7)],
    [(0.36, 1.25, 1.7), (0.385, 0.95, 1.6), (0.375, 0.72, 1.65), (0.345, 0.50, 1.8)], [(0.50, 1.25, 1.4), (0.465, 0.95, 1.4), (0.475, 0.74, 1.5), (0.56, 0.69, 1.5)],
    [(0.16, 1.2, 1.6), (0.20, 0.90, 1.6), (0.23, 0.73, 1.6)],
]
EYE, PITCH, TALL, WIDE = 1.65, math.radians(7.5), math.tan(math.radians(17.3)), 1.5 * math.tan(math.radians(17.3))


def seen(x, y, ahead):
    """Where a point of the picture lies, `ahead` metres along the lens's axis, over the ground the camera stands on."""
    a, b = (2 * x - 1) * WIDE * ahead, (1 - 2 * y) * TALL * ahead
    return np.array([a, ahead * math.cos(PITCH) - b * math.sin(PITCH), EYE + ahead * math.sin(PITCH) + b * math.cos(PITCH)])


def front(big):
    g = Plant(5)
    stems = []
    for s in STEMS:
        nodes = np.array([seen(*p) for p in s])
        path = np.stack([np.interp(np.linspace(0, len(s) - 1, 14), np.arange(len(s)), nodes[:, i]) for i in range(3)], 1)
        for _ in range(3):
            path[1:-1] = (path[:-2] + 2 * path[1:-1] + path[2:]) / 4
        g.tube(path, np.linspace(0.0026, 0.0014, 14), "twig", 5)
        stems.append(path)
    stems = np.concatenate(stems)
    for x, y, w, turn, cell, sky in FRONT:
        cell = 2 if cell == 1 else cell
        # A leaf is a hand across.
        wide = np.interp(w, [0.035, 0.09, 0.15], [0.09, 0.15, 0.19])
        ahead, size = wide / (w * 2 * WIDE), wide / np.ptp(big[0][:, 0])
        lens = unit([0, 0, EYE] - seen(x, y, ahead))
        right, up = np.array([1.0, 0, 0]), unit(np.cross([1.0, 0, 0], -lens))
        a = math.radians(turn)
        way = unit(right * math.sin(a) + up * math.cos(a) + lens * g.rng.uniform(-0.2, 0.5))
        sky = min(1.15, sky * (1 + 0.5 * abs(math.sin(a))))
        face = unit(lens * (1.2 - 0.9 * sky) + UP * sky + g.rng.normal(0, 0.18, 3))
        root = seen(x, y, ahead) - way * size * 0.35
        g.leaves(big, root[None], way[None], face[None], size, [cell])
        foot = stems[np.linalg.norm(stems - root, axis=1).argmin()]
        mid = (foot + root) / 2 + UP * 0.12 * np.linalg.norm(foot - root)
        g.tube([foot, (foot + 2 * mid) / 3, (root + 2 * mid) / 3, root], 0.0012, "stem", wood=False)
    return g


def spruce(height=20.0):
    """A thin old spruce: drooping branches in whorls, some lost, hung with short twigs."""
    g = Plant(9)
    u = g.rng.uniform
    lean = np.linspace(0, 1, 12)
    g.tube(np.c_[0.25 * lean ** 2, 0 * lean, height * lean - 0.2], 0.22 * (1 - lean) + 0.015, "bark", 8)
    for z in np.arange(3.0, height - 0.3, 0.31):
        long = 0.3 + 3.5 * ((height - z) / height) ** 0.8
        for k in range(5):
            if g.rng.random() < 0.2:
                continue
            yaw, own = k * math.tau / 5 + z * 1.9 + u(-0.3, 0.3), long * u(0.55, 1.1)
            path = stalk(g, np.array([0.25 * (z / height) ** 2, 0, z]), yaw, u(-0.1, 0.35), own, 0.9, 6)
            path[-1] += UP * 0.10 * own
            g.tube(path, np.linspace(0.022, 0.006, 6) * own / 2, "bark")
            n = int(own * 34)
            t = u(0.15, 1, n)
            at, axis = along(path, t)
            side = unit(np.cross(axis, UP)) * g.rng.choice([-1, 1], n)[:, None]
            way = unit(axis * 0.7 + side * u(0.3, 1.1, n)[:, None] - UP * u(0.1, 0.9, n)[:, None])
            size = u(0.12, 0.34, n)[:, None] * (1.15 - 0.5 * t[:, None])
            g.strips(np.stack([at, at + way * size * 0.5, at + way * size - UP * 0.15 * size], 1), unit(np.cross(way, UP + 0.6 * side))[:, None], np.repeat([[0.025, 0.04, 0]], n, 0), "needle", (UP + 0.8 * way)[:, None])
    return g


def packed(name, px, colour=True):
    image = bpy.data.images.new(name, px.shape[1], px.shape[0])
    image.colorspace_settings.name = "sRGB" if colour else "Non-Color"
    image.pixels.foreach_set(np.dstack([px, np.ones(px.shape[:2])])[::-1].astype(np.float32).ravel())
    image.pack()
    return image


def trunk(folder, bark, leaves):
    """The dead tree: a leaning, tapered pole of split grey wood with burrs, stubs, a hanging limb and a broken head."""
    g = Plant(21)
    u, sides, rings, height = g.rng.uniform, 120, 620, 8.2
    z = np.linspace(-0.4, height, rings)
    a = np.linspace(0, math.tau, sides + 1)
    lean = lambda h: np.stack([-1.5 * (np.maximum(h, 0) / height) ** 1.15 + 0.05 * np.sin(h * 1.3), 0.06 * np.sin(h * 0.9), h], -1)
    r = np.interp(z, [-0.4, 0, 0.5, 2, 6.2, 7.0, 7.25, 7.5, 8.0, height], [0.33, 0.28, 0.22, 0.185, 0.14, 0.135, 0.158, 0.10, 0.085, 0.06])
    # Long ridges that wander about the trunk, then lumps on them.
    grain = noise(g.rng, 256, 14)
    turn = (a[None, :] / math.tau + 0.035 * np.sin(z * 0.8)[:, None]) % 1
    ridge = grain[(np.clip((z + 0.4) / (height + 0.4), 0, 0.999) * 60).astype(int)[:, None], (turn * 255).astype(int)]
    ridge = (ridge + np.roll(ridge, 1, 0) + np.roll(ridge, -1, 0)) / 3
    ridge[:, -1] = ridge[:, 0]
    bump = 0.13 * ridge
    spots = [(u(0.4, 7.6), u(0, math.tau), u(0.15, 0.55), u(0.04, 0.11)) for _ in range(48)] + [(7.22, k * 1.05, u(0.3, 0.6), 0.09) for k in range(6)]
    for h, w, tall, wide in spots:
        d = np.abs((a - w + math.pi) % math.tau - math.pi)[None] * r[:, None]
        bump += tall * np.exp(-(d ** 2 + (z[:, None] - h) ** 2) / wide ** 2)
    # The bark's own relief, twice about the trunk, and the long splits of dry wood.
    relief = picture(os.path.join(bark, "Oak_Bark_thqpeg2s_4K_Displacement.jpg"), 1024)[..., 0]
    relief = (relief - relief.mean()) / relief.std()
    bump += 0.075 * np.clip(relief[1023 - (z[:, None] / 2.6 % 1 * 1023).astype(int), (2 * a[None] / math.tau % 1 * 1023).astype(int)], -2, 2)
    for _ in range(16):
        h, w, long, bend = u(0.3, 7.2), u(0, math.tau), u(0.4, 1.6), u(-0.25, 0.25)
        d = np.abs((a[None] - w - bend * (z - h)[:, None] - 0.05 * np.sin(9 * z)[:, None] + math.pi) % math.tau - math.pi) * r[:, None]
        bump -= 0.22 * np.exp(-(d / 0.011) ** 2) * np.clip(1.4 - 1.4 * np.abs(z - h) / long, 0, 1)[:, None]
    bump[:, -1] = bump[:, 0]
    ring = np.stack([np.cos(a), np.sin(a), 0 * a], 1)
    p = lean(z)[:, None] + ring[None] * (r[:, None] * (1 + bump))[..., None]
    p[-14:, :, 2] += (0.12 * noise(g.rng, 256, 12)[0, (a / math.tau * 255).astype(int)] * np.linspace(0, 1, 14)[:, None])
    p[:, -1] = p[:, 0]
    dz, da = np.gradient(p, axis=0), np.gradient(p, axis=1)
    da[:, 0] = da[:, -1] = p[:, 1] - p[:, -2]
    n = unit(np.cross(da, dz))
    uv = np.stack(np.broadcast_arrays(2 * a[None] / math.tau, z[:, None] / 2.6), 2)
    k, s = np.meshgrid(np.arange(rings - 1) * (sides + 1), np.arange(sides), indexing="ij")
    f = np.stack([k + s, k + s + 1, k + s + sides + 2, k + s, k + s + sides + 2, k + s + sides + 1], 2)
    g.add(p, n, uv, f, True)
    limbs = [(h, w, u(0.10, 0.30), u(0.2, 0.9), u(-0.3, 0.3), 0.03) for h, w in zip(u(1.5, 7.4, 13), u(0, math.tau, 13))]
    limbs += [(7.2, math.pi * 1.05, 0.95, 0.25, 2.3, 0.026), (4.3, math.pi * 1.1, 0.75, 1.0, -0.2, 0.024), (7.3, -0.4, 0.4, 0.7, -0.5, 0.028)]
    limbs += [(7.22 + u(-0.12, 0.12), k * 0.9, u(0.10, 0.32), u(-0.5, 0.9), u(-1, 1), 0.02) for k in range(12)]
    for h, w, long, pitch, bend, thick in limbs:
        path = stalk(g, lean(np.array(h)) + 0.1 * np.array([math.cos(w), math.sin(w), 0]), w, pitch, long + 0.1, bend, 7)
        path[1:] += g.rng.normal(0, 0.022, (6, 3)) * min(1, long)
        at = len(g.uv)
        g.tube(path, thick * np.linspace(1.3, 0.35, 7), "bark", 6)
        g.uv[at] = np.stack(np.broadcast_arrays(np.arange(6)[None] / 24, np.linspace(0, long / 1.4, 7)[:, None]), 2).reshape(-1, 2)
    # Rusty moss and dry fern sit on the lower trunk's lit side and on the broken head.
    count, tufts = 9000, 30
    middle = np.stack([np.r_[u(1.0, 1.45, 9), u(0.2, 6.5, 11), u(8.0, 8.25, 10)], np.r_[g.rng.normal(math.pi * 1.35, 0.5, 20), u(0, math.tau, 10)]], 1)
    which = g.rng.integers(0, tufts, count)
    h, w = middle[which, 0] + g.rng.normal(0, 0.045, count), middle[which, 1] + g.rng.normal(0, 0.24, count)
    way = np.stack([np.cos(w), np.sin(w), 0 * w], 1)
    root = lean(h) + way * np.interp(h, z, r)[:, None] * 0.97
    tip = root + (way * u(0.4, 1, count)[:, None] - UP * u(0, 0.8, count)[:, None] + g.rng.normal(0, 0.5, (count, 3))) * u(0.015, 0.055, count)[:, None]
    across = unit(np.cross(way, g.rng.normal(0, 1, (count, 3))))
    g.strips(np.stack([root, (root + tip) / 2 + 0.01 * UP, tip], 1), across[:, None], np.repeat([[0.005, 0.007, 0]], count, 0), np.where(which < 20, g.rng.choice(["russet", "twig"], count, p=[0.7, 0.3]), "russet"), way[:, None] + 0.3 * UP)
    grey = picture(os.path.join(bark, "Oak_Bark_thqpeg2s_4K_BaseColor.jpg"), 2048).mean(2, keepdims=True) * picture(os.path.join(bark, "Oak_Bark_thqpeg2s_4K_AO.jpg"), 2048)[..., :1]
    grey = np.clip(0.50 + 0.20 * (grey - grey.mean()) / grey.std(), 0.06, 0.9)
    wood = bpy.data.materials.new("dead_wood")
    wood.use_nodes = True
    wood.use_backface_culling = True
    nodes, links = wood.node_tree.nodes, wood.node_tree.links
    shader = nodes["Principled BSDF"]
    shader.inputs["Roughness"].default_value = 0.85
    base, normal, bend = nodes.new("ShaderNodeTexImage"), nodes.new("ShaderNodeTexImage"), nodes.new("ShaderNodeNormalMap")
    base.image = packed("dead_wood", grey * [0.95, 0.89, 0.82])
    normal.image = packed("dead_wood_normal", picture(os.path.join(bark, "Oak_Bark_thqpeg2s_4K_Normal.jpg"), 2048), False)
    links.new(base.outputs["Color"], shader.inputs["Base Color"])
    links.new(normal.outputs["Color"], bend.inputs["Color"])
    links.new(bend.outputs["Normal"], shader.inputs["Normal"])
    # The wood's own repeats run past the picture's edge, which `save` holds the atlas's to.
    p, n, uv, f, w = (np.concatenate(x) for x in (g.p, g.n, g.uv, g.f, g.wood))
    export(folder, "dead_trunk", p, n, uv, f, [leaves, wood], w.astype(np.int32))


def maple_atlas(folder, maple):
    """Twelve single leaves, stalks down, under the names grow_tree.py looks for."""
    folder = os.path.join(folder, "maple_atlas")
    os.makedirs(folder, exist_ok=True)
    rng, side = np.random.default_rng(8), 512
    colour, there = np.full((2048, 2048, 3), 0.35, np.float32), np.zeros((2048, 2048), bool)
    for k in range(12):
        y, x = k // 4 * (side + 40) + 60, k % 4 * side
        c, on = maple.paint(side, MAPLES[1], rng)
        c, on = (c[:, ::-1], on[:, ::-1]) if k % 2 else (c, on)
        colour[y:y + side, x:x + side], there[y:y + side, x:x + side] = c * rng.uniform(0.85, 1.15), on
    flat = np.full_like(colour, 1) * [0.5, 0.5, 1]
    for name, px in (("color", colour), ("opacity", np.repeat(there[..., None], 3, 2)), ("normal", flat), ("roughness", np.full_like(colour, 0.6))):
        image = packed("maple_leaves_" + name, px, False)
        image.filepath_raw, image.file_format = os.path.join(folder, f"maple_leaves_{'basecolor' if name == 'color' else name}.png"), "PNG"
        image.save()
    print("maple_atlas: 12 leaves, %.0f%% covered" % (100 * there.mean()))


PLANTS = {
    "turf_long": lambda _: mane(1, 1.8, 3.3, 900, 8, [("green", 0.46), ("deep", 0.10), ("lime", 0.18), ("straw", 0.18), ("rust", 0.08)], reach=0.7),
    "turf_mid": lambda _: mane(2, 1.6, 2.2, 760, 8, [("green", 0.46), ("deep", 0.08), ("lime", 0.26), ("straw", 0.14), ("rust", 0.06)], reach=0.6),
    "turf_short": lambda _: mane(3, 1.3, 1.2, 640, 9, [("green", 0.52), ("deep", 0.14), ("lime", 0.28), ("straw", 0.06)], reach=0.6),
    "turf_rust": lambda _: mane(4, 1.4, 2.4, 1500, 7, [("rust", 0.34), ("straw", 0.30), ("green", 0.24), ("lime", 0.12)], thick=0.008, reach=0.6, plumes=0.6),
    # Single tussocks that hang straight down, each of its own colour.
    "turf_beard_green": lambda _: mane(21, 1.0, 1.9, 1500, 6, [("green", 0.56), ("deep", 0.10), ("lime", 0.24), ("straw", 0.10)], thick=0.0075, reach=0.6, plumes=0.6),
    "turf_beard_lime": lambda _: mane(22, 0.9, 1.5, 1400, 6, [("lime", 0.52), ("green", 0.24), ("gold", 0.12), ("straw", 0.12)], thick=0.0075, reach=0.6, plumes=0.65),
    "turf_beard_gold": lambda _: mane(23, 0.95, 1.7, 1500, 5, [("gold", 0.36), ("straw", 0.32), ("lime", 0.18), ("rust", 0.14)], thick=0.0075, reach=0.55, plumes=0.75),
    "turf_dead": lambda _: mane(6, 1.0, 2.0, 620, 6, [("dead", 0.62), ("straw", 0.38)], reach=0.7, plumes=0.5),
    "moss": lambda _: mane(7, 0.8, 0.42, 620, 8, [("gold", 0.34), ("lime", 0.20), ("rust", 0.10), ("green", 0.36)], thick=0.007, reach=0.35, lip=0.12, plumes=0.0),
    "herb_tall": lambda _: herb(11, 15, 1.25, [0, 1, 7, 5, 1]),
    "herb_low": lambda _: herb(12, 13, 0.55, [1, 5, 7, 0, 5]),
    "herb_pink": lambda _: herb(13, 6, 0.85, [1, 5, 7], pink=True),
    "spill": lambda _: spill(14, 24, 2.3),
    "spill_light": lambda _: spill(24, 26, 1.7, [1, 2, 5, 5, 7]),
    "yellow_bush": lambda _: bush(15, 26, 1.25, 0.066, [2, 3, 2, 6, 5, 1, 0]),
    "green_bush": lambda _: bush(16, 24, 1.5, 0.085, [1, 5, 7, 5, 2]),
    "maple_shoot": lambda maple: shoot(17, 2.05, 0.145, [2, 2, 1, 2, 2, 0], 13, maple_leaf(maple.edge(0.03), (1.0,))),
    "maple_sapling": lambda maple: shoot(18, 1.5, 0.07, [0, 0, 1, 3], 9, maple_leaf(maple.edge(0.05), (1.0,))),
    "maple_front": lambda maple: front(maple_leaf(maple.edge(0.012), (0.5, 1.0))),
    "old_spruce": lambda _: spruce(),
}


def main():
    assets, *names = sys.argv[sys.argv.index("--") + 1:]
    folder = os.path.join(assets, "converted", "places")
    os.makedirs(folder, exist_ok=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    maple = Maple(os.path.join(assets, "dl3d", "sources", "ambientcg", "LeafSet027", "files"))
    image, materials = atlas(maple), []
    for name in ("falls_leaf", "falls_wood"):
        material = bpy.data.materials.new(name)
        material.use_nodes = True
        material.use_backface_culling = name == "falls_wood"
        nodes, links = material.node_tree.nodes, material.node_tree.links
        shader = nodes["Principled BSDF"]
        shader.inputs["Roughness"].default_value = 0.75
        texture = nodes.new("ShaderNodeTexImage")
        texture.image = image
        links.new(texture.outputs["Color"], shader.inputs["Base Color"])
        if name == "falls_leaf":
            # Two sides and an alpha test, with nothing to cut, are what the engine lights as leaves.
            cut = nodes.new("ShaderNodeMath")
            cut.operation = "GREATER_THAN"
            cut.inputs[1].default_value = 0.5
            links.new(texture.outputs["Alpha"], cut.inputs[0])
            links.new(cut.outputs[0], shader.inputs["Alpha"])
        materials.append(material)
    for name in names or [*PLANTS, "dead_trunk", "maple_atlas"]:
        if name == "dead_trunk":
            trunk(folder, os.path.join(assets, "fab", "oak_bark_thqpeg2s_4k"), materials[0])
        elif name == "maple_atlas":
            maple_atlas(folder, maple)
        else:
            PLANTS[name](maple).save(folder, name, materials)


main()
