"""Carves the places' rock into game models: the falls' tufa cliff in pieces, its wet boulders, the beach's angular ones,
and the headland's slabs and blocks. Shapes and colours come from noise; the grain of the stone and the moss come from
scanned surfaces in the folder of models, listed in README.md. It also lays scanned grain into the sand of tools/sand.zig.

blender -b -P tools/carve_rocks.py -- "$HOME/3D Assets" [name...]: writes converted/places/<name>.glb, all or those named,
and the images of the grounds `sand` and `crust`.
"""
import glob
import json
import os
import struct
import subprocess
import sys
import tempfile
import zlib

import bpy
import numpy as np

F = np.float32


# Noise: value noise of 2 or 3 coordinates, about -1 to 1, and its octaves.
def lattice(seed, *cell):
    h = np.full(cell[0].shape, seed * 0x9E3779B1 & 0xFFFFFFFF, np.uint32)
    for c, k in zip(cell, (0x8DA6B343, 0xD8163841, 0xCB1AB31F)):
        h ^= c.astype(np.int64).astype(np.uint32) * np.uint32(k)
        h ^= h >> np.uint32(15)
        h *= np.uint32(0x2C1B3C6D)
    h ^= h >> np.uint32(12)
    h *= np.uint32(0x297A2D39)
    h ^= h >> np.uint32(15)
    return (h >> np.uint32(8)).astype(F) * F(2 / (1 << 24)) - F(1)


def noise(seed, *p):
    p = [np.asarray(x, F) for x in np.broadcast_arrays(*p)]
    base = [np.floor(x) for x in p]
    t = [x - b for x, b in zip(p, base)]
    t = [x * x * x * (x * (x * 6 - 15) + 10) for x in t]
    total = 0
    for corner in range(1 << len(p)):
        w = 1
        cell = []
        for i in range(len(p)):
            on = corner >> i & 1
            w = w * (t[i] if on else 1 - t[i])
            cell.append(base[i] + on)
        total = total + w * lattice(seed, *cell)
    return total


def fbm(seed, octaves, *p, gain=0.5):
    total, amp, norm = 0, 1.0, 0.0
    for o in range(octaves):
        total = total + amp * noise(seed + o, *[x * (2.03**o) for x in p])
        norm += amp
        amp *= gain
    return total / norm * 1.6


def ribs(n):
    """Rounded ribs with creases between them, 0 to 1."""
    return np.sqrt(1 - (1 - np.clip(1.5 * np.abs(n), 0, 1)) ** 2)


def step(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def lerp(a, b, t):
    return a + (b - a) * t


# Files.
def picture(path, linear=False):
    """An image, from sRGB unless `linear`, and a repeating bilinear lookup in repeats."""
    image = bpy.data.images.load(path)
    image.colorspace_settings.name = "Non-Color"
    w, h = image.size
    px = np.empty(w * h * image.channels, F)
    image.pixels.foreach_get(px)
    px = px.reshape(h, w, -1)[::-1, :, :3]
    bpy.data.images.remove(image)
    px = px[: h // 2 * 2, : w // 2 * 2].reshape(h // 2, 2, w // 2, 2, 3).mean((1, 3)) if w > 2048 else px
    if linear:
        return px
    return np.where(px <= 0.04045, px / 12.92, ((px + 0.055) / 1.055) ** 2.4).astype(F)


def look(image, u, v):
    h, w = image.shape[:2]
    x, y = u * w, v * h
    x0, y0 = np.floor(x), np.floor(y)
    tx, ty = (x - x0)[..., None], (y - y0)[..., None]
    x0, y0 = x0.astype(int), y0.astype(int)
    a = lerp(image[y0 % h, x0 % w], image[y0 % h, (x0 + 1) % w], tx)
    return lerp(a, lerp(image[(y0 + 1) % h, x0 % w], image[(y0 + 1) % h, (x0 + 1) % w], tx), ty)


def png(rgb):
    h, w = rgb.shape[:2]
    raw = np.zeros((h, 1 + 3 * w), np.uint8)
    raw[:, 1:] = rgb.reshape(h, -1)
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw.tobytes(), 3)) + chunk(b"IEND", b"")


def srgb(x):
    x = np.clip(x, 0, 1)
    return np.round(255 * np.where(x <= 0.0031308, x * 12.92, 1.055 * x ** (1 / 2.4) - 0.055)).astype(np.uint8)


