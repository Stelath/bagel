"""Makes the models of the backyard scene from the files the film's scene is published in, one .blend for each part of it:

    blender --background --factory-startup --disable-autoexec --python import.py -- <scene>/publish <assets>/converted/backyard PART
    python3 import.py <core folder> <assets>/converted/backyard

The first writes the .glb files of PART (SHELL, DOOR, YARD ...) and `PART.placed`, where each of them stands, or for PART
GLASS `panes.bin`, the panes of the windows and the door (src/house.zig); the second
`film.bin`, the film's camera (`Moment` in src/film.zig), and joins the .placed files to `placed.bin` (src/house.zig).

Blender's materials are worked out by its renderer into three textures over a new unwrapping of each model: colour,
roughness and metal, and normals. What bends or gives light is left out, as the engine has no such material.
The film has z up and y out of the house; here y is up and -z out of the house: (x, z, -y)."""

import json
import math
import os
import re
import struct
import sys
import time

try:
    import bpy
    import numpy as np
    from mathutils import Matrix
except ImportError:
    bpy = None

# Of each part, in order, the objects a pattern matches and no pattern before it did (None: left out), the model they
# become, how that is unwrapped, and its textures' side: 4096, 2048, 512 or 128, the four sizes the renderer keeps apart.
#   smart    Blender's own unwrapping
#   plan     from above
#   front    a house's outside walls, each from straight before it: most of the texture for the one at the garden, which
#            is seen close by and has stains a few millimetres high along its boards
#   cells    every loose piece laid flat by itself: leaves, blades, chips
# "*" for a model of each object, stood where that stands; objects that share a mesh share the model.
GROUPS = {
    "SHELL": [
        ("glow|panes|screens", None),
        ("floor", "shell_floor", "plan", 4096),
        ("core|bed_walls", "shell_core", "smart", 128),
        ("ceil", "shell_ceiling", "smart", 4096),
        ("wall_(far|back)", "shell_walls", "smart", 4096),
        ("wall_(left|right)", "shell_walls_side", "smart", 4096),
        ("hall_(left|right|near|end)", "shell_walls_hall", "smart", 4096),
        ("crumbs", "shell_crumbs", "cells", 128),
        ("hall", "shell_trim_hall", "smart", 4096),
        ("", "shell_trim", "smart", 4096),
    ],
    "DOOR": [
        ("glass_|crumbs|straws", None),
        ("<DOOR_PIVOT_lever_in", "door_lever_in", "smart", 2048),
        ("<DOOR_PIVOT_lever_out", "door_lever_out", "smart", 512),
        ("<DOOR_PIVOT_leaf", "door_leaf", "smart", 4096),
        ("", "door_frame", "smart", 4096),
    ],
    "EXTERIOR": [
        ("meterglass|web", None),
        ("(grit|moss|twig|tuft|leaf|weed)($|[.])", "*", "cells", 128),
        ("patio", "out_patio", "plan", 4096),
        ("siding", "out_siding", "front", 4096),
        ("trim|soffit|conc", "out_walls", "smart", 4096),
        ("shingle", "out_roof", "smart", 2048),
        ("", "out_fittings", "smart", 2048),
    ],
    "YARD": [
        ("glass$|water$|tea$|dregs", None),
        ("fence_left|gap_left", "yard_fence_left", "smart", 2048),
        ("fence_right|gap_right|gate", "yard_fence_right", "smart", 2048),
        ("fence_rear", "yard_fence_rear", "smart", 2048),
        ("leaves|twigs|fibres", "yard_leaves", "cells", 512),
        ("shed|compost|barrow|butt_|water_butt|junk|spare|birdbath|rake|spade", "yard_shed", "smart", 2048),
        ("string|wash|pegs|towel|tshirt|sock", "yard_line", "smart", 2048),
        ("", "yard_things", "smart", 4096),
    ],
    "LAWN": [("soil", "lawn_soil", "plan", 4096), ("_p_", "*", "cells", 128), ("", "*", "cells", 128)],
    "TREES": [
        ("hero_wood", "tree_maple", "smart", 4096),
        ("birch_wood", "tree_birch", "smart", 2048),
        ("hero_leaf$", "tree_leaf", "cells", 512),
        ("", "*", "cells", 512),
    ],
    "PLANTS": [
        ("bed|pot|trowel|label|vegbox|vegsoil|misc", "bed_things", "smart", 2048),
        ("(chips|leaf|tuft|ph)", "*", "cells", 128),
        ("", "*", "cells", 512),
    ],
    "LIVING": [
        ("fuzz|fringe|pile|bulb|led$", None),
        ("rug", "live_rug", "plan", 4096),
        ("pills", "live_pills", "cells", 128),
        ("curtain_[LR]|lamp_shade", "live_cloth", "smart", 2048),
        ("sofa|pillow|throw", "live_sofa", "smart", 4096),
        ("chair", "live_chair", "smart", 4096),
        ("", "live_things", "smart", 4096),
    ],
    "KITCHEN": [
        ("glass$|water_|drops", None),
        ("pendant", "cook_cloth", "smart", 1024),
        ("wall_cabinets", "cook_units_wall", "smart", 4096),
        ("cabinets", "cook_units", "smart", 4096),
        ("worktop|tiles", "cook_units_tiles", "smart", 4096),
        ("fridge$|range|hood|sink$|micro", "cook_units_white", "smart", 4096),
        ("table$|chair|seat", "cook_table", "smart", 4096),
        ("", "cook_things", "smart", 4096),
    ],
    "PROPS": [
        ("lens$|ring_stain", None),
        ("coir|fibre|straw|grit|toast", "*", "cells", 128),
        ("plant|pachira", "prop_plants", "cells", 2048),
        ("book|catalogue|magazine", "prop_books", "smart", 4096),
        ("_(art|frame|mat)$|clock|calendar|rail|hook|calwire|postcard", "prop_wall", "smart", 4096),
        ("hoodie|backpack|cap|chukka|sneaker|slipper|umbrella|lead|mat_back|basket", "prop_worn", "smart", 4096),
        ("", "prop_things", "smart", 4096),
    ],
    "BODY": [("jeans|shoe|sock", "body", "smart", 2048), ("", None)],
    "HORIZON": [
        ("glass|^ground$", None),
        ("hill", "far_hill", "plan", 512),
        ("far|tuft", "*", "cells", 512),
        ("street", "far_street", "plan", 512),
        ("house_B$", "far_house_right", "smart", 2048),
        ("house_C2$", "far_house_behind", "smart", 2048),
        ("house_(A|B4|C1|C3)$|umbrella|trampoline|playset|pole|lamp", "far_houses_near", "smart", 4096),
        ("house", "far_houses", "smart", 4096),
        ("wire", "far_wires", "cells", 128),
        ("@HORIZON_tree_", "*", "cells", 512),
    ],
}
# The engine bends no skeleton, so the man is made as he is in these frames, the only ones he is long in sight in: his
# lap in the chair and his feet on the lawn. Each group's name gets the frame's number.
POSES = {"BODY": (18, 603)}
# Cloth that light comes through, which is no leaf; and strands laid as a picture on what they stand on, seen from above.
CLOTH = {"live_cloth", "cook_cloth"}
STRANDS = {"live_rug": "LIVING_rug_pile"}
MARGIN = 2  # texels about a piece of a model in its texture


