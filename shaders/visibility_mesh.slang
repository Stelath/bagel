// Vulkan VK_EXT_mesh_shader visibility pass for NVIDIA RTX and AMD RDNA2+: one 64-thread mesh workgroup per
// selected (instance, cluster) pair. Mirrors shaders/visibility_mesh.metal.
import shared;

ConstantBuffer<View> view;
ConstantBuffer<List> list;
StructuredBuffer<Instance> instances;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Pair> draws;
StructuredBuffer<Meshlet> meshlets;
StructuredBuffer<uint> meshlet_verts;
StructuredBuffer<uint> meshlet_tris;
StructuredBuffer<Vertex> vertices;
StructuredBuffer<uint> counts;
StructuredBuffer<Material> materials;
Texture2DArray<float4> b0, b1, b2, b3;
SamplerState material_sampler;

bool triangleVisible(float4 c0, float4 c1, float4 c2, float2 size, bool cull_back) {
    if ((c0.x < -c0.w && c1.x < -c1.w && c2.x < -c2.w) ||
        (c0.x >  c0.w && c1.x >  c1.w && c2.x >  c2.w) ||
        (c0.y < -c0.w && c1.y < -c1.w && c2.y < -c2.w) ||
        (c0.y >  c0.w && c1.y >  c1.w && c2.y >  c2.w) ||
        (c0.z <  0.0  && c1.z <  0.0  && c2.z <  0.0 ) ||
        (c0.z >  c0.w && c1.z >  c1.w && c2.z >  c2.w))
        return false;
    if (c0.w > 0.0 && c1.w > 0.0 && c2.w > 0.0) {
        float2 n0 = c0.xy / c0.w;
        float2 n1 = c1.xy / c1.w;
        float2 n2 = c2.xy / c2.w;
        float area2 = (n1.x - n0.x) * (n2.y - n0.y) - (n1.y - n0.y) * (n2.x - n0.x);
        if (cull_back ? (area2 <= 0.0) : (area2 == 0.0)) return false;
        float2 p0 = float2(n0.x * 0.5 + 0.5, 0.5 - n0.y * 0.5) * size;
        float2 p1 = float2(n1.x * 0.5 + 0.5, 0.5 - n1.y * 0.5) * size;
        float2 p2 = float2(n2.x * 0.5 + 0.5, 0.5 - n2.y * 0.5) * size;
        float2 lo = min(p0, min(p1, p2));
        float2 hi = max(p0, max(p1, p2));
        if (floor(hi.x - 0.5 + 1e-4) < ceil(lo.x - 0.5 - 1e-4) ||
            floor(hi.y - 0.5 + 1e-4) < ceil(lo.y - 0.5 - 1e-4))
            return false;
    }
    return true;
}

struct VOutOpaque {
    float4 position : SV_Position;
};

struct POutOpaque {
    nointerpolation uint id : ID;
};

struct VOutAlpha {
    float4 position : SV_Position;
    float2 uv : TEXCOORD;
};

struct POutAlpha {
    nointerpolation uint id : ID;
    nointerpolation uint mat_dither : MATDITHER;
};

groupshared float4 s_clip[256];
groupshared uint s_kept_tris[128];
groupshared uint s_kept_ids[128];
groupshared uint s_prim_count;
#ifdef WIND
groupshared WindAt s_wind;
groupshared float4 s_resp;
groupshared uint s_moves;
#endif

