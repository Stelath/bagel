"""How far somebody made by the tool is from the pictures of whom he should be, in one table.

    compare.py PERSON.gltf VIEWS.json MARKS.json [VIEW=OURS.png:THEIRS.png ...]

VIEWS.json: `size` of the pictures, `fov` over their height in radians, and `views`, each by its name with `at`, `way` and `up` from
the middle between the eyes, and a `wall` box [x0, y0, x1, y1] where nothing but the wall is seen. MARKS.json: for each view the
curves drawn on their picture, lists of [x, y] with 0, 0 at the middle of the first pixel. Lines between what is near and what lies
behind it and the edges of the eyes are read from the mesh; the rest from the pictures, when there are any."""
import json
import os
import sys

import numpy as np
from scipy import ndimage
from scipy.spatial import cKDTree

# Curves that the mesh itself shows: where the eye begins, and where something nearer ends.
eye_curves = ("lid_up", "lid_low")
edge_curves = ("jaw", "profile", "nostril", "neck", "ear_rim", "ear_lobe", "ear_top")
fine = 2  # samples to a pixel


def read(path, skip=("hair", "brows"), attributes=()):
    """Read points and triangles. Append UVs and normals for fitting. Skipped ribbons need only points and UVs."""
    g = json.load(open(path))
    raw = np.memmap(path[:-4] + "bin", np.uint8)

    def get(i):
        a = g["accessors"][i]
        v = g["bufferViews"][a["bufferView"]]
        w = {"SCALAR": 1, "VEC2": 2, "VEC3": 3}[a["type"]]
        return np.frombuffer(raw, {5126: "<f4", 5125: "<u4"}[a["componentType"]], a["count"] * w, v.get("byteOffset", 0) + a.get("byteOffset", 0)).reshape(-1, w)

    parts = {}
    for p in g["meshes"][0]["primitives"]:
        name = g["materials"][p["material"]]["name"]
        if name in skip:
            if name in attributes:
                used = np.unique(get(p["indices"]))
                parts[name] = tuple(get(p["attributes"][k])[used].astype(float) for k in ("POSITION", "TEXCOORD_0"))
            continue
        used, at = np.unique(get(p["indices"]), return_inverse=True)
        parts[name] = get(p["attributes"]["POSITION"])[used].astype(float), at.reshape(-1, 3)
        if name in attributes:
            parts[name] += tuple(get(p["attributes"][k])[used].astype(float) for k in ("TEXCOORD_0", "NORMAL"))
    # rigged.zig: five words, 64 joints of 52 bytes, then each eye's middle and size.
    eyes = np.frombuffer(open(path[:-4] + "rig", "rb").read(20 + 64 * 52 + 32)[-32:], "<f4").reshape(2, 4)[:, :3].astype(float)
    return parts, eyes


