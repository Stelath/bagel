"""Fit pigment to calibrated views of one head. No per-view texture or lighting is stored.

    appearance.py PERSON.gltf VIEWS.json MASKS.npz OUT.zones [--prior PREV.zones] VIEW=RENDER.png:TARGET.png ...

Use the camera and face masks from hair.py. Images must be aligned and at the camera resolution.
Leave highlights and occluders out of VIEW_face. Use --prior only when the render used those zones.
For strand tone instead, pass --groom INPUT.hair and replace OUT.zones with OUTPUT.hair.
"""
import argparse
import json
import sys
from pathlib import Path

import numpy as np
from scipy import ndimage
from scipy.spatial import cKDTree
from PIL import Image

import compare


# Log attenuation per unit melanin, blood and yellow pigment, as in skin.zig.
absorption = np.array([[0.75, 0.05, 0], [1, 0.62, 0.05], [1.25, 0.5, 0.6]])
side = 256


def fit(samples, size=side):
    """Estimate one smooth field across views, regularizing poorly observed and correlated pigments."""
    accum = np.zeros((size, size, 4))
    samples = list(samples)
    totals = np.asarray([weight.sum() for _, _, weight in samples])
    if not np.any(totals > 0):
        return accum[:, :, :3]
    # Let a dense frontal view carry more evidence without drowning out the profile.
    mean = totals[totals > 0].mean()
    for (uv, change, weight), total in zip(samples, totals):
        if total == 0:
            continue
        weight = weight * np.sqrt(mean / total)
        x, y = (np.clip(uv, 0, 1) * (size - 1)).T
        for i in [np.floor(x), np.floor(x) + 1]:
            for j in [np.floor(y), np.floor(y) + 1]:
                w = weight * (1 - abs(i - x)) * (1 - abs(j - y))
                np.add.at(accum, (j.astype(int).clip(0, size - 1), i.astype(int).clip(0, size - 1)), np.c_[change * w[:, None], w])
    v = ndimage.gaussian_filter(accum, (0.68, 0.68, 0))
    gain = v[:, :, :3] / (v[:, :, 3:] + 2.0)
    coeff = np.linalg.solve(absorption.T @ absorption + 0.085 * np.eye(3), absorption.T).T
    return np.clip(1.22 * gain @ coeff, [-0.22, -0.32, -0.26], [0.36, 0.32, 0.26])


def surface_depth(view, surfaces):
    """Nearest skin or clothing sample, including triangle interiors between projected vertices."""
    w, h = view.size
    _, depth = view.draw(part[:2] for part in surfaces)
    return depth.reshape(h, compare.fine, w, compare.fine).min(axis=(1, 3))


