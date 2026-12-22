"""Converts a scanned tree or shrub shipped as USD (a trunk mesh plus a PointInstancer of branch, leaf and bud
prototypes, as Fab's Megaplants are) into one static .glb that the bake tool reads, within a triangle budget.

    blender --background --factory-startup --python convert_tree.py -- <in.usd> <out.glb> [options]

Needs Blender (tested with 5.2) and `usdcat` on the path; for preparing such assets only, the build never runs it.
Reductions, in order, each printed with the triangles it leaves:
  1. pieces (connected parts of one material) smaller than --min-size are dropped: buds, needle stubs;
  2. every prototype is simplified once, then reused. Wood uses collapse decimation and masked leaves
     use a curved patch with at least eight triangles rounded down to groups of four.
  3. leaves are thinned at random to fit what is left, and the survivors enlarged so the leaf area stays the same.
Wood keeps the file's own tiling texture coordinates and gets the tiling bark set in the --bark folder. Leaves
are curved along a midrib when --leaf-atlas is supplied. The original leaf's axes and stem placement
orient each patch. The scanned opacity defines the outline and the other maps extend into the transparent
border to avoid dark fringes. The palette fallback keeps simplified geometry and a solid alpha.
Output is Y up, metres, the trunk standing at the origin; textures the glb
makes are written beside it, and the bark textures are referenced where they are.
"""

import argparse
import colorsys
import json
import os
import re
import struct
import subprocess
import sys
import tempfile
import time
import urllib.parse
import zlib

import bmesh
import bpy
import mathutils
import numpy as np

PALETTE_GRID = 16  # entries a side, each a 4x4 block so block compression keeps it exact
PALETTE_BLOCK = 4
# Words in a file name that mark each map of a texture set: Megascans ("Albedo", "BaseColor", "Opacity", "Normal",
# "Roughness"), Megascans for Unreal ("_B", "_B-O", "_N", "_ORT"), Poly Haven ("diff", "alpha", "nor_gl", "arm").
# Roughness is read from green, which all three layouts share.
# shortcut: normal maps are taken as OpenGL's (green up); a DirectX map shows its bumps inverted, flip green then.
MAP_WORDS = {
    "color": ("albedo", "basecolor", "diff", "_b.", "_b-o."),
    "opacity": ("opacity", "alpha", "_b-o."),
    "normal": ("normal", "nor_gl", "_n."),
    "rough": ("roughness", "arm", "_ort."),
}


def parse_args():
    p = argparse.ArgumentParser(prog="convert_tree.py")
    p.add_argument("input")
    p.add_argument("output")
    p.add_argument("--triangles", type=int, default=1_000_000, help="triangle budget of the result")
    p.add_argument("--forked-crown", action="store_true", help="add two smaller co-dominant stems from the root after simplifying the parent")
    p.add_argument("--leaf-scale", type=float, default=1.0, help="multiplier for the retained leaf size")
    p.add_argument("--spread", type=float, default=1, help="horizontal scale for open-grown trees")
    p.add_argument("--height", type=float, help="scale the whole plant to this height in metres")
    p.add_argument("--sink", type=float, default=0, help="metres of the finished plant set below the ground, for a crown that starts low")
    p.add_argument("--min-size", type=float, default=0.02, help="drop pieces whose bounding box diagonal is below this, metres")
    p.add_argument("--prune-twigs", action="store_true", help="prioritize long connected branches if simplified wood exceeds its budget")
    p.add_argument("--wood-share", type=float, default=0.3, help="share of the budget wood may take")
    p.add_argument("--leaf-triangles", type=int, default=8, help="triangles each leaf is simplified to")
    p.add_argument("--bark", help="folder of a tiling bark texture set: colour, normal map, roughness")
    p.add_argument("--bark-size", type=float, help="metres one repeat of the bark covers (default: the set's physicalSize, else 1.5)")
    p.add_argument("--bark-tint", default="#ffffff", help="sRGB colour the bark texture is multiplied by")
    p.add_argument("--leaf-tint", default="#ffffff", help="sRGB multiplier for the leaf material, including its baked far field")
    p.add_argument("--leaf-mean", help="target mean sRGB of the opaque leaf texels before tinting")
    p.add_argument("--leaf-atlas", help="folder of a leaf atlas: colour, opacity, normal map, roughness")
    p.add_argument("--leaf-texture-size", type=int, default=2048, help="largest side of the leaf textures written")
    p.add_argument("--leaf-colors", default="#2f4a18,#6b8a2e", help="without an atlas: sRGB shade and sun-side leaf colours the palette spans")
    p.add_argument("--leaf-roughness", type=float, default=0.6, help="without an atlas")
    p.add_argument("--seed", type=int, default=1)
    return p.parse_args(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [])


def srgb(hex_colour):
    h = hex_colour.lstrip("#")
    return [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]


def linear(c):
    return [x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c]