class View:
    def __init__(s, size, fov, view, middle):
        s.size, s.f = size, size[1] / 2 / np.tan(fov / 2)
        s.at = middle + view["at"]
        s.w = np.array(view["way"]) / np.linalg.norm(view["way"])
        s.r = np.cross(s.w, view["up"])
        s.r /= np.linalg.norm(s.r)
        s.u = np.cross(s.r, s.w)

    def put(s, points):
        """Where points lie on the picture, and how far off they are."""
        q = points - s.at
        z = q @ s.w
        return np.c_[s.size[0] / 2 + s.f * (q @ s.r) / z - 0.5, s.size[1] / 2 - s.f * (q @ s.u) / z - 0.5, z]

    def draw(s, parts):
        """Which part is seen at each sample, -1 for none, and how far off."""
        w, h = s.size[0] * fine, s.size[1] * fine
        far, seen = np.full(h * w, np.inf), np.full(h * w, -1)
        for n, (points, tris) in enumerate(parts):
            q = s.put(points)
            t = ((q[:, :2] + 0.5) * fine - 0.5)[tris]
            near = 1 / q[tris, 2]
            lo, hi = np.ceil(t.min(1)).astype(int), np.floor(t.max(1)).astype(int)
            lo, hi = np.maximum(lo, 0), np.minimum(hi, [w - 1, h - 1])
            a, b, c = t[:, 0], t[:, 1], t[:, 2]
            area = (b[:, 1] - c[:, 1]) * (a[:, 0] - c[:, 0]) + (c[:, 0] - b[:, 0]) * (a[:, 1] - c[:, 1])
            wide = np.maximum(hi - lo + 1, 0)
            k = np.flatnonzero((wide.prod(1) > 0) & (np.abs(area) > 1e-12) & (near > 0).all(1))
            for some in np.array_split(k, 1 + wide[k].prod(1).sum() // 20_000_000):
                n_ = wide[some].prod(1)
                i = np.repeat(some, n_)
                step = np.arange(n_.sum()) - np.repeat(np.cumsum(n_) - n_, n_)
                x, y = lo[i, 0] + step % wide[i, 0], lo[i, 1] + step // wide[i, 0]
                l0 = ((b[i, 1] - c[i, 1]) * (x - c[i, 0]) + (c[i, 0] - b[i, 0]) * (y - c[i, 1])) / area[i]
                l1 = ((c[i, 1] - a[i, 1]) * (x - c[i, 0]) + (a[i, 0] - c[i, 0]) * (y - c[i, 1])) / area[i]
                inside = (l0 >= -1e-9) & (l1 >= -1e-9) & (l0 + l1 <= 1 + 1e-9)
                i, to, l0, l1 = i[inside], (y * w + x)[inside], l0[inside], l1[inside]
                z = 1 / (l0 * near[i, 0] + l1 * near[i, 1] + (1 - l0 - l1) * near[i, 2])
                order = np.argsort(-z, kind="stable")
                to, z = to[order], z[order]
                last = z < far[to]
                far[to[last]], seen[to[last]] = z[last], n
        return seen.reshape(h, w), far.reshape(h, w)


def edges(seen, far, eye):
    """The edges of the eyes, and where something nearer than 1.5 mm ends, as points of the picture."""

    def between(change):
        # Halfway from one sample to the next.
        return np.concatenate([(np.argwhere(change(a))[:, ::-1] + 0.5 + d) / fine - 0.5 for a, d in ((0, (0, 0.5)), (1, (0.5, 0)))])

    e, z = seen == eye, np.minimum(far, 9)
    rims = between(lambda a: np.diff(e, axis=a) != 0)

    def ends(a):
        # A slope falls away faster and faster towards its end: that is where it falls most.
        d = np.abs(np.diff(z, axis=a))
        return (d > 0.0015) & (d == ndimage.maximum_filter1d(d, 5, axis=a)) & (np.diff(e, axis=a) == 0)

    steps = between(ends)
    return rims, steps


def evenly(curve, step=2):
    """A curve in points `step` pixels apart."""
    c = np.array(curve, float)
    s = np.r_[0, np.cumsum(np.hypot(*np.diff(c, axis=0).T))]
    t = np.linspace(0, s[-1], max(2, round(s[-1] / step)))
    return np.c_[np.interp(t, s, c[:, 0]), np.interp(t, s, c[:, 1])]


def lightness(rgb):
    """CIE L* and the luminance under it, of pictures in 0 to 255."""
    v = np.asarray(rgb, float) / 255
    y = np.where(v <= 0.04045, v / 12.92, ((v + 0.055) / 1.055) ** 2.4) @ [0.2126, 0.7152, 0.0722]
    return np.where(y > 216 / 24389, 116 * np.cbrt(y) - 16, y * 24389 / 27), y


def filled(size, outline):
    from PIL import Image, ImageDraw

    im = Image.new("1", size)
    ImageDraw.Draw(im).polygon([tuple(p) for p in outline], fill=1)
    return np.array(im)


def contrast(L, area, off=()):
    """(skin - part) / (skin + part) in lightness, against the skin 4 to 12 pixels round it."""
    near = ndimage.binary_dilation(area, iterations=4)
    skin = ndimage.binary_dilation(area, iterations=12) & ~near
    for o in off:
        skin &= ~ndimage.binary_dilation(o, iterations=4)
    s, p = L[skin].mean(), L[area].mean()
    return (s - p) / (s + p)


def circle(points):
    """The middle and radius of the circle nearest to them."""
    p = np.array(points)
    x, y, c = np.linalg.lstsq(np.c_[2 * p, np.ones(len(p))], (p**2).sum(1), rcond=None)[0]
    return np.array([x, y]), np.sqrt(c + x * x + y * y)


def glint(y, at, r):
    """Offset in iris radii, peak linear brightness and area over half maximum, in pixels."""
    x0, y0 = np.maximum(np.round(at - r).astype(int), 0)
    x1, y1 = np.maximum(np.ceil(at + r).astype(int) + 1, 0)
    a = ndimage.gaussian_filter(y[y0:y1, x0:x1], 0.7)
    gy, gx = np.mgrid[: a.shape[0], : a.shape[1]]
    disc = np.hypot(gx + x0 - at[0], gy + y0 - at[1]) < 0.55 * r
    peak = a[disc].max(initial=0)
    if peak < 0.25:
        return np.nan, np.nan, peak, 0
    label, n = ndimage.label(disc & (a > 0.5 * peak))
    k = 1 + np.argmax(ndimage.sum(a, label, range(1, n + 1)))
    spot = np.argwhere(label == k)[:, ::-1]
    return (*((spot.mean(0) + [x0, y0] - at) / r), peak, len(spot))


def table(parts, eyes, views, marks, pictures):
    size, middle, names, all_ = views["size"], eyes.mean(0), list(parts), []
    print("curve                 points   median  worst tenth   ours lies right, down (px)")
    for name, v in views["views"].items():
        if name not in marks:
            continue
        view = View(size, views["fov"], v, middle)
        seen, far = view.draw(list(parts.values()))
        rims, steps = edges(seen, far, names.index("eyes"))
        if "teeth" in names:
            print(f"{name:7} visible teeth material: {(seen == names.index('teeth')).sum() / fine**2:.2f} px²")
        mm = 1000 * np.linalg.norm(v["at"]) / view.f
        for curve, line in marks[name].items():
            ours = rims if curve.startswith(eye_curves) else steps if curve.startswith(edge_curves) else None
            if ours is None or curve.endswith("_hand"):
                continue
            q = evenly(line)
            if not len(ours):
                print(f"{name:7} {curve:14} no visible boundary ({len(q)} unmatched)")
                continue
            d, i = cKDTree(ours).query(q)
            all_ += list(d)
            print(f"{name:7} {curve:14} {len(q):4}   {np.median(d):6.2f}   {np.quantile(d, 0.9):6.2f}        " + "  ".join(f"{x:+.1f}" for x in np.median(ours[i] - q, 0)))
            if curve == "profile":
                print(f"{name:7} profile: {np.sqrt(np.mean(d**2)) * mm:.2f} mm rms ({mm:.3f} mm a pixel)")
    if all_:
        print(f"all curves: median {np.median(all_):.2f} px, worst tenth {np.quantile(all_, 0.9):.2f} px")
    for name, files in pictures.items():
        m, both = marks[name], []
        areas = {}
        for e in "LR":
            if f"lid_up_{e}" in m and f"lid_low_{e}" in m:
                areas["eye " + e] = ndimage.binary_dilation(filled(size, m[f"lid_up_{e}"] + m[f"lid_low_{e}"][::-1]), iterations=4)
            if f"brow_up_{e}" in m and f"brow_low_{e}" in m:
                areas["brow " + e] = filled(size, m[f"brow_up_{e}"] + m[f"brow_low_{e}"][::-1])
        if "lip_up" in m and "lip_low" in m:
            areas["lips"] = filled(size, m["lip_up"] + m["lip_low"][::-1])
        for file in files:
            from PIL import Image

            L, y = lightness(Image.open(file).convert("RGB"))
            row = {n: contrast(L, a, [o for k, o in areas.items() if k != n]) for n, a in areas.items()}
            if "wall" in views["views"][name]:
                x0, y0, x1, y1 = views["views"][name]["wall"]
                row["wall L"] = np.median(L[y0:y1, x0:x1])
            for e in "LR":
                if f"iris_{e}" in m:
                    for key, value in zip(("right", "down", "peak", "area"), glint(y, *circle(m[f"iris_{e}"]))):
                        row[f"glint {e} {key}"] = value
            both.append(row)
        print(f"\n{name:22}   ours   theirs")
        for n in both[0]:
            print(f"  {n:20} " + " ".join(f"{b[n]:7.2f}" if n in b else "      -" for b in both))


def check():
    """A ball before a wall, marks drawn 3 pixels to the right of where it is seen: the table has to say so."""
    a, b = np.meshgrid(np.linspace(0, np.pi, 90), np.linspace(0, 2 * np.pi, 180), indexing="ij")
    ball = 0.05 * np.stack([np.sin(a) * np.cos(b), np.cos(a), np.sin(a) * np.sin(b)], 2).reshape(-1, 3)
    i = (np.arange(89)[:, None] * 180 + np.arange(179)).ravel()
    tris = np.concatenate([np.stack([i, i + 1, i + 181], 1), np.stack([i, i + 181, i + 180], 1)])
    view = View([200, 160], 0.4, {"at": [0, 0, 0.6], "way": [0, 0, -1], "up": [0, 1, 0]}, np.zeros(3))
    seen, far = view.draw([(ball, tris)])
    _, steps = edges(seen, far, 9)
    r = view.f * 0.05 / np.sqrt(0.6**2 - 0.05**2)
    assert np.abs(np.hypot(*(steps - [99.5, 79.5]).T) - r).max() < 0.5
    assert abs(far.min() - 0.55) < 1e-3
    line = np.c_[99.5 - r + 3 + 0 * np.linspace(-9, 9, 9), 79.5 + np.linspace(-9, 9, 9)]
    d, i = cKDTree(steps).query(line)
    at, r = circle([[3, 0], [0, 3], [-3, 0], [2.4, 1.8]])
    assert np.allclose(at, 0) and np.isclose(r, 3)
    light = np.zeros((20, 20))
    assert glint(light, np.array([10, 10]), 8)[3] == 0
    light[8:11, 9:12] = 1
    assert glint(light, np.array([10, 10]), 8)[3] == 9
    assert 2 < np.median(d) < 4 and np.median((steps[i] - line)[:, 0]) < -2


if __name__ == "__main__":
    if len(sys.argv) < 4:
        check()
        sys.exit(__doc__ if len(sys.argv) > 1 else 0)
    person, eyes = read(sys.argv[1])
    table(person, eyes, json.load(open(sys.argv[2])), json.load(open(sys.argv[3])), {a.split("=")[0]: a.split("=")[1].split(":") for a in sys.argv[4:]})
