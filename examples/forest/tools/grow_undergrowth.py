"""Grows the broad-leaved low plants of the reference scene from nothing but this script: no scan is read.

    blender --background --factory-startup --python grow_undergrowth.py -- <out folder> [plant...]

Writes <plant>.glb and its textures. Leaves are modelled, folded and curved along a midrib, and share a painted
atlas: a row for each leaf, sunlit on the left and, for leaves deep in the plant, shaded on the right. The materials
are masked with nothing to cut, so that the bake lights them as foliage and drops the alpha test.
"""

import math
import os
import random
import sys

import bpy
import numpy as np
from mathutils import Matrix, Vector

SIZE, ROWS = 1024, 7
# Outlines as (along the midrib, half width), both over the leaf's length.
HEART = [(-0.07, 0.07), (-0.13, 0.19), (-0.08, 0.31), (0.05, 0.40), (0.20, 0.43), (0.36, 0.40), (0.54, 0.31), (0.72, 0.19), (0.88, 0.08), (1.0, 0.0)]
OVAL = [(0.0, 0.015), (0.20, 0.17), (0.48, 0.22), (0.78, 0.13), (1.0, 0.0)]
STRAP = [(0.0, 0.020), (0.25, 0.026), (0.5, 0.026), (0.75, 0.018), (1.0, 0.0)]
LOBED = [(0.0, 0.02), (0.18, 0.05), (0.32, 0.31), (0.38, 0.10), (0.64, 0.34), (0.66, 0.10), (1.0, 0.0)]
FLOWER = [(0.0, 0.05), (0.3, 0.36), (0.7, 0.36), (1.0, 0.0)]
SHAPES = [HEART, OVAL, STRAP, LOBED, FLOWER, OVAL, LOBED]
# sRGB of the sunlit leaf, of its veins, and the veins' rise from the midrib.
PAINT = [((60, 77, 48), (86, 100, 68), 0.8), ((42, 58, 22), (74, 86, 42), 0.9), ((68, 96, 24), (98, 124, 46), 0.0), ((50, 66, 28), (78, 94, 48), 1.1), ((164, 168, 122), (146, 150, 100), 0.6), ((82, 98, 56), (108, 120, 76), 0.9), ((98, 146, 24), (126, 168, 48), 1.1)]
SHADE = 0.26


def noise(rng, h, w, cells):
    """Smooth noise from -1 to 1, by enlarging a small random grid."""
    g = rng.uniform(-1, 1, (cells + 1, cells + 1))
    y, x = np.linspace(0, cells - 1e-6, h), np.linspace(0, cells - 1e-6, w)
    i, j = y.astype(int), x.astype(int)
    fy, fx = (y - i)[:, None], (x - j)[None, :]
    fy, fx = fy * fy * (3 - 2 * fy), fx * fx * (3 - 2 * fx)
    top = g[i][:, j] * (1 - fx) + g[i][:, j + 1] * fx
    return top * (1 - fy) + (g[i + 1][:, j] * (1 - fx) + g[i + 1][:, j + 1] * fx) * fy


def cell(row, shaded, along, across):
    """Texture coordinates of a point on a leaf, image rows downwards."""
    return (0.03 + 0.44 * (along + 0.15) / 1.15 + 0.5 * shaded, (row + 0.5 + across * 0.92) / ROWS)