def flatten_and_clean(src, tmp):
    """The composed stage as text, with faces that repeat a corner rewritten without it. Blender drops such
    faces on import, and with them every face-varying array (texture coordinates, normals) of the mesh."""
    flat = os.path.join(tmp, "flat.usda")
    clean = os.path.join(tmp, "clean.usda")
    subprocess.run(["usdcat", "--flatten", src, "-o", flat], check=True)
    fixed = 0
    corners = drop = pending = None

    def split(line):
        head, rest = line.split("= [", 1)
        end = rest.rindex("]")
        return head + "= [", rest[:end], rest[end:]

    with open(flat) as f, open(clean, "w") as out:
        for line in f:
            s = line.lstrip()
            if s.startswith("def Mesh "):
                corners = drop = pending = None
            elif s.startswith("int[] faceVertexCounts = ["):
                pending = line  # rewritten once the indices are read
                continue
            elif s.startswith("int[] faceVertexIndices = [") and pending is not None:
                ch, cb, ct = split(pending)
                ih, ib, it = split(line)
                counts = [int(x) for x in cb.split(",")]
                idx = [int(x) for x in ib.split(",")]
                corners, drop, at = len(idx), set(), 0
                for fi, c in enumerate(counts):
                    seen = set()
                    for k in range(at, at + c):
                        if idx[k] in seen:
                            drop.add(k)
                        seen.add(idx[k])
                    if len(seen) < c:
                        fixed += 1
                        if len(seen) < 3:
                            raise SystemExit("convert_tree: a face with fewer than 3 distinct corners; not handled")
                        counts[fi] = len(seen)
                    at += c
                if drop:
                    pending = ch + ", ".join(map(str, counts)) + ct
                    line = ih + ", ".join(str(v) for i, v in enumerate(idx) if i not in drop) + it
                out.write(pending)
                pending = None
            elif drop and "= [" in s and (s.startswith("normal3f[] normals") or " primvars:" in s.split("=")[0]):
                h, b, t = split(line)
                tuples = b.startswith("(")
                parts = b[1:-1].split("), (") if tuples else b.split(",")
                if len(parts) == corners:  # face-varying
                    parts = [p for i, p in enumerate(parts) if i not in drop]
                    line = h + ("(" + "), (".join(parts) + ")" if tuples else ",".join(parts)) + t
            out.write(line)
    os.remove(flat)
    return clean, fixed


def labels(tris, count):
    """Connected component of each of `count` vertices joined by `tris`, as the smallest vertex index in it."""
    lab = np.arange(count)
    while True:
        m = np.minimum(np.minimum(lab[tris[:, 0]], lab[tris[:, 1]]), lab[tris[:, 2]])
        new = lab.copy()
        for c in range(3):
            np.minimum.at(new, tris[:, c], m)
        new = new[new]
        if (new == lab).all():
            return lab
        lab = new


class Part:
    """One material class of one prototype, simplified, as arrays sorted so each piece's vertices and triangles
    are contiguous: piece p owns vertices vstart[p]:vstart[p+1] and triangles tstart[p]:tstart[p+1]."""

    def __init__(self, mesh):
        mesh.calc_loop_triangles()
        n = len(mesh.loop_triangles)
        loops = np.zeros(n * 3, np.int32)
        mesh.loop_triangles.foreach_get("loops", loops)
        lv = np.zeros(len(mesh.loops), np.int32)
        mesh.loops.foreach_get("vertex_index", lv)
        co = np.zeros(len(mesh.vertices) * 3, np.float32)
        mesh.vertices.foreach_get("co", co)
        nor = np.zeros(len(mesh.loops) * 3, np.float32)
        mesh.corner_normals.foreach_get("vector", nor)
        uv = np.zeros(len(mesh.loops) * 2, np.float32)
        if "st" in mesh.uv_layers:
            mesh.uv_layers["st"].data.foreach_get("uv", uv)
        nor, uv = nor.reshape(-1, 3), uv.reshape(-1, 2)
        # One vertex per distinct (position, normal, coordinates) among the triangles' corners.
        key = np.concatenate([lv[:, None].view(np.float32), nor, uv], 1)[loops]
        _, first, inverse = np.unique(key.view(np.dtype((np.void, key.dtype.itemsize * 6))).ravel(), return_index=True, return_inverse=True)
        corner = loops[first]
        tris = inverse.reshape(-1, 3)
        # Pieces join through shared positions, not only through shared corners.
        _, pos_id = np.unique(lv[corner], return_inverse=True)
        piece = labels(np.stack([pos_id[tris[:, k]] for k in range(3)], 1), pos_id.max() + 1)[pos_id]
        self.position = co.reshape(-1, 3)[lv[corner]]
        self.normal = nor[corner]
        self.uv = uv[corner]
        self.sort(piece, tris)

    def sort(self, piece, tris):
        _, piece = np.unique(piece, return_inverse=True)
        order = np.argsort(piece, kind="stable")
        remap = np.empty_like(order)
        remap[order] = np.arange(len(order))
        self.position, self.normal, self.uv = self.position[order], self.normal[order], self.uv[order]
        tris = remap[tris]
        tpiece = piece[order][tris[:, 0]]
        torder = np.argsort(tpiece, kind="stable")
        self.tris = tris[torder]
        pieces = piece.max() + 1 if len(piece) else 0
        self.vstart = np.searchsorted(piece[order], np.arange(pieces + 1))
        self.tstart = np.searchsorted(tpiece[torder], np.arange(pieces + 1))

    @property
    def pieces(self):
        return len(self.vstart) - 1

    def piece_sizes(self):
        lo = np.minimum.reduceat(self.position, self.vstart[:-1])
        hi = np.maximum.reduceat(self.position, self.vstart[:-1])
        return np.linalg.norm(hi - lo, axis=1)

    def area(self):
        p = self.position[self.tris]
        return float(np.linalg.norm(np.cross(p[:, 1] - p[:, 0], p[:, 2] - p[:, 0]), axis=1).sum() / 2)

    def keep(self, kept):
        """Only the pieces where `kept` is true."""
        vkeep = np.repeat(kept, np.diff(self.vstart))
        tkeep = np.repeat(kept, np.diff(self.tstart))
        remap = np.cumsum(vkeep) - 1
        piece = np.repeat(np.arange(self.pieces), np.diff(self.vstart))[vkeep]
        self.position, self.normal, self.uv = self.position[vkeep], self.normal[vkeep], self.uv[vkeep]
        self.sort(piece, remap[self.tris[tkeep]])

    def scale_pieces(self, s, stems=None):
        """Scale around the stem when known so thinning cannot detach leaves."""
        sizes = np.diff(self.vstart)
        centre = stems if stems is not None else np.add.reduceat(self.position, self.vstart[:-1]) / sizes[:, None]
        c = np.repeat(centre, sizes, 0)
        self.position = c + (self.position - c) * s


