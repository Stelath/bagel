"""Grows a broadleaf tree no scan has the shape of, as one static .glb the bake tool reads: a crown drawn as a few
overlapping ellipsoids, filled with flat clumps of leaves, and a trunk whose limbs grow to every clump.

    blender --background --factory-startup --python grow_tree.py -- <form> <out.glb> --bark <folder> --leaf-atlas <folder> [options]

Needs Blender for reading images only, as convert_tree.py does, whose texture and glTF writers it shares.
  1. clumps are thrown into the crown, each clear of the others, densest near its surface;
  2. the limbs grow by space colonisation (Runions et al. 2007): each clump draws the nearest branch end towards it;
     a limb is as thick as the number of clumps it feeds asks for;
  3. twigs fan out from each clump's middle and carry sprigs: curved cards, each a twig of seven leaves laid out from the
     single leaves of the atlas, so a crown gets a leaf the size of a real one for a tenth of the triangles.
Output is Y up, metres, the trunk standing at the origin.
"""

import argparse
import os
import sys
import time

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import convert_tree as ct

# Lengths are metres in a tree as tall as `height`. `lobes`: centre and half axes of the ellipsoids a crown is drawn with.
# `bough`: least distance between two of the leafy boughs that stand out of it, their radius and how flat they are;
# `clump`: radius and rise of a clump of twigs; `apart`: least distance between two, the vertical counted 1/flat times;
# `inner`: share of the clumps tried that may stand deep inside; `bare`: the cone round the trunk kept clear of leaves,
# as a height it reaches and its radius there; `limbs`: how many, the height they start at, their length and steepness.
FORMS = {
    # The dense round tree of field edges, leafy to the ground.
    "dome": dict(height=10.0, trunk=0.17, limbs=(5, 1.0, 2.2, 1.5), bough=(1.45, 1.10, 0.84), clump=(0.50, 0.24), apart=0.50, flat=0.72, inner=0.10, bare=(1.5, 0.9),
                 lobes=[((0, 4.8, 0), (2.6, 4.5, 2.5)), ((0.3, 2.4, -0.2), (2.6, 2.3, 2.5)), ((-0.2, 6.8, 0.2), (2.5, 2.6, 2.4))]),
    # A tree as wide as it is tall, or a bush drawn small.
    "bush": dict(height=6.6, trunk=0.12, limbs=(6, 0.5, 1.5, 1.1), bough=(1.4, 1.05, 0.84), clump=(0.50, 0.24), apart=0.52, flat=0.72, inner=0.10, bare=(0.8, 0.6),
                 lobes=[((0, 3.3, 0), (2.5, 3.2, 2.4)), ((0.6, 2.1, -0.4), (2.5, 2.1, 2.4)), ((-0.5, 2.5, 0.5), (2.4, 2.4, 2.4))]),
    # Leaves in flat layers with gaps between, on limbs that fan out from a low fork.
    "layered": dict(height=10.5, trunk=0.155, limbs=(6, 1.7, 3.0, 1.25), bough=(1.80, 1.32, 0.44), clump=(0.60, 0.17), apart=0.60, flat=0.56, inner=0.05, bare=(5.6, 2.2),
                    lobes=[((0, 6.2, 0), (3.1, 3.6, 3.0)), ((0.9, 4.2, 0.5), (3.4, 2.8, 3.2)), ((-1.1, 3.9, -0.7), (3.3, 2.6, 3.4)), ((-1.0, 7.9, 0.5), (1.9, 1.8, 1.9)), ((1.2, 7.6, -0.6), (1.9, 1.8, 1.8))]),
    # An open umbrella over bare, steep limbs.
    "airy": dict(height=11.0, trunk=0.16, limbs=(7, 1.8, 3.6, 1.7), bough=(1.9, 1.0, 0.62), clump=(0.55, 0.22), apart=0.60, flat=0.7, inner=0.03, bare=(5.4, 2.2),
                 lobes=[((0, 7.3, 0), (3.3, 3.3, 3.2)), ((1.6, 6.7, 0.8), (2.5, 2.2, 2.4)), ((-1.7, 6.9, -0.6), (2.4, 2.2, 2.5)), ((0.3, 9.1, -0.6), (1.7, 1.5, 1.8))]),
    # A young tree of a crowded wood: a few flat tiers of leaves about a thin stem, the sky between them.
    "thin": dict(height=10.0, trunk=0.085, limbs=(5, 4.6, 2.2, 1.9), bough=(1.85, 0.66, 0.40), clump=(0.50, 0.13), apart=0.72, flat=0.5, inner=0.01, bare=(6.0, 0.8),
                 lobes=[((0, 7.6, 0), (1.9, 2.4, 1.8)), ((0.8, 6.6, 0.3), (1.8, 1.4, 1.7)), ((-0.8, 6.2, -0.5), (1.8, 1.2, 1.9))]),
}
UP = np.array([0.0, 1.0, 0.0])
STEP = 0.24  # metres a limb grows at a time
SPRIG = 0.16  # metres a sprig is long
CELLS = np.array([5, 3])  # sprigs across and down the leaf texture
WIDE = CELLS[1] / CELLS[0]  # a card's width over its length