def film(core, out):
    """Every frame of the film as the 15 numbers of `Moment`."""
    read = lambda name: json.load(open(os.path.join(core, name + ".json")))
    camera, eye, door = read("camera")["data"], read("eye"), read("door")["data"]
    # Stops the film's finish adds as he goes out, measured from the film itself, and as he comes back in (post/adapt.py's
    # RETURN), which eye.json is too old to have.
    adapted = ((276, 0), (286, .15), (291, .24), (301, .41), (311, .50), (321, .68), (331, .84), (346, .93), (356, 1.10), (376, 1.15),
               (391, .85), (401, .70), (421, .54), (521, .50), (541, .45), (561, .15), (581, 0), (1497, 0), (1505, .10), (1511, .30), (1521, .67), (1531, .92), (1546, .93), (1561, .90), (1576, .80), (1591, .70), (1606, .60),
               (1621, .50), (1651, .36), (1681, .25), (1711, .18), (1741, .16), (1771, .14), (1800, .12))
    stops = lambda n: next((a + (b - a) * (n - m) / (o - m) for (m, a), (o, b) in zip(adapted, adapted[1:]) if m <= n <= o), 0)
    with open(os.path.join(out, "film.bin"), "wb") as f:
        for i, c in enumerate(camera):
            x, y, z, w, i_, j, k, across, focus = c[:9]
            # The camera looks down its own -z, with its y up.
            back = (2 * (i_ * k + w * j), 2 * (j * k - w * i_), 1 - 2 * (i_ * i_ + j * j))
            up = (2 * (i_ * j - w * k), 1 - 2 * (i_ * i_ + k * k), 2 * (j * k + w * i_))
            tall = 2 * math.atan(math.tan(math.radians(across) / 2) * 9 / 16)
            f.write(struct.pack("<15f", x, z, -y, -back[0], -back[2], back[1], up[0], up[2], -up[1], tall, focus,
                                eye["pupil_mm"][i] / 1000, eye["ev"][i] + stops(i + 1), *(math.radians(a) for a in door[i][:2])))
    one, two, more = (bytes([1]) + n + struct.pack("<I8f", 1, *[x] * 8) for n, x in ((b"a", 1), (b"b", 2), (b"a", 3)))
    assert joined(one + two, more) == more + two and joined(b"", one) == one and joined(one, b"") == one
    with open(os.path.join(out, "placed.bin"), "wb") as f:
        for name in sorted(os.listdir(out)):
            if name.endswith(".placed"):
                f.write(open(os.path.join(out, name), "rb").read())


BLACK = (0.0, 0.0, 0.0, 1.0)


def closure(tree, socket, want, needs):
    """What `want` ("base", "alpha", "rough" or "metal"; "front" and "back" for the parts of "base" that a surface sends back
    and lets through) is of the surface that reaches `socket` in `tree`: a socket of the tree, a number or colour, or None
    for what has none, as glass. Groups gain an output for it; `needs` collects what a group must be given."""
    if not socket.is_linked:
        return None
    link = socket.links[0]
    node, name = link.from_node, link.from_node.bl_idname
    if name == "NodeReroute":
        return closure(tree, node.inputs[0], want, needs)
    if name == "ShaderNodeBsdfPrincipled":
        if node.inputs["Transmission Weight"].default_value > 0.5:
            return None
        if want == "back":
            return BLACK
        s = node.inputs[{"base": "Base Color", "front": "Base Color", "alpha": "Alpha", "rough": "Roughness", "metal": "Metallic"}[want]]
        return s.links[0].from_socket if s.is_linked else (tuple(s.default_value) if s.type == "RGBA" else s.default_value)
    if name in ("ShaderNodeBsdfDiffuse", "ShaderNodeBsdfTranslucent", "ShaderNodeSubsurfaceScattering"):
        s = node.inputs["Color"]
        if want == ("front" if name == "ShaderNodeBsdfTranslucent" else "back"):
            return BLACK
        if want in ("base", "front", "back"):
            return s.links[0].from_socket if s.is_linked else tuple(s.default_value)
        return {"alpha": 1.0, "rough": 0.9, "metal": 0.0}[want]
    if name == "ShaderNodeBsdfTransparent":
        return 0.0 if want == "alpha" else None
    if name == "ShaderNodeAddShader":
        a, b = (closure(tree, s, want, needs) for s in node.inputs)
        return b if a is None or a == 0.0 or a == BLACK else a
    if name == "ShaderNodeMixShader":
        a, b = (closure(tree, s, want, needs) for s in node.inputs[1:3])
        if a is None or b is None:
            return b if a is None else a
        if isinstance(a, (float, tuple)) and isinstance(b, (float, tuple)) and a == b:
            return a
        mix = tree.nodes.new("ShaderNodeMix")
        mix.data_type = "RGBA"
        inputs = [s for s in mix.inputs if s.enabled]
        for value, to in zip((None, a, b), inputs):
            put(tree, value, to)
        if node.inputs[0].is_linked:
            tree.links.new(node.inputs[0].links[0].from_socket, inputs[0])
        else:
            inputs[0].default_value = node.inputs[0].default_value
        return next(s for s in mix.outputs if s.enabled)
    if name == "ShaderNodeGroup":
        inner, label = node.node_tree, "own_" + want
        if label not in inner:
            mine = []
            end = next(n for n in inner.nodes if n.bl_idname == "NodeGroupOutput" and n.is_active_output)
            found = closure(inner, end.inputs[list(node.outputs).index(link.from_socket)], want, mine)
            fixed = found is None or isinstance(found, (float, tuple))
            inner[label] = json.dumps([mine, fixed, found if fixed else None])
            if not fixed:
                inner.interface.new_socket(label, in_out="OUTPUT", socket_type="NodeSocketColor")
                put(inner, found, end.inputs[label])
        mine, fixed, found = json.loads(inner[label])
        if fixed:
            return tuple(found) if isinstance(found, list) else found
        for outer, given in mine:
            value = closure(tree, node.inputs[outer], want, needs)
            put(tree, {"base": (0.5, 0.5, 0.5, 1), "front": (0.5, 0.5, 0.5, 1), "back": BLACK, "alpha": 1.0, "rough": 0.5, "metal": 0.0}[want] if value is None else value, node.inputs[given])
        return node.outputs[label]
    if name == "NodeGroupInput":
        given = "%s_%s" % (want, link.from_socket.name)
        if [link.from_socket.name, given] not in needs:
            needs.append([link.from_socket.name, given])
            tree.interface.new_socket(given, in_out="INPUT", socket_type="NodeSocketColor")
        return node.outputs[given]
    return None


