"""For Blender: parts with materials whose worn edges, dust in the corners, grain and scratches are baked into one set of pictures and
written as a model. Shapes as gear.py has them: metres, x to the rider's left, facing -y, z up."""
import os
import bmesh
import bpy
import numpy as np

unit = lambda v: np.asarray(v, float) / np.linalg.norm(v)
THINGS, WAYS = [], {}
# Fine scratches, white on black (decal.py).
SCRATCH = ''


def fresh():
    bpy.ops.wm.read_factory_settings(use_empty=True); THINGS.clear(); s = bpy.context.scene; s.render.engine = 'CYCLES'
    p = bpy.context.preferences.addons['cycles'].preferences; p.compute_device_type = 'METAL'; p.get_devices()
    for d in p.devices: d.use = d.type == 'METAL'
    s.cycles.device = 'GPU'; s.cycles.samples = 24; s.world = bpy.data.worlds.new('w')


def picture(path):
    return bpy.data.images.get(os.path.basename(path)) or bpy.data.images.load(path)


def stuff(name, colour, metal=0.0, rough=0.5, wear=None, worn=0.5, dust=0.25, grain=(900, 0.00004), lumps=(60, 0.0), scratch=0.3, image=None, round=0.0006, speckle=0.0, ink=None, relief=0.0, weave=0.0):
    """A material: `wear` the (colour, metal, roughness) bared at its edges and in its scratches, `worn` how far; `dust` in its corners and lying on it;
    `grain` and `lumps` a (size per metre, depth) of relief; `image` laid by the parts' own places in it, raised where it is bright by `relief`, `ink` over that by those in the layer `ink`;
    `weave` threads to the picture's width."""
    if name in bpy.data.materials: return bpy.data.materials[name]
    m = bpy.data.materials.new(name); m.use_nodes = True; t = m.node_tree; t.nodes.clear(); link = t.links.new
    def node(kind, inputs={}, **props):
        n = t.nodes.new('ShaderNode' + kind)
        for k, v in props.items(): setattr(n, k, v)
        for k, v in inputs.items():
            if isinstance(v, bpy.types.NodeSocket): link(v, n.inputs[k])
            else: n.inputs[k].default_value = v
        return n
    def do(op, a, b=0.0, c=0.0): return node('Math', {0: a, 1: b, 2: c}, operation=op).outputs[0]
    def ramp(x, lo, hi): return node('MapRange', {0: x, 1: lo, 2: hi}, interpolation_type='SMOOTHSTEP').outputs[0]
    def mix(f, a, b):
        n = node('Mix', {}, data_type='RGBA')
        for k, v in ((0, f), (6, a), (7, b)):
            if isinstance(v, bpy.types.NodeSocket): link(v, n.inputs[k])
            else: n.inputs[k].default_value = (*v, 1) if k else v
        return n.outputs[2]
    at = node('TexCoord').outputs['Object']; noise = lambda s, d=4, r=0.6: node('TexNoise', {'Vector': at, 'Scale': s, 'Detail': d, 'Roughness': r}).outputs[0]
    geo = node('NewGeometry'); even = node('Bevel', {'Radius': round}, samples=6).outputs[0]; broad = node('Bevel', {'Radius': 0.0022}, samples=8).outputs[0]
    # Where the wide rounding leaves the surface's own way there is an edge; outer ones and corners are told apart by what lies about them.
    bend = do('SUBTRACT', 1.0, node('VectorMath', {0: broad, 1: geo.outputs['Normal']}, operation='DOT_PRODUCT').outputs['Value'])
    out = node('AmbientOcclusion', {'Distance': 0.004}, samples=8, inside=True).outputs[1]; near = node('AmbientOcclusion', {'Distance': 0.016}, samples=12).outputs[1]
    blot = noise(45, 6, 0.65); fine = noise(420, 3); edge = do('MULTIPLY', ramp(bend, 0.015, 0.14), ramp(near, 0.55, 0.85)); edge = ramp(do('ADD', edge, do('MULTIPLY', do('SUBTRACT', blot, 0.5), 1.5)), 1.05 - 0.75 * worn, 1.35 - 0.75 * worn)
    line = node('TexImage', {'Vector': node('Mapping', {'Vector': at, 'Scale': (6.5, 6.5, 6.5)}).outputs[0]}, image=picture(SCRATCH), projection='BOX', projection_blend=0.2); line.image.colorspace_settings.name = 'Non-Color'; line = do('MULTIPLY', line.outputs[0], ramp(blot, 0.42, 0.62)); line = do('MULTIPLY', line, scratch)
    if image: im = node('TexImage', {'Vector': node('UVMap', uv_map='art').outputs[0]}, image=picture(image), extension='REPEAT' if weave else 'EXTEND').outputs[0]; colour = im
    if ink: im = node('TexImage', {'Vector': node('UVMap', uv_map='ink').outputs[0]}, image=picture(ink)).outputs[0]; im.node.image.colorspace_settings.name = 'Non-Color'; colour = mix(do('MULTIPLY', do('POWER', do('SUBTRACT', 1.0, im), 0.55), 0.95), colour, (0.030, 0.036, 0.040))
    tone = do('ADD', 1.0, do('MULTIPLY', do('SUBTRACT', blot, 0.5), 0.35)); base = node('VectorMath', {0: colour if image or ink else tuple(colour), 'Scale': tone}, operation='SCALE').outputs[0]; me = metal; ro = do('ADD', rough, do('MULTIPLY', do('SUBTRACT', noise(130, 5), 0.5), 0.30 * (1 - 0.4 * metal)))
    if wear:
        gone = do('MAXIMUM', edge, do('MULTIPLY', line, 1.0)); base = mix(gone, base, wear[0]); me = do('ADD', metal, do('MULTIPLY', gone, wear[1] - metal)); ro = do('ADD', ro, do('MULTIPLY', gone, wear[2] - rough))
    if speckle: base = mix(do('MULTIPLY', ramp(noise(2600, 2), 0.56, 0.66), speckle), base, (0.25, 0.25, 0.26))
    # Dust in the corners, and thinly wherever it can lie.
    lies = node('SeparateXYZ', {0: geo.outputs['Normal']}).outputs[2]; soil = do('ADD', do('MULTIPLY', ramp(near, 0.75, 0.25), 1.1), do('MULTIPLY', ramp(lies, 0.2, 1.0), 0.32)); soil = do('MULTIPLY', soil, ramp(do('ADD', blot, do('MULTIPLY', fine, 0.35)), 0.45, 0.85)); soil = do('MINIMUM', do('MULTIPLY', soil, 1.1 * dust), 0.85)
    base = mix(soil, base, (0.27, 0.145, 0.075)); ro = do('ADD', ro, do('MULTIPLY', soil, 0.95 - rough)); me = do('MULTIPLY', me, do('SUBTRACT', 1.0, soil))
    orm = node('CombineXYZ', {0: 0.0, 1: do('MINIMUM', do('MAXIMUM', ro, 0.045), 1.0), 2: me}).outputs[0]
    high = do('ADD', do('MULTIPLY', noise(grain[0], 2), grain[1]), do('SUBTRACT', do('MULTIPLY', noise(lumps[0], 3), lumps[1]), do('MULTIPLY', line, 0.00005)))
    if relief: high = do('ADD', high, do('MULTIPLY', im, relief))
    if weave:
        q = node('SeparateXYZ', {0: node('UVMap', uv_map='art').outputs[0]}).outputs; a, b = (do('SINE', do('MULTIPLY', q[i], 6.2832 * weave)) for i in (0, 1)); high = do('ADD', high, do('MULTIPLY', do('ADD', do('MULTIPLY', a, b), do('MULTIPLY', do('ABSOLUTE', a), 0.5)), 0.00007))
    bump = node('Bump', {'Height': high, 'Distance': 1.0, 'Normal': even, 'Strength': 1.0}).outputs[0]
    glow, shade, end = node('Emission'), node('BsdfDiffuse', {'Normal': bump}), node('OutputMaterial')
    WAYS[name] = dict(color=(base, glow), rough=(orm, glow), normal=(None, shade)), t, end; return m