def write(path, parts):
    """`parts`: (positions, normals, uvs or None, triangles, material), a material (colour, normal, roughness) images or a colour."""
    views, accessors, prims, materials, images, blob = [], [], [], [], [], bytearray()

    def view(data):
        views.append({"buffer": 0, "byteOffset": len(blob), "byteLength": len(data)})
        blob.extend(data + b"\0" * (-len(data) % 4))
        return len(views) - 1

    def accessor(a, kind, component):
        d = {"bufferView": view(a.tobytes()), "componentType": component, "count": len(a), "type": kind}
        if kind == "VEC3":
            d |= {"min": a.min(0).tolist(), "max": a.max(0).tolist()}
        accessors.append(d)
        return len(accessors) - 1

    for p, n, uv, tri, material in parts:
        attributes = {"POSITION": accessor(p.astype("<f4"), "VEC3", 5126), "NORMAL": accessor(n.astype("<f4"), "VEC3", 5126)}
        if uv is not None:
            attributes["TEXCOORD_0"] = accessor(uv.astype("<f4"), "VEC2", 5126)
            first = len(images)
            images += [{"mimeType": "image/png", "bufferView": view(png(m))} for m in material]
            t = lambda k: {"index": first + k}
            materials.append({"pbrMetallicRoughness": {"baseColorTexture": t(0), "metallicRoughnessTexture": t(2), "metallicFactor": 0}, "normalTexture": t(1)})
        else:
            materials.append({"pbrMetallicRoughness": {"baseColorFactor": [*material, 1], "roughnessFactor": 0.8, "metallicFactor": 0}})
        prims.append({"attributes": attributes, "indices": accessor(tri.astype("<u4").ravel(), "SCALAR", 5125), "material": len(materials) - 1})
    doc = {"asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [0]}], "nodes": [{"mesh": 0}], "meshes": [{"primitives": prims}], "materials": materials, "textures": [{"source": i} for i in range(len(images))], "images": images, "accessors": accessors, "bufferViews": views, "buffers": [{"byteLength": len(blob)}]}
    if not images:
        del doc["images"], doc["textures"]
    head = json.dumps(doc).encode()
    head += b" " * (-len(head) % 4)
    with open(path, "wb") as f:
        f.write(struct.pack("<4sII", b"glTF", 2, 28 + len(head) + len(blob)) + struct.pack("<I4s", len(head), b"JSON") + head + struct.pack("<I4s", len(blob), b"BIN\0") + blob)
    print(f"{path}: {sum(len(t) for *_, t, _ in parts)} triangles, {os.path.getsize(path) >> 20} MB", flush=True)


# Shared by the sheets: a grid of points, rows down the image, columns along it.
def grid_triangles(rows, columns, base=0):
    i = (np.arange(rows - 1)[:, None] * columns + np.arange(columns - 1)).ravel() + base
    return np.concatenate([np.stack([i, i + 1, i + columns], 1), np.stack([i + 1, i + columns + 1, i + columns], 1)])


def grid_normals(p):
    n = np.cross(np.gradient(p, axis=1), np.gradient(p, axis=0))
    return n / np.maximum(np.linalg.norm(n, axis=-1, keepdims=True), 1e-9)


def enlarge(a, rows, columns):
    """`a`, whose first and last samples lie on the image's edges, at each texel's centre."""
    r = np.clip((np.arange(rows) + 0.5) / rows * (a.shape[0] - 1), 0, a.shape[0] - 1.001)
    c = np.clip((np.arange(columns) + 0.5) / columns * (a.shape[1] - 1), 0, a.shape[1] - 1.001)
    r0, c0 = r.astype(int), c.astype(int)
    tr, tc = (r - r0).astype(F)[:, None], (c - c0).astype(F)[None]
    if a.ndim == 3:
        tr, tc = tr[..., None], tc[..., None]
    a = a.astype(F)
    top = lerp(a[r0][:, c0], a[r0][:, c0 + 1], tc)
    return lerp(top, lerp(a[r0 + 1][:, c0], a[r0 + 1][:, c0 + 1], tc), tr)


def stone_look(p, n, relief, scan, across=3.1):
    """The scanned rock's colour over its mean at points `p`, from the three axes, and a height in metres from it and noise."""
    out = 0
    w = np.abs(n) ** 4
    w /= w.sum(-1, keepdims=True)
    for axis, (a, b) in enumerate(((2, 1), (0, 2), (0, 1))):
        u, v = p[..., a], -p[..., b]
        # Two turned repeats of unlike size, swapped by noise, hide the scan's own.
        swap = step(-0.15, 0.15, noise(90 + axis, u / 1.7, v / 1.7))[..., None]
        out = out + w[..., axis : axis + 1] * lerp(look(scan, u / across, v / across), look(scan, (0.8 * u - 0.6 * v) / (0.74 * across) + 0.37, (0.6 * u + 0.8 * v) / (0.74 * across)), swap)
    out = out / scan.mean((0, 1))
    grain = noise(95, p[..., 0] * 23, p[..., 1] * 23, p[..., 2] * 23) + 0.6 * noise(96, p[..., 0] * 51, p[..., 1] * 51, p[..., 2] * 51)
    return out, relief * (0.75 * out.mean(-1) + 0.2 * grain)


def normal_map(h, p, strength=1.0):
    """From heights `h` in metres over points `p`."""
    du = np.linalg.norm(np.gradient(p, axis=1), axis=-1)
    dv = np.linalg.norm(np.gradient(p, axis=0), axis=-1)
    x = -strength * np.gradient(h, axis=1) / np.maximum(du, 1e-4)
    y = strength * np.gradient(h, axis=0) / np.maximum(dv, 1e-4)
    z = 1 / np.sqrt(1 + x * x + y * y)
    return np.round(255 * np.clip(np.stack([x * z, y * z, z], -1) * 0.5 + 0.5, 0, 1)).astype(np.uint8)


def grey(x):
    return np.repeat(np.round(255 * np.clip(x, 0, 1)).astype(np.uint8)[..., None], 3, -1)


def blur(a, radius):
    for axis in (0, 1):
        k = np.exp(-0.5 * (np.arange(-2 * radius, 2 * radius + 1) / radius) ** 2)
        pad = [(0, 0), (0, 0)]
        pad[axis] = (2 * radius, 2 * radius)
        a = np.apply_along_axis(lambda x: np.convolve(x, k / k.sum(), "valid"), axis, np.pad(a, pad, "edge"))
    return a


# The falls' cliff. As tools/sites/falls.zig has them: the lip, and heights over the sea.
LIP = np.array([(60, 14), (30, 22), (13, 28), (5, 33), (-3, 41), (-9, 51), (-14, 61), (-19, 72), (-16, 84), (0, 110)], float)
FLOOR, TOP = 5.0, 19.2
CELL = 0.06
PIECES = 8
START, PIECE, LAP = 28.0, 13.0, 8  # metres along the lip, and cells
# Aprons of tufa that falling water has built out from the wall: metres right and ahead, height over the floor, reach, half width.
APRONS = [(2.8, 35.2, 6.6, 1.0, 0.30), (-2.0, 40.0, 7.2, 1.1, 0.32), (-6.4, 46.7, 3.6, 0.8, 0.4), (-10.4, 54.0, 5.0, 0.9, 0.5), (-14.6, 62.2, 7.6, 1.1, 1.2), (9.4, 30.2, 1.2, 0.9, 1.0), (12.4, 28.4, 1.0, 0.8, 0.9)]


def along_lip():
    d = np.r_[0, np.cumsum(np.hypot(*np.diff(LIP, axis=0).T))]
    s = np.arange(0, d[-1], CELL)
    p = np.stack([np.interp(s, d, LIP[:, k]) for k in (0, 1)], 1)
    r = int(1.6 / CELL)
    k = np.exp(-0.5 * (np.arange(-3 * r, 3 * r + 1) / r) ** 2)
    pad = lambda x: np.r_[2 * x[0] - x[3 * r : 0 : -1], x, 2 * x[-1] - x[-2 : -3 * r - 2 : -1]]
    p = np.stack([np.convolve(pad(p[:, i]), k / k.sum(), "valid") for i in (0, 1)], 1)
    t = np.gradient(p, axis=0)
    t /= np.linalg.norm(t, axis=1, keepdims=True)
    return s, p, np.stack([-t[:, 1], t[:, 0]], 1)


def cliff(names):
    s, lip, out = along_lip()
    keep = (s >= START) & (s <= START + PIECES * PIECE + 12 * CELL)
    s, lip, out = s[keep], lip[keep], out[keep]
    n = len(s)
    # How deep the hollow is, deepest on the right where the photo is blackest, and how the mat over it wanders.
    where = np.interp(s, [28, 45, 52, 58, 64, 72, 84, 95, 104, 132], [1.8, 2.6, 3.1, 2.9, 2.0, 1.9, 1.6, 1.2, 1.6, 1.2])
    hollow = np.clip(where + 0.5 * noise(1, s / 5.1, s * 0), 0.7, 3.2)
    mat = 0.55 * noise(2, s / 3.7, s * 0) + 0.3 * noise(3, s / 1.3, s * 0)
    thick = 0.9 + 0.35 * noise(4, s / 2.9, s * 0)
    # The profile, metres out from the lip and up, from the back of the cap over the rim and down the wall.
    o = np.stack([s * 0 - 7.5, s * 0 - 5.2, s * 0 - 2.5, mat - 0.5, mat, mat - 0.15, -0.55 * hollow, -hollow, -hollow - 0.1, -0.8 * hollow, -0.5 * hollow, -0.25 * hollow + 0.3, 0 * s + 0.4])
    y = np.stack([s * 0 + TOP - 0.8, s * 0 + TOP + 0.12, s * 0 + TOP + 0.12, s * 0 + TOP, TOP - 0.4 * thick, TOP - thick, TOP - thick - 0.7, TOP - thick - 2.0, s * 0 + 13.4, s * 0 + 10.6, s * 0 + 7.8, s * 0 + FLOOR, s * 0 + FLOOR - 1.4])
    length = np.r_[0, np.cumsum(np.hypot(np.diff(o, axis=0), np.diff(y, axis=0)).mean(1))]
    rows = int(length[-1] / CELL)
    q = np.linspace(0, length[-1], rows)
    k = np.clip(np.searchsorted(length, q, "right") - 1, 0, len(length) - 2)
    t = ((q - length[k]) / (length[k + 1] - length[k]))[:, None]
    o, y = lerp(o[k], o[k + 1], t), lerp(y[k], y[k + 1], t)
    o, y = (np.apply_along_axis(lambda x: np.convolve(np.pad(x, 6, "edge"), np.ones(13) / 13, "valid"), 0, a) for a in (o, y))
    S = np.broadcast_to(s, o.shape)
    wall = step(length[4], length[6] + 0.6, q)[:, None]  # 0 on the cap, 1 down the face
    # The aprons, ribs fanning out from their tops.
    apron = np.zeros_like(o)
    for right, ahead, high, reach, wide in APRONS:
        at = s[np.argmin(np.hypot(lip[:, 0] - right, lip[:, 1] - ahead))]
        down = np.clip((FLOOR + high - y) / high, 0, 1.2)
        # They lean, their feet to the left of their tops.
        side = (S - at - 0.22 * high * (down - 0.5) + 0.35 * noise(6, y / 1.9, S * 0 + at)) / (wide * (0.65 + 0.4 * down))
        apron = np.maximum(apron, (reach * down**0.75 + 0.55 * hollow * step(0, 0.35, down)) * np.exp(-(np.abs(side) ** 2.4)))
    o = o + apron * wall
    base = np.stack([lip[:, 0] + out[:, 0] * o, y, -(lip[:, 1] + out[:, 1] * o)], -1).astype(F)
    normal = grid_normals(base)
    # Curtains: ribs down the face, in tiers that swell towards their lower edge and are cut back under it.
    X, Y, Z = base[..., 0], base[..., 1], base[..., 2]
    wander = 0.9 * noise(10, S / 2.7, Y / 3.4)
    curtain = 0.62 * ribs(noise(11, S / 1.25 + wander, Y / 11)) + 0.24 * ribs(noise(12, S / 0.42 + 1.6 * wander, Y / 4.2)) + 0.07 * ribs(noise(13, S / 0.15 + 3 * wander, Y / 1.7))
    fall = Y / 2.9 + 1.5 * noise(14, S / 1.5, Y * 0) + 0.8 * noise(15, S / 0.5, Y * 0)
    rest = 1 - (fall - np.floor(fall))  # 0 at a tier's top, 1 at its lower edge
    hung = step(-0.25, 0.35, noise(16, S / 2.2, np.floor(fall) * 7.3))
    tiers = 0.62 * hung * rest**1.4 * step(1.0, 0.93, rest)
    lumps = 0.34 * fbm(17, 4, X / 1.5, Y / 1.1, Z / 1.5) + 0.10 * fbm(21, 3, X / 0.33, Y / 0.28, Z / 0.33)
    holes = -0.7 * step(6.5, 9, Y) * step(0.3, 0.62, fbm(24, 3, X / 1.25, Y / 0.9, Z / 1.25)) * (1 - step(0.3, 1.2, apron))
    relief = wall * (curtain - 0.6 + tiers + lumps + holes) + (1 - wall) * 0.10 * fbm(27, 3, X / 1.1, Y / 1.1, Z / 1.1)
    # Nothing may reach back to the ground's own step, 3.6 m behind the lip.
    p = base + normal * relief[..., None]
    behind = -((p[..., 0] - lip[:, 0]) * out[:, 0] + (-p[..., 2] - lip[:, 1]) * out[:, 1])
    over = np.maximum(behind - 3.0, 0) * wall
    push = over - 0.4 * (1 - np.exp(-over / 0.4))
    p[..., 0] += out[:, 0] * push
    p[..., 2] -= out[:, 1] * push
    normal = grid_normals(p)
    cavity = np.clip((relief - blur(relief, 7)) / 0.22, -1, 1)
    depth = step(0.6, 2.8, behind) * wall
    per = int(round(PIECE / CELL))
    for piece in range(PIECES):
        name = f"rock_cliff_{piece}"
        if names and name not in names:
            continue
        # They overlap by a few columns: each is simplified alone, so edges that only met would come apart.
        c = slice(piece * per, piece * per + per + 1 + LAP)
        side = 2048
        big = lambda a: enlarge(a[:, c], side, side)
        P, N = big(p), big(normal)
        N /= np.linalg.norm(N, axis=-1, keepdims=True)
        stone, h = stone_look(P, N, 0.03, ROCK)
        ss, yy = big(S), P[..., 1]
        # Threads of tufa and moss running down the face.
        thread = noise(30, ss * 17 + 2 * noise(31, ss * 1.3, yy / 1.1), yy * 1.1) + 0.7 * noise(32, ss * 39 + 3 * noise(33, ss * 2, yy / 0.7), yy * 2.3)
        W = big(np.broadcast_to(wall, o.shape))
        h = h + 0.012 * W * thread
        streak = fbm(34, 4, ss / 0.8, yy / 5.5)
        apr, dep, cav = big(step(0.1, 1.6, apron)), big(depth), big(cavity)
        ochre = np.clip(step(0.0, 0.8, streak + 0.25 * apr - 0.45 * dep + 0.25 * thread) * (0.5 + 0.4 * apr), 0, 1)[..., None]
        colour = lerp(np.array([0.098, 0.061, 0.036]), np.array([0.205, 0.110, 0.038]), ochre) * stone * (1 + 0.28 * thread * W)[..., None]
        wet = np.clip(0.75 * dep + step(0.05, 0.7, fbm(38, 3, ss / 1.1 + 9, yy / 7)) * (1 - 0.8 * ochre[..., 0]), 0, 1)
        colour = colour * lerp(1, np.array([0.34, 0.29, 0.26]), wet[..., None]) * (0.92 + 0.42 * cav)[..., None]
        up = N[..., 1]
        green = 0.85 * step(0.5, 0.95, up + 0.5 * fbm(41, 4, ss / 0.45, yy / 1.6) - 0.25 * dep)
        green = np.maximum(green, 1 - big(np.broadcast_to(step(length[4] - 0.3, length[5] + 0.5, q)[:, None], o.shape)))
        green = np.maximum(green, 0.7 * step(0.45, 0.85, fbm(45, 4, ss / 0.55, yy / 2.4)) * (1 - 0.9 * dep) * step(6, 9, yy))[..., None]
        moss = look(MOSS, P[..., 0] / 1.9 + 0.3 * yy, P[..., 2] / 1.9) * 1.5
        colour = lerp(colour, moss, green)
        h = h + 0.02 * green[..., 0] * (moss.mean(-1) / MOSS_MEAN.mean() - 1)
        rough = lerp(lerp(0.86, 0.55, wet), 0.95, green[..., 0]) + 0.08 * (stone.mean(-1) - 1)
        at = np.array([lip[c, 0].mean(), 0, -lip[c, 1].mean()], F)
        uv = np.stack(np.meshgrid(np.linspace(0, 1, per + 1 + LAP), np.linspace(0, 1, rows)), -1)
        flat = lambda a: a.reshape(-1, a.shape[-1])
        parts = [(flat(p[:, c]) - at, flat(normal[:, c]), flat(uv), grid_triangles(rows, per + 1 + LAP), (srgb(colour), normal_map(h, P), grey(rough)))]
        parts.append(roots(np.random.default_rng(100 + piece), p[:, c] - at, normal[:, c], int(np.searchsorted(q, length[5])), rows))
        write(f"{PLACES}/{name}.glb", parts)
        print(f'    .{{ {at[0]:.2f}, {-at[2]:.2f} }}, // {name}', flush=True)


def tubes(lines, sides=5):
    """(points, radii) each, as one mesh of open tubes."""
    ps, ns, ts, count = [], [], [], 0
    a = np.arange(sides + 1) / sides * 2 * np.pi
    for line, radius in lines:
        d = np.gradient(line, axis=0)
        d /= np.linalg.norm(d, axis=1, keepdims=True)
        x = np.cross(d, [0.31, 0.2, 0.93])
        x /= np.linalg.norm(x, axis=1, keepdims=True)
        z = np.cross(x, d)
        n = np.cos(a)[None, :, None] * x[:, None] + np.sin(a)[None, :, None] * z[:, None]
        ps.append((line[:, None] + n * radius[:, None, None]).reshape(-1, 3))
        ns.append(n.reshape(-1, 3))
        ts.append(grid_triangles(len(line), sides + 1, count)[:, ::-1])
        count += len(ps[-1])
    return np.concatenate(ps), np.concatenate(ns), np.concatenate(ts)


def roots(random, p, normal, rim, rows):
    """Roots let down from under the mat, some against the rock and some free."""
    lines = []
    for _ in range(46):
        row, column = rim + random.integers(2, 26), random.integers(2, p.shape[1] - 2)
        start = p[row, column] - 0.05 * normal[row, column]
        long = random.uniform(0.5, 1.3) * random.uniform(0.7, 2.2)
        t = np.linspace(0, 1, 9)
        sway = np.cumsum(random.normal(0, 0.035, (9, 2)), 0) * long
        line = start + np.stack([sway[:, 0], -long * t, sway[:, 1]], 1)
        lines.append((line, random.uniform(0.006, 0.02) * (1 - 0.75 * t)))
    v, n, t = tubes(lines)
    return v, n, None, t, (0.055, 0.036, 0.022)


# Single stones: a rounded many-sided solid on a cube's six grids, two rows of three in the image.
FACES = [((1, 0, 0), (0, 0, -1)), ((-1, 0, 0), (0, 0, 1)), ((0, 1, 0), (1, 0, 0)), ((0, -1, 0), (1, 0, 0)), ((0, 0, 1), (1, 0, 0)), ((0, 0, -1), (-1, 0, 0))]


def stone(name, size, seed, planes, sharp, rough, beds, colour, cells=110, side=1024, moss=0.0, wet=0.0, pebbles=0.0, scan="rock_face_03"):
    """`size` half extents; `planes` cut it, `sharp` their edges; `beds` metres between the beds it splits along, or 0;
    `rough` metres of lumps; `colour` its mean, linear."""
    random = np.random.default_rng(seed)
    cut = random.normal(size=(planes, 3))
    cut /= np.linalg.norm(cut, axis=1, keepdims=True)
    cut = np.concatenate([cut, np.eye(3), -np.eye(3)])
    away = np.r_[random.uniform(0.78, 1.0, planes), random.uniform(0.86, 1.0, 6)]
    size = np.array(size, F)
    r, c = np.meshgrid(np.linspace(-1, 1, cells + 1), np.linspace(-1, 1, cells + 1), indexing="ij")
    ps = []
    for face, across in FACES:
        face, across = np.array(face), np.array(across)
        down = np.cross(face, across) * -1
        # Even steps of angle, or the grid bunches at the cube's corners.
        d = face + np.tan(c * np.pi / 4)[..., None] * across + np.tan(r * np.pi / 4)[..., None] * down
        d = d / np.linalg.norm(d, axis=-1, keepdims=True)
        reach = np.sum(np.clip(d @ cut.T / away, 0, None) ** sharp, -1) ** (-1 / sharp)
        p = d * reach[..., None] * size
        lump = lambda k, n, o: fbm(seed * 50 + k, o, p[..., 0] / n, p[..., 1] / n, p[..., 2] / n)
        scale = float(size.min())
        push = rough * (lump(1, 0.9 * scale, 4) + (0.12 if beds else 0.35) * lump(9, 0.22 * scale, 3))
        if beds:
            level = p[..., 1] / beds + 0.35 * lump(15, 2.2 * scale, 2)
            f = level - np.floor(level)
            shelf = noise(seed * 50 + 20, np.floor(level) * 3.7, p[..., 0] / (2.5 * scale), p[..., 2] / (2.5 * scale))
            push = push + (0.30 * beds * shelf - 0.30 * beds * step(0.13, 0.0, np.minimum(f, 1 - f))) * (1 - (d[..., 1] ** 8))
        if pebbles:
            push = push + pebbles * step(0.25, 0.8, noise(seed * 50 + 30, p[..., 0] / 0.16, p[..., 1] / 0.16, p[..., 2] / 0.16))
        ps.append(np.round(p + d * push[..., None], 5))
    p = np.stack(ps).astype(F)
    # Shared normals across the cube's edges.
    tri = np.concatenate([grid_triangles(cells + 1, cells + 1, k * (cells + 1) ** 2) for k in range(6)])
    v = p.reshape(-1, 3)
    _, same = np.unique(v, axis=0, return_inverse=True)
    same = same.ravel()
    face_n = np.cross(v[tri[:, 1]] - v[tri[:, 0]], v[tri[:, 2]] - v[tri[:, 0]])
    if np.sum(face_n * v[tri[:, 0]]) < 0:
        tri, face_n = tri[:, ::-1], -face_n
    total = np.zeros((same.max() + 1, 3))
    for k in range(3):
        np.add.at(total, same[tri[:, k]], face_n)
    n = total[same]
    n = (n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-12)).astype(F)
    ns = n.reshape(p.shape)
    grain = scanned(scan)
    sheet = [np.zeros((side, side, 3), np.uint8) for _ in range(3)]
    uv = np.zeros((6, cells + 1, cells + 1, 2), F)
    xs = np.linspace(0, side, 4).astype(int)
    for k in range(6):
        x0, x1, y0 = xs[k % 3], xs[k % 3 + 1], k // 3 * side // 2
        h, w = side // 2, x1 - x0
        P, N = enlarge(p[k], h, w), enlarge(ns[k], h, w)
        N /= np.linalg.norm(N, axis=-1, keepdims=True)
        look_, height = stone_look(P, N, 0.022, grain, 1.5 if pebbles else 3.1)
        if pebbles:
            look_ = look_**0.45  # pebbles worn down with the rock that holds them
        level = look_.mean(-1, keepdims=True)
        c_ = np.array(colour) * lerp(level, look_, 0.35) ** 1.15 * (1 + 0.22 * fbm(seed * 50 + 35, 3, P[..., 0] / 0.9, P[..., 1] / 0.9, P[..., 2] / 0.9))[..., None]
        up = N[..., 1]
        if pebbles:
            spot = noise(seed * 50 + 40, P[..., 0] / 0.06, P[..., 1] / 0.06, P[..., 2] / 0.06)
            c_ = c_ * (1 + 0.7 * step(0.45, 0.8, spot) - 0.35 * step(-0.4, -0.8, spot))[..., None]
            height = height + 0.012 * step(0.2, 0.8, spot)
        rough_ = 0.88 + 0.08 * (level[..., 0] - 1)
        if wet:
            c_, rough_ = c_ * lerp(1, 0.4, wet), lerp(rough_, 0.3, wet)
        if moss:
            g = step(0.35, 0.85, up + 0.5 * fbm(seed * 50 + 45, 4, P[..., 0] / 0.5, P[..., 1] / 0.5, P[..., 2] / 0.5) + moss - 0.5)
            c_ = lerp(c_, 1.4 * look(MOSS, P[..., 0] / 1.9, P[..., 2] / 1.9), g[..., None])
            rough_ = lerp(rough_, 0.95, g)
        for image, made in zip(sheet, (srgb(c_), normal_map(height, P), grey(rough_))):
            image[y0 : y0 + h, x0:x1] = made
        uv[k] = np.stack(np.meshgrid((x0 + np.linspace(0, w, cells + 1)) / side, (y0 + np.linspace(0, h, cells + 1)) / side), -1)
    # A face's grid runs along the image and down it whichever way round the solid's faces are.
    write(f"{PLACES}/{name}.glb", [(v, n, uv.reshape(-1, 2), tri, sheet)])


