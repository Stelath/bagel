// Metal 3 mesh shader for far-field voxel splats (Apple Silicon M1+): 1 thread per splat (64 splats per mesh
// threadgroup), eliminating 3x redundant vertex work and culling sub-pixel rejected / off-screen splats before
// rasterization.
#include <metal_stdlib>
using namespace metal;

struct Wind {
    float4 field;
    float4 drift;
    float4 eye;
};

struct View {
    float4x4 view_proj;
    float4 planes[6];
    float4 eye;
    float4 ray_x;
    float4 ray_y;
    float4 ray_z;
    float2 size;
    float proj_px;
    float threshold_px;
    float near;
    uint instance_total;
    uint capacity;
    uint stride;
    float band;
    uint walk_threads;
    float switch_px;
    uint far_positions;
    uint dither;
    uint frame;
    float handover;
    float handover_band;
    Wind wind;
};

struct List {
    uint index; // voxel draw slot (0..2*FAR_SLOTS-1)
    uint top;
    uint _pad0, _pad1;
};

struct Instance {
    float4 pos_scale;
    float4 rotation;
};

struct DrawArgs {
    uint index_count;
    uint instance_count;
    uint first_index;
    int base_vertex;
    uint first_instance;
};

struct ClusterArgs {
    DrawArgs draw;
    uint pairs;
    uint triangles;
};

struct FarArgs {
    DrawArgs draw;
    uint cursor;
    uint _pad0, _pad1;
};

constant uint FAR_SLOTS = 512u;
constant uint FAR_HEADER = 4u * FAR_SLOTS;
constant uint FAR_RECORDS = 4u * (FAR_SLOTS / 2u);
constant uint VOXEL_BASE = 1u << 29;

struct Counts {
    ClusterArgs lists[8];
    uint retest_instances;
    uint retest_pairs;
    uint walk_instances;
    uint far_first;
    uint far_second;
    uint instances;
    uint _pad1, _pad2;
    FarArgs far[2 * FAR_SLOTS];
};

struct FarLevel {
    float4 origin;
    float4 bounds;
    uint first;
    uint count;
    float size;
    float switch_px;
};

static inline FarLevel loadFarLevel(device const uint4* voxels, uint i) {
    uint4 c = voxels[4u * i + 2u];
    FarLevel l;
    l.origin = as_type<float4>(voxels[4u * i]);
    l.bounds = as_type<float4>(voxels[4u * i + 1u]);
    l.first = c.x;
    l.count = c.y;
    l.size = as_type<float>(c.z);
    l.switch_px = as_type<float>(c.w);
    return l;
}

static inline float3 rotate_q(float4 q, float3 v) {
    return v + 2.0f * cross(q.xyz, cross(q.xyz, v) + q.w * v);
}

static inline float hash01(uint2 p, uint salt) {
    uint h = p.x * 0x8da6b343u ^ p.y * 0xd8163841u ^ salt * 0xcb1ab31fu;
    h ^= h >> 16;
    h *= 0x7feb352du;
    h ^= h >> 15;
    h *= 0x846ca68bu;
    h ^= h >> 16;
    return float(h >> 8) / 16777216.0f;
}

constant uint BAYER[16] = { 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 };

static inline uint bayer(uint2 p) {
    return BAYER[(p.y & 3u) * 4u + (p.x & 3u)];
}

static inline float unorm8(uint x, uint shift) {
    return float((x >> shift) & 0xffu) / 255.0f;
}

static inline float snorm8(uint x, uint shift) {
    int v = int((x >> shift) & 0xffu);
    if (v > 127) v -= 256;
    return max(float(v) / 127.0f, -1.0f);
}

/// As shaders/lighting.slang's.
static inline float blockedArea(uint4 r, float3 v) {
    float3 c = min(float3(unorm8(r.x, 24u), unorm8(r.y, 0u), unorm8(r.y, 8u)), 0.99f);
    float3 tau = -log(1.0f - c);
    float shadow = dot(abs(v), float3(1.0f));
    float3 m = float3(unorm8(r.y, 16u), unorm8(r.y, 24u), unorm8(r.z, 0u)) + 1e-3f;
    float3 lean = clamp(0.5f * float3(snorm8(r.z, 8u), snorm8(r.z, 16u), snorm8(r.z, 24u)) * rsqrt(m.xxy * m.yzz), -1.0f, 1.0f);
    float3 across = v.xxy * v.yzz;
    float flakes = dot(tau * tau, v * v) + 2.0f * dot(lean * tau.xxy * tau.yzz, across);
    float most = dot(c * c, v * v) + 2.0f * dot(c.xxy * c.yzz, lean * across + (1.0f - abs(lean)) * abs(across));
    return min(shadow * (1.0f - exp(-sqrt(max(flakes, 0.0f)) / shadow)), sqrt(max(most, 0.0f)));
}