def opaque(tree, socket, outside=None):
    """Whether nothing is seen through the surface that reaches `socket`; `outside` is the group node `tree` is in, and what that is in."""
    if not socket.is_linked:
        return True
    node, name = socket.links[0].from_node, socket.links[0].from_node.bl_idname
    if name == "ShaderNodeBsdfPrincipled":
        return not node.inputs["Alpha"].is_linked and node.inputs["Alpha"].default_value == 1
    if name == "ShaderNodeGroup":
        inner = node.node_tree
        end = next(n for n in inner.nodes if n.bl_idname == "NodeGroupOutput" and n.is_active_output)
        return opaque(inner, end.inputs[list(node.outputs).index(socket.links[0].from_socket)], (tree, node, outside))
    if name == "NodeGroupInput":
        around, group, further = outside
        return opaque(around, group.inputs[socket.links[0].from_socket.name], further)
    if name in ("NodeReroute", "ShaderNodeAddShader", "ShaderNodeMixShader"):
        return all(opaque(tree, s, outside) for s in node.inputs if s.type != "VALUE")
    return name != "ShaderNodeBsdfTransparent"


def through(tree, socket, outside=None):
    """The share of light that goes through the surface that reaches `socket` and out of its far side, None for a hole."""
    if not socket.is_linked:
        return 0
    node, name = socket.links[0].from_node, socket.links[0].from_node.bl_idname
    if name == "ShaderNodeBsdfTransparent":
        return None
    if name == "ShaderNodeGroup":
        inner = node.node_tree
        end = next(n for n in inner.nodes if n.bl_idname == "NodeGroupOutput" and n.is_active_output)
        return through(inner, end.inputs[list(node.outputs).index(socket.links[0].from_socket)], (tree, node, outside))
    if name == "NodeGroupInput":
        around, group, further = outside
        return through(around, group.inputs[socket.links[0].from_socket.name], further)
    if name in ("NodeReroute", "ShaderNodeAddShader", "ShaderNodeMixShader"):
        parts = [through(tree, s, outside) for s in node.inputs if s.type != "VALUE"]
        if None in parts or len(parts) == 1:
            return next((p for p in parts if p is not None), None)
        by = node.inputs[0]
        t = 0.5 if name != "ShaderNodeMixShader" or by.is_linked else by.default_value
        return parts[0] * (1 - t) + parts[1] * t
    return float(name == "ShaderNodeBsdfTranslucent")


def put(tree, value, to):
    if value is None:
        return
    if isinstance(value, (float, int, tuple)):
        to.default_value = value if to.type != "RGBA" or isinstance(value, tuple) else (value, value, value, 1)
    else:
        tree.links.new(value, to)


class Paint:
    """A material made ready to be painted into textures."""

    def __init__(self, material):
        tree = self.tree = material.node_tree
        self.out = next(n for n in tree.nodes if n.bl_idname == "ShaderNodeOutputMaterial" and n.is_active_output)
        surface = self.out.inputs["Surface"]
        self.surface = surface.links[0].from_socket if surface.is_linked else None
        self.holed = not opaque(tree, surface)
        self.found = {w: closure(tree, surface, w, []) for w in ("base", "alpha", "rough", "metal")}
        if not self.holed:
            self.found["alpha"] = 1.0
        self.drawn = self.found["base"] is not None
        # Wool with a little light in it is no leaf.
        self.leafy = (through(tree, surface) or 0) > 0.1
        self.found["front"] = closure(tree, surface, "front", []) if self.leafy else BLACK
        self.found["back"] = closure(tree, surface, "back", []) if self.leafy else BLACK
        self.target = tree.nodes.new("ShaderNodeTexImage")
        self.light = tree.nodes.new("ShaderNodeEmission")
        self.join = tree.nodes.new("ShaderNodeCombineColor")

    def show(self, what, image):
        self.target.image = image
        self.tree.nodes.active = self.target
        if what == "normal":
            self.tree.links.new(self.surface, self.out.inputs["Surface"])
            return
        for link in list(self.light.inputs[0].links):
            self.tree.links.remove(link)
        if what == "rough":
            put(self.tree, self.found["rough"], self.join.inputs[1])
            put(self.tree, self.found["metal"], self.join.inputs[2])
            self.tree.links.new(self.join.outputs[0], self.light.inputs[0])
        else:
            put(self.tree, self.found[what], self.light.inputs[0])
        self.tree.links.new(self.light.outputs[0], self.out.inputs["Surface"])


def trees(tree):
    yield tree
    for n in tree.nodes:
        if n.bl_idname == "ShaderNodeGroup":
            yield from trees(n.node_tree)


def pieces(mesh):
    """The number of the loose piece each vertex belongs to, from 0 without gaps."""
    ends = np.empty(len(mesh.edges) * 2, np.int32)
    mesh.edges.foreach_get("vertices", ends)
    a, b = ends[::2], ends[1::2]
    own = np.arange(len(mesh.vertices))
    while True:
        low = np.minimum(own[a], own[b])
        new = own.copy()
        np.minimum.at(new, a, low)
        np.minimum.at(new, b, low)
        # What the lowest neighbour already knows.
        new = new[new]
        if (new == own).all():
            return np.unique(own, return_inverse=True)[1]
        own = new


def shelves(w, h, side):
    """Lower left corners of rectangles of `w` by `h` texels set side by side in rows, or None if `side` is too small."""
    at = np.zeros((len(w), 2))
    x = y = row = 0
    for i in np.argsort(-h, kind="stable"):
        if x + w[i] > side:
            x, y, row = 0, y + row, 0
        if x + w[i] > side or y + h[i] > side:
            return None
        at[i] = x, y
        x, row = x + w[i], max(row, h[i])
    return at