def atlas(folder):
    rng = np.random.default_rng(7)
    colour, height = np.zeros((SIZE, SIZE, 3)), np.zeros((SIZE, SIZE))
    v, u = np.mgrid[0:SIZE, 0:SIZE] / SIZE + 0.5 / SIZE
    row, right = (v * ROWS).astype(int), (u >= 0.5).astype(int)
    along = (u - 0.5 * right - 0.03) / 0.44 * 1.15 - 0.15
    across = (v * ROWS - row - 0.5) / 0.92
    grain = noise(rng, SIZE, SIZE, 170) + 0.7 * noise(rng, SIZE, SIZE, 60)
    blotch = noise(rng, SIZE, SIZE, 16)
    for r, (leaf, vein, rise) in enumerate(PAINT):
        side = np.abs(across)
        rib = np.exp(-((side / 0.012) ** 2))
        if rise > 0:
            # Side veins leave the midrib at a slant and curve towards the tip.
            phase = (along - rise * side + 0.5 * side * side) * 7.5
            veins = np.exp(-(((phase - np.round(phase)) / 0.055) ** 2)) * np.clip(1.1 - 1.6 * side, 0, 1)
        else:
            veins = 0.5 + 0.5 * np.cos(across * 2 * math.pi * 90)
        lines = np.clip(rib + 0.55 * veins, 0, 1)[..., None]
        c = np.array(leaf) * (1 - lines) + np.array(vein) * lines
        c = c * (1 + 0.10 * grain + 0.16 * blotch)[..., None] + np.array([16, 4, -8]) * np.clip(blotch - 0.35, 0, 1)[..., None]
        # Little light reaches the foot of a leaf inside a clump, and least of all the foot of a blade.
        foot, reach = (0.12, 0.8) if r == 2 else (0.45, 0.6)
        c = c * (foot + (1 - foot) * np.clip(along / reach, 0, 1))[..., None]
        here = row == r
        colour[here] = (c * np.where(right, SHADE, 1)[..., None])[here]
        height[here] = (2.2 * rib + 1.3 * veins + 0.5 * grain)[here]
    dy, dx = np.gradient(height)
    n = np.dstack([-dx, dy, np.full_like(dx, 0.9)])
    n = n / np.linalg.norm(n, axis=2, keepdims=True) * 0.5 + 0.5
    paths = []
    for name, data in (("color", np.clip(colour, 0, 255) / 255), ("normal", n)):
        image = bpy.data.images.new(name, SIZE, SIZE)
        image.colorspace_settings.name = "sRGB" if name == "color" else "Non-Color"
        image.pixels.foreach_set(np.dstack([data, np.ones((SIZE, SIZE))])[::-1].astype(np.float32).ravel())
        image.filepath_raw, image.file_format = os.path.join(folder, f"undergrowth_{name}.png"), "PNG"
        image.save()
        paths.append(image)
    return paths


class Plant:
    def __init__(self, seed):
        self.rng = random.Random(seed)
        self.points, self.faces, self.uvs = [], [], []

    def grid(self, rows, uv_rows):
        base, n = len(self.points), len(rows[0])
        for r in rows:
            self.points += r
        for i in range(len(rows) - 1):
            for j in range(n - 1):
                q = [(i, j), (i, j + 1), (i + 1, j + 1), (i + 1, j)]
                # The tip's row is one point.
                if (rows[i + 1][j] - rows[i + 1][j + 1]).length < 1e-6:
                    q = q[:3]
                self.faces.append([base + a * n + b for a, b in q])
                self.uvs.append([uv_rows[a][b] for a, b in q])

    def leaf(self, kind, root, yaw, pitch, length, bend=0.6, fold=0.25, wave=0.0, roll=0.0, shaded=0, wide=1.0, half=False):
        """A leaf from `root`: `pitch` radians above level at its base, turning down by `bend` towards its tip."""
        shape = SHAPES[kind]
        frame = Matrix.Rotation(yaw, 3, "Z") @ Matrix.Rotation(roll, 3, "X")
        columns = (-1, -0.5, 0, 0.5, 1) if half else (-1, 0, 1)
        phase = self.rng.uniform(0, 6.28)

        def rib(t):
            t = max(t, 0)
            a = pitch - bend * t
            if abs(bend) < 1e-3:
                return Vector((t * math.cos(pitch), 0, t * math.sin(pitch))), a
            return Vector(((math.sin(pitch) - math.sin(a)) / bend, 0, (math.cos(a) - math.cos(pitch)) / bend)), a

        rows, uvs = [], []
        for i, (at, w) in enumerate(shape):
            row, uv = [], []
            for c in columns:
                # The midrib starts at the stalk; the lobes beside it reach back.
                t = at if at >= 0 else at * abs(c)
                p, a = rib(t)
                p = p + Vector((min(t, 0) * math.cos(a), 0, min(t, 0) * math.sin(a)))
                up = Vector((-math.sin(a), 0, math.cos(a)))
                side = c * w * wide
                lift = abs(side) * math.sin(fold) * (1.35 - 0.7 * abs(c)) + wave * w * abs(c) * math.sin(phase + i * 2.1 + c)
                p = p + Vector((0, side * math.cos(fold), 0)) + up * lift
                row.append(root + frame @ (p * length))
                uv.append(cell(kind, shaded, t, c * w))
            rows.append(row)
            uvs.append(uv)
        self.grid(rows, uvs)

    def stem(self, path, thick, thin, kind=2, shaded=1):
        """A three-sided stalk along `path`."""
        rows, uvs = [], []
        for i, p in enumerate(path):
            t = i / (len(path) - 1)
            along = (path[min(i + 1, len(path) - 1)] - path[max(i - 1, 0)]).normalized()
            a = along.cross(Vector((0.31, 0.95, 0.1))).normalized()
            b = along.cross(a)
            r = thick + (thin - thick) * t
            rows.append([p + (a * math.cos(k * 2.0944) + b * math.sin(k * 2.0944)) * r for k in (0, 1, 2, 0)])
            uvs.append([cell(kind, shaded, 0.1 + 0.8 * t, 0.01 * (k - 1.5)) for k in range(4)])
        self.grid(rows, uvs)

    def arch(self, root, yaw, pitch, length, bend, steps):
        """Points along a stalk that starts `pitch` above level and turns down by `bend`."""
        path, p, step = [root], root, length / steps
        for i in range(steps):
            a = pitch - bend * (i + 0.5) / steps
            p = p + Vector((math.cos(yaw) * math.cos(a), math.sin(yaw) * math.cos(a), math.sin(a))) * step
            path.append(p)
        return path


