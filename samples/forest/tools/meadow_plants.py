# Models the meadow's plants that a strip of grass cannot be, from numbers alone (no scan is read), and writes each as
# <output folder>/meadow_<name>.glb:
#   foxtail    a stand of tan spikes on long stalks
#   bloom      a cream globe of ruffled petals on a leafy stem
#   lily       orange cups of pointed petals
#   buttercup  a spray of small yellow flowers
#   panicle    grass in seed: loose heads over a few long leaves
# blender --background --factory-startup --python-exit-code 1 --python meadow_plants.py -- "<assets>/converted"
import math
import os
import sys

import bpy
import numpy as np

rng = np.random.default_rng(11)
UP = np.array([0.0, 0.0, 1.0])

# Each swatch runs along its part, sRGB from the base to the tip.
SWATCHES = {
    "stem": ("#3c5a1c", "#86a03c"),
    "leaf": ("#2c4f16", "#7ea436"),
    "tan": ("#7d7238", "#c6b878"),
    "rust": ("#7c6a34", "#bba45e"),
    "cream": ("#cfa94a", "#eecb74"),
    "ivory": ("#d8b75a", "#f3d684"),
    "orange": ("#d07c20", "#f2a63e"),
    "yellow": ("#d8a81c", "#fbe06a"),
    "straw": ("#66782e", "#a8a262"),
    "dark": ("#24380f", "#3f5c1e"),
}
SIDE = 128  # the engine takes square textures with a power of two a side
CELL = 8
NAMES = list(SWATCHES)
HEADS = ("tan", "rust", "cream", "ivory", "orange", "yellow")


def palette():
    """An image with a column a swatch, its base at v = 0."""
    px = np.ones((SIDE, SIDE, 4), np.float32)
    for k, name in enumerate(NAMES):
        a, b = ([int(c[i : i + 2], 16) / 255 for i in (1, 3, 5)] for c in SWATCHES[name])
        t = np.linspace(0, 1, SIDE)[:, None]
        px[:, k * CELL : (k + 1) * CELL, :3] = (np.array(a) * (1 - t) + np.array(b) * t)[:, None]
    image = bpy.data.images.new("meadow_palette", SIDE, SIDE, alpha=True)
    image.pixels.foreach_set(px.ravel())
    image.pack()
    return image


def unit(v):
    return v / max(np.linalg.norm(v), 1e-9)


def frame(axis):
    """Two directions square to `axis`."""
    a = unit(np.cross(axis, UP if abs(axis[2]) < 0.9 else np.array([1.0, 0, 0])))
    return a, np.cross(axis, a)


