"""Writes meshes of numpy arrays as binary glTF; glb.py IN.npz OUT.glb those that baked.py has made."""
import json, struct, sys
import cv2
import numpy as np


def png(image, level=3):
    """An RGB or grey image of bytes as a file's: PNG, and JPEG for a large picture, which takes a fifth of the room."""
    n, m = image.shape[:2]; assert n == m and n & (n - 1) == 0, f'{m}x{n}: the engine takes squares with a side that is a power of two only'
    image = image[..., ::-1] if image.ndim == 3 else image
    large = [cv2.IMWRITE_JPEG_QUALITY, 96, cv2.IMWRITE_JPEG_SAMPLING_FACTOR, cv2.IMWRITE_JPEG_SAMPLING_FACTOR_444]
    ok, data = cv2.imencode('.jpg', image, large) if image.ndim == 3 and len(image) >= 2048 else cv2.imencode('.png', image, [cv2.IMWRITE_PNG_COMPRESSION, level])
    assert ok
    return data.tobytes()


def srgb(x):
    """Linear 0 to 1 as sRGB bytes."""
    x = np.clip(x, 0, 1)
    return (np.where(x < 0.0031308, 12.92 * x, 1.055 * np.power(x, 1 / 2.4) - 0.055) * 255 + 0.5).astype(np.uint8)


def write(path, parts):
    """`parts` is a list of (position, normal, uv, index, material); a material is a dict of color, normal and rough
    (PNG bytes) and factor, roughness and metallic, or the name of one that build.zig puts in its place."""
    views, accessors, images, textures, materials, primitives, blob = [], [], [], [], [], [], bytearray()

    def view(data, target=None):
        while len(blob) % 4:
            blob.append(0)
        views.append({'buffer': 0, 'byteOffset': len(blob), 'byteLength': len(data), **({'target': target} if target else {})})
        blob.extend(data)
        return len(views) - 1

    def accessor(a, kind, component, target, bounds=False):
        accessors.append({'bufferView': view(a.tobytes(), target), 'componentType': component, 'count': len(a), 'type': kind,
                          **({'min': a.min(0).tolist(), 'max': a.max(0).tolist()} if bounds else {})})
        return len(accessors) - 1

    def texture(data):
        images.append({'bufferView': view(data), 'mimeType': 'image/png' if data[:4] == b'\x89PNG' else 'image/jpeg'})
        textures.append({'source': len(images) - 1, 'sampler': 0})
        return {'index': len(textures) - 1}

    made = {}
    for p, n, uv, index, m in parts:
        if id(m) not in made:
            pbr = {'baseColorFactor': [*m.get('factor', (1, 1, 1)), 1], 'metallicFactor': m.get('metallic', 1 if 'rough' in m else 0), 'roughnessFactor': m.get('roughness', 1)}
            if 'color' in m: pbr['baseColorTexture'] = texture(m['color'])
            if 'rough' in m: pbr['metallicRoughnessTexture'] = texture(m['rough'])
            made[id(m)] = len(materials)
            materials.append({**({'name': m['name']} if 'name' in m else {}), 'pbrMetallicRoughness': pbr, **({'normalTexture': texture(m['normal'])} if 'normal' in m else {})})
        primitives.append({'attributes': {
            'POSITION': accessor(p.astype('<f4'), 'VEC3', 5126, 34962, True),
            'NORMAL': accessor(n.astype('<f4'), 'VEC3', 5126, 34962),
            'TEXCOORD_0': accessor(uv.astype('<f4'), 'VEC2', 5126, 34962)},
            'indices': accessor(index.astype('<u4').reshape(-1), 'SCALAR', 5125, 34963), 'material': made[id(m)]})
    doc = {'asset': {'version': '2.0'}, 'scene': 0, 'scenes': [{'nodes': [0]}], 'nodes': [{'mesh': 0}], 'meshes': [{'primitives': primitives}],
           'materials': materials, 'accessors': accessors, 'bufferViews': views, 'buffers': [{'byteLength': len(blob)}]}
    if images: doc |= {'images': images, 'textures': textures, 'samplers': [{}]}
    text = json.dumps(doc).encode()
    text += b' ' * (-len(text) % 4)
    blob.extend(b'\0' * (-len(blob) % 4))
    with open(path, 'wb') as f:
        f.write(struct.pack('<4sII', b'glTF', 2, 28 + len(text) + len(blob)) + struct.pack('<I4s', len(text), b'JSON') + text + struct.pack('<I4s', len(blob), b'BIN\0') + blob)


if __name__ == '__main__':
    f = np.load(sys.argv[1]); write(sys.argv[2], [(f['position'], f['normal'], f['uv'], f['index'], {k: png(f[f'the_{k}']) for k in ('color', 'rough', 'normal')})])