def scanned(name, image="_[dc][io][fl]*", linear=False):
    """One of Poly Haven's surfaces, from wherever in the folder it was put."""
    found = [f for d in (f"polyhaven/textures/{name}", f"dl3d/sources/polyhaven/{name}/files") for f in glob.glob(os.path.join(ASSETS, d, name + image))]
    return picture(found[0], linear)


def sand(name, scan, repeats, strength):
    """The generated ground `name` with a scan's grain in its colour, normals and roughness."""
    here = os.path.dirname(os.path.abspath(__file__))
    with tempfile.TemporaryDirectory() as made:
        subprocess.run(["zig", "run", "-Ofast", "--dep", "ground", f"-Mroot={here}/sand.zig", "-Ofast", f"-Mground={here}/../../forest/tools/ground.zig", "--", made], check=True)
        load = lambda m: picture(f"{made}/{name}_{m}.png", m != "color")
        colour, normal, rough, height = (load(m) for m in ("color", "normal", "roughness", "height"))
    n = colour.shape[0]
    v, u = np.meshgrid((np.arange(n) + 0.5) / n, (np.arange(n) + 0.5) / n, indexing="ij")
    grain = scanned(scan)
    grain = grain.mean(-1, keepdims=True) / grain.mean()
    # Its stains at their own scale and once more at the tile's, so that they do not line up.
    colour = colour * look(grain, u * repeats, v * repeats) ** strength * look(grain, v, u) ** (0.6 * strength)
    slope = lambda m: (2 * m[..., :2] - 1) / np.maximum(2 * m[..., 2:] - 1, 0.1)
    tilt = slope(normal) + strength * slope(look(scanned(scan, "_nor_gl*", True), u * repeats, v * repeats))
    normal = np.concatenate([tilt, np.ones((n, n, 1), F)], -1)
    normal /= np.linalg.norm(normal, axis=-1, keepdims=True)
    r = scanned(scan, "_rough*", True)[..., 0:1]
    rough = np.clip(rough * look(r, u * repeats, v * repeats) / r.mean(), 0, 1)
    byte = lambda x: np.round(255 * np.broadcast_to(x, (n, n, 3))).astype(np.uint8)
    for m, image in (("color", srgb(colour)), ("normal", byte(normal * 0.5 + 0.5)), ("roughness", byte(rough)), ("height", byte(height))):
        with open(f"{PLACES}/ground_{name}_{m}.png", "wb") as f:
            f.write(png(image))
    print(f"{PLACES}/ground_{name}_*.png", flush=True)