def cells(mesh, side):
    """Lays every loose piece flat on the plane it is nearest to, all at one scale, as large as `side` texels hold."""
    points = np.empty(len(mesh.vertices) * 3, np.float32)
    mesh.vertices.foreach_get("co", points)
    points = points.reshape(-1, 3).astype(np.float64)
    own = pieces(mesh)
    n = own.max() + 1
    count = np.bincount(own)
    middle = np.stack([np.bincount(own, points[:, k]) / count for k in range(3)], 1)
    p = points - middle[own]
    spread = np.stack([np.stack([np.bincount(own, p[:, i] * p[:, j], n) for j in range(3)], 1) for i in range(3)], 1)
    axes = np.linalg.eigh(spread)[1]
    flat = np.stack([np.einsum("ij,ij->i", p, axes[own, :, k]) for k in (1, 2)], 1)
    low, high = np.full((n, 2), np.inf), np.full((n, 2), -np.inf)
    np.minimum.at(low, own, flat)
    np.maximum.at(high, own, flat)
    size = np.maximum(high - low, 1e-6)
    few, many = 0.0, side / size.max()
    best = None
    for _ in range(24):
        scale = (few + many) / 2
        room = np.maximum(np.ceil(size * scale), 1) + 2 * MARGIN
        at = shelves(room[:, 0], room[:, 1], side)
        if at is None:
            many = scale
        else:
            few, best = scale, (at, scale)
    if best is None:
        # More pieces than there is room for: a texel for each, without a margin.
        wide = int(np.ceil(np.sqrt(n)))
        assert wide <= side, "more pieces than texels"
        at = (np.stack([np.arange(n) % wide, np.arange(n) // wide], 1) + 0.5) * (side // wide)
        return at[own] / side
    at, scale = best
    return (at[own] + MARGIN + (flat - low[own]) * scale) / side


def lay(o, how, side):
    """Gives an object the UV layer "own", with a place in the texture for every part of it."""
    mesh = o.data
    mesh.uv_layers.active = mesh.uv_layers.new(name="own", do_init=False)
    if how == "smart":
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.select_all(action="SELECT")
        bpy.ops.uv.smart_project(angle_limit=math.radians(66), margin_method="ADD", island_margin=MARGIN / side, area_weight=0, correct_aspect=False)
        # Again, by their outlines: long boards and frames leave most of the texture empty as boxes.
        bpy.ops.uv.select_all(action="SELECT")
        bpy.ops.uv.pack_islands(udim_source="ACTIVE_UDIM", rotate=True, scale=True, margin_method="ADD", margin=MARGIN / side, shape_method="CONCAVE")
        bpy.ops.object.mode_set(mode="OBJECT")
        return
    if how == "cells":
        at = cells(mesh, side)
    else:
        points = np.empty(len(mesh.vertices) * 3, np.float32)
        mesh.vertices.foreach_get("co", points)
        m = np.array(o.matrix_world)
        points = points.reshape(-1, 3) @ m[:3, :3].T + m[:3, 3]
        fit = lambda flat, low, high, tall: (flat - low) / (high - low) * (np.float32([side, tall]) - 8) + 4
        if how == "plan":
            at = fit(points[:, :2], points[:, :2].min(0), points[:, :2].max(0), side) / side
    corner = np.empty(len(mesh.loops), np.int32)
    mesh.loops.foreach_get("vertex_index", corner)
    if how != "front":
        mesh.uv_layers["own"].data.foreach_set("uv", at[corner].astype(np.float32).ravel())
        return
    # Which wall each face is of: 0 the garden's, then the two sides and the one at the back, in strips above it.
    first, count = (np.empty(len(mesh.polygons), np.int32) for _ in range(2))
    mesh.polygons.foreach_get("loop_start", first)
    mesh.polygons.foreach_get("loop_total", count)
    middle = np.add.reduceat(points[corner], first) / count[:, None]
    low, high = points.min(0), points.max(0)
    wall = np.select([middle[:, 1] > high[1] - 0.3, middle[:, 0] < low[0] + 0.3, middle[:, 0] > high[0] - 0.3], [0, 1, 2], 3)
    wall = np.repeat(wall, count)
    at = np.empty((len(corner), 2))
    foot = 0
    for k, (across, tall) in enumerate([(0, 0.7), (1, 0.1), (1, 0.1), (0, 0.1)]):
        flat = points[corner[wall == k]][:, [across, 2]]
        if len(flat):
            at[wall == k] = fit(flat, flat.min(0), flat.max(0), tall * side) + [0, foot * side]
        foot += tall
    mesh.uv_layers["own"].data.foreach_set("uv", (at / side).astype(np.float32).ravel())


def remember(o, random):
    """Keeps for each point of an object what its material may ask of the object, which is lost once it is one of many."""
    mesh = o.data
    points = np.empty(len(mesh.vertices) * 3, np.float32)
    mesh.vertices.foreach_get("co", points)
    mesh.attributes.new("own_place", "FLOAT_VECTOR", "POINT").data.foreach_set("vector", points)
    mesh.attributes.new("own_random", "FLOAT", "POINT").data.foreach_set("value", np.full(len(mesh.vertices), random, np.float32))
    mesh.attributes.new("own_colour", "FLOAT_VECTOR", "POINT").data.foreach_set("vector", np.tile(np.float32(o.color[:3]), len(mesh.vertices)))
    drawn = next((l for l in mesh.uv_layers if l.active_render), None)
    if drawn:
        uv = np.empty(len(mesh.loops) * 2, np.float32)
        drawn.data.foreach_get("uv", uv)
        layer = mesh.uv_layers.new(name="own_drawn", do_init=False)
        layer.data.foreach_set("uv", uv)
        layer.active_render = True


def recall(tree):
    """Has a material ask its points instead."""
    for n in list(tree.nodes):
        # Where a picture lies on a shape that names no layer for it: joined shapes disagree on which layer that is.
        ends = [l.to_socket for l in n.outputs["UV"].links] if n.bl_idname == "ShaderNodeTexCoord" or n.bl_idname == "ShaderNodeUVMap" and not n.uv_map else []
        if n.bl_idname == "ShaderNodeTexImage" and not n.inputs["Vector"].is_linked:
            ends = [n.inputs["Vector"]]
        if ends:
            a = tree.nodes.new("ShaderNodeAttribute")
            a.attribute_name = "own_drawn"
            for e in ends:
                tree.links.new(a.outputs["Vector"], e)
        for out, name, socket in ((("Object", "own_place", "Vector"),) if n.bl_idname == "ShaderNodeTexCoord" else (("Random", "own_random", "Fac"), ("Color", "own_colour", "Vector")) if n.bl_idname == "ShaderNodeObjectInfo" else ()):
            ends = [l.to_socket for l in n.outputs[out].links]
            if ends:
                a = tree.nodes.new("ShaderNodeAttribute")
                a.attribute_name = name
                for e in ends:
                    tree.links.new(a.outputs[socket], e)


def single(objects):
    """One object of all of them."""
    bpy.ops.object.select_all(action="DESELECT")
    for o in objects:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objects[0]
    if len(objects) > 1:
        bpy.ops.object.join()
    return bpy.context.view_layer.objects.active


def strands(name, whole, side, images):
    """Paints the curves `name` over the pictures of `whole`, laid out from above: of those over a texel the highest, darker the
    deeper it lies between the rest."""
    data = bpy.data.objects[name].data
    n = len(data.curves)
    get = lambda at, what, wide: np.array([0], np.float32) if at is None else (lambda v: (at.data.foreach_get(what, v), v.reshape(-1, wide))[1])(np.empty(len(at.data) * wide, np.float32))
    points = get(data.attributes["position"], "vector", 3).reshape(n, -1, 3)
    wide = get(data.attributes["radius"], "value", 1).reshape(n, -1)
    tint = get(data.attributes["tint"], "color", 4)[:, :3]
    corners = np.empty(len(whole.data.vertices) * 3, np.float32)
    whole.data.vertices.foreach_get("co", corners)
    m = np.array(whole.matrix_world)
    flat = (corners.reshape(-1, 3) @ m[:3, :3].T + m[:3, 3])[:, :2]
    low, texel = flat.min(0), (flat.max(0) - flat.min(0)) / (side - 4)
    steps, last = 8, points.shape[1] - 1
    along = np.linspace(0, last, steps * last + 1)
    k = np.minimum(along.astype(int), last - 1)
    f = (along - k)[None, :, None]
    spine = (points[:, k] * (1 - f) + points[:, k + 1] * f).reshape(-1, 3)
    thick = (wide[:, k] * (1 - f[..., 0]) + wide[:, k + 1] * f[..., 0]).ravel()
    who = np.repeat(np.arange(n), len(along))
    shade = np.tile(0.58 + 0.42 * along / last, n)
    at = np.floor((spine[:, :2] - low) / texel + 2).astype(int)
    height, source = np.full(side * side, -1.0), np.zeros(side * side, np.int64)
    reach = np.ceil(wide.max() / texel).astype(int)
    for dy in range(-reach[1], reach[1] + 1):
        for dx in range(-reach[0], reach[0] + 1):
            c = at + (dx, dy)
            off = (((c - 2 + 0.5) * texel + low - spine[:, :2]) ** 2).sum(1)
            own = np.nonzero((off < thick**2) & (c >= 0).all(1) & (c < side).all(1))[0]
            z = spine[own, 2] + np.sqrt(thick[own] ** 2 - off[own])
            order = np.argsort(z, kind="stable")
            own, z, spot = own[order], z[order], (c[own, 1] * side + c[own, 0])[order]
            # The last written to a texel is its highest.
            top, by = np.full(side * side, -1.0), np.zeros(side * side, np.int64)
            top[spot], by[spot] = z, own
            above = top > height
            height[above], source[above] = top[above], by[above]
    covered = (height > -1).reshape(side, side)
    h = np.where(covered, height.reshape(side, side), points[..., 2].min())

    def blurred(a, r):
        for axis in (0, 1):
            total = np.cumsum(np.concatenate([np.repeat(a.take([0], axis), r + 1, axis), a, np.repeat(a.take([-1], axis), r, axis)], axis), axis)
            a = (total.take(range(2 * r + 1, total.shape[axis]), axis) - total.take(range(total.shape[axis] - 2 * r - 1), axis)) / (2 * r + 1)
        return a

    deep = np.mean([(blurred(h, r) - h) / (r * texel.mean()) for r in (3, 8)], 0)
    open_ = np.clip(0.56 - 0.8 * deep, 0.08, 1)
    # Light that gets out of the pile has met several yarns, each of which takes more of its colour's opposite.
    deeper = tint**1.7
    deeper *= 1.1 * (tint**1.2).mean(0) / deeper.mean(0)
    colour = deeper[who[source]].reshape(side, side, 3) * (shade[source].reshape(side, side) * open_)[..., None]
    # Where the pile is worn or trodden apart the yarns about it go on, dark.
    near = blurred(covered.astype(np.float64), 24)[..., None]
    colour = np.where(covered[..., None], colour, 0.4 * np.stack([blurred(colour[..., k] * covered, 24) for k in range(3)], -1) / np.maximum(near, 1e-3))
    soft = blurred(h, 1)
    slope = np.stack([-np.gradient(soft, texel[0], axis=1), -np.gradient(soft, texel[1], axis=0), np.ones_like(h)], -1)
    slope[..., :2] = np.clip(slope[..., :2], -1.5, 1.5)
    slope /= np.linalg.norm(slope, axis=-1, keepdims=True)
    for what, new in (("base", np.where(colour <= 0.0031308, 12.92 * colour, 1.055 * np.maximum(colour, 1e-9) ** (1 / 2.4) - 0.055)), ("normal", slope * 0.5 + 0.5)):
        old = np.empty(side * side * 4, np.float32)
        images[what].pixels.foreach_get(old)
        old = old.reshape(side, side, 4)
        old[..., :3] = new
        images[what].pixels.foreach_set(old.ravel())
    print("STRANDS", name, n, "cover", covered.mean(), "mean colour", colour[covered].mean(0), flush=True)


def gaps(whole, side, base):
    """Darkens the colour under each board, where a gap too fine for the engine's shadows keeps the light out."""
    mesh, scene = whole.data, bpy.context.scene
    # The wall at the garden is modelled inside out, and would look for what covers it in the house.
    away = np.empty(len(mesh.polygons) * 3, np.float32)
    mesh.polygons.foreach_get("normal", away)
    away = away.reshape(-1, 3)[:, 1] < -0.5
    mesh.polygons.foreach_set("select", away)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.flip_normals()
    bpy.ops.object.mode_set(mode="OBJECT")
    image = bpy.data.images.new(base.name + "_gaps", side, side, alpha=False)
    image.colorspace_settings.name = "Non-Color"
    for n in {n for s in whole.material_slots for n in s.material.node_tree.nodes if n.bl_idname == "ShaderNodeTexImage" and n == s.material.node_tree.nodes.active}:
        n.image = image
    hidden = {o: o.hide_render for o in bpy.data.objects}
    for o in hidden:
        o.hide_render = o != whole
    samples, scene.cycles.samples = scene.cycles.samples, 32
    scene.world = scene.world or bpy.data.worlds.new("gaps")
    scene.world.light_settings.distance = 0.03
    bpy.ops.object.bake(type="AO", margin=4, use_clear=True, target="IMAGE_TEXTURES", uv_layer="own")
    scene.cycles.samples = samples
    for o, h in hidden.items():
        o.hide_render = h
    colour, open_ = (np.empty(side * side * 4, np.float32) for _ in range(2))
    base.pixels.foreach_get(colour)
    image.pixels.foreach_get(open_)
    print("GAPS", np.percentile(open_[::4], (1, 5, 20, 50)))
    # sRGB: a power of what it stands for.
    colour.reshape(-1, 4)[:, :3] *= (open_[::4] ** (1 / 2.2))[:, None]
    base.pixels.foreach_set(colour)
    bpy.data.images.remove(image)


def cloth(m):
    """Half of what it sends is on the side the light comes from, half on the other."""
    m.pop("alphaMode", None)  # with an alpha test it would be a leaf
    m.setdefault("extensions", {})["KHR_materials_diffuse_transmission"] = {"diffuseTransmissionFactor": 0.5}


def leaf(passed):
    """What a thin thing reflects is its picture; `passed` is what goes through against that, on average, for each colour, or
    None for what has holes only: then the picture is all it sends, and the engine's 0.62 of that goes through."""

    def change(m):
        if not m["name"].endswith("_thin"):
            return
        most = 0 if passed is None else float(passed.max())
        # The extension takes what goes through off the picture's own; the importer's factor puts it back.
        m["pbrMetallicRoughness"]["baseColorFactor"] = [1 + most if most else 1 / 1.62] * 3 + [1]
        if most:
            m.setdefault("extensions", {})["KHR_materials_diffuse_transmission"] = {"diffuseTransmissionFactor": most / (1 + most), "diffuseTransmissionColorFactor": [float(x) / most for x in passed]}

    return change


def passes(name, paints):
    """What the leaves among `paints` let through against what they reflect, red, green and blue, or None without any."""
    if not any(p.leafy for p in paints):
        return None
    sums = []
    for what in ("front", "back"):
        image = bpy.data.images.new("%s_%s" % (name, what), 256, 256, alpha=False, float_buffer=True)
        for p in paints:
            p.show(what, image)
        bpy.ops.object.bake(type="EMIT", margin=0, use_clear=True, target="IMAGE_TEXTURES", uv_layer="own")
        colour = np.empty(256 * 256 * 4, np.float32)
        image.pixels.foreach_get(colour)
        sums.append(colour.reshape(-1, 4)[:, :3].sum(0))
    print("LETS THROUGH", name, sums[1] / sums[0], "of", sums[0] / sums[0].sum(), flush=True)
    return sums[1] / sums[0]


def rewrite(path, change):
    """Calls `change` with each material of a .glb and keeps what it makes of them."""
    raw = open(path, "rb").read()
    size = struct.unpack_from("<I", raw, 12)[0]
    doc = json.loads(raw[20 : 20 + size])
    for m in doc["materials"]:
        change(m)
    used = sorted({*doc.get("extensionsUsed", ()), *(e for m in doc["materials"] for e in m.get("extensions", ()))})
    if used:
        doc["extensionsUsed"] = used
    text = json.dumps(doc).encode()
    text += b" " * (-len(text) % 4)
    rest = raw[20 + size :]
    with open(path, "wb") as f:
        f.write(struct.pack("<4sIIII", b"glTF", 2, 20 + len(text) + len(rest), len(text), 0x4E4F534A) + text + rest)


def bake(name, objects, how, side, out, stand):
    """Writes `name`.glb of `objects`, which are ours to change; `stand` is where its own origin is."""
    started = time.time()
    for k, o in enumerate(objects):
        remember(o, (k * 0.618034) % 1)
    whole = single(objects)
    lay(whole, how, side)
    paints = {}
    for s in whole.material_slots:
        if s.material and s.material.name not in paints:
            PAINTS[s.material.name] = paints[s.material.name] = PAINTS.get(s.material.name) or Paint(s.material)
    images = {}
    holed = any(p.holed and p.drawn for p in paints.values())
    for what in ["base", "rough", "normal"] + ["alpha"] * holed:
        image = bpy.data.images.new("%s_%s" % (name, what), side, side, alpha=False)
        image.colorspace_settings.name = "sRGB" if what == "base" else "Non-Color"
        for p in paints.values():
            # Of a leaf the picture is what it reflects; cloth sends the whole of its colour, half to each side.
            p.show("front" if what == "base" and p.leafy and name not in CLOTH else what, image)
        bpy.ops.object.bake(type="NORMAL" if what == "normal" else "EMIT", margin=4, use_clear=True, target="IMAGE_TEXTURES", uv_layer="own")
        images[what] = image
    passed = None if name in CLOTH else passes(name, paints.values())
    if name in STRANDS:
        strands(STRANDS[name], whole, side, images)
    if how == "front":
        gaps(whole, side, images["base"])
    if holed:
        colour, alpha = (np.empty(side * side * 4, np.float32) for _ in range(2))
        images["base"].pixels.foreach_get(colour)
        images["alpha"].pixels.foreach_get(alpha)
        colour[3::4] = alpha[::4]
        images["base"] = bpy.data.images.new(name + "_colour", side, side, alpha=True)
        images["base"].alpha_mode = "CHANNEL_PACKED"
        images["base"].pixels.foreach_set(colour)
    # Two materials at most: what is solid, and what is thin and lets light through or has holes.
    made = {}
    for s in whole.material_slots:
        p = paints.get(s.material.name) if s.material else None
        kind = None if p is None or not p.drawn else "thin" if p.leafy or p.holed else "solid"
        if kind not in made:
            made[kind] = plain(name, kind, images)
        whole.data.materials[s.slot_index] = made[kind]
    for layer in [l.name for l in whole.data.uv_layers if l.name != "own"]:
        whole.data.uv_layers.remove(whole.data.uv_layers[layer])
    for a in [a.name for a in whole.data.color_attributes]:
        whole.data.color_attributes.remove(whole.data.color_attributes[a])
    whole.data.transform(stand.inverted() @ whole.matrix_world)
    whole.matrix_world = Matrix.Identity(4)
    if None in made:
        drop(whole, {i for i, m in enumerate(whole.data.materials) if m == made[None]})
    faces = len(whole.data.polygons)
    if faces == 0:
        return False
    bpy.ops.export_scene.gltf(filepath=os.path.join(out, name + ".glb"), use_selection=True, export_yup=True, export_animations=False, export_apply=False, export_vertex_color="NONE", export_image_format="AUTO", export_materials="EXPORT")
    rewrite(os.path.join(out, name + ".glb"), cloth if name in CLOTH else leaf(passed))
    print("MODEL", name, faces, "faces", side, "%.0f s" % (time.time() - started), sorted(str(k) for k in made), flush=True)
    bpy.data.objects.remove(whole)
    for i in list(bpy.data.images):
        if i.name.startswith(name + "_"):
            bpy.data.images.remove(i)
    return True


PAINTS = {}


def drop(o, slots):
    """Deletes the faces of the material slots `slots`."""
    import bmesh

    b = bmesh.new()
    b.from_mesh(o.data)
    bmesh.ops.delete(b, geom=[f for f in b.faces if f.material_index in slots], context="FACES")
    b.to_mesh(o.data)
    b.free()


def plain(name, kind, images):
    m = bpy.data.materials.new("%s_%s" % (name, kind))
    # The film's renderer sees both sides of a face, so many of the faces are the wrong way round.
    m.use_backface_culling = False
    n = m.node_tree.nodes
    main = next(x for x in n if x.bl_idname == "ShaderNodeBsdfPrincipled")
    link = m.node_tree.links.new
    if kind is None:
        return m
    pictures = {}
    for what in ("base", "rough", "normal"):
        pictures[what] = n.new("ShaderNodeTexImage")
        pictures[what].image = images[what]
    link(pictures["base"].outputs["Color"], main.inputs["Base Color"])
    if kind == "thin":
        # Cut out at a half, which is how the engine knows what light comes through.
        cut = n.new("ShaderNodeMath")
        cut.operation = "GREATER_THAN"
        cut.inputs[1].default_value = 0.5
        link(pictures["base"].outputs["Alpha"], cut.inputs[0])
        link(cut.outputs[0], main.inputs["Alpha"])
    split = n.new("ShaderNodeSeparateColor")
    link(pictures["rough"].outputs["Color"], split.inputs[0])
    link(split.outputs[1], main.inputs["Roughness"])
    link(split.outputs[2], main.inputs["Metallic"])
    bend = n.new("ShaderNodeNormalMap")
    link(pictures["normal"].outputs["Color"], bend.inputs["Color"])
    link(bend.outputs["Normal"], main.inputs["Normal"])
    return m


def record(m):
    """`bagel.Instance` for the matrix `m`: position, scale and rotation in the engine's axes."""
    p, q, s = m.decompose()
    return struct.pack("<8f", p.x, p.z, -p.y, (abs(s.x) + abs(s.y) + abs(s.z)) / 3, q.x, q.z, -q.y, q.w)


def part(folder, out, name, only=None):
    path = os.path.join(out, name + ".placed")
    # With only some of them made again the rest stand where they did.
    text = open(path, "rb").read() if only and os.path.exists(path) else b""
    for pose in POSES.get(name, (None,)):
        text = joined(text, made(folder, out, name, only, pose))
    open(path, "wb").write(text)


def joined(old, new):
    """The records of `old`, but for models that `new` has some for, and those of `new`."""
    def records(text):
        found, at = {}, 0
        while at < len(text):
            to = text[at + 1 : at + 1 + text[at]]
            end = at + 1 + len(to) + 4
            end += 32 * struct.unpack_from("<I", text, end - 4)[0]
            found[to] = text[at:end]
            at = end
        return found
    return b"".join({**records(old), **records(new)}.values())


def made(folder, out, name, only, pose):
    """Makes the models of a part as it is in the film's frame `pose`, and returns where they stand."""
    PAINTS.clear()
    bpy.ops.wm.open_mainfile(filepath=os.path.join(folder, name + ".blend"), load_ui=False, use_scripts=False)
    os.makedirs(out, exist_ok=True)
    scene = bpy.context.scene
    scene.frame_set(1 + (pose or 0))
    depsgraph = bpy.context.evaluated_depsgraph_get()
    # What is drawn: the objects of each shape, and where it stands. What an empty stands about as a whole is one shape.
    sources, stands = {}, {}
    for i in depsgraph.object_instances:
        o = i.object.original
        if o.type != "MESH" or not (i.is_instance or i.show_self):
            continue
        base = i.parent.matrix_world.copy() if i.is_instance and i.parent.type == "EMPTY" else None
        if base is not None:
            key = "@" + i.parent.original.instance_collection.name
            sources.setdefault(key, {})[o.name] = (o, base.inverted() @ i.matrix_world)
            stands.setdefault(key, {})[i.parent.name] = base
            continue
        key = o.data.name if o.data.users > 1 else o.name
        sources.setdefault(key, {o.name: (o, None)})
        at = stands.setdefault(key, {})
        at[len(at)] = i.matrix_world.copy()
    given = means(depsgraph)
    work = bpy.data.collections.new("work")
    groups, placed, ready = {}, {}, {}
    for key, members in sources.items():
        o = next(iter(members.values()))[0]
        whole, at = key[0] == "@", list(stands[key].values())
        tag = key if whole else o.name + ("" if o.parent is None else " <" + o.parent.name)
        rule = next(r for r in GROUPS[name] if re.search(r[0], tag if whole or r[0][:1] == "<" else o.name.split("_", 1)[-1]))
        if rule[1] is None:
            print("LEFT", tag)
            continue
        alone = rule[1] == "*"
        # By the part's name first: the same fallen leaves lie in several parts.
        to = re.sub(r"\W+", "_", name + "_" + key.strip("@").removeprefix(name + "_")).lower() if alone else rule[1]
        if pose is not None:
            to += "_%d" % pose
        if only and not re.search(only, to):
            continue
        groups[to] = rule
        if alone:
            placed[to] = at
        for o, local in members.values():
            mesh = bpy.data.meshes.new_from_object(o.evaluated_get(depsgraph), preserve_all_data_layers=True, depsgraph=depsgraph)
            if len(mesh.polygons) == 0:
                continue
            for s in o.material_slots:
                if s.link == "OBJECT":
                    mesh.materials[s.slot_index] = s.material
            for attribute, value in given.get(o.name, {}).items():
                if attribute not in mesh.attributes:
                    mesh.attributes.new(attribute, "FLOAT_VECTOR", "POINT").data.foreach_set("vector", np.tile(np.float32(value), len(mesh.vertices)))
            # A shape of its own is painted at the first place it stands, or as a whole about the origin.
            for k, m in enumerate([local] if whole else at[:1] if alone else at):
                copy = bpy.data.objects.new("work", mesh.copy() if k else mesh)
                copy.matrix_world = m
                copy.color = o.color
                ready.setdefault(to, []).append((copy, m if alone and not whole else None))
    pivots = {o.name: o.matrix_world.copy() for o in bpy.data.objects if o.type == "EMPTY"}
    asked = set()
    for m in bpy.data.materials:
        for t in set(trees(m.node_tree)) if m.node_tree else ():
            # Not by name: every material's tree has the same.
            if t.as_pointer() not in asked:
                asked.add(t.as_pointer())
                recall(t)
            for n in t.nodes:
                if n.bl_idname == "ShaderNodeAttribute" and n.attribute_type == "INSTANCER":
                    n.attribute_type = "GEOMETRY"
    # Nothing else is in the scene while they are painted.
    for c in list(scene.collection.children):
        scene.collection.children.unlink(c)
    for o in list(scene.collection.objects):
        scene.collection.objects.unlink(o)
    scene.collection.children.link(work)
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 4
    scene.cycles.use_denoising = False
    scene.render.threads_mode = "FIXED"
    scene.render.threads = 4
    text = b""
    for to, parts in ready.items():
        for o, _ in parts:
            work.objects.link(o)
        bpy.context.view_layer.update()
        stand = next((s for _, s in parts if s), Matrix.Identity(4))
        if to in PIVOTS:
            stand = Matrix.Translation(pivots[PIVOTS[to]].translation)
            placed[to] = [stand]
        if bake(to, [o for o, _ in parts], *groups[to][2:], out, stand):
            spots = placed.get(to, [Matrix.Identity(4)])
            text += bytes([len(to)]) + to.encode() + struct.pack("<I", len(spots)) + b"".join(map(record, spots))
    return text


# What turns, by the empty it turns about.
PIVOTS = {"door_leaf": "DOOR_PIVOT_leaf", "door_lever_in": "DOOR_PIVOT_lever_in", "door_lever_out": "DOOR_PIVOT_lever_out"}


def means(depsgraph):
    """For each scattered object the mean of the vectors and numbers its instances are given, by their name."""
    found = {}
    for o in list(depsgraph.objects):
        if o.type != "MESH" or not any(m.type == "NODES" for m in o.original.modifiers):
            continue
        geometry = o.evaluated_geometry()
        cloud = geometry.instances_pointcloud()
        if cloud is None:
            continue
        index = np.empty(len(cloud.points), np.int32)
        cloud.attributes[".reference_index"].data.foreach_get("value", index)
        refs = geometry.instance_references()
        for a in cloud.attributes:
            if a.name.startswith(".") or a.data_type not in ("FLOAT", "FLOAT_VECTOR"):
                continue
            wide = 3 if a.data_type == "FLOAT_VECTOR" else 1
            v = np.empty(len(index) * wide, np.float32)
            a.data.foreach_get("vector" if wide == 3 else "value", v)
            v = np.broadcast_to(v.reshape(-1, wide), (len(index), 3))
            for r in np.unique(index):
                name = getattr(refs[r], "name", None)
                if name:
                    found.setdefault(name, {})[a.name] = v[index == r].mean(0)
    return found


DUST = (0.66, 0.635, 0.56)  # between what the film's dirt sends back and lets through, linear
SMUDGED = 0.25  # the cover the map's alpha of 1 stands for
WOVEN = 0.27  # of light that comes straight on, what an insect screen stops


def glass(folder, out):
    """The panes, each both its sheets in one: `bagel.Pane`s and the map of their dirt, a square of RGBA."""
    side = 1024
    atlas = np.zeros((side, side), np.float32)
    panes = []

    def sheet(image, uv, wide, tall, weigh):
        """What of the light dirt stops across a sheet whose corners have `uv`, by the film's own rule `weigh`."""
        w, h = image.size
        texels = np.array(image.pixels[:], np.float32).reshape(h, w, 4)
        x = (np.linspace(uv[0], uv[2], wide * 4) * w).astype(int).clip(0, w - 1)
        y = (np.linspace(uv[1], uv[3], tall * 4) * h).astype(int).clip(0, h - 1)
        return weigh(texels[np.ix_(y, x)]).reshape(tall, 4, wide, 4).mean((1, 3))

    def add(low, high, y, at, size, covers):
        cover = 1 - (1 - covers[0]) * (1 - covers[1])
        atlas[at[1] : at[1] + size[1], at[0] : at[0] + size[0]] = cover
        inset = 0.5 / side
        spot = (at[0] / side + inset, at[1] / side + inset, size[0] / side - 2 * inset, size[1] / side - 2 * inset)
        middle = ((low[0] + high[0]) / 2, (low[2] + high[2]) / 2)
        screened = any(a[0] < middle[0] < b[0] and a[2] < middle[1] < b[2] for a, b in screens)
        panes.append((low[0], low[2], -y, high[0] - low[0], 0, 0, 0, high[2] - low[2], 0, 2, *spot, SMUDGED, WOVEN * screened))

    picture = lambda m: next(n.image for n in m.node_tree.nodes if n.type == "TEX_IMAGE")
    bpy.ops.wm.open_mainfile(filepath=os.path.join(folder, "SHELL.blend"), load_ui=False)
    o = bpy.data.objects["SHELL_screens"]
    own = pieces(o.data)
    at = np.array([o.matrix_world @ v.co for v in o.data.vertices])
    screens = [(at[own == k].min(0), at[own == k].max(0)) for k in range(own.max() + 1)]
    o = bpy.data.objects["SHELL_panes"]
    uv = o.data.uv_layers.active.data
    # A sheet to every loose piece; the two of a pane follow each other.
    found = []
    sheets = {}
    for v, t, piece in zip(o.data.loops, uv, pieces(o.data)[[v.vertex_index for v in o.data.loops]]):
        sheets.setdefault(piece, []).append((*(o.matrix_world @ o.data.vertices[v.vertex_index].co), *t.uv))
    for ends in sheets.values():
        low = min(ends, key=lambda e: round(e[0], 2) + round(e[2], 2))
        high = max(ends, key=lambda e: round(e[0], 2) + round(e[2], 2))
        found.append((low, high))
    found.sort(key=lambda s: (round(s[0][0], 1), round(s[0][2], 1), s[0][1]))
    size = (332, 340)
    for i in range(0, len(found), 2):
        pair = found[i : i + 2]
        covers = [sheet(picture(o.active_material), (*a[3:], *b[3:]), *size, lambda t: 0.055 * t[..., 0] + 0.09 * t[..., 2] + 0.05 * t[..., 1] + 0.0025) for a, b in pair]
        add(*pair[0], sum(a[1] for a, _ in pair) / 2, (size[0] * (i // 2 % 2), size[1] * (i // 4)), size, covers)
    bpy.ops.wm.open_mainfile(filepath=os.path.join(folder, "DOOR.blend"), load_ui=False)
    bpy.context.view_layer.update()
    # The door's comes last: the game turns it.
    leaf = [bpy.data.objects["DOOR_glass_" + n] for n in ("in", "out")]
    ends = [[o.matrix_world @ v.co for v in o.data.vertices] for o in leaf]
    covers = [sheet(picture(o.active_material), (0, 0, 1, 1), 360, side, lambda t, k=k: k * t[..., 0] ** 1.35 + 0.002) for o, k in zip(leaf, (0.30, 0.26))]
    low, high = (tuple(f(p[k] for p in ends[0]) for k in range(3)) for f in (min, max))
    add(low, high, sum(p[0].y for p in ends) / 2, (664, 0), (360, side), covers)
    encoded = [round(255 * (1.055 * c ** (1 / 2.4) - 0.055)) for c in DUST]
    texels = np.empty((side, side, 4), np.uint8)
    texels[..., :3] = encoded
    texels[..., 3] = (255 * atlas / SMUDGED).round().clip(0, 255)
    with open(os.path.join(out, "panes.bin"), "wb") as f:
        f.write(struct.pack("<I", len(panes)) + b"".join(struct.pack("<16f", *p) for p in panes) + texels.tobytes())
    print("PANES", len(panes), "cover, mean and most", atlas[atlas > 0].mean(), atlas.max())
    for p in panes:
        print("PANE", [round(x, 3) for x in p])


if __name__ == "__main__":
    if bpy is None:
        film(*sys.argv[1:3])
    else:
        arguments = sys.argv[sys.argv.index("--") + 1 :]
        if arguments[2] == "GLASS":
            glass(*arguments[:2])
        else:
            part(*arguments)