[shader("mesh")]
[outputtopology("triangle")]
[numthreads(64, 1, 1)]
void ms_opaque(
    uint3 gid : SV_GroupID,
    uint tid : SV_GroupIndex,
    OutputVertices<VOutOpaque, 256> out_verts,
    OutputIndices<uint3, 128> out_tris,
    OutputPrimitives<POutOpaque, 128> out_prims
) {
    uint iid = gid.y * 65535u + gid.x;
    uint args_idx = (list.top != 0 ? 4 : 0) + list.index;
    if (iid >= counts[args_idx * 7 + 1]) {
        SetMeshOutputCounts(0, 0);
        return;
    }
    uint pair = list.index * view.stride + (list.top != 0 ? view.stride - 1 - iid : iid);
    Pair p = draws[pair];
    uint cluster_idx = p.cluster & CLUSTER_MASK;
    Meshlet ml = meshlets[cluster_idx];
    Instance inst = instances[p.instance];

    if (tid == 0) {
        s_prim_count = 0;
#ifdef WIND
        uint mat = materialIndex(clusters[cluster_idx]);
        float4 r = materials[mat].wind;
        bool moves = any(r > 0) && windStrength(view.wind, inst.position) > 0;
        s_moves = moves ? 1 : 0;
        s_resp = r;
        if (moves) s_wind = windAt(view.wind, inst.position);
#endif
    }
    GroupMemoryBarrierWithGroupSync();

    for (uint i = tid; i < ml.vert_count; i += 64) {
        Vertex v = vertices[meshlet_verts[ml.vert_offset + i]];
        float3 world = (inst.position - view.eye.xyz) + rotate(inst.rotation, v.position) * inst.scale;
#ifdef WIND
        if (s_moves != 0) world += windOffset(view.wind, s_wind, s_resp, rotate(inst.rotation,v.position) * inst.scale, rotate(inst.rotation,v.pivot.xyz) * inst.scale, rotate(inst.rotation,branchRoot(v.pivot.w)) * inst.scale);
#endif
        s_clip[i] = projectRelative(view, world);
    }
    GroupMemoryBarrierWithGroupSync();

    bool cull_back = (list.index & 1) == 0;
    for (uint base = 0; base < ml.tri_count; base += 64) {
        uint t = base + tid;
        bool keep = false;
        uint packed = 0;
        if (t < ml.tri_count) {
            packed = meshlet_tris[ml.tri_offset + t];
            keep = triangleVisible(s_clip[packed & 0xff], s_clip[(packed >> 8) & 0xff], s_clip[(packed >> 16) & 0xff], view.size, cull_back);
        }
        uint lane_off = WavePrefixCountBits(keep);
        uint wave_cnt = WaveActiveCountBits(keep);
        uint wave_base = 0;
        if (WaveIsFirstLane() && wave_cnt > 0) InterlockedAdd(s_prim_count, wave_cnt, wave_base);
        wave_base = WaveReadLaneFirst(wave_base);
        if (keep) {
            uint out_t = wave_base + lane_off;
            s_kept_tris[out_t] = packed;
            s_kept_ids[out_t] = (pair << 7) | t;
        }
    }
    GroupMemoryBarrierWithGroupSync();

    uint total = s_prim_count;
    SetMeshOutputCounts(total > 0 ? ml.vert_count : 0, total);
    if (total == 0) return;
    for (uint i = tid; i < ml.vert_count; i += 64) {
        VOutOpaque vo;
        vo.position = s_clip[i];
        out_verts[i] = vo;
    }
    for (uint t = tid; t < total; t += 64) {
        uint packed = s_kept_tris[t];
        out_tris[t] = uint3(packed & 0xff, (packed >> 8) & 0xff, (packed >> 16) & 0xff);
        POutOpaque po;
        po.id = s_kept_ids[t];
        out_prims[t] = po;
    }
}

