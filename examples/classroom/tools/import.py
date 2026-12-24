"""Makes one glTF model of a scene from https://benedikt-bitterli.me/resources in its Tungsten form, with Python and Pillow:

    python3 tools/import.py <scene>/scene.json <out>.glb [NODE=MeshNNN,MeshNNN...]

All of it is one node, "room", but for the meshes named after others, which are left out of that. Prints the way to the
sun, where the scene has one, and the camera."""
import io, json, math, os, struct, sys
from array import array
from PIL import Image


def turned(t):
    """Of a transform its rows: scale, then the turn (z, x, y in turn, degrees), then the place."""
    s, p = t.get("scale", 1), t.get("position", [0, 0, 0])
    s = s if isinstance(s, list) else [s] * 3
    (sx, cx), (sy, cy), (sz, cz) = [(math.sin(a), math.cos(a)) for a in map(math.radians, t.get("rotation", [0, 0, 0]))]
    r = [[cy * cz - sy * sx * sz, -cy * sz - sy * sx * cz, -sy * cx], [cx * sz, cx * cz, -sx], [sy * cz + cy * sx * sz, -sy * sz + cy * sx * cz, cy * cx]]
    return [[r[i][k] * s[k] for k in range(3)] + [p[i]] for i in range(3)]


def on(m, v, w=1):
    return tuple(m[i][0] * v[0] + m[i][1] * v[1] + m[i][2] * v[2] + w * m[i][3] for i in range(3))


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def unit(a):
    return tuple(x / (math.sqrt(dot(a, a)) or 1) for x in a)


def read(path):
    b = open(path, "rb").read()
    n, = struct.unpack_from("<Q", b)
    v = [struct.unpack_from("<8f", b, 8 + 32 * i) for i in range(n)]
    at = 8 + 32 * n
    t, = struct.unpack_from("<Q", b, at)
    return v, [struct.unpack_from("<3I", b, at + 8 + 16 * i) for i in range(t)]


# Metres a loose sheet is thick: sides that share their corners would be simplified away as a body without any volume.
SHEET = 0.002


def faced(corners):
    """The triangles, as triples of places in `corners`, with their fronts outwards where they close a body, and with both
    sides where they are a loose sheet: the engine draws fronts only, and Tungsten either side."""
    root = list(range(len(corners)))

    def find(i):
        while root[i] != i:
            root[i] = root[root[i]]
            i = root[i]
        return i

    edges = {}
    for i, c in enumerate(corners):
        for k in range(3):
            edges.setdefault(frozenset((c[k], c[(k + 1) % 3])), []).append(i)
    for near in edges.values():
        for i in near[1:]:
            root[find(i)] = find(near[0])
    volume, loose = {}, set()
    for i, c in enumerate(corners):
        r = find(i)
        volume[r] = volume.get(r, 0) + dot(c[0], cross(c[1], c[2]))
    for edge, near in edges.items():
        ways = [1 if corners[i][k] == min(edge) else -1 for i in near for k in range(3) if len(edge) == 2 and frozenset((corners[i][k], corners[i][(k + 1) % 3])) == edge]
        if sum(ways) != 0:
            loose.add(find(near[0]))
    # Of each triangle: as it is, turned round.
    return [(True, True) if find(i) in loose else (volume[find(i)] > 0, volume[find(i)] <= 0) for i in range(len(corners))]


def material(m, images):
    kind, albedo = m["type"], m.get("albedo", 1)
    out = {"name": m["name"], "pbrMetallicRoughness": {"metallicFactor": 0, "roughnessFactor": 1}}
    p = out["pbrMetallicRoughness"]
    if isinstance(albedo, str):
        if albedo not in images:
            images.append(albedo)
        p["baseColorTexture"] = {"index": images.index(albedo)}
        albedo = 1
    albedo = albedo if isinstance(albedo, list) else [albedo] * 3
    if "conductor" in kind or kind == "mirror":
        albedo = [a * b for a, b in zip(albedo, (0.91, 0.92, 0.92))]
        p["metallicFactor"] = 1
    if kind != "lambert":
        p["roughnessFactor"] = math.sqrt(m["roughness"]) if "roughness" in m else 0.1
    # No paint sends back all that falls on it.
    p["baseColorFactor"] = [min(a, 0.9) for a in albedo] + [1]
    return out


def picture(path):
    """The picture as a PNG as wide as high, a power of two, which the engine's textures have to be."""
    image = Image.open(path).convert("RGB")
    side = 1 << round(math.log2(max(image.size)))
    data = io.BytesIO()
    image.resize((side, side), Image.LANCZOS).save(data, "PNG")
    return data.getvalue()