def unit(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-9)


def depths(p, centres, axes):
    """How far out `p` lies in each lobe: 1 on its surface, whose shoulders are fuller than an ellipsoid's."""
    q = np.abs((p - centres) / axes)
    return (np.hypot(q[:, 0], q[:, 2]) ** 2.7 + q[:, 1] ** 2.7) ** (1 / 2.7)


def throw_clumps(form, rng):
    """Middles of the clumps, and the way out of the crown at each."""
    centres, axes = (np.array([lobe[i] for lobe in form["lobes"]], float) for i in (0, 1))
    low, high = (centres - axes).min(0), (centres + axes).max(0)
    # Boughs first: rounded masses just under the crown's surface, so its outline swells and shade gathers between them.
    gap, wide, flat = form["bough"]
    reach, cone = form["bare"]
    boughs = np.empty((0, 3))
    for p in rng.uniform(low, high, (20000, 3)):
        depth = depths(p, centres, axes).min()
        # Gaps on three sides low in the crown let the fork be seen.
        if p[1] < 1.15 * reach and np.cos(3 * np.arctan2(p[2], p[0])) > 0.1:
            continue
        if 0.62 < depth < 0.84 and (len(boughs) == 0 or np.linalg.norm((boughs - p) * [1, 0.72 / flat, 1], axis=1).min() > gap):
            boughs = np.vstack([boughs, p])
    size = wide * rng.uniform(0.78, 1.2, (len(boughs), 1)) * [1, flat, 1]
    squash = np.array([1, 1 / form["flat"], 1])
    clumps = np.empty((0, 3))
    for p in rng.uniform(low - wide, high + wide, (150000, 3)):
        depth = np.linalg.norm((p - boughs) / size, axis=1).min()
        inside = depths(p, centres, axes).min()
        if p[1] < 0.3 or (depth > 1 and inside > 0.75) or ((depth < 0.55 or depth > 1) and rng.random() > form["inner"]):
            continue
        if p[1] < reach and np.hypot(p[0], p[2]) < cone * (0.35 + 0.65 * p[1] / reach):
            continue
        if len(clumps) == 0 or np.linalg.norm((clumps - p) * squash, axis=1).min() > form["apart"]:
            clumps = np.vstack([clumps, p])
    # A clump faces out of its own bough, and the bough out of the crown.
    own = np.linalg.norm((clumps[:, None] - boughs) / size, axis=2).argmin(1)
    core = np.array([0, centres[:, 1].mean() - 0.8, 0])
    return clumps, unit(unit((clumps - boughs[own]) / size[own]) + 0.8 * unit(clumps - core))