[shader("mesh")]
[outputtopology("triangle")]
[numthreads(64, 1, 1)]
void ms_alpha(
    uint3 gid : SV_GroupID,
    uint tid : SV_GroupIndex,
    OutputVertices<VOutAlpha, 256> out_verts,
    OutputIndices<uint3, 128> out_tris,
    OutputPrimitives<POutAlpha, 128> out_prims
) {
    uint iid = gid.y * 65535u + gid.x;
    uint args_idx = (list.top != 0 ? 4 : 0) + list.index;
    if (iid >= counts[args_idx * 7 + 1]) {
        SetMeshOutputCounts(0, 0);
        return;
    }
    uint pair = list.index * view.stride + (list.top != 0 ? view.stride - 1 - iid : iid);
    Pair p = draws[pair];
    uint cluster_idx = p.cluster & CLUSTER_MASK;
    uint mat = materialIndex(clusters[cluster_idx]);
    uint mat_dither = mat | ((p.cluster >> 28) << 24);
    Meshlet ml = meshlets[cluster_idx];
    Instance inst = instances[p.instance];

    if (tid == 0) {
        s_prim_count = 0;
#ifdef WIND
        float4 r = materials[mat].wind;
        bool moves = any(r > 0) && windStrength(view.wind, inst.position) > 0;
        s_moves = moves ? 1 : 0;
        s_resp = r;
        if (moves) s_wind = windAt(view.wind, inst.position);
#endif
    }
    GroupMemoryBarrierWithGroupSync();

    for (uint i = tid; i < ml.vert_count; i += 64) {
        Vertex v = vertices[meshlet_verts[ml.vert_offset + i]];
        float3 world = (inst.position - view.eye.xyz) + rotate(inst.rotation, v.position) * inst.scale;
#ifdef WIND
        if (s_moves != 0) world += windOffset(view.wind, s_wind, s_resp, rotate(inst.rotation,v.position) * inst.scale, rotate(inst.rotation,v.pivot.xyz) * inst.scale, rotate(inst.rotation,branchRoot(v.pivot.w)) * inst.scale);
#endif
        s_clip[i] = projectRelative(view, world);
    }
    GroupMemoryBarrierWithGroupSync();

    bool cull_back = (list.index & 1) == 0;
    for (uint base = 0; base < ml.tri_count; base += 64) {
        uint t = base + tid;
        bool keep = false;
        uint packed = 0;
        if (t < ml.tri_count) {
            packed = meshlet_tris[ml.tri_offset + t];
            keep = triangleVisible(s_clip[packed & 0xff], s_clip[(packed >> 8) & 0xff], s_clip[(packed >> 16) & 0xff], view.size, cull_back);
        }
        uint lane_off = WavePrefixCountBits(keep);
        uint wave_cnt = WaveActiveCountBits(keep);
        uint wave_base = 0;
        if (WaveIsFirstLane() && wave_cnt > 0) InterlockedAdd(s_prim_count, wave_cnt, wave_base);
        wave_base = WaveReadLaneFirst(wave_base);
        if (keep) {
            uint out_t = wave_base + lane_off;
            s_kept_tris[out_t] = packed;
            s_kept_ids[out_t] = (pair << 7) | t;
        }
    }
    GroupMemoryBarrierWithGroupSync();

    uint total = s_prim_count;
    SetMeshOutputCounts(total > 0 ? ml.vert_count : 0, total);
    if (total == 0) return;
    for (uint i = tid; i < ml.vert_count; i += 64) {
        Vertex v = vertices[meshlet_verts[ml.vert_offset + i]];
        VOutAlpha vo;
        vo.position = s_clip[i];
        vo.uv = float2(v.u, v.v);
        out_verts[i] = vo;
    }
    for (uint t = tid; t < total; t += 64) {
        uint packed = s_kept_tris[t];
        out_tris[t] = uint3(packed & 0xff, (packed >> 8) & 0xff, (packed >> 16) & 0xff);
        POutAlpha po;
        po.id = s_kept_ids[t];
        po.mat_dither = mat_dither;
        out_prims[t] = po;
    }
}

float cutoffAt(float cutoff, uint2 pixel) {
    if (view.frame == 0) return cutoff;
    uint h = pixel.x * 0x8da6b343u ^ pixel.y * 0xd8163841u ^ view.frame * 0xcb1ab31fu;
    h ^= h >> 16;
    h *= 0x7feb352du;
    h ^= h >> 15;
    h *= 0x846ca68bu;
    h ^= h >> 16;
    return cutoff + (float(h >> 8) / 16777216.0 - 0.5) * min(cutoff, 1 - cutoff);
}

[shader("fragment")]
uint fs_opaque(VOutOpaque v, POutOpaque p) : SV_Target {
    return p.id;
}

[shader("fragment")]
uint fs_alpha(VOutAlpha v, POutAlpha p) : SV_Target {
    uint2 px = uint2(v.position.xy);
    uint dither = p.mat_dither >> 24;
    if ((bayer(px) ^ view.dither) < dither) discard;
    Material m = materials[p.mat_dither & 0xffffffu];
    float4 base = materialTexel(m.base_color_texture, 1, b0, b1, b2, b3, material_sampler, v.uv, ddx(v.uv), ddy(v.uv));
    // Projection jitter already samples the leaf outline. Limit stochastic
    // coverage changes on backlit foliage with nearly constant mip alpha.
    float threshold = cutoffAt(m.alpha_cutoff, px);
    if (m.two_sided != 0) threshold = lerp(m.alpha_cutoff, threshold, 0.18);
    if (base.a * m.base_color_factor.a < threshold) discard;
    return p.id;
}