def strands(view, surfaces, hair, count):
    """Foremost strand and distance in mm at each pixel. A ribbon has two vertices per node."""
    p, uv = hair
    roots = np.flatnonzero((uv[:, 1] == 0) & (uv[:, 0] > 0.18))[::2]
    if len(roots) != count or not count:
        raise ValueError("use the groom baked into this mesh")
    p = (p[roots[0]::2] + p[roots[0] + 1::2]) * 0.5
    strand = np.repeat(np.arange(count), np.diff(np.r_[roots, len(uv)]) // 2)
    step = np.linalg.norm(np.diff(p, axis=0), axis=1)
    length = np.r_[0., np.cumsum(np.where(np.diff(strand), 0, step))]
    length = 1000 * (length - length[(roots - roots[0]) // 2][strand])
    w, h = view.size
    buffer = np.full(w * h, np.iinfo(np.int64).max)

    def splat(points, owner):
        x, y, z = points.T
        x, y = np.floor(x + 0.5).astype(int), np.floor(y + 0.5).astype(int)
        use = (x >= 0) & (x < w) & (y >= 0) & (y < h) & (z > 0)
        depth = (z[use] * 1e6).astype(np.int64)
        np.minimum.at(buffer, y[use] * w + x[use], depth * 256 * (count + 1) + owner[use])

    depth = surface_depth(view, surfaces).ravel()
    covered = np.isfinite(depth)
    buffer[covered] = (depth[covered] * 1e6).astype(np.int64) * 256 * (count + 1)
    projected = view.put(p)
    in_front = projected[:, 2] > 0
    segments = np.flatnonzero((np.diff(strand) == 0) & in_front[:-1] & in_front[1:])
    for start in range(0, len(segments), 32768):
        i = segments[start:start + 32768]
        a, delta = projected[i], projected[i + 1] - projected[i]
        steps = np.ceil(abs(delta[:, :2]).max(1)).clip(1, 150).astype(int)
        row = np.repeat(np.arange(len(i)), steps)
        t = (np.arange(len(row)) - (steps.cumsum() - steps)[row]) / steps[row]
        # Interpolate in screen space for pixel coverage, in object space for depth and pigment.
        sample = a[row] + delta[row] * t[:, None]
        z = a[row, 2]
        along = t * z / (z + (1 - t) * delta[row, 2])
        sample[:, 2] = z + along * delta[row, 2]
        arc = np.rint(length[i[row]] + along * step[i[row]] * 1000).clip(0, 180).astype(np.int64)
        splat(sample, strand[i[row]] + 1 + arc * (count + 1))
    buffer[buffer == np.iinfo(np.int64).max] = 0
    packed = buffer.reshape(h, w)
    return (packed % (count + 1) - 1).astype(np.int32), ((packed // (count + 1)) % 256).astype(np.uint8)


def recolor(raw, observations):
    """Fit a gradual change along each shaft. Unseen hairs borrow from nearby guides."""
    if len(raw) < 16:
        raise ValueError("truncated groom")
    version, count, steps = map(int, np.frombuffer(raw, "<u4", 3, 4))
    if raw[:4] != b"BHAR" or version not in (1, 2, 3) or not 2 <= steps <= 64 or not 1 <= count <= 2**22 or len(raw) != 16 + count * (8 + steps * 6):
        raise ValueError("invalid groom")
    fields = np.frombuffer(raw, "<f4", count * 2, 16).reshape(count, 2)
    bands = np.frombuffer(raw, "u1", count * 8, 16).reshape(count, 8)[:, 4:]
    tone = fields[:, 1:] if version == 1 else bands / 255.
    if not ((fields[:, 0] > 0) & (fields[:, 0] < 0.01)).all() or not ((tone >= 0) & (tone <= 1)).all():
        raise ValueError("invalid width or tone")
    paths = np.frombuffer(raw, "<i2", offset=16 + 8 * int(count)).reshape(count, steps, 3) / 50
    sums, weights = np.zeros((count, 4)), np.zeros((count, 4))
    for ids, mm, difference in observations(count):
        t = np.minimum(mm / 60., 3)
        for k in range(4):
            weight = np.maximum(0, 1 - abs(t - k))
            sums[:, k] += np.bincount(ids, weight * difference, minlength=count)
            weights[:, k] += np.bincount(ids, weight, minlength=count)
    if not weights.any():
        raise ValueError("no visible strands in masks")
    guides = paths[:, np.rint(np.array([0, 6, 10, 17]) * (steps - 1) / 31).astype(int)]
    tree = cKDTree((guides * np.array([1, 0.65, 0.35, 0.2])[None, :, None]).reshape(count, -1))
    d, j = tree.query(tree.data, np.arange(1, min(28, int(count)) + 1))
    w = np.exp(-(d / 5)**2)
    mean = np.empty_like(sums)
    for k in range(4):
        mean[:, k] = (sums[j, k] * w).sum(1) / ((weights[j, k] * w).sum(1) + 4)
    offset = (sums + 4 * mean) / (weights + 4)
    if version == 3:
        tone = 2 * tone - 0.5
    adjusted = tone + 0.74 * offset + 0.30 * mean
    # Recenter existing colours before expanding the range so neutral strands keep their pigment.
    wide = version == 3 or np.any((adjusted < 0) | (adjusted > 1))
    if wide:
        adjusted = (adjusted + 0.5) / 2
    bands[:] = np.rint(255 * np.clip(adjusted, 0, 1))
    raw[4] = 3 if wide else 2


def image(path, view):
    with Image.open(path) as im:
        if im.size != tuple(view.size):
            raise ValueError("camera and picture sizes differ")
        return (np.asarray(im.convert("RGB"), float) / 255)**2.2


def visible_skin(view, parts, mask):
    points, _, uv, normals = parts["face"]
    w, h = view.size
    if mask.shape != (h, w):
        raise ValueError("camera and mask sizes differ")
    q = points - view.at
    cosine = -(normals * q).sum(1) / np.maximum(np.linalg.norm(q, axis=1), 1e-8)
    u, v, z = view.put(points).T
    x, y = np.floor(u + 0.5).astype(int), np.floor(v + 0.5).astype(int)
    i = np.flatnonzero((cosine > 0.27) & (z > 0) & (x >= 0) & (x < w) & (y >= 0) & (y < h))
    depth = surface_depth(view, parts.values())
    visible = ndimage.binary_erosion(mask, iterations=5)
    i = i[visible[y[i], x[i]] & (np.abs(z[i] - depth[y[i], x[i]]) < 0.0012)]
    # Fine eyelid topology would otherwise get many more votes than the adjacent cheek.
    _, unique = np.unique((y[i] // 2) * w + x[i] // 2, return_index=True)
    i = i[unique]
    return x[i], y[i], uv[i], cosine[i]**2


def observe(view, parts, mask, pair):
    x, y, uv, weight = visible_skin(view, parts, mask)
    ours, target = pair
    change = np.log((0.026 + ours[y, x]) / (0.026 + target[y, x]))
    return uv, np.clip(change, -0.55, 0.55), weight


def check():
    uv = np.full((200, 2), 0.5)
    sample = uv, np.tile(absorption[:, 0] * 0.1, (len(uv), 1)), np.ones(len(uv))
    field = fit([sample])
    assert np.isfinite(field).all() and field[128, 128, 0] > 0.06 and not field[0, 0].any()
    assert np.allclose(fit([sample, (uv, -sample[1], sample[2])]), 0)
    assert np.array_equal(fit([sample, (uv, sample[1], np.zeros(len(uv)))]), field)
    dense = (uv, -sample[1], 4 * sample[2])
    ratio = fit([sample, dense])[128, 128, 0] / field[128, 128, 0]
    assert -0.36 < ratio < -0.32
    raw = bytearray(b"BHAR" + np.array([1, 1, 2], "<u4").tobytes() + np.array([0.00007, 0.5], "<f4").tobytes() + bytes(12))
    recolor(raw, lambda n: [(np.zeros(3, int), np.array([0,60,180]), np.array([0.3,0,-0.3]))])
    assert raw[4] == 2 and raw[20] > raw[21] == raw[22] > raw[23]
    unchanged = bytes(raw)
    recolor(raw, lambda n: [(np.zeros(3, int), np.zeros(3), np.zeros(3))])
    assert raw == unchanged
    recolor(raw, lambda n: [(np.zeros(100, int), np.zeros(100), np.ones(100))])
    assert raw[4] == 3 and raw[20] > 192 and abs(2 * raw[21] - 127.5 - unchanged[21]) <= 1
    unchanged = bytes(raw)
    recolor(raw, lambda n: [(np.zeros(3, int), np.zeros(3), np.zeros(3))])
    assert raw == unchanged
    view = compare.View([50, 50], 0.5, dict(at=[0,0,1], way=[0,0,-1], up=[0,1,0]), np.zeros(3))
    strand = (np.array([[-0.09, 0, 0]] * 2 + [[0.09, 0, 0]] * 2), np.array([[0.3, 0]] * 2 + [[0.3, 1]] * 2))
    patch = np.array([[-.037, -.021, .1], [.037, -.021, .1], [.037, .021, .1], [-.037, .021, .1]])
    tris = np.array([[0, 1, 2], [2, 3, 0]])
    index, mm = strands(view, [(patch, tris)], strand, 1)
    assert (index[25, 21:29] == -1).all() and index[25, 18] == 0 and 1 < mm[25, 18] < 30
    back = patch.copy()
    back[:, 2] = -0.1
    assert (strands(view, [(back, tris)], strand, 1)[0][25, 21:29] == 0).all()
    assert (strands(view, [(back, tris), (patch, tris)], strand, 1)[0][25, 21:29] == -1).all()
    # The slanted strand is 704.93 mm deep at the projected midpoint, just ahead of the other.
    z = np.array([.698, .712, .70496, .70496])
    x = np.array([-.25, 1.25] * 2)
    p = view.at + z[:, None] * (view.w + x[:, None] * view.r / view.f)
    uv = np.array([[.3, 0], [.3, 1]] * 2)
    crossing = p.repeat(2, axis=0), uv.repeat(2, axis=0)
    ids, mm = strands(view, [], crossing, 2)
    assert ids[25, 25] == 0 and mm[25, 25] == 9
    white = np.ones((50, 50, 3))
    face = np.vstack([back, [0., 0., -.1]])
    fan = np.array([[0, 1, 4], [1, 2, 4], [2, 3, 4], [3, 0, 4]])
    parts = {"face": (face, fan, np.full((5, 2), .5), np.tile([0., 0., 1.], (5, 1)))}
    visible = np.ones((50, 50), bool)
    change = observe(view, parts, visible, (white, white / 2))[1]
    assert len(change) > 0 and np.all(change > 0)
    parts["occluder"] = (patch * [2, 2, 1], tris)
    assert not len(observe(view, parts, visible, (white, white / 2))[0])


if __name__ == "__main__":
    if len(sys.argv) == 1:
        check()
        raise SystemExit
    cli = argparse.ArgumentParser(description=__doc__)
    for name in ("person", "views", "masks", "output"):
        cli.add_argument(name)
    mode = cli.add_mutually_exclusive_group()
    mode.add_argument("--prior")
    mode.add_argument("--groom")
    cli.add_argument("pictures", nargs="+")
    args = cli.parse_args()
    cameras = json.load(open(args.views))
    masks = np.load(args.masks)
    parts, eyes = compare.read(args.person, attributes=["hair"] if args.groom else ["face"])
    if args.groom:
        hair = parts.pop("hair")

    def samples_for(count=None):
        for spec in args.pictures:
            name, pair = spec.split("=", 1)
            view = compare.View(cameras["size"], cameras["fov"], cameras["views"][name], eyes.mean(0))
            rgb = [image(path, view) for path in pair.split(":", 1)]
            mask = masks[name + "_face"].astype(bool)
            if count is None:
                yield observe(view, parts, mask, rgb)
            else:
                owners, mm = strands(view, parts.values(), hair, count)
                use = (owners >= 0) & ndimage.binary_erosion(~(mask | masks[name + "_wall"]), iterations=5)
                a, b = [np.log(0.012 + x @ [0.2126, 0.7152, 0.0722]) for x in rgb]
                yield owners[use], mm[use], ndimage.gaussian_filter(b - a, 2)[use]

    if args.groom:
        raw = bytearray(Path(args.groom).read_bytes())
        recolor(raw, samples_for)
        Path(args.output).write_bytes(raw)
        raise SystemExit
    samples = list(samples_for())
    if not any(len(s[0]) for s in samples):
        cli.error("no visible skin in the masks")
    field = fit(samples)
    if args.prior:
        prior = np.fromfile(args.prior, "i1").reshape(side, side, 3) / 255
        field = np.clip(prior + 0.92 * field, [-0.32, -0.34, -0.35], [0.48, 0.43, 0.38])
    np.round(field * 255).astype("i1").tofile(args.output)