class Plant:
    def __init__(self):
        self.p, self.n, self.uv, self.f, self.head = [], [], [], [], []

    def add(self, p, n, swatch, v, faces, wound=False):
        """Each face's front is the side its normals are on, unless they are `wound` already."""
        p, n = np.asarray(p, float), np.asarray(n, float)
        if not wound:
            faces = [f if np.dot(np.cross(p[f[1]] - p[f[0]], p[f[-1]] - p[f[0]]), n[list(f)].sum(0)) >= 0 else f[::-1] for f in faces]
        at = sum(len(x) for x in self.p)
        self.p.append(p)
        self.n.append(n)
        u = (NAMES.index(swatch) + 0.5) * CELL / SIDE
        self.uv.append(np.stack([np.full(len(p), u), np.clip(v, 0.02, 0.98)], 1))
        self.f += [tuple(at + i for i in f) for f in faces]
        self.head += [swatch in HEADS] * len(faces)

    def tube(self, path, radius, swatch, sides=3, v=(0, 1)):
        rings, normals = [], []
        for k, q in enumerate(path):
            axis = unit(path[min(k + 1, len(path) - 1)] - path[max(k - 1, 0)])
            a, b = frame(axis)
            for s in range(sides):
                n = a * math.cos(math.tau * s / sides) + b * math.sin(math.tau * s / sides)
                rings.append(q + n * radius[k])
                normals.append(n)
        m = len(path)
        faces = [(k * sides + s, k * sides + (s + 1) % sides, (k + 1) * sides + (s + 1) % sides, (k + 1) * sides + s) for k in range(m - 1) for s in range(sides)]
        self.add(rings, normals, swatch, np.repeat(np.linspace(*v, m), sides), faces)

    def ribbon(self, path, across, width, swatch, normal=None, v=(0, 1)):
        """A strip along `path`, `width` across at each point, pointed where that is 0."""
        p, n = [], []
        for k, q in enumerate(path):
            axis = unit(path[min(k + 1, len(path) - 1)] - path[max(k - 1, 0)])
            face = unit(np.cross(across, axis))
            for side in (-0.5, 0.5):
                p.append(q + across * side * width[k])
                n.append(normal(q) if normal else unit(face + across * side * 0.8 + UP * 0.6))
        faces = [(2 * k, 2 * k + 1, 2 * k + 3, 2 * k + 2) for k in range(len(path) - 1)]
        v = np.repeat(np.linspace(*v, len(path)), 2)
        self.add(p, n, swatch, v, faces, swatch in HEADS)
        if swatch in HEADS:
            # A petal's inner side, open to the sky.
            self.add(p, [unit(UP - 0.7 * q) for q in n], swatch, v, [f[::-1] for f in faces], True)

    def blade(self, root, turn, height, reach, width, swatch="leaf", segments=5):
        out = np.array([math.cos(turn), math.sin(turn), 0])
        t = np.linspace(0, 1, segments + 1)
        path = [root + out * reach * x * x + UP * height * (x - 0.45 * x * x * min(1, reach / height)) for x in t]
        self.ribbon(path, np.array([-out[1], out[0], 0]), width * np.sin(np.pi * np.clip(0.22 + 0.78 * t, 0, 1)) ** 0.8, swatch)

    def save(self, folder, name, materials):
        p, n, uv = (np.concatenate(x) for x in (self.p, self.n, self.uv))
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(p.tolist(), [], self.f)
        layer = mesh.uv_layers.new(name="UVMap")
        loops = np.empty(len(mesh.loops), np.int32)
        mesh.loops.foreach_get("vertex_index", loops)
        layer.data.foreach_set("uv", uv[loops].astype(np.float32).ravel())
        for material in materials:
            mesh.materials.append(material)
        mesh.polygons.foreach_set("material_index", np.array(self.head, np.int32))
        mesh.polygons.foreach_set("use_smooth", np.ones(len(mesh.polygons), bool))
        mesh.normals_split_custom_set_from_vertices((n / np.linalg.norm(n, axis=1, keepdims=True)).tolist())
        thing = bpy.data.objects.new(name, mesh)
        bpy.context.collection.objects.link(thing)
        bpy.ops.object.select_all(action="DESELECT")
        thing.select_set(True)
        path = os.path.join(folder, f"meadow_{name}.glb")
        bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_yup=True)
        triangles = sum(len(f) - 2 for f in self.f)
        assert triangles < 6000 and p[:, 2].min() > -0.05 and np.isfinite(p).all(), name
        print(f"{path}: {triangles} triangles, {p[:, 2].max():.2f} m tall")


def stalk(root, turn, height, lean, points=5):
    """A stem's path, leaning towards `turn` and bending over a little more at the top."""
    out = np.array([math.cos(turn), math.sin(turn), 0])
    return [root + UP * height * t + out * lean * height * t * t for t in np.linspace(0, 1, points)]


def around(k, n, spread=0.5):
    return math.tau * (k + spread * rng.uniform(-1, 1)) / n