def block(pieces, outward=True, weld=False, uvs={}):
    ps, fs, n = [], [], 0
    for p, f in pieces: ps.append(np.asarray(p, float)); fs += [[int(i) + n for i in q] for q in f]; n += len(p)
    m = bpy.data.meshes.new('part'); m.from_pydata(np.concatenate(ps).tolist(), [], fs); m.update(); o = bpy.data.objects.new('part', m); bpy.context.scene.collection.objects.link(o)
    for name, uv in uvs.items(): m.uv_layers.new(name=name).data.foreach_set('uv', np.asarray(uv, np.float32).ravel())
    if outward: b = bmesh.new(); b.from_mesh(m); bmesh.ops.remove_doubles(b, verts=b.verts[:], dist=1e-5) if weld else None; bmesh.ops.recalc_face_normals(b, faces=b.faces[:]); b.to_mesh(m); b.free()
    return o


def add(material, pieces, bevel=0.0, subdivide=0, cast=0.0, even=2, thick=0.0, flat=False, art=None, segments=3, angle=0.6, both=False, fewer=0.0, hole=None, weld=False, uvs={}):
    """(points, faces) pairs as one part. `cast` melts them together on a grid that wide, their inner corners rounded `even` times over; `art(p, n)` is where
    points lie in the material's picture; `both` adds the mirror image; `hole` is cut out of it; `uvs` gives layers of places, a pair for every
    corner of every face, that go through all this."""
    o = block(pieces, not thick and not uvs, weld, uvs); cutter = block(hole) if hole else None
    mod = lambda kind, **k: [setattr(q, a, v) for q in [o.modifiers.new(kind, kind)] for a, v in k.items()]
    if cast: mod('REMESH', mode='VOXEL', voxel_size=cast, use_smooth_shade=True); mod('SMOOTH', iterations=even, factor=0.5); mod('DECIMATE', decimate_type='COLLAPSE', ratio=fewer or 0.35)
    if subdivide: mod('SUBSURF', levels=subdivide)
    if thick: mod('SOLIDIFY', thickness=thick, offset=0)
    if hole: mod('BOOLEAN', object=cutter, operation='DIFFERENCE', solver='EXACT')
    if bevel: mod('BEVEL', width=bevel, segments=segments, limit_method='ANGLE', angle_limit=angle, harden_normals=False)
    if both: mod('MIRROR', use_axis=(True, False, False), use_mirror_merge=False)
    done = bpy.data.meshes.new_from_object(o.evaluated_get(bpy.context.evaluated_depsgraph_get())); [bpy.data.objects.remove(q) for q in (o, cutter) if q]; o = bpy.data.objects.new('part', done); bpy.context.scene.collection.objects.link(o)
    done.polygons.foreach_set('use_smooth', [not flat] * len(done.polygons)); done.materials.clear(); done.materials.append(material); uv = done.uv_layers.get('art') or done.uv_layers.new(name='art')
    if not flat and not cast: done.set_sharp_from_angle(angle=0.7)
    if art is not None:
        p = np.empty(len(done.vertices) * 3); done.vertices.foreach_get('co', p); q = np.empty(len(done.vertices) * 3); done.vertices.foreach_get('normal', q); w = np.asarray(art(p.reshape(-1, 3), q.reshape(-1, 3)), np.float32); k = np.empty(len(done.loops), np.int32); done.loops.foreach_get('vertex_index', k); uv.data.foreach_set('uv', w[k].ravel())
    THINGS.append(o); return o


