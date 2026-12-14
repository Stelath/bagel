// The depth pyramid that selection's occlusion tests read (shaders/select.slang): one compute pass per level, each
// texel the farthest of the two by two texels below it, which is the smallest depth since depth is reversed. Texels
// past an odd edge repeat the edge, so every texel below is covered by exactly one above.
import shared;

ConstantBuffer<PyramidLevel> level;
RWStructuredBuffer<float> pyramid;
// Last, because only cs_first reads it: cs_down's pipeline binds the ones above alone.
Texture2D<float> depth;

/// The four texels below texel `id` of the level being built, clamped to the level below.
void below(uint id, out uint2 a, out uint2 b) {
    uint2 p = uint2(id % level.dst_size.x, id / level.dst_size.x) * 2;
    a = min(p, level.src_size - 1);
    b = min(p + 1, level.src_size - 1);
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_first(uint3 id : SV_DispatchThreadID) {
    if (id.x >= level.dst_size.x * level.dst_size.y) return;
    uint2 a, b;
    below(id.x, a, b);
    float d = min(min(depth.Load(int3(int2(a), 0)), depth.Load(int3(int(b.x), int(a.y), 0))), min(depth.Load(int3(int(a.x), int(b.y), 0)), depth.Load(int3(int2(b), 0))));
    pyramid[level.dst_offset + id.x] = d;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_down(uint3 id : SV_DispatchThreadID) {
    if (id.x >= level.dst_size.x * level.dst_size.y) return;
    uint2 a, b;
    below(id.x, a, b);
    uint w = level.src_size.x;
    uint s = level.src_offset;
    pyramid[level.dst_offset + id.x] = min(min(pyramid[s + a.y * w + a.x], pyramid[s + a.y * w + b.x]), min(pyramid[s + b.y * w + a.x], pyramid[s + b.y * w + b.x]));
}

/// The depth as it is, texel for pixel, for the self-test's CPU reference of the occlusion tests.
[shader("compute")]
[numthreads(64, 1, 1)]
void cs_copy(uint3 id : SV_DispatchThreadID) {
    if (id.x >= level.src_size.x * level.src_size.y) return;
    pyramid[level.dst_offset + id.x] = depth.Load(int3(int(id.x % level.src_size.x), int(id.x / level.src_size.x), 0));
}