GREY, BROWN = (0.20, 0.19, 0.175), (0.200, 0.155, 0.090)
STONES = {
    # The beach's quarried stones, 2 m across at scale 1.
    "rock_quarry_a": lambda n: stone(n, (1.0, 0.75, 0.8), 1, 9, 26, 0.04, 0, GREY, scan="rock_boulder_dry"),
    "rock_quarry_b": lambda n: stone(n, (1.0, 0.55, 0.7), 2, 8, 30, 0.04, 0, (0.23, 0.22, 0.205), scan="rock_boulder_dry"),
    "rock_quarry_c": lambda n: stone(n, (0.8, 0.9, 0.7), 3, 10, 24, 0.05, 0, (0.17, 0.165, 0.155), scan="rock_boulder_dry"),
    # The falls' wet boulders.
    "rock_wet_a": lambda n: stone(n, (1.0, 0.7, 0.85), 4, 5, 5, 0.12, 0, (0.10, 0.075, 0.052), moss=0.2, wet=0.55),
    "rock_wet_b": lambda n: stone(n, (1.0, 0.8, 0.9), 5, 6, 6, 0.16, 0, (0.10, 0.075, 0.052), moss=0.35, wet=0.5),
    # The headland's outcrops, at natural size, and the split blocks at its foot.
    "rock_slab_a": lambda n: stone(n, (8.0, 2.0, 4.0), 6, 9, 9, 0.30, 1.5, BROWN, cells=220, side=2048, pebbles=0.05, scan="rocks_ground_02"),
    "rock_slab_b": lambda n: stone(n, (5.0, 1.5, 3.2), 7, 8, 10, 0.24, 1.0, BROWN, cells=180, side=2048, pebbles=0.05, scan="rocks_ground_02"),
    "rock_block_a": lambda n: stone(n, (1.9, 0.62, 1.4), 8, 7, 18, 0.10, 0.45, BROWN, cells=140, pebbles=0.02, scan="rocks_ground_02"),
    "rock_awash": lambda n: stone(n, (1.5, 0.4, 0.95), 10, 7, 10, 0.10, 0.35, (0.07, 0.06, 0.05), wet=0.55),
    "rock_block_b": lambda n: stone(n, (1.5, 0.8, 1.2), 9, 8, 16, 0.10, 0.55, (0.215, 0.165, 0.096), cells=140, pebbles=0.02, scan="rocks_ground_02"),
}

if __name__ == "__main__":
    ASSETS, *wanted = sys.argv[sys.argv.index("--") + 1 :]
    PLACES = os.path.join(ASSETS, "converted/places")
    os.makedirs(PLACES, exist_ok=True)
    ROCK = scanned("rock_face_03")
    MOSS = picture(glob.glob(os.path.join(ASSETS, "fab/mossy_forest_floor_vfylbge_4k/*BaseColor.jpg"))[0])
    MOSS_MEAN = MOSS.mean((0, 1))
    if not wanted or any(w.startswith("rock_cliff") for w in wanted):
        cliff(wanted)
    for name, make in STONES.items():
        if not wanted or name in wanted:
            make(name)
    for name, *grain in (("sand", "damp_beach_sand", 3, 1.0), ("crust", "coast_sand_01", 1, 0.3)):
        if not wanted or name in wanted:
            sand(name, *grain)