def merged():
    bpy.ops.object.select_all(action='DESELECT')
    for o in THINGS: o.select_set(True)
    bpy.context.view_layer.objects.active = THINGS[0]; bpy.ops.object.join(); o = bpy.context.object; THINGS[:] = [o]; return o


def bake(path, size=4096, margin=5, shot=None):
    """Everything added so far as one model with its three pictures at `path`, an .npz for `glb.py`."""
    o = merged(); m = o.data; own = m.uv_layers.new(name='own'); m.uv_layers.active = own; print(os.path.basename(path), len(m.loops) // 3, 'corners/3', flush=True)
    bpy.ops.object.mode_set(mode='EDIT'); bpy.ops.mesh.select_all(action='SELECT'); bpy.ops.mesh.quads_convert_to_tris(); bpy.ops.uv.smart_project(angle_limit=1.15, island_margin=1.5 / size, margin_method='ADD', rotate_method='AXIS_ALIGNED'); bpy.ops.object.mode_set(mode='OBJECT'); own = m.uv_layers['own']
    used = np.empty(len(m.loops) * 2, np.float32); own.data.foreach_get('uv', used); used = used.reshape(-1, 2); a, b = used[::3], used[1::3]; c = used[2::3]; print('  filled %.2f' % (0.5 * np.abs((b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (c[:, 0] - a[:, 0])).sum()), flush=True)
    pictures = {}; scene = bpy.context.scene; scene.render.bake.margin = margin; scene.cycles.use_denoising = False
    for way in ('color', 'rough', 'normal'):
        im = bpy.data.images.new(way, size, size, float_buffer=False); im.colorspace_settings.name = 'sRGB' if way == 'color' else 'Non-Color'
        for s in m.materials:
            ways, t, end = WAYS[s.name]; value, shader = ways[way]
            if value is not None: t.links.new(value, shader.inputs[0])
            t.links.new(shader.outputs[0], end.inputs[0]); q = t.nodes.new('ShaderNodeTexImage'); q.image = im; t.nodes.active = q
        bpy.ops.object.bake(type='NORMAL' if way == 'normal' else 'EMIT'); buf = np.empty(size * size * 4, np.float32); im.pixels.foreach_get(buf); pictures[way] = (np.clip(buf.reshape(size, size, 4)[::-1, :, :3], 0, 1) * 255 + 0.5).astype(np.uint8); print('  baked', way, flush=True)
    p = np.empty(len(m.vertices) * 3); m.vertices.foreach_get('co', p); k = np.empty(len(m.loops), np.int32); m.loops.foreach_get('vertex_index', k); n = np.empty(len(m.loops) * 3); m.corner_normals.foreach_get('vector', n)
    turn = lambda q: np.stack([-q[:, 0], q[:, 2], q[:, 1]], -1); uv = used * [1, -1] + [0, 1]; whole = np.concatenate([p.reshape(-1, 3)[k], n.reshape(-1, 3), uv], 1).astype(np.float32); whole, index = np.unique(whole.round(6), axis=0, return_inverse=True)
    np.savez(path, position=turn(whole[:, :3]), normal=turn(whole[:, 3:6]), uv=whole[:, 6:], index=index.reshape(-1, 3), **{f'the_{k}': v for k, v in pictures.items()})