def part_mesh(source, classes, ratio):
    """A copy of `source` holding only faces whose material is in `classes`, simplified to `ratio`, smooth shaded."""
    bm = bmesh.new()
    bm.from_mesh(source)
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if f.material_index not in classes], context="FACES")
    me = bpy.data.meshes.new(source.name + "_part")
    bm.to_mesh(me)
    bm.free()
    if len(me.polygons) == 0:
        return None
    if not me.has_custom_normals:
        me.shade_smooth()
    if ratio < 1:
        ob = bpy.data.objects.new(me.name, me)
        bpy.context.scene.collection.objects.link(ob)
        mod = ob.modifiers.new("decimate", "DECIMATE")
        mod.ratio = ratio
        mod.use_collapse_triangulate = True
        simplified = bpy.data.meshes.new_from_object(ob.evaluated_get(bpy.context.evaluated_depsgraph_get()))
        bpy.data.objects.remove(ob)
        bpy.data.meshes.remove(me)
        me = simplified
    return me


def expand(part, matrices, kept, out, leaf_uv=None):
    """Appends `part` placed by each of `matrices` (K,4,4), keeping piece p of instance i where kept[i, p].
    With `leaf_uv` (K,P,2), every vertex of a kept piece gets that piece's coordinates."""
    inst, piece = np.nonzero(kept)
    if len(inst) == 0:
        return
    nv = np.diff(part.vstart)[piece]
    nt = np.diff(part.tstart)[piece]
    vbase = np.concatenate([[0], np.cumsum(nv)[:-1]])
    pair_of_v = np.repeat(np.arange(len(piece)), nv)
    src_v = part.vstart[piece][pair_of_v] + np.arange(nv.sum()) - vbase[pair_of_v]
    m = matrices[inst][pair_of_v]
    p = part.position[src_v]
    pos = np.einsum("nij,nj->ni", m[:, :3, :3], p) + m[:, :3, 3]
    # Normals by the inverse transpose; mirrored instances also turn their triangles round.
    inv_t = np.linalg.inv(matrices[:, :3, :3]).transpose(0, 2, 1)
    nor = np.einsum("nij,nj->ni", inv_t[inst][pair_of_v], part.normal[src_v])
    nor /= np.maximum(np.linalg.norm(nor, axis=1, keepdims=True), 1e-12)
    uv = leaf_uv[inst, piece][pair_of_v] if leaf_uv is not None else part.uv[src_v]
    pair_of_t = np.repeat(np.arange(len(piece)), nt)
    tbase = np.concatenate([[0], np.cumsum(nt)[:-1]])
    src_t = part.tstart[piece][pair_of_t] + np.arange(nt.sum()) - tbase[pair_of_t]
    tris = part.tris[src_t] - part.vstart[piece][pair_of_t][:, None] + vbase[pair_of_t][:, None]
    mirrored = np.linalg.det(matrices[:, :3, :3])[inst][pair_of_t] < 0
    tris[mirrored] = tris[mirrored][:, [0, 2, 1]]
    out["tris"].append(tris + out["count"])
    out["count"] += len(pos)
    out["position"].append(pos)
    out["normal"].append(nor)
    out["uv"].append(uv)


def find_maps(folder, roles, prefer=None):
    """The image in `folder` (searched through) for each role, by the words in its name; with several, the one whose
    name holds `prefer`, then the largest file."""
    files = [os.path.join(d, f) for d, _, names in os.walk(folder) for f in names
             if f.lower().endswith((".png", ".jpg", ".jpeg")) and "billboard" not in f.lower() and "preview" not in f.lower()]
    found = {}
    for role in roles:
        hits = [f for f in files if any(w in os.path.basename(f).lower() for w in MAP_WORDS[role])]
        preferred = [f for f in hits if prefer and prefer in os.path.basename(f).lower()]
        found[role] = max(preferred or hits, key=os.path.getsize) if hits else None
    return found