def grow_limbs(form, clumps, rng):
    """The skeleton as nodes and each one's parent, parents first, with the node each clump hangs from."""
    count, fork, length, steep = form["limbs"]
    nodes, parent = [np.zeros(3)], [-1]
    drift = rng.normal(0, 0.05, 2)
    for y in np.arange(STEP, fork + STEP / 2, STEP):
        nodes.append(np.array([drift[0] * y, y, drift[1] * y]))
        parent.append(len(nodes) - 2)
    top = len(nodes) - 1
    for k in range(count):
        a = 2 * np.pi * (k + rng.uniform(-0.25, 0.25)) / count
        way = unit(np.array([np.cos(a), steep * rng.uniform(0.75, 1.3), np.sin(a)]))
        at = max(1, top - int(rng.integers(0, 4)))  # a fork is never all at one height
        for _ in range(int(length * rng.uniform(0.8, 1.15) / STEP)):
            way = unit(way + 0.05 * UP + rng.normal(0, 0.07, 3))
            nodes.append(nodes[at] + way * STEP)
            parent.append(at)
            at = len(nodes) - 1
    nodes, waiting, hung = np.array(nodes), np.ones(len(clumps), bool), np.zeros(len(clumps), int)
    away = np.linalg.norm(clumps[:, None] - nodes[None], axis=2)
    near, dist = away.argmin(1), away.min(1)
    for _ in range(200):
        done = waiting & (dist < 1.6 * STEP)
        hung[done] = near[done]
        waiting &= ~done
        if not waiting.any():
            break
        ends, back = np.unique(near[waiting], return_inverse=True)
        pull = np.zeros((len(ends), 3))
        np.add.at(pull, back, unit(clumps[waiting] - nodes[near[waiting]]))
        fresh = nodes[ends] + STEP * unit(unit(pull) + 0.12 * UP + rng.normal(0, 0.12, (len(ends), 3)))
        parent.extend(ends.tolist())
        away = np.linalg.norm(clumps[:, None] - fresh[None], axis=2)
        closer = away.min(1) < dist
        near[closer], dist[closer] = len(nodes) + away.argmin(1)[closer], away.min(1)[closer]
        nodes = np.vstack([nodes, fresh])
        if not closer[waiting].any():
            break
    # Clumps that pull evenly against each other are never reached: a straight limb to each.
    for i in np.nonzero(waiting)[0]:
        hung[i] = near[i]
        for f in np.arange(STEP, dist[i] - STEP, STEP) / dist[i]:
            nodes = np.vstack([nodes, nodes[near[i]] + f * (clumps[i] - nodes[near[i]])])
            parent.append(hung[i])
            hung[i] = len(nodes) - 1
    return nodes, np.array(parent), hung


def tube(out, path, radii, bark):
    """A round limb along `path`, its bark tiling every `bark` metres (round, along)."""
    sides = 10 if radii[0] > 0.09 else 7 if radii[0] > 0.035 else 4 if radii[0] > 0.012 else 3
    along = unit(np.gradient(path, axis=0))
    side = unit(np.cross(along[0], [0.31, 0.2, 0.93]))
    turn = np.linspace(0, 2 * np.pi, sides + 1)
    around = max(1, round(2 * np.pi * radii[0] / bark[0]))
    run = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(path, axis=0), axis=1))]) / bark[1]
    base = out["count"]
    out["count"] += len(path) * (sides + 1)
    for p, r, t, v in zip(path, radii, along, run):
        side = unit(side - t * (side @ t))
        n = np.cos(turn)[:, None] * side + np.sin(turn)[:, None] * np.cross(t, side)
        out["position"].append(p + r * n)
        out["normal"].append(n)
        out["uv"].append(np.c_[turn / (2 * np.pi) * around, np.full(sides + 1, -v)])
    i, k = np.meshgrid(np.arange(len(path) - 1), np.arange(sides), indexing="ij")
    a = (base + i * (sides + 1) + k).ravel()
    b = a + sides + 1
    out["tris"].append(np.r_[np.c_[a, a + 1, b], np.c_[a + 1, b + 1, b]])


