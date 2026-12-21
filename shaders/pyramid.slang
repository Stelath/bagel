// The depth pyramid that selection's occlusion tests read (shaders/select.slang): up to four levels per compute
// pass using 8x8 workgroup tiles in shared memory, each texel the farthest of the two by two texels below it
// (smallest depth, since depth is reversed). Out-of-bounds lanes store 1.0 (the identity of min for reversed depth),
// so odd edges repeat identically to clamping without extra passes or global barriers between intermediate levels.
import shared;

ConstantBuffer<PyramidLevel> level;
RWStructuredBuffer<float> pyramid;
// Last, because only cs_first reads it: cs_down's pipeline binds the ones above alone.
Texture2D<float> depth;

groupshared float s0[64];
groupshared float s1[16];
groupshared float s2[4];

/// Reduces the 8x8 tile in `s0` down through up to three more pyramid levels inside the same workgroup.
void reduceTile(uint lane, uint gx, uint gy, float d0) {
    if (level.count <= 1u) return;
    s0[lane] = d0;
    GroupMemoryBarrierWithGroupSync();
    if (lane < 16u) {
        uint lx = lane & 3u;
        uint ly = lane >> 2;
        uint i0 = (ly * 2u) * 8u + (lx * 2u);
        float d1 = min(min(s0[i0], s0[i0 + 1u]), min(s0[i0 + 8u], s0[i0 + 9u]));
        uint4 dst1 = level.levels[1];
        uint2 p1 = uint2(gx * 4u + lx, gy * 4u + ly);
        if (p1.x < dst1.x && p1.y < dst1.y) pyramid[dst1.z + p1.y * dst1.x + p1.x] = d1;
        else d1 = 1.0;
        s1[lane] = d1;
    }
    if (level.count <= 2u) return;
    GroupMemoryBarrierWithGroupSync();
    if (lane < 4u) {
        uint lx = lane & 1u;
        uint ly = lane >> 1;
        uint i1 = (ly * 2u) * 4u + (lx * 2u);
        float d2 = min(min(s1[i1], s1[i1 + 1u]), min(s1[i1 + 4u], s1[i1 + 5u]));
        uint4 dst2 = level.levels[2];
        uint2 p2 = uint2(gx * 2u + lx, gy * 2u + ly);
        if (p2.x < dst2.x && p2.y < dst2.y) pyramid[dst2.z + p2.y * dst2.x + p2.x] = d2;
        else d2 = 1.0;
        s2[lane] = d2;
    }
    if (level.count <= 3u) return;
    GroupMemoryBarrierWithGroupSync();
    if (lane == 0u) {
        float d3 = min(min(s2[0], s2[1]), min(s2[2], s2[3]));
        uint4 dst3 = level.levels[3];
        uint2 p3 = uint2(gx, gy);
        if (p3.x < dst3.x && p3.y < dst3.y) pyramid[dst3.z + p3.y * dst3.x + p3.x] = d3;
    }
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_first(uint3 gid : SV_GroupID, uint lane : SV_GroupIndex) {
    uint gx = gid.x % level.tiles_x;
    uint gy = gid.x / level.tiles_x;
    uint2 p0 = uint2(gx * 8u + (lane & 7u), gy * 8u + (lane >> 3));
    uint4 dst0 = level.levels[0];
    float d = 1.0;
    if (p0.x < dst0.x && p0.y < dst0.y) {
        uint2 a = min(p0 * 2u, level.src_size - 1u);
        uint2 b = min(p0 * 2u + 1u, level.src_size - 1u);
        d = min(min(depth.Load(int3(int2(a), 0)), depth.Load(int3(int(b.x), int(a.y), 0))),
                min(depth.Load(int3(int(a.x), int(b.y), 0)), depth.Load(int3(int2(b), 0))));
        pyramid[dst0.z + p0.y * dst0.x + p0.x] = d;
    }
    reduceTile(lane, gx, gy, d);
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_down(uint3 gid : SV_GroupID, uint lane : SV_GroupIndex) {
    uint gx = gid.x % level.tiles_x;
    uint gy = gid.x / level.tiles_x;
    uint2 p0 = uint2(gx * 8u + (lane & 7u), gy * 8u + (lane >> 3));
    uint4 dst0 = level.levels[0];
    float d = 1.0;
    if (p0.x < dst0.x && p0.y < dst0.y) {
        uint2 a = min(p0 * 2u, level.src_size - 1u);
        uint2 b = min(p0 * 2u + 1u, level.src_size - 1u);
        uint w = level.src_size.x;
        uint s = level.src_offset;
        d = min(min(pyramid[s + a.y * w + a.x], pyramid[s + a.y * w + b.x]),
                min(pyramid[s + b.y * w + a.x], pyramid[s + b.y * w + b.x]));
        pyramid[dst0.z + p0.y * dst0.x + p0.x] = d;
    }
    reduceTile(lane, gx, gy, d);
}

/// The depth as it is, texel for pixel, for the self-test's CPU reference of the occlusion tests.
[shader("compute")]
[numthreads(64, 1, 1)]
void cs_copy(uint3 id : SV_DispatchThreadID) {
    if (id.x >= level.src_size.x * level.src_size.y) return;
    pyramid[level.dst_offset + id.x] = depth.Load(int3(int(id.x % level.src_size.x), int(id.x / level.src_size.x), 0));
}