def main(scene, out, nodes):
    folder = os.path.dirname(scene)
    j = json.load(open(scene))
    known = {b["name"]: b for b in j["bsdfs"]}
    blob, views, accessors, images, materials, made = bytearray(), [], [], [], [], {}

    def view(data):
        blob.extend(bytes(-len(blob) % 4))
        views.append({"buffer": 0, "byteOffset": len(blob), "byteLength": len(data)})
        blob.extend(data)
        return len(views) - 1

    def accessor(data, kind, component, count, **more):
        accessors.append({"bufferView": view(data), "componentType": component, "count": count, "type": kind, **more})
        return len(accessors) - 1

    parts = {name: [] for name in ["room", *nodes]}
    for p in j["primitives"]:
        if p["type"].startswith("infinite_sphere_cap"):
            print("sun", on(turned(p["transform"]), (0, 1, 0), 0), "half", p["cap_angle"] / 2, "degrees across")
        if p["type"] != "mesh":
            continue
        m = p["bsdf"] if isinstance(p["bsdf"], dict) else known[p["bsdf"]]
        # shortcut: glass is left out, add panes when a scene needs its shine
        if m["type"] in ("dielectric", "rough_dielectric", "thinsheet", "null"):
            continue
        name = os.path.basename(p["file"])[:-4]
        v, tris = read(os.path.join(folder, p["file"]))
        at = turned(p.get("transform", {}))
        places = [on(at, x) for x in v]
        whole = [tuple(round(x, 5) for x in q) for q in places]
        flat = not p.get("smooth", True)
        seen, position, normal, uv, index = {}, array("f"), array("f"), array("f"), array("I")
        for t, ways in zip(tris, faced([[whole[i] for i in t] for t in tris])):
            face = unit(cross(sub(places[t[1]], places[t[0]]), sub(places[t[2]], places[t[0]])))
            if face == (0, 0, 0):
                continue
            for back in (0, 1):
                if not ways[back]:
                    continue
                own = tuple(-x for x in face) if back else face
                for i in (t[::-1] if back else t):
                    n = own if flat else unit(on(at, v[i][3:6], 0))
                    if dot(n, own) < 0:
                        n = tuple(-x for x in n)
                    place = tuple(a + SHEET * b for a, b in zip(places[i], own)) if back and ways[0] else places[i]
                    key = (tuple(round(x, 5) for x in place), tuple(round(x, 3) for x in n), v[i][6:])
                    if key not in seen:
                        seen[key] = len(seen)
                        position.extend(place)
                        normal.extend(n)
                        uv.extend((v[i][6], 1 - v[i][7]))
                    index.append(seen[key])
        if not index:
            continue
        if m["name"] not in made:
            made[m["name"]] = len(materials)
            materials.append(material(m, images))
        least, most = ([f(position[k::3]) for k in range(3)] for f in (min, max))
        part = next((n for n, of in nodes.items() if name in of), "room")
        parts[part].append({"material": made[m["name"]], "indices": accessor(index.tobytes(), "SCALAR", 5125, len(index)), "attributes": {
            "POSITION": accessor(position.tobytes(), "VEC3", 5126, len(seen), min=least, max=most),
            "NORMAL": accessor(normal.tobytes(), "VEC3", 5126, len(seen)),
            "TEXCOORD_0": accessor(uv.tobytes(), "VEC2", 5126, len(seen))}})
    print("camera", json.dumps(j["camera"]["transform"]), "across", j["camera"]["fov"])
    pictures = [{"bufferView": view(picture(os.path.join(folder, f))), "mimeType": "image/png"} for f in images]
    head = json.dumps({"asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": list(range(len(parts)))}],
                       "nodes": [{"name": n, "mesh": i} for i, n in enumerate(parts)], "meshes": [{"name": n, "primitives": q} for n, q in parts.items()],
                       "materials": materials, "accessors": accessors, "bufferViews": views, "buffers": [{"byteLength": len(blob) + -len(blob) % 4}],
                       **({"images": pictures, "textures": [{"source": i} for i in range(len(pictures))]} if pictures else {})}).encode()
    head += b" " * (-len(head) % 4)
    blob.extend(bytes(-len(blob) % 4))
    with open(out, "wb") as f:
        f.write(struct.pack("<4sIIII", b"glTF", 2, 28 + len(head) + len(blob), len(head), 0x4E4F534A) + head + struct.pack("<II", len(blob), 0x004E4942) + blob)
    print(out, sum(len(q) for q in parts.values()), "meshes", sum(accessors[x["indices"]]["count"] for q in parts.values() for x in q) // 3, "triangles")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2], {n: of.split(",") for n, of in (a.split("=") for a in sys.argv[3:])})