/// As shaders/lighting.slang's.
static inline bool turnsBack(uint4 r, float3 v) {
    float3 md = float3(unorm8(r.y, 16u), unorm8(r.y, 24u), unorm8(r.z, 0u));
    float3 facing = float3(int3(uint3(r.w << 16u, r.w << 12u, r.w << 8u)) >> 28) / 7.0f;
    return 1.0f + dot(facing, v) * max(md.x + md.y + md.z, 1e-3f) / max(dot(md, abs(v)), 1e-3f) < 0.5f;
}

static inline float switchOf(constant View& view, float own) {
    return own > 0.0f && view.switch_px > 0.0f ? own : view.switch_px;
}

static inline float switchDistance(constant View& view, float size, float switch_px, float scale) {
    return size * scale * view.proj_px / switch_px;
}

static inline uint ditherOf(constant View& view, float d, float from) {
    float band = min(view.band, 0.25f * from);
    return band > 0.0f && d - from < band ? 1u + uint((d - from) / band * 15.0f) : 16u;
}

static inline uint handoverOf(constant View& view, float d) {
    if (!(view.handover > 0.0f) || d <= view.handover) return 0u;
    return min(1u + uint((d - view.handover) / view.handover_band * 15.0f), 16u);
}

struct VOutVoxel {
    float4 position [[position]];
};

struct POutVoxel {
    uint id [[user(ID)]];
    uint dither [[user(DITHER)]];
};

using VoxelMesh = metal::mesh<VOutVoxel, POutVoxel, 192, 64, metal::topology::triangle>;