def burdock(seed, leaves=8):
    """Large pale heart-shaped leaves held level on thin stalks, dark beneath: 0.5 m tall."""
    g = Plant(seed)
    u = g.rng.uniform
    for i in range(leaves):
        inner = i / leaves
        yaw = i * 2.4 + u(-0.3, 0.3)
        path = g.arch(Vector((u(-0.03, 0.03), u(-0.03, 0.03), -0.03)), yaw, u(1.05, 1.3) + 0.15 * inner, u(0.26, 0.38) + 0.2 * inner, u(0.5, 0.9), 3)
        g.stem(path, 0.006, 0.004)
        g.leaf(0, path[-1], yaw + u(-0.5, 0.5), u(-0.2, 0.6), u(0.15, 0.27), bend=u(0.4, 1.2), fold=u(0.1, 0.35), wave=0.12, roll=u(-0.3, 0.3), half=True)
    for i in range(4):
        g.leaf(0, Vector((0, 0, 0.02)), i * 1.57 + u(0, 1), u(0.3, 0.7), u(0.16, 0.24), bend=0.9, shaded=1)
    return g


def bush(seed, stems=18, height=0.95, leaf=0.16, gap=0.058, kind=1, flowers=0):
    """A dense mound of arching leafy stems; the leaves inside are dark."""
    g = Plant(seed)
    u = g.rng.uniform
    for s in range(stems):
        out = (s + 0.5) / stems
        yaw = s * 2.39996 + u(-0.3, 0.3)
        path = g.arch(Vector((0.12 * height * math.cos(yaw) * out, 0.12 * height * math.sin(yaw) * out, -0.03)), yaw, 1.5 - 0.6 * out, height * u(0.85, 1.12), 0.35 + 0.95 * out, 5)
        g.stem(path, 0.007 * height, 0.003 * height)
        count = int(height / gap)
        for k in range(count):
            t = 0.16 + 0.84 * (k + u(0, 1)) / count
            f = t * 5
            i = min(int(f), 4)
            p = path[i].lerp(path[i + 1], f - i)
            turn = yaw + (1.25 if k % 2 else -1.25) + u(-0.6, 0.6)
            low = t < 0.62 or (out < 0.45 and t < 0.8)
            g.leaf(kind, p, turn, u(0.0, 0.75), leaf * u(0.7, 1.2), bend=u(0.5, 1.3), fold=u(0.15, 0.45), roll=u(-0.5, 0.5), shaded=int(low))
        g.leaf(kind, path[-1], yaw, 0.2, leaf, bend=0.8)
        for k in range(flowers):
            a, r = u(0, 6.28), u(0, 0.09) * height
            g.leaf(4, path[-1] + Vector((r * math.cos(a), r * math.sin(a), u(0.02, 0.05) * height)), a, u(-0.2, 0.4), 0.05 * height, bend=0.2, fold=0.1)
    return g