def build_wood(form, nodes, parent, clumps, hung, bark, out):
    """Tubes for every limb; the clumps' own ends are the last nodes."""
    ends = np.arange(len(nodes), len(nodes) + len(clumps))
    nodes, parent = np.vstack([nodes, clumps]), np.r_[parent, hung]
    fed = np.zeros(len(nodes))
    fed[ends] = 1
    for i in range(len(nodes) - 1, 0, -1):
        fed[parent[i]] += fed[i]
    twig = 0.007
    radius = twig * np.maximum(fed, 1) ** (np.log(form["trunk"] / twig) / np.log(len(clumps)))
    radius *= 1 + 0.7 * np.exp(-np.maximum(nodes[:, 1], 0) / 0.22) * (radius > 0.6 * form["trunk"])  # root flare
    main = np.full(len(nodes), -1)
    for i in range(1, len(nodes)):
        p = parent[i]
        if fed[i] > 0 and (main[p] < 0 or fed[i] > fed[main[p]]):
            main[p] = i
    for _ in range(3):  # growth by steps kinks
        inside = np.nonzero((main >= 0) & (parent >= 0))[0]
        nodes[inside] = 0.5 * nodes[inside] + 0.25 * (nodes[parent[inside]] + nodes[main[inside]])
    for i in range(len(nodes)):
        if fed[i] == 0 or (i > 0 and main[parent[i]] == i):
            continue
        chain = [i] if i == 0 else [parent[i], i]
        while main[chain[-1]] >= 0:
            chain.append(main[chain[-1]])
        r = radius[chain].copy()
        if i:
            r[0] = r[1]
        if len(chain) > 1:
            tube(out, nodes[chain], r, bark)
    return nodes[ends]


def build_clumps(form, ends, outward, rng, bark, wood, leaf):
    """Twigs and sprigs of every clump. A clump is a shallow dome that leans out of the crown."""
    size, rise = form["clump"]
    stems, ways, ups, lens = [], [], [], []
    for c, away in zip(ends, outward):
        scale = rng.uniform(0.78, 1.22)
        up = unit(UP + 0.55 * away * [1, 0.3, 1] + rng.normal(0, 0.08, 3))
        x = unit(np.cross(up, [0.3, 0.1, 1.0]))
        z = np.cross(x, up)
        start = rng.uniform(0, 7)
        twigs = 13
        for k in range(twigs):
            a = start + 2.39996 * k
            far = np.sqrt((k + 0.7) / twigs)
            flat = np.cos(a) * x + np.sin(a) * z
            tip = c + scale * (size * far * flat + up * rise * (1 - 1.5 * far * far) * rng.uniform(0.6, 1.3)) - UP * 0.10 * far * far
            tube(wood, np.array([c, tip]), np.array([0.006, 0.003]), bark)
            for j, f in enumerate((0.22, 0.36, 0.49, 0.61, 0.73, 0.84, 0.93, 1.0)):
                if f * far < 0.2:
                    continue
                at = c + (tip - c) * f
                heading = 0 if f == 1 else (0.85 if (j + k) % 2 else -0.85)
                heading += rng.normal(0, 0.22)
                side = np.cross(up, flat)
                way = unit(np.cos(heading) * flat + np.sin(heading) * side + UP * rng.uniform(-0.30, 0.22) + rng.normal(0, 0.12, 3))
                stems.append(at)
                ways.append(way)
                ups.append(unit(up + 0.40 * far * flat + rng.normal(0, 0.30, 3)))
                lens.append(SPRIG * rng.uniform(0.78, 1.25))
    stems, ways, ups, lens = np.array(stems), np.array(ways), np.array(ups), np.array(lens)[:, None, None]
    across = unit(np.cross(ups, ways))
    ups = np.cross(ways, across)
    rows = 2
    s, t = np.meshgrid(np.linspace(0, 1, rows), np.linspace(-1, 1, 3), indexing="ij")
    s, t = s.ravel()[None, :, None], t.ravel()[None, :, None]
    n = len(stems)
    droop = rng.uniform(0.02, 0.20, (n, 1, 1))
    fold = rng.uniform(0.02, 0.12, (n, 1, 1))
    pos = stems[:, None] + lens * (ways[:, None] * s + across[:, None] * t * 0.5 * WIDE + ups[:, None] * (fold * t * t - droop * s * s))
    nor = unit(ups[:, None] + ways[:, None] * 2 * droop * s - across[:, None] * 4 * fold * t / WIDE)
    cell = rng.integers([0, 0], CELLS, (n, 2))[:, None]
    leaf["position"].append(pos.reshape(-1, 3))
    leaf["normal"].append(nor.reshape(-1, 3))
    leaf["uv"].append(((cell + np.concatenate([0.5 + 0.5 * t, 1 - s], 2)) / CELLS).reshape(-1, 2))
    quads = np.array([(k, k + 3, k + 1, k + 1, k + 3, k + 4) for r in range(rows - 1) for k in (3 * r, 3 * r + 1)]).reshape(-1, 3)
    leaf["tris"].append((quads[None] + np.arange(n)[:, None, None] * 3 * rows).reshape(-1, 3))
    assert np.allclose(pos[:, 1], stems)  # a sprig hangs from its twig
    return n