def foxtail():
    plant = Plant()
    for k in range(6):
        turn, r = around(k, 6), rng.uniform(0.03, 0.17)
        root = np.array([math.cos(turn) * r, math.sin(turn) * r, 0])
        height, lean = rng.uniform(0.75, 1.15), rng.choice([0.01, 0.05, 0.16], p=[0.5, 0.35, 0.15])
        path = stalk(root, turn, height, lean)
        plant.tube(path, [0.006, 0.005, 0.005, 0.004, 0.004], "stem")
        axis = unit(path[-1] - path[-2])
        length, fat = rng.uniform(0.26, 0.42), rng.uniform(0.019, 0.026)
        droop = np.array([math.cos(turn), math.sin(turn), 0]) * rng.uniform(0, 0.04)
        spine = [path[-1] + axis * length * t + droop * t * t for t in np.linspace(0, 1, 8)]
        shape = [0.45, 0.9, 1, 1, 0.97, 0.9, 0.72, 0.2]
        colour = "rust" if rng.random() < 0.3 else "tan"
        plant.tube(spine, [fat * s * rng.uniform(0.86, 1.12) for s in shape], colour, 7, (0.05, 0.75))
        # Bristles break the outline and catch the light.
        a, b = frame(axis)
        for _ in range(230):
            t, w = rng.uniform(0.02, 0.98), rng.uniform(0, math.tau)
            out = a * math.cos(w) + b * math.sin(w)
            girth = fat * np.interp(t, np.linspace(0, 1, 8), shape)
            base = path[-1] + axis * length * t + droop * t * t + out * girth * 0.8
            tip = base + (out * 0.7 + axis * rng.uniform(0.6, 1.1)) * rng.uniform(0.012, 0.022)
            side = np.cross(out, axis) * 0.0026
            v = rng.uniform(0.35, 1)
            plant.add([base - side, base + side, tip], [out, out, unit(out + axis)], colour, [v * 0.7, v * 0.7, v], [(0, 1, 2)])
    for k in range(9):
        plant.blade(np.array([rng.uniform(-0.2, 0.2), rng.uniform(-0.2, 0.2), 0]), around(k, 9), rng.uniform(0.4, 0.75), rng.uniform(0.2, 0.5), rng.uniform(0.014, 0.022))
    return plant


def petal(plant, centre, axis, turn, size, start, end, swatch, broad=0.62, ruffle=0.12, segments=4):
    """A petal `size` long from `centre`, `start` radians away from `axis` at its base and `end` at its tip."""
    a, b = frame(axis)
    out = a * math.cos(turn) + b * math.sin(turn)
    across = -a * math.sin(turn) + b * math.cos(turn)
    path, q = [centre], centre
    for k in range(segments):
        angle = start + (end - start) * k / (segments - 1)
        q = q + (axis * math.cos(angle) + out * math.sin(angle)) * size / segments
        path.append(q + out * rng.uniform(-ruffle, ruffle) * size * 0.4)
    t = np.linspace(0, 1, segments + 1)
    width = size * broad * np.sin(np.pi * np.clip(0.12 + 0.80 * t, 0, 1)) * rng.uniform(0.9, 1.1)
    # Turned outwards, so that a head shades as one round thing.
    plant.ribbon(path, across, width, swatch, lambda p: unit(unit(p - centre + axis * size * 0.05) + 0.35 * out + 0.25 * UP), (0.1, 1))


def bloom():
    plant = Plant()
    height, turn = 0.50, 0.7
    path = stalk(np.zeros(3), turn, height, 0.16, 6)
    plant.tube(path, [0.0045, 0.004, 0.004, 0.0035, 0.0035, 0.005], "stem")
    axis, top = unit(path[-1] - path[-2]), path[-1]
    for count, size, start, end, swatch in ((6, 0.105, 1.42, -0.40, "cream"), (6, 0.108, 1.18, -0.55, "ivory"), (5, 0.100, 0.95, -0.50, "ivory"), (4, 0.088, 0.55, -0.30, "cream")):
        shift = rng.uniform(0, math.tau)
        for k in range(count):
            petal(plant, top, axis, shift + around(k, count, 0.25), size * rng.uniform(0.86, 1.14), start, end + rng.uniform(-0.2, 0.3), swatch, 0.62, 0.12)
    for k in range(5):
        plant.blade(path[0] + UP * 0.02 * k, around(k, 5), rng.uniform(0.14, 0.26), rng.uniform(0.08, 0.16), rng.uniform(0.02, 0.034), segments=4)
    plant.blade(path[2], 2.4, 0.09, 0.07, 0.016, segments=3)
    return plant


def lily():
    plant = Plant()
    for k in range(3):
        turn, r = around(k, 3), rng.uniform(0.05, 0.20)
        path = stalk(np.array([math.cos(turn) * r, math.sin(turn) * r, 0]), turn, rng.uniform(0.42, 0.60), rng.uniform(0.1, 0.3))
        plant.tube(path, [0.003] * 5, "stem")
        axis = unit(path[-1] - path[-2] + 0.25 * UP + rng.uniform(-0.2, 0.2, 3))
        for j in range(5):
            petal(plant, path[-1], axis, around(j, 5, 0.2), rng.uniform(0.054, 0.070), 0.42, 0.80, "orange", 0.46, 0.08, 3)
    for k in range(4):
        plant.blade(np.array([rng.uniform(-0.1, 0.1), rng.uniform(-0.1, 0.1), 0]), around(k, 4), rng.uniform(0.18, 0.3), rng.uniform(0.1, 0.2), 0.016, segments=4)
    return plant