[[mesh]]
void ms_voxel(
    VoxelMesh out_mesh,
    uint3 gid [[threadgroup_position_in_grid]],
    uint tid [[thread_index_in_threadgroup]],
    uint simd_lane [[thread_index_in_simdgroup]],
    constant View& view [[buffer(0)]],
    constant List& slot_info [[buffer(1)]],
    device const Instance* instances [[buffer(2)]],
    device const uint* far_list [[buffer(3)]],
    device const uint4* voxels [[buffer(4)]],
    device const Counts* counts [[buffer(5)]]
) {
    uint slot = slot_info.index;
    uint inst_count = counts->far[slot].draw.instance_count;
    FarLevel l = loadFarLevel(voxels, (slot % FAR_SLOTS) / 2u);
    uint total_splats = inst_count * l.count;
    uint global_splat = (gid.y * 65535u + gid.x) * 64u + tid;

    threadgroup atomic_uint tg_prims;
    if (tid == 0u) atomic_store_explicit(&tg_prims, 0u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    bool keep = false;
    float4 c0 = 0.0f, c1 = 0.0f, c2 = 0.0f;
    uint out_id = 0u;
    uint out_dither = 16u;

    if (global_splat < total_splats) {
        uint iid = global_splat / l.count;
        uint local = global_splat - iid * l.count;
        uint record = l.first + local;
        uint index = far_list[FAR_HEADER + far_list[slot] + iid];
        Instance inst = instances[index];
        uint4 r = voxels[FAR_RECORDS + record];
        uint pos_word = voxels[view.far_positions + record / 4u][record & 3u];
        float3 local_pos = l.origin.xyz + (float3(pos_word & 1023u, (pos_word >> 10) & 1023u, pos_word >> 20) + 0.5f) * l.origin.w;
        float3 world = inst.pos_scale.xyz + rotate_q(inst.rotation, local_pos) * inst.pos_scale.w;
        float3 to_eye = view.eye.xyz - world;
        float d2 = dot(to_eye, to_eye);
        float inv_dist = rsqrt(max(d2, 1e-12f));
        float dist = d2 * inv_dist;
        float voxel = l.origin.w * inst.pos_scale.w;
        float4 qc = float4(-inst.rotation.xyz, inst.rotation.w);
        float3 way = rotate_q(qc, to_eye * inv_dist);
        float side = voxel * sqrt(blockedArea(r, way));
        float px = side * view.proj_px * inv_dist;
        bool survived = true;
        if (px < 1.0f) {
            if (hash01(uint2(index, record), 7u + 16u * view.frame) < px * px)
                side = dist / view.proj_px;
            else
                survived = false;
        }
        if (survived) {
            float2 shift = (float2(hash01(uint2(index, record), 8u), hash01(uint2(index, record), 9u)) - 0.5f) * clamp(voxel - side + dist / view.proj_px, 0.0f, voxel);
            float3 rx = view.ray_x.xyz * view.ray_x.w;
            float3 ry = view.ray_y.xyz * view.ray_y.w;
            float scale_tri = side * 1.41421356f;
            float2 o0 = float2(-1.0f / 3.0f, -1.0f / 3.0f) * scale_tri + shift;
            float2 o1 = float2( 2.0f / 3.0f, -1.0f / 3.0f) * scale_tri + shift;
            float2 o2 = float2(-1.0f / 3.0f,  2.0f / 3.0f) * scale_tri + shift;
            c0 = view.view_proj * float4(world + rx * o0.x + ry * o0.y, 1.0f);
            c1 = view.view_proj * float4(world + rx * o1.x + ry * o1.y, 1.0f);
            c2 = view.view_proj * float4(world + rx * o2.x + ry * o2.y, 1.0f);
            if (turnsBack(r, way)) {
                float4 back = view.view_proj * float4(world - to_eye * (inv_dist * l.size * inst.pos_scale.w), 1.0f);
                c0.z = back.z / back.w * c0.w;
                c1.z = back.z / back.w * c1.w;
                c2.z = back.z / back.w * c2.w;
            }
            // Conservative frustum & pixel-center culling.
            bool in_frust = !((c0.x < -c0.w && c1.x < -c1.w && c2.x < -c2.w) ||
                              (c0.x >  c0.w && c1.x >  c1.w && c2.x >  c2.w) ||
                              (c0.y < -c0.w && c1.y < -c1.w && c2.y < -c2.w) ||
                              (c0.y >  c0.w && c1.y >  c1.w && c2.y >  c2.w) ||
                              (c0.z <  0.0f && c1.z <  0.0f && c2.z <  0.0f) ||
                              (c0.z >  c0.w && c1.z >  c1.w && c2.z >  c2.w));
            if (in_frust && c0.w > 0.0f && c1.w > 0.0f && c2.w > 0.0f) {
                float2 p0 = float2(c0.x / c0.w * 0.5f + 0.5f, 0.5f - c0.y / c0.w * 0.5f) * view.size;
                float2 p1 = float2(c1.x / c1.w * 0.5f + 0.5f, 0.5f - c1.y / c1.w * 0.5f) * view.size;
                float2 p2 = float2(c2.x / c2.w * 0.5f + 0.5f, 0.5f - c2.y / c2.w * 0.5f) * view.size;
                float2 lo = min(p0, min(p1, p2));
                float2 hi = max(p0, max(p1, p2));
                if (floor(hi.x - 0.5f + 1e-4f) < ceil(lo.x - 0.5f - 1e-4f) ||
                    floor(hi.y - 0.5f + 1e-4f) < ceil(lo.y - 0.5f - 1e-4f))
                    in_frust = false;
            }
            if (in_frust) {
                keep = true;
                out_id = VOXEL_BASE + far_list[2u * FAR_SLOTS + slot] + iid * l.count + local;
                if ((slot & 1u) != 0u) {
                    float3 centre = inst.pos_scale.xyz + rotate_q(inst.rotation, l.bounds.xyz) * inst.pos_scale.w;
                    float d = length(centre - view.eye.xyz);
                    uint into = ditherOf(view, d, switchDistance(view, l.size, switchOf(view, l.switch_px), inst.pos_scale.w));
                    out_dither = into | (handoverOf(view, d) << 8);
                }
            }
        }
    }

    uint lane_off = simd_prefix_exclusive_sum(uint(keep));
    uint wave_cnt = simd_sum(uint(keep));
    uint wave_base = 0u;
    if (simd_lane == 0u && wave_cnt > 0u) wave_base = atomic_fetch_add_explicit(&tg_prims, wave_cnt, memory_order_relaxed);
    wave_base = simd_broadcast_first(wave_base);

    if (keep) {
        uint out_t = wave_base + lane_off;
        uint vbase = out_t * 3u;
        VOutVoxel v0; v0.position = c0; out_mesh.set_vertex(vbase + 0u, v0);
        VOutVoxel v1; v1.position = c1; out_mesh.set_vertex(vbase + 1u, v1);
        VOutVoxel v2; v2.position = c2; out_mesh.set_vertex(vbase + 2u, v2);
        out_mesh.set_index(vbase + 0u, vbase + 0u);
        out_mesh.set_index(vbase + 1u, vbase + 1u);
        out_mesh.set_index(vbase + 2u, vbase + 2u);
        POutVoxel po;
        po.id = out_id;
        po.dither = out_dither;
        out_mesh.set_primitive(out_t, po);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (tid == 0u) out_mesh.set_primitive_count(atomic_load_explicit(&tg_prims, memory_order_relaxed));
}

struct FragInVoxel {
    uint id [[user(ID), flat]];
    uint dither [[user(DITHER), flat]];
};

[[fragment]]
uint fs_id(FragInVoxel in [[stage_in]]) {
    return in.id;
}

[[fragment]]
uint fs_id_band(FragInVoxel in [[stage_in]], float4 pos [[position]], constant View& view [[buffer(0)]]) {
    uint b = bayer(uint2(pos.xy)) ^ view.dither;
    if (b >= (in.dither & 0xffu) || b < (in.dither >> 8)) discard_fragment();
    return in.id;
}