def sample(img, x, y):
    """Bilinear, at pixel coordinates, clamped."""
    h, w = img.shape[:2]
    x, y = np.clip(x - 0.5, 0, w - 1.001), np.clip(y - 0.5, 0, h - 1.001)
    ix, iy = x.astype(int), y.astype(int)
    fx, fy = (x - ix)[..., None], (y - iy)[..., None]
    return (img[iy, ix] * (1 - fx) + img[iy, ix + 1] * fx) * (1 - fy) + (img[iy + 1, ix] * (1 - fx) + img[iy + 1, ix + 1] * fx) * fy


def sprig_textures(folder, size, base, target, rng):
    """CELLS sprigs laid out from the atlas's single leaves, stem at the bottom of each cell: {role: path}."""
    maps = ct.find_maps(folder, ("color", "opacity", "normal", "rough"), prefer="lea")
    if None in maps.values():
        raise SystemExit("grow_tree: %s lacks a map: %s" % (folder, maps))
    colour = ct.load_image(maps["color"], 2048)[..., :3]
    alpha = ct.load_image(maps["opacity"], 2048)[..., :1]
    mask = alpha[..., 0] > 0.5
    if target:
        colour = ct.leaf_colour(colour, mask, target)
    boxes = ct.leaf_boxes(mask, upright=True)
    source = np.concatenate([colour, alpha, ct.load_image(maps["normal"], 2048)[..., :3], ct.load_image(maps["rough"], 2048)[..., :1]], 2).astype(np.float32)
    n = source.shape[0]
    canvas = np.zeros((size, size, 8), np.float32)
    canvas[..., 4:7] = (0.5, 0.5, 1)
    cell, tall = size / CELLS
    for cy in range(CELLS[1]):
        for cx in range(CELLS[0]):
            x0, y0 = int(cx * cell) + 3, int(cy * tall) + 3
            x1, y1 = int((cx + 1) * cell) - 3, int((cy + 1) * tall) - 3
            px, py = np.meshgrid(np.arange(x0, x1) + 0.5, np.arange(y0, y1) + 0.5)
            # In the cell, in its heights: u across from the middle, v down from the tip at 0 to the stem at 1.
            u, v = (px - (cx + 0.5) * cell) / tall, (py - cy * tall) / tall
            view = canvas[y0:y1, x0:x1]
            bend = rng.uniform(-0.05, 0.05)
            stem = (np.abs(u - bend * (1 - v) ** 2) < 0.003 + 0.003 * v) & (v > 0.2)
            view[stem] = (0.23, 0.20, 0.10, 1, 0.5, 0.5, 1, 0.8)
            slots = [(0.93 - 0.60 * k / 6, 1 if k % 2 else -1) for k in range(6)] + [(0.36, 0)]
            for at, side in slots:
                turn = side * (1.02 - 0.35 * (1 - at)) + rng.normal(0, 0.13)
                length = 0.35 * rng.uniform(0.82, 1.12) * (0.80 if at > 0.85 else 1)
                origin, vein, cross = (np.asarray(q) for q in boxes[rng.integers(len(boxes))])
                width = 0.80 * length * np.linalg.norm(cross) / np.linalg.norm(vein)
                along, over = np.array([np.sin(turn), -np.cos(turn)]), np.array([np.cos(turn), np.sin(turn)])
                du, dv = u - bend * (1 - at) ** 2, v - at
                s = (du * along[0] + dv * along[1]) / length
                t = (du * over[0] + dv * over[1]) / width + 0.5
                inside = (s > 0) & (s < 1) & (t > 0) & (t < 1)
                where = origin + s[inside][:, None] * vein + t[inside][:, None] * cross
                got = sample(source, where[:, 0] * n, where[:, 1] * n)
                got[:, :3] *= rng.uniform(0.80, 1.20) * np.array([rng.uniform(0.92, 1.12), 1, rng.uniform(0.85, 1.05)])
                # The leaf turns in the picture, and its surface with it; each lies at its own tilt.
                xy = (got[:, 4:6] * 2 - 1) * [1, -1]
                turned = np.outer(along, unit(vein)) + np.outer(over, unit(cross))
                xy = xy @ turned.T + rng.normal(0, 0.34, 2)
                nz = np.maximum(got[:, 6:7] * 2 - 1, 0.2)
                normal = unit(np.c_[xy * [1, -1], nz])
                got[:, 4:7] = normal * 0.5 + 0.5
                a = np.clip((got[:, 3:4] - 0.35) / 0.3, 0, 1)
                got[:, 3] = 1
                view[inside] = view[inside] * (1 - a) + got * a
    solid = canvas[..., 3] > 0.5
    # Straight colour under a partly covered edge.
    written = {}
    for role, channels in (("color", slice(0, 3)), ("normal", slice(4, 7)), ("rough", slice(7, 8))):
        written[role] = "%s_leaf_%s.png" % (base, role)
        image = ct.dilate(canvas[..., channels], canvas[..., 3] > 0.98)
        ct.write_png(written[role], np.repeat(image, 3, 2) if role == "rough" else image, canvas[..., 3] if role == "color" else None)
    print("sprigs: %d leaves in the atlas, %.0f%% of a card covered" % (len(boxes), 100 * solid.mean()))
    return written