def buttercup():
    plant = Plant()
    for k in range(9):
        turn, r = around(k, 9), 0.20 * math.sqrt(rng.random())
        path = stalk(np.array([math.cos(turn) * r, math.sin(turn) * r, 0]), turn, rng.uniform(0.30, 0.56), rng.uniform(0.1, 0.35), 4)
        plant.tube(path, [0.002] * 4, "stem")
        axis = unit(UP + rng.uniform(-0.5, 0.5, 3))
        for j in range(5):
            petal(plant, path[-1], axis, around(j, 5, 0.1), rng.uniform(0.018, 0.024), 1.15, 0.7, "yellow", 1.0, 0, 2)
    for k in range(7):
        plant.blade(np.array([rng.uniform(-0.12, 0.12), rng.uniform(-0.12, 0.12), 0]), around(k, 7), rng.uniform(0.12, 0.24), rng.uniform(0.08, 0.16), 0.022, segments=3)
    return plant


def panicle():
    plant = Plant()
    for k in range(7):
        turn, r = around(k, 7), rng.uniform(0.01, 0.09)
        out = np.array([math.cos(turn), math.sin(turn), 0])
        path = stalk(out * r, turn, rng.uniform(0.55, 0.88), rng.uniform(0.12, 0.42), 6)
        plant.tube(path, [0.0022, 0.002, 0.0018, 0.0016, 0.0014, 0.0012], "straw")
        spine = lambda t: path[3] + (path[4] - path[3]) * min(t * 2, 1) + (path[5] - path[4]) * max(t * 2 - 1, 0)
        for _ in range(40):
            t = rng.uniform(0.1, 1)
            base = spine(t)
            way = unit(rng.uniform(-1, 1, 3) * [1, 1, 0.4] + UP * 0.9)
            tip = base + way * rng.uniform(0.012, 0.050) * (1.2 - 0.8 * t)
            side = unit(np.cross(way, [0.3, 0.5, 0.1])) * 0.0014
            grain = tip + unit(way + UP * 0.4) * 0.007
            plant.add([base, (base + tip) / 2 + side, tip + side, grain, tip - side], [unit(way + UP)] * 5, "straw", [0.4, 0.5, 0.75, 1, 0.75], [(0, 1, 2), (0, 2, 4), (2, 3, 4)])
    for k in range(10):
        plant.blade(np.array([rng.uniform(-0.04, 0.04), rng.uniform(-0.04, 0.04), 0]), around(k, 10), rng.uniform(0.35, 0.60), rng.uniform(0.2, 0.42), rng.uniform(0.007, 0.011), segments=6)
    return plant


def main():
    folder = sys.argv[sys.argv.index("--") + 1]
    image, materials = palette(), []
    for name in ("meadow_leaf", "meadow_head"):
        material = bpy.data.materials.new(name)
        material.use_nodes = True
        material.use_backface_culling = name == "meadow_head"
        nodes, links = material.node_tree.nodes, material.node_tree.links
        shader = nodes["Principled BSDF"]
        shader.inputs["Roughness"].default_value = 0.8
        texture = nodes.new("ShaderNodeTexImage")
        texture.image = image
        links.new(texture.outputs["Color"], shader.inputs["Base Color"])
        if name == "meadow_leaf":
            # The exporter reads this as an alpha test, which with two sides is what the engine lights and tints as
            # leaves. Heads have none, and keep their own colour.
            cut = nodes.new("ShaderNodeMath")
            cut.operation = "GREATER_THAN"
            cut.inputs[1].default_value = 0.5
            links.new(texture.outputs["Alpha"], cut.inputs[0])
            links.new(cut.outputs[0], shader.inputs["Alpha"])
        materials.append(material)
    for make in (foxtail, bloom, lily, buttercup, panicle):
        make().save(folder, make.__name__, materials)


main()