def strapleaf(seed, leaves=38):
    """A tuft of long, arching, folded leaves as wide as a thumb."""
    g = Plant(seed)
    u = g.rng.uniform
    for i in range(leaves):
        out = (i + 0.5) / leaves
        yaw = i * 2.39996 + u(-0.4, 0.4)
        root = Vector((0.07 * out * math.cos(yaw), 0.07 * out * math.sin(yaw), -0.02))
        g.leaf(2, root, yaw, 1.45 - 0.7 * out + u(-0.12, 0.12), u(0.42, 0.68), bend=u(1.0, 2.3), fold=0.5, roll=u(-0.2, 0.2), shaded=int(i % 2), wide=u(0.85, 1.25))
    return g


def herb(seed, kind=3, stems=11, height=0.46, leaf=0.13):
    """A low dome of lobed leaves."""
    g = Plant(seed)
    u = g.rng.uniform
    for s in range(stems):
        out = (s + 0.5) / stems
        yaw = s * 2.39996
        path = g.arch(Vector((0, 0, -0.02)), yaw, 1.5 - 0.8 * out, height * u(0.87, 1.13), 0.5 * out, 3)
        g.stem(path, 0.005, 0.003)
        for k in range(8):
            t = 0.15 + 0.85 * (k + 0.5) / 8
            f = t * 3
            i = min(int(f), 2)
            g.leaf(kind, path[i].lerp(path[i + 1], f - i), yaw + k * 2.4, u(0.1, 0.8), leaf * u(0.77, 1.23) * (1.15 - 0.4 * t), bend=u(0.4, 1.1), fold=0.2, roll=u(-0.3, 0.3), shaded=int(t < 0.6))
    return g


PLANTS = {
    "burdock": lambda: burdock(3),
    "thicket": lambda: bush(5),
    "strapleaf": lambda: strapleaf(11),
    "mugwort": lambda: herb(17),
    "cushion": lambda: herb(29, kind=6, stems=9, height=0.32, leaf=0.12),
    "elder": lambda: bush(23, stems=46, height=2.4, leaf=0.17, gap=0.075, kind=5, flowers=10),
}


def main():
    folder, *names = sys.argv[sys.argv.index("--") + 1:]
    os.makedirs(folder, exist_ok=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    colour, normal = atlas(folder)
    m = bpy.data.materials.new("undergrowth")
    m.use_nodes = True
    m.use_backface_culling = False
    nodes, links = m.node_tree.nodes, m.node_tree.links
    shader = nodes["Principled BSDF"]
    shader.inputs["Roughness"].default_value = 0.85
    a, b, bump = nodes.new("ShaderNodeTexImage"), nodes.new("ShaderNodeTexImage"), nodes.new("ShaderNodeNormalMap")
    a.image, b.image = colour, normal
    links.new(a.outputs["Color"], shader.inputs["Base Color"])
    links.new(b.outputs["Color"], bump.inputs["Color"])
    links.new(bump.outputs["Normal"], shader.inputs["Normal"])
    # The exporter writes a mask for an alpha rounded to 0 or 1.
    rounded = nodes.new("ShaderNodeMath")
    rounded.operation = "ROUND"
    links.new(a.outputs["Alpha"], rounded.inputs[0])
    links.new(rounded.outputs[0], shader.inputs["Alpha"])
    for name in names or PLANTS:
        g = PLANTS[name]()
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(g.points, [], g.faces)
        layer = mesh.uv_layers.new()
        for loop, (x, y) in zip(layer.data, (c for f in g.uvs for c in f), strict=True):
            loop.uv = (x, 1 - y)
        mesh.shade_smooth()
        mesh.materials.append(m)
        thing = bpy.data.objects.new(name, mesh)
        bpy.context.collection.objects.link(thing)
        bpy.ops.object.select_all(action="DESELECT")
        thing.select_set(True)
        path = os.path.join(folder, name + ".glb")
        bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_yup=True)
        top = max(p.z for p in g.points)
        print(f"{name}: {sum(len(f) - 2 for f in g.faces)} triangles, {top:.2f} m tall, {os.path.getsize(path) >> 10} KB")
        assert top > 0.25 and min(p.z for p in g.points) > -0.4


main()