def load_image(path, size):
    """RGBA floats, top row first, as stored (no colour conversion), halved until no side exceeds `size`."""
    img = bpy.data.images.load(path)
    img.colorspace_settings.name = "Non-Color"
    w, h = img.size
    px = np.empty(w * h * 4, np.float32)
    img.pixels.foreach_get(px)
    bpy.data.images.remove(img)
    if w != h or w & (w - 1):
        raise SystemExit("convert_tree: %s is %dx%d, not square with a power-of-two side" % (path, w, h))
    px = px.reshape(h, w, 4)[::-1]
    while px.shape[0] > size:
        px = px.reshape(px.shape[0] // 2, 2, px.shape[1] // 2, 2, 4).mean((1, 3))
    return np.ascontiguousarray(px)


def dilate(img, mask):
    """`img` inside `mask`, and outside it the average of the nearest texels inside (push-pull over a pyramid)."""
    levels = []
    c, w = img * mask[..., None], mask.astype(np.float32)
    while c.shape[0] > 1:
        levels.append((c, w))
        c = c.reshape(c.shape[0] // 2, 2, c.shape[1] // 2, 2, -1).sum((1, 3))
        w = w.reshape(w.shape[0] // 2, 2, w.shape[1] // 2, 2).sum((1, 3))
    filled = c / np.maximum(w, 1e-12)[..., None]
    for c, w in reversed(levels):
        up = np.repeat(np.repeat(filled, 2, 0), 2, 1)
        for axis in (0, 1):  # smoothed, or the fill shows as blocks on a leaf wider than its picture
            up = (np.roll(up, 1, axis) + 2 * up + np.roll(up, -1, axis)) / 4
        filled = np.where(w[..., None] > 0, c / np.maximum(w, 1e-12)[..., None], up)
    return filled


def grid_labels(mask):
    """Connected regions of `mask` (4-neighbours), each labelled with the smallest flat index in it."""
    h, w = mask.shape
    lab = np.where(mask, np.arange(h * w).reshape(h, w), h * w)
    while True:
        n = lab.copy()
        n[1:] = np.minimum(n[1:], lab[:-1])
        n[:-1] = np.minimum(n[:-1], lab[1:])
        n[:, 1:] = np.minimum(n[:, 1:], lab[:, :-1])
        n[:, :-1] = np.minimum(n[:, :-1], lab[:, 1:])
        n = np.where(mask, n, h * w)
        n = np.append(n.ravel(), h * w)[n]  # each pixel takes the label its label's pixel has now
        if (n == lab).all():
            return lab
        lab = n


def leaf_boxes(mask, upright=False):
    """Each separate leaf of an atlas as (origin, along, across) in texture coordinates: origin at the stem end,
    `along` to the tip, `across` its width. Leaves joined by stalks are split by eroding the mask first.
    With `upright` each stands stem down in the picture; a broad leaf's outline alone does not tell."""
    f = max(1, mask.shape[0] // 512)
    m = mask.reshape(mask.shape[0] // f, f, mask.shape[1] // f, f).mean((1, 3)) > 0.5
    n = m.shape[0]
    best = None
    for erode in (0, 2, 4, 6):  # the erosion that separates the most leaves
        e = m.copy()
        for _ in range(erode):
            e[1:-1, 1:-1] &= e[:-2, 1:-1] & e[2:, 1:-1] & e[1:-1, :-2] & e[1:-1, 2:]
        lab = grid_labels(e)
        ids, counts = np.unique(lab[e], return_counts=True)
        good = ids[(counts > 0.0005 * n * n) & (counts < 0.1 * n * n)]
        if best is None or len(good) > len(best[2]):
            best = (erode, lab, good)
    erode, lab, good = best
    if len(good) == 0:
        raise SystemExit("convert_tree: no separate leaves found in the atlas's opacity")
    boxes = []
    for i in good:
        ys, xs = np.nonzero(lab == i)
        pts = np.c_[xs + 0.5, ys + 0.5] / n
        c = pts.mean(0)
        _, vec = np.linalg.eigh(np.cov((pts - c).T))
        along, across = (np.array([0, -1.0]), np.array([1.0, 0])) if upright else (vec[:, 1], vec[:, 0])
        p1 = (pts - c) @ along
        if not upright and p1.max() > -p1.min():  # the stalk end lies farther from the leaf's centre
            along = -along
            p1 = -p1
        p2 = (pts - c) @ across
        if np.ptp(p1) > 6 * np.ptp(p2):  # a bare stalk
            continue
        margin = (erode + 2) / n
        boxes.append((c + along * (p1.min() - margin) + across * (p2.min() - margin), along * (np.ptp(p1) + 2 * margin), across * (np.ptp(p2) + 2 * margin)))
    if not boxes:
        raise ValueError("No usable leaf outlines")
    return boxes


def write_png(path, rgb, alpha=None):
    if alpha is None:
        alpha = np.ones(rgb.shape[:2], np.float32)
    img = np.concatenate([rgb, alpha[..., None]], 2)
    with open(path, "wb") as f:
        f.write(png(img.shape[1], img.shape[0], (np.clip(img, 0, 1) * 255 + 0.5).astype(np.uint8).tobytes()))


def leaf_colour(rgb, mask, target):
    """Match reflectance on leaf interiors, ignoring the atlas background."""
    if not mask.any():
        raise ValueError("No opaque texels for leaf colour calibration")
    linear_rgb = np.where(rgb <= 0.04045, rgb / 12.92, ((rgb + 0.055) / 1.055) ** 2.4)
    mean = linear_rgb[mask].mean(axis=0, dtype=np.float64)
    if not np.isfinite(mean).all() or (mean < 1e-6).any():
        raise ValueError("Leaf colour map has a missing or invalid channel")
    linear_rgb *= np.asarray(linear(srgb(target))) / mean
    np.clip(linear_rgb, 0, 1, out=linear_rgb)
    print("leaf mean (linear)", mean, "to", linear_rgb[mask].mean(axis=0, dtype=np.float64))
    return np.where(linear_rgb <= 0.0031308, linear_rgb * 12.92, 1.055 * linear_rgb ** (1 / 2.4) - 0.055)


def leaf_atlas(folder, size, out_base, target):
    """The leaves of the atlas in `folder`, and the textures written for them: {role: path}."""
    maps = find_maps(folder, ("color", "opacity", "normal", "rough"), prefer="lea")
    if maps["color"] is None or maps["opacity"] is None:
        raise SystemExit("convert_tree: %s has no colour or no opacity map (names holding %s / %s)" % (folder, MAP_WORDS["color"], MAP_WORDS["opacity"]))
    print("leaf atlas: " + ", ".join("%s %s" % (r, os.path.basename(p)) for r, p in maps.items() if p))
    color = load_image(maps["color"], size)
    alpha = color[..., 3] if maps["opacity"] == maps["color"] else load_image(maps["opacity"], size)[..., 0]
    mask = alpha > 0.5
    if target:
        color[..., :3] = leaf_colour(color[..., :3], mask, target)
    boxes = leaf_boxes(mask)
    written = {}
    for role in ("color", "normal", "rough"):
        if maps[role]:
            img = color if role == "color" else load_image(maps[role], size)
            written[role] = "%s_leaf_%s.png" % (out_base, role)
            write_png(written[role], dilate(img[..., :3], mask), alpha if role == "color" else None)
    print("leaf atlas: %d leaves found, textures %dx%d" % (len(boxes), color.shape[1], color.shape[0]))
    return boxes, written


def fit_leaves(part, boxes, wood, rng, triangles):
    """Fit one cupped patch per original leaf, independently of the shape of the scanned outline."""
    tree = None
    if wood is not None and len(wood):
        tree = mathutils.kdtree.KDTree(len(wood))
        for i, co in enumerate(wood):
            tree.insert(co, i)
        tree.balance()
    rows = max(1, triangles // 4) + 1  # 4 triangles fold a leaf along its midrib, 8 arch it too
    s, t = np.meshgrid(np.linspace(0, 1, rows), np.linspace(-1, 1, 3), indexing="ij")
    s, t = s.ravel()[:, None], t.ravel()[:, None]
    faces = []
    for row in range(rows-1):
        for k in (3*row, 3*row+1):
            faces.extend(((k,k+3,k+1),(k+1,k+3,k+4)))
    count = part.pieces
    stems = np.empty((count,3), np.float32)
    pos = np.empty((count,len(s),3), np.float32)
    normals = np.empty_like(pos)
    uv = np.empty((count,len(s),2), np.float32)
    for p, choice in enumerate(rng.integers(0,len(boxes),count)):
        a, b = part.vstart[p:p+2]
        points = part.position[a:b]
        centre = points.mean(0)
        q = points - centre
        _, vec = np.linalg.eigh(q.T @ q)
        along = vec[:,2]
        axis = q @ along
        lo, hi = points[axis.argmin()], points[axis.argmax()]
        stem_at_max = tree.find(hi)[2] < tree.find(lo)[2] if tree else axis.max() > -axis.min()
        if stem_at_max:
            along, axis = -along, -axis
        up = vec[:,0]
        if up @ part.normal[a:b].mean(0) < 0:
            up = -up
        across = np.cross(up,along)
        length = max(float(np.ptp(axis)),1e-6)
        width = np.clip(np.ptp(q @ across),0.32*length,0.93*length)
        stems[p] = centre + along * axis.min()
        # Curl the edges around the midrib and arch the tip, with smooth analytic normals.
        curl = width * rng.uniform(0.065,0.14)
        arch = length * rng.uniform(-0.16,0.28)
        pos[p] = stems[p] + along*(s*length) + across*(0.5*width*t) + up*(curl*t*t+arch*s*(1-s))
        normals[p] = up - along*(arch*(1-2*s)/length) - across*(4*curl*t/width)
        origin, vein, cross = boxes[choice]
        uv[p] = origin + s*vein + (0.5+0.5*t)*cross
    normals /= np.linalg.norm(normals,axis=2,keepdims=True)
    part.position, part.normal, part.uv = pos.reshape(-1,3), normals.reshape(-1,3), uv.reshape(-1,2)
    part.vstart = np.arange(count+1)*len(s)
    part.tstart = np.arange(count+1)*len(faces)
    part.tris = (np.asarray(faces)[None,:,:]+part.vstart[:-1,None,None]).reshape(-1,3)
    assert np.isfinite(pos).all() and np.isfinite(normals).all() and np.isfinite(uv).all()
    assert np.allclose(pos[:,1],stems) and part.tris.max() < len(part.position)
    return stems


def png(width, height, rgba):
    raw = b"".join(b"\0" + rgba[y * width * 4:(y + 1) * width * 4] for y in range(height))

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b"")


def palette(colours, rng):
    """A texture of PALETTE_GRID^2 leaf colours between the two given, each a block of PALETTE_BLOCK texels, and
    the texture coordinates of each entry's centre."""
    dark, light = (np.array(srgb(c)) for c in colours.split(","))
    side = PALETTE_GRID * PALETTE_BLOCK
    img = np.zeros((side, side, 4), np.uint8)
    uv = np.zeros((PALETTE_GRID * PALETTE_GRID, 2), np.float32)
    for e in range(PALETTE_GRID * PALETTE_GRID):
        h, l, s = colorsys.rgb_to_hls(*(dark + (light - dark) * rng.random()))
        rgb = colorsys.hls_to_rgb((h + rng.normal(0, 0.012)) % 1, l * rng.uniform(0.85, 1.15), min(1, s * rng.uniform(0.9, 1.1)))
        x, y = e % PALETTE_GRID * PALETTE_BLOCK, e // PALETTE_GRID * PALETTE_BLOCK
        img[y:y + PALETTE_BLOCK, x:x + PALETTE_BLOCK] = [*(round(min(1, max(0, c)) * 255) for c in rgb), 255]
        uv[e] = [(x + PALETTE_BLOCK / 2) / side, (y + PALETTE_BLOCK / 2) / side]
    return png(side, side, img.tobytes()), uv


def write_glb(path, primitives, bark_maps, leaf_maps, palette_png, args):
    """`primitives`: (material, positions, normals, uvs, triangles) each. Images on disk are referenced by relative
    URI; the palette, when there is one, is embedded."""
    bin_ = bytearray()
    views, accessors, images = [], [], []

    def view(data, target=None):
        while len(bin_) % 4:
            bin_.append(0)
        views.append({"buffer": 0, "byteOffset": len(bin_), "byteLength": len(data), **({"target": target} if target else {})})
        bin_.extend(data)
        return len(views) - 1

    def accessor(array, kind, component, target):
        a = {"bufferView": view(array.tobytes(), target), "componentType": component, "count": len(array), "type": kind}
        if kind == "VEC3" and component == 5126:
            a["min"], a["max"] = array.min(0).tolist(), array.max(0).tolist()
        accessors.append(a)
        return len(accessors) - 1

    out_dir = os.path.dirname(os.path.abspath(path))

    def image(file):
        images.append({"uri": urllib.parse.quote(os.path.relpath(os.path.abspath(file), out_dir).replace(os.sep, "/"))})
        return {"index": len(images) - 1}

    def material(name, maps, factors):
        m = {"name": name, "pbrMetallicRoughness": {"metallicFactor": 0, **factors}}
        if maps.get("color"):
            m["pbrMetallicRoughness"]["baseColorTexture"] = image(maps["color"])
        if maps.get("rough"):
            m["pbrMetallicRoughness"]["metallicRoughnessTexture"] = image(maps["rough"])
        if maps.get("normal"):
            m["normalTexture"] = image(maps["normal"])
        return m

    bark = material("bark", bark_maps, {"baseColorFactor": linear(srgb(args.bark_tint)) + [1]})
    leaf = material("leaves", leaf_maps, {} if leaf_maps.get("rough") else {"roughnessFactor": args.leaf_roughness})
    leaf["pbrMetallicRoughness"]["baseColorFactor"] = linear(srgb(args.leaf_tint)) + [1]
    leaf.update({"doubleSided": True, "alphaMode": "MASK", "alphaCutoff": 0.45 if leaf_maps.get("color") else 0.01})
    if palette_png:
        images.append({"bufferView": view(palette_png), "mimeType": "image/png"})
        leaf["pbrMetallicRoughness"]["baseColorTexture"] = {"index": len(images) - 1}
    meshes = []
    for m, pos, nor, uv, tris in primitives:
        meshes.append({"attributes": {
            "POSITION": accessor(pos.astype(np.float32), "VEC3", 5126, 34962),
            "NORMAL": accessor(nor.astype(np.float32), "VEC3", 5126, 34962),
            "TEXCOORD_0": accessor(uv.astype(np.float32), "VEC2", 5126, 34962),
        }, "indices": accessor(tris.astype(np.uint32).ravel(), "SCALAR", 5125, 34963), "material": m})
    doc = {
        "asset": {"version": "2.0", "generator": "bagel examples/forest/tools/convert_tree.py"},
        "scene": 0, "scenes": [{"nodes": [0]}], "nodes": [{"mesh": 0}],
        "meshes": [{"primitives": meshes}],
        "materials": [bark, leaf],
        "textures": [{"source": i} for i in range(len(images))],
        "images": images, "accessors": accessors, "bufferViews": views,
        "buffers": [{"byteLength": len(bin_)}],
    }
    js = json.dumps(doc, separators=(",", ":")).encode()
    js += b" " * (-len(js) % 4)
    bin_.extend(b"\0" * (-len(bin_) % 4))
    with open(path, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(bin_)))
        f.write(struct.pack("<II", len(js), 0x4E4F534A) + js)
        f.write(struct.pack("<II", len(bin_), 0x004E4942) + bin_)


def bark_set(folder, size, out_base):
    """The bark set's maps and the metres one repeat covers across and up: `size`, else the Megascans `physicalSize`
    or scan area, else 1.5. The renderer takes square power-of-two textures only, so a map of any other shape is
    stretched to the square of its longer side and written beside the output."""
    maps = find_maps(folder, ("color", "normal", "rough"))
    if maps["color"] is None:
        raise SystemExit("convert_tree: %s has no colour map (names holding %s)" % (folder, MAP_WORDS["color"]))
    print("bark: " + ", ".join("%s %s" % (r, os.path.basename(p)) for r, p in maps.items() if p))
    for role, path in maps.items():
        if path is None:
            continue
        img = bpy.data.images.load(path)
        w, h = img.size
        side = 1 << (max(w, h) - 1).bit_length()
        if (w, h) != (side, side):
            img.scale(side, side)
            img.file_format = "PNG"
            img.filepath_raw = maps[role] = "%s_bark_%s.png" % (out_base, role)
            img.save()
            print("bark: %s was %dx%d, written as %dx%d" % (os.path.basename(path), w, h, side, side))
        bpy.data.images.remove(img)
    if size is not None:
        return maps, (size, size)
    size = (1.5, 1.5)
    for f in os.listdir(folder):
        if f.endswith(".json"):
            with open(os.path.join(folder, f)) as j:
                info = json.load(j)
            area = info.get("physicalSize") or next((m.get("value") for m in info.get("meta", []) if m.get("key") == "scanArea"), "")
            found = re.match(r"([\d.]+)(?:x([\d.]+))?", str(area))
            if found:
                size = (float(found.group(1)), float(found.group(2) or found.group(1)))
    return maps, size


def main():
    args = parse_args()
    start = time.time()
    rng = np.random.default_rng(args.seed)
    with tempfile.TemporaryDirectory() as tmp:
        clean, fixed = flatten_and_clean(args.input, tmp)
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.wm.usd_import(filepath=clean, import_skeletons=False, import_blendshapes=False, import_cameras=False, import_lights=False)
    print("read in %.1f s; %d faces with a repeated corner mended" % (time.time() - start, fixed))
    bark_maps, bark_size = bark_set(args.bark, args.bark_size, os.path.splitext(args.output)[0]) if args.bark else ({}, (1.5, 1.5))
    out_base = os.path.splitext(args.output)[0]
    boxes, leaf_maps = leaf_atlas(args.leaf_atlas, args.leaf_texture_size, out_base, args.leaf_mean) if args.leaf_atlas else (None, {})

    # Every mesh placed in the evaluated scene, by prototype: instancer prototypes and the trunk alike.
    protos = {}
    for inst in bpy.context.evaluated_depsgraph_get().object_instances:
        if inst.object.type == "MESH":
            e = protos.setdefault(inst.object.original.data.name, {"mesh": inst.object.original.data, "m": []})
            e["m"].append(np.array(inst.matrix_world, np.float64))
    for e in protos.values():
        e["m"] = np.stack(e["m"])
        e["scale"] = float(np.mean(np.abs(np.linalg.det(e["m"][:, :3, :3])) ** (1 / 3)))
        names = [m.name if m else "" for m in e["mesh"].materials]
        e["leaf"] = [i for i, n in enumerate(names) if n.startswith("TwoSided")]
        e["wood"] = [i for i in range(max(1, len(names))) if i not in e["leaf"]]

    # Step 1: what each class holds before and after dropping small pieces, at full detail.
    source, instances = [0, 0], 0
    for e in protos.values():
        instances += len(e["m"])
        for cls in ("wood", "leaf"):
            part = part_mesh(e["mesh"], e[cls], 1) if e[cls] else None
            e[cls + "_full"] = None
            if part is None:
                continue
            p = Part(part)
            bpy.data.meshes.remove(part)
            source[cls == "leaf"] += len(p.tris) * len(e["m"])
            small = p.piece_sizes() * e["scale"] < args.min_size
            e[cls + "_full"] = (len(p.tris) - int(np.diff(p.tstart)[small].sum()), int((~small).sum()), p.area())
    wood = sum(e["wood_full"][0] * len(e["m"]) for e in protos.values() if e["wood_full"])
    leaf_tris = sum(e["leaf_full"][0] * len(e["m"]) for e in protos.values() if e["leaf_full"])
    leaves = sum(e["leaf_full"][1] * len(e["m"]) for e in protos.values() if e["leaf_full"])
    print("source: %d triangles (%d wood, %d leaf) in %d placed meshes" % (sum(source), source[0], source[1], instances))
    print("1. pieces under %.3f m dropped: %d triangles (%d wood, %d leaf), %d leaves" % (args.min_size, wood + leaf_tris, wood, leaf_tris, leaves))

    # Step 2: every prototype simplified once.
    wood_ratio = min(1.0, args.wood_share * args.triangles / max(wood, 1))
    # Single-use bole sections need a round cross section and intact UV seams.
    # The pruning step below still enforces the combined wood budget.
    unique = sum(e["wood_full"][0] for e in protos.values() if e["wood_full"] and len(e["m"]) == 1)
    trunk_ratio = min(1.0, args.wood_share * args.triangles * 0.22 / max(unique, 1))
    out_wood = {"position": [], "normal": [], "uv": [], "tris": [], "count": 0}
    out_leaf = {"position": [], "normal": [], "uv": [], "tris": [], "count": 0}
    wood_parts = []
    leaf_parts = []
    simplified = [0, 0]
    for e in protos.values():
        wood_positions = None
        for cls in ("wood", "leaf"):
            full = e[cls + "_full"]
            if full is None or full[1] == 0:
                continue
            ratio = wood_ratio if cls == "wood" else min(1.0, args.leaf_triangles * full[1] / max(full[0], 1))
            if cls == "wood" and args.prune_twigs and len(e["m"]) == 1:
                ratio = max(ratio, trunk_ratio)
            me = part_mesh(e["mesh"], e[cls], 1 if cls == "leaf" and boxes else ratio)
            p = Part(me)
            bpy.data.meshes.remove(me)
            p.keep(p.piece_sizes() * e["scale"] >= args.min_size)
            if p.pieces == 0:
                continue
            if cls == "wood":
                wood_positions = p.position
                wood_parts.append((e, p))
            else:
                stems = fit_leaves(p, boxes, wood_positions, rng, args.leaf_triangles) if boxes else None
                leaf_parts.append((e, p, full[2], stems))
            simplified[cls == "leaf"] += len(p.tris) * len(e["m"])
    print("2. prototypes simplified (wood to %.3f, leaves to about %d triangles each): %d triangles (%d wood, %d leaf)" % (wood_ratio, args.leaf_triangles, sum(simplified), simplified[0], simplified[1]))

    # Decimation cannot shrink disconnected twigs below one triangle each.
    # Rank in world metres before expanding repeated branch prototypes.
    budget = int(args.wood_share * args.triangles)
    if args.prune_twigs and simplified[0] > budget:
        sizes = np.concatenate([part.piece_sizes() * e["scale"] for e, part in wood_parts])
        costs = np.concatenate([np.diff(part.tstart) * len(e["m"]) for e, part in wood_parts])
        order = np.argsort(-sizes, kind="stable")
        keep_wood = np.zeros(len(order), dtype=bool)
        keep_wood[order] = np.cumsum(costs[order]) <= budget
        if not keep_wood.any():
            raise SystemExit("convert_tree: largest branch exceeds the wood budget")
        simplified[0] = int(costs[keep_wood].sum())
        pos = 0
        for e, part in wood_parts:
            end = pos + part.pieces
            part.keep(keep_wood[pos:end])
            pos = end
        print("wood after twig pruning:", simplified[0])
    if simplified[0] >= args.triangles and leaf_parts:
        raise SystemExit("convert_tree: no room for leaves, raise --triangles or use --prune-twigs")
    for e, part in wood_parts:
        if part.pieces:
            expand(part, e["m"], np.ones((len(e["m"]), part.pieces), bool), out_wood)

    # Step 3: leaves thinned to the budget left, survivors enlarged to keep the leaf area.
    keep = min(1.0, max(0, args.triangles - simplified[0]) / max(simplified[1], 1))
    pal_png, pal_uv = (None, None) if boxes else palette(args.leaf_colors, rng)
    for e, p, area, stems in leaf_parts:
        # shortcut: mean opaque fraction for broad leaves, measure per atlas for narrow foliage.
        coverage = 0.62 if stems is not None else 1.0
        p.scale_pieces(args.leaf_scale * np.sqrt(area / max(p.area(), 1e-12) / (coverage * keep)), stems)
        k = len(e["m"])
        kept = rng.random((k, p.pieces)) < keep
        expand(p, e["m"], kept, out_leaf, None if boxes else pal_uv[rng.integers(0, len(pal_uv), (k, p.pieces))])
    kept_leaves = sum(len(t) for t in out_leaf["tris"])
    print("3. leaves thinned to %.3f and enlarged %.2f times in size: %d triangles (%d wood, %d leaf)" % (keep, 1 / np.sqrt(keep), simplified[0] + kept_leaves, simplified[0], kept_leaves))

    # Blender's Z up to glTF's Y up, scaled to --height.
    turn = np.array([[1, 0, 0], [0, 0, 1], [0, -1, 0]], np.float64)
    for o in (out_wood, out_leaf):
        if o["tris"]:
            o["position"] = np.concatenate(o["position"]) @ turn.T
            o["normal"] = np.concatenate(o["normal"]) @ turn.T
            o["uv"] = np.concatenate(o["uv"])
            o["tris"] = np.concatenate(o["tris"])
            # Non-uniform spread changes the trunk and branches together. Transform
            # the normals by the inverse transpose before estimating bark repeats.
            if args.spread != 1:
                if not np.isfinite(args.spread) or args.spread <= 0:
                    raise SystemExit("convert_tree: --spread must be finite and positive")
                stretch = np.array([args.spread, 1, args.spread])
                o["position"] *= stretch
                o["normal"] /= stretch
                o["normal"] /= np.maximum(np.linalg.norm(o["normal"], axis=1, keepdims=True), 1e-9)
            if args.forked_crown:
                positions, normals, uv, triangles = [o["position"]], [o["normal"]], [o["uv"]], [o["tris"]]
                # Shorter co-dominant stems lean in different directions. Keep
                # bark, branches, leaf normals and their UVs in the same frame.
                for k, (yaw, tilt, height) in enumerate(((2.3, 0.34, 0.83), (-1.3, 0.29, 0.91)), 1):
                    c, s = np.cos(yaw), np.sin(yaw)
                    ct, st = np.cos(tilt), np.sin(tilt)
                    rotate = np.array([[c, 0, -s], [0, 1, 0], [s, 0, c]]) @ np.array([[ct, st, 0], [-st, ct, 0], [0, 0, 1]])
                    positions.append((o["position"] @ rotate.T) * height)
                    normals.append(o["normal"] @ rotate.T)
                    uv.append(o["uv"])
                    triangles.append(o["tris"] + k * len(o["position"]))
                for key, parts in zip(("position", "normal", "uv", "tris"), (positions, normals, uv, triangles)):
                    o[key] = np.concatenate(parts)
    top = max(o["position"][:, 1].max() for o in (out_wood, out_leaf) if len(o["tris"]))
    scale = args.height / top if args.height else 1.0
    repeats = 0
    if len(out_wood["tris"]):
        # The bark's own coordinates per metre, from texture area over surface area, sets the repeat.
        p, t = out_wood["position"][out_wood["tris"]] * scale, out_wood["uv"][out_wood["tris"]]
        # Calibrate bark repeats on the main stem. Small twigs often use
        # a separate UV density and dominate the total area of a tree.
        if args.prune_twigs:
            bole = (p[:, :, 1].min(axis=1) > 0.05) & (p[:, :, 1].max(axis=1) < 0.25 * top * scale)
            if bole.sum() >= 32:
                p, t = p[bole], t[bole]
                print("bark: %d lower stem triangles" % len(p))
        surface = np.linalg.norm(np.cross(p[:, 1] - p[:, 0], p[:, 2] - p[:, 0]), axis=1).sum()
        d1, d2 = t[:, 1] - t[:, 0], t[:, 2] - t[:, 0]
        per_metre = np.sqrt(np.abs(d1[:, 0] * d2[:, 1] - d1[:, 1] * d2[:, 0]).sum() / surface)
        if not np.isfinite(per_metre) or per_metre <= 0:
            raise SystemExit("convert_tree: invalid wood texture coordinates")
        out_wood["uv"] = out_wood["uv"] / (per_metre * np.array(bark_size)) * [1, -1]  # USD's t runs up the image, glTF's v down
        repeats = 1 / bark_size[1]
    primitives = [(m, o["position"] * scale - [0, args.sink, 0], o["normal"], o["uv"], o["tris"]) for m, o in ((0, out_wood), (1, out_leaf)) if len(o["tris"])]
    write_glb(args.output, primitives, bark_maps, leaf_maps, pal_png, args)
    print("wrote %s: %d triangles, %.1f m tall, %d bytes, bark repeating %.2f times a metre, %.1f s" % (
        args.output, sum(len(x[4]) for x in primitives), top * scale - args.sink, os.path.getsize(args.output), repeats, time.time() - start))


if __name__ == "__main__":
    main()