def main():
    p = argparse.ArgumentParser(prog="grow_tree.py")
    p.add_argument("form", choices=FORMS)
    p.add_argument("output")
    p.add_argument("--bark", required=True, help="folder of a tiling bark texture set")
    p.add_argument("--leaf-atlas", required=True, help="folder of an atlas of single leaves: colour, opacity, normal map, roughness")
    p.add_argument("--bark-tint", default="#ffffff", help="sRGB colour the bark texture is multiplied by")
    p.add_argument("--leaf-mean", help="target mean sRGB of the leaves")
    p.add_argument("--texture-size", type=int, default=2048)
    p.add_argument("--seed", type=int, default=1)
    args = p.parse_args(sys.argv[sys.argv.index("--") + 1:])
    args.leaf_tint, args.leaf_roughness = "#ffffff", 0.6  # what write_glb asks a converted tree's options for
    start, form = time.time(), FORMS[args.form]
    base = os.path.splitext(args.output)[0]
    bark_maps, bark = ct.bark_set(args.bark, None, base)
    leaf_maps = sprig_textures(args.leaf_atlas, args.texture_size, base, args.leaf_mean, np.random.default_rng(args.seed))

    rng = np.random.default_rng(args.seed)
    clumps, outward = throw_clumps(form, rng)
    nodes, parent, hung = grow_limbs(form, clumps, rng)
    assert (parent[1:] < np.arange(1, len(nodes))).all() and np.linalg.norm(nodes[hung] - clumps, axis=1).max() < 1.5
    wood, leaf = ({"position": [], "normal": [], "uv": [], "tris": [], "count": 0} for _ in range(2))
    ends = build_wood(form, nodes, parent, clumps, hung, bark, wood)
    sprigs = build_clumps(form, ends, outward, rng, bark, wood, leaf)
    parts = [{k: np.concatenate(v) for k, v in o.items() if k != "count"} for o in (wood, leaf)]
    scale = form["height"] / max(o["position"][:, 1].max() for o in parts)
    for o in parts:
        assert np.isfinite(o["position"]).all() and np.isfinite(o["normal"]).all() and o["tris"].max() < len(o["position"])
    ct.write_glb(args.output, [(m, o["position"] * scale, o["normal"], o["uv"], o["tris"]) for m, o in enumerate(parts)], bark_maps, leaf_maps, None, args)
    print("wrote %s: %d clumps, %d sprigs, %d wood and %d leaf triangles, scaled %.2f, %.1f s" % (
        args.output, len(clumps), sprigs, len(parts[0]["tris"]), len(parts[1]["tris"]), scale, time.time() - start))


if __name__ == "__main__":
    main()
