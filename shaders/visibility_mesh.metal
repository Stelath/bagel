// Metal 3 mesh shader for the visibility pass (Apple Silicon M1+): one 64-thread mesh threadgroup per selected
// (instance, cluster) pair. Transforms each unique cluster vertex once (2x-4.7x reuse vs non-indexed pull),
// hoists wind evaluation once per cluster, and performs conservative per-triangle frustum, backface, and
// sub-pixel culling before rasterization.
#include <metal_stdlib>
using namespace metal;

struct Wind {
    float4 field;
    float4 wave;
    float4 flutter;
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
    uint index;
    uint top;
    uint _pad0, _pad1;
};

struct Instance {
    float4 pos_scale; // xyz position, w scale
    float4 rotation;
};

struct Cluster {
    float4 self_sphere;
    float4 parent_sphere;
    float self_error;
    float parent_error;
    uint index_offset;
    uint triangle_count_material;
};

struct Pair {
    uint instance;
    uint cluster;
};

struct Meshlet {
    uint vert_offset;
    uint tri_offset;
    uint vert_count;
    uint tri_count;
};

struct Vertex {
    float4 pos_u; // xyz position, w u
    float4 norm_v; // xyz normal, w v
};

struct Material {
    float4 base_color_factor;
    uint base_color_texture;
    uint normal_texture;
    uint metallic_roughness_texture;
    float normal_scale;
    float metallic_factor;
    float roughness_factor;
    float alpha_cutoff;
    uint two_sided;
    float4 wind;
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

struct Counts {
    ClusterArgs lists[8];
};

constant uint CLUSTER_MASK = (1u << 28) - 1u;
constant float PI = 3.14159265358979f;
constant float GUST_CELL = 40.0f;
constant uint GUST_PERIOD = 64u;
constant float BEND = 0.15f;
constant float GUST_HEIGHT = 10.0f;
constant float BRANCH = 0.05f;
constant float BRANCH_REACH = 4.0f;
constant float FLUTTER = 0.015f;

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

static inline float valueNoise(float2 p, uint period) {
    float2 i = floor(p);
    float2 f = p - i;
    f = f * f * (3.0f - 2.0f * f);
    uint2 c = uint2(int2(i) % int(period) + int(period)) % period;
    uint2 n = (c + 1u) % period;
    float a = hash01(c, 3u);
    float b = hash01(uint2(n.x, c.y), 3u);
    float d = hash01(uint2(c.x, n.y), 3u);
    float e = hash01(n, 3u);
    return mix(mix(a, b, f.x), mix(d, e, f.x), f.y);
}

struct WindAt {
    float s;
    float2 lean;
    float bob;
    float phase;
};

static inline float windStrength(Wind w, float3 base) {
    return w.field.y * saturate((w.eye.w - length(base - w.eye.xyz)) * w.field.w);
}

static inline WindAt windAt(Wind w, float3 base) {
    WindAt a;
    a.s = windStrength(w, base);
    uint seed = as_type<uint>(base.x) * 0x9e3779b9u ^ as_type<uint>(base.z) * 0x85ebca6bu;
    seed ^= seed >> 15;
    seed *= 0x2c1b3c6du;
    seed ^= seed >> 12;
    a.phase = float(seed >> 8) / 16777216.0f * 2.0f * PI;
    float sp = sin(a.phase);
    float cp = cos(a.phase);
    float gust = valueNoise((base.xz - w.flutter.zw) / GUST_CELL, GUST_PERIOD);
    float along = 0.4f + 0.8f * gust + 0.3f * (w.wave.x * cp + w.wave.y * sp);
    float across = 0.15f * (w.wave.y * cp - w.wave.x * sp);
    a.lean = w.field.xz * along + float2(-w.field.z, w.field.x) * across;
    a.bob = 0.5f + gust;
    return a;
}

static inline float3 windOffset(Wind w, WindAt a, float4 r, float3 m) {
    float h = max(m.y, 0.0f);
    float bend = r.x * a.s * BEND * min(h * h * (1.0f / (GUST_HEIGHT * GUST_HEIGHT)), 4.0f);
    float3 o = float3(a.lean.x * bend, 0.0f, a.lean.y * bend);
    float xz = bend * length(a.lean);
    o.y = -0.5f * xz * xz / max(h, 1.0f);
    float reach = saturate(length(m.xz) * (1.0f / BRANCH_REACH));
    float bp = dot(m, float3(0.7f, 0.4f, 0.9f)) + a.phase;
    o.y += r.y * a.s * BRANCH * reach * reach * a.bob * (w.wave.z * cos(bp) + w.wave.w * sin(bp));
    if (r.z > 0.0f) {
        float fp = dot(m, float3(5.1f, 3.7f, 4.3f));
        o += float3(w.field.x, 0.7f, w.field.z) * (r.z * a.s * FLUTTER * (a.bob - 0.2f) * (w.flutter.x * cos(fp) + w.flutter.y * sin(fp)));
    }
    return o;
}

static inline bool triangleVisible(float4 c0, float4 c1, float4 c2, float2 size, bool cull_back) {
    // Exact 6-plane clip-space frustum rejection (conservative when crossing w=0).
    if ((c0.x < -c0.w && c1.x < -c1.w && c2.x < -c2.w) ||
        (c0.x >  c0.w && c1.x >  c1.w && c2.x >  c2.w) ||
        (c0.y < -c0.w && c1.y < -c1.w && c2.y < -c2.w) ||
        (c0.y >  c0.w && c1.y >  c1.w && c2.y >  c2.w) ||
        (c0.z <  0.0f && c1.z <  0.0f && c2.z <  0.0f) ||
        (c0.z >  c0.w && c1.z >  c1.w && c2.z >  c2.w))
        return false;
    if (c0.w > 0.0f && c1.w > 0.0f && c2.w > 0.0f) {
        float2 n0 = c0.xy / c0.w;
        float2 n1 = c1.xy / c1.w;
        float2 n2 = c2.xy / c2.w;
        float area2 = (n1.x - n0.x) * (n2.y - n0.y) - (n1.y - n0.y) * (n2.x - n0.x);
        if (cull_back ? (area2 <= 0.0f) : (area2 == 0.0f)) return false;
        float2 p0 = float2(n0.x * 0.5f + 0.5f, 0.5f - n0.y * 0.5f) * size;
        float2 p1 = float2(n1.x * 0.5f + 0.5f, 0.5f - n1.y * 0.5f) * size;
        float2 p2 = float2(n2.x * 0.5f + 0.5f, 0.5f - n2.y * 0.5f) * size;
        float2 lo = min(p0, min(p1, p2));
        float2 hi = max(p0, max(p1, p2));
        if (floor(hi.x - 0.5f + 1e-4f) < ceil(lo.x - 0.5f - 1e-4f) ||
            floor(hi.y - 0.5f + 1e-4f) < ceil(lo.y - 0.5f - 1e-4f))
            return false;
    }
    return true;
}

struct VOutOpaque {
    float4 position [[position]];
};

struct POutOpaque {
    uint id [[user(ID)]];
};

struct VOutAlpha {
    float4 position [[position]];
    float2 uv [[user(TEXCOORD)]];
};

struct POutAlpha {
    uint id [[user(ID)]];
    uint mat_dither [[user(MATDITHER)]];
};

using OpaqueMesh = metal::mesh<VOutOpaque, POutOpaque, 256, 128, metal::topology::triangle>;
using AlphaMesh = metal::mesh<VOutAlpha, POutAlpha, 256, 128, metal::topology::triangle>;

[[mesh]]
void ms_opaque(
    OpaqueMesh out_mesh,
    uint3 gid [[threadgroup_position_in_grid]],
    uint tid [[thread_index_in_threadgroup]],
    uint simd_lane [[thread_index_in_simdgroup]],
    constant View& view [[buffer(0)]],
    constant List& list [[buffer(1)]],
    device const Instance* instances [[buffer(2)]],
    device const Cluster* clusters [[buffer(3)]],
    device const Pair* draws [[buffer(4)]],
    device const Meshlet* meshlets [[buffer(5)]],
    device const uint* meshlet_verts [[buffer(6)]],
    device const uint* meshlet_tris [[buffer(7)]],
    device const Vertex* vertices [[buffer(8)]],
    device const Counts* counts [[buffer(9)]]
#ifdef WIND
    , device const Material* materials [[buffer(10)]]
#endif
) {
    uint iid = gid.y * 65535u + gid.x;
    uint args_idx = (list.top != 0u ? 4u : 0u) + list.index;
    if (iid >= counts->lists[args_idx].draw.instance_count) {
        if (tid == 0u) out_mesh.set_primitive_count(0u);
        return;
    }
    uint pair = list.index * view.stride + (list.top != 0u ? view.stride - 1u - iid : iid);
    Pair p = draws[pair];
    uint cluster_idx = p.cluster & CLUSTER_MASK;
    Meshlet ml = meshlets[cluster_idx];
    Instance inst = instances[p.instance];

    threadgroup float4 s_clip[256];
    threadgroup atomic_uint tg_prims;
#ifdef WIND
    threadgroup WindAt tg_wind;
    threadgroup float4 tg_resp;
    threadgroup bool tg_moves;
#endif
    if (tid == 0u) {
        atomic_store_explicit(&tg_prims, 0u, memory_order_relaxed);
#ifdef WIND
        uint mat = clusters[cluster_idx].triangle_count_material >> 8;
        float4 r = materials[mat].wind;
        bool moves = any(r > 0.0f) && windStrength(view.wind, inst.pos_scale.xyz) > 0.0f;
        tg_moves = moves;
        tg_resp = r;
        if (moves) tg_wind = windAt(view.wind, inst.pos_scale.xyz);
#endif
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    for (uint i = tid; i < ml.vert_count; i += 64u) {
        Vertex v = vertices[meshlet_verts[ml.vert_offset + i]];
        float3 world = inst.pos_scale.xyz + rotate_q(inst.rotation, v.pos_u.xyz) * inst.pos_scale.w;
#ifdef WIND
        if (tg_moves) world += windOffset(view.wind, tg_wind, tg_resp, v.pos_u.xyz * inst.pos_scale.w);
#endif
        s_clip[i] = view.view_proj * float4(world, 1.0f);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    bool cull_back = (list.index & 1u) == 0u;
    for (uint base = 0u; base < ml.tri_count; base += 64u) {
        uint t = base + tid;
        bool keep = false;
        uint i0 = 0u, i1 = 0u, i2 = 0u;
        if (t < ml.tri_count) {
            uint packed = meshlet_tris[ml.tri_offset + t];
            i0 = packed & 0xffu;
            i1 = (packed >> 8) & 0xffu;
            i2 = (packed >> 16) & 0xffu;
            keep = triangleVisible(s_clip[i0], s_clip[i1], s_clip[i2], view.size, cull_back);
        }
        uint lane_off = simd_prefix_exclusive_sum(uint(keep));
        uint wave_cnt = simd_sum(uint(keep));
        uint wave_base = 0u;
        if (simd_lane == 0u && wave_cnt > 0u) wave_base = atomic_fetch_add_explicit(&tg_prims, wave_cnt, memory_order_relaxed);
        wave_base = simd_broadcast_first(wave_base);
        if (keep) {
            uint out_t = wave_base + lane_off;
            out_mesh.set_index(out_t * 3u + 0u, i0);
            out_mesh.set_index(out_t * 3u + 1u, i1);
            out_mesh.set_index(out_t * 3u + 2u, i2);
            POutOpaque po;
            po.id = (pair << 7) | t;
            out_mesh.set_primitive(out_t, po);
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint total_prims = atomic_load_explicit(&tg_prims, memory_order_relaxed);
    if (total_prims > 0u) {
        for (uint i = tid; i < ml.vert_count; i += 64u) {
            VOutOpaque vo;
            vo.position = s_clip[i];
            out_mesh.set_vertex(i, vo);
        }
    }
    if (tid == 0u) out_mesh.set_primitive_count(total_prims);
}

[[mesh]]
void ms_alpha(
    AlphaMesh out_mesh,
    uint3 gid [[threadgroup_position_in_grid]],
    uint tid [[thread_index_in_threadgroup]],
    uint simd_lane [[thread_index_in_simdgroup]],
    constant View& view [[buffer(0)]],
    constant List& list [[buffer(1)]],
    device const Instance* instances [[buffer(2)]],
    device const Cluster* clusters [[buffer(3)]],
    device const Pair* draws [[buffer(4)]],
    device const Meshlet* meshlets [[buffer(5)]],
    device const uint* meshlet_verts [[buffer(6)]],
    device const uint* meshlet_tris [[buffer(7)]],
    device const Vertex* vertices [[buffer(8)]],
    device const Counts* counts [[buffer(9)]],
    device const Material* materials [[buffer(10)]]
) {
    uint iid = gid.y * 65535u + gid.x;
    uint args_idx = (list.top != 0u ? 4u : 0u) + list.index;
    if (iid >= counts->lists[args_idx].draw.instance_count) {
        if (tid == 0u) out_mesh.set_primitive_count(0u);
        return;
    }
    uint pair = list.index * view.stride + (list.top != 0u ? view.stride - 1u - iid : iid);
    Pair p = draws[pair];
    uint cluster_idx = p.cluster & CLUSTER_MASK;
    uint mat = clusters[cluster_idx].triangle_count_material >> 8;
    uint dither = p.cluster >> 28;
    uint mat_dither = mat | (dither << 24);
    Meshlet ml = meshlets[cluster_idx];
    Instance inst = instances[p.instance];

    threadgroup float4 s_clip[256];
    threadgroup float2 s_uv[256];
    threadgroup atomic_uint tg_prims;
#ifdef WIND
    threadgroup WindAt tg_wind;
    threadgroup float4 tg_resp;
    threadgroup bool tg_moves;
#endif
    if (tid == 0u) {
        atomic_store_explicit(&tg_prims, 0u, memory_order_relaxed);
#ifdef WIND
        float4 r = materials[mat].wind;
        bool moves = any(r > 0.0f) && windStrength(view.wind, inst.pos_scale.xyz) > 0.0f;
        tg_moves = moves;
        tg_resp = r;
        if (moves) tg_wind = windAt(view.wind, inst.pos_scale.xyz);
#endif
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    for (uint i = tid; i < ml.vert_count; i += 64u) {
        Vertex v = vertices[meshlet_verts[ml.vert_offset + i]];
        float3 world = inst.pos_scale.xyz + rotate_q(inst.rotation, v.pos_u.xyz) * inst.pos_scale.w;
#ifdef WIND
        if (tg_moves) world += windOffset(view.wind, tg_wind, tg_resp, v.pos_u.xyz * inst.pos_scale.w);
#endif
        s_clip[i] = view.view_proj * float4(world, 1.0f);
        s_uv[i] = float2(v.pos_u.w, v.norm_v.w);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    bool cull_back = (list.index & 1u) == 0u;
    for (uint base = 0u; base < ml.tri_count; base += 64u) {
        uint t = base + tid;
        bool keep = false;
        uint i0 = 0u, i1 = 0u, i2 = 0u;
        if (t < ml.tri_count) {
            uint packed = meshlet_tris[ml.tri_offset + t];
            i0 = packed & 0xffu;
            i1 = (packed >> 8) & 0xffu;
            i2 = (packed >> 16) & 0xffu;
            keep = triangleVisible(s_clip[i0], s_clip[i1], s_clip[i2], view.size, cull_back);
        }
        uint lane_off = simd_prefix_exclusive_sum(uint(keep));
        uint wave_cnt = simd_sum(uint(keep));
        uint wave_base = 0u;
        if (simd_lane == 0u && wave_cnt > 0u) wave_base = atomic_fetch_add_explicit(&tg_prims, wave_cnt, memory_order_relaxed);
        wave_base = simd_broadcast_first(wave_base);
        if (keep) {
            uint out_t = wave_base + lane_off;
            out_mesh.set_index(out_t * 3u + 0u, i0);
            out_mesh.set_index(out_t * 3u + 1u, i1);
            out_mesh.set_index(out_t * 3u + 2u, i2);
            POutAlpha po;
            po.id = (pair << 7) | t;
            po.mat_dither = mat_dither;
            out_mesh.set_primitive(out_t, po);
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint total_prims = atomic_load_explicit(&tg_prims, memory_order_relaxed);
    if (total_prims > 0u) {
        for (uint i = tid; i < ml.vert_count; i += 64u) {
            VOutAlpha vo;
            vo.position = s_clip[i];
            vo.uv = s_uv[i];
            out_mesh.set_vertex(i, vo);
        }
    }
    if (tid == 0u) out_mesh.set_primitive_count(total_prims);
}

struct FragInOpaque {
    uint id [[user(ID), flat]];
};

struct FragInAlpha {
    float2 uv [[user(TEXCOORD)]];
    uint id [[user(ID), flat]];
    uint mat_dither [[user(MATDITHER), flat]];
};

static inline float cutoffAt(constant View& view, float cutoff, uint2 pixel) {
    if (view.frame == 0u) return cutoff;
    uint h = pixel.x * 0x8da6b343u ^ pixel.y * 0xd8163841u ^ view.frame * 0xcb1ab31fu;
    h ^= h >> 16;
    h *= 0x7feb352du;
    h ^= h >> 15;
    h *= 0x846ca68bu;
    h ^= h >> 16;
    return cutoff + (float(h >> 8) / 16777216.0f - 0.5f) * min(cutoff, 1.0f - cutoff);
}

static inline float4 sampleBase(uint tex, float2 uv, float2 dx, float2 dy,
                                texture2d_array<float> b0, texture2d_array<float> b1,
                                texture2d_array<float> b2, texture2d_array<float> b3, sampler s) {
    if (tex == 0u) return float4(1.0f);
    uint layer = (tex - 1u) >> 2;
    switch ((tex - 1u) & 3u) {
        case 0u: return b0.sample(s, uv, layer, gradient2d(dx, dy));
        case 1u: return b1.sample(s, uv, layer, gradient2d(dx, dy));
        case 2u: return b2.sample(s, uv, layer, gradient2d(dx, dy));
        default: return b3.sample(s, uv, layer, gradient2d(dx, dy));
    }
}

[[fragment]]
uint fs_opaque(FragInOpaque in [[stage_in]]) {
    return in.id;
}

[[fragment]]
uint fs_alpha(
    FragInAlpha in [[stage_in]],
    float4 pos [[position]],
    constant View& view [[buffer(0)]],
    device const Material* materials [[buffer(10)]],
    texture2d_array<float> b0 [[texture(0)]],
    texture2d_array<float> b1 [[texture(1)]],
    texture2d_array<float> b2 [[texture(2)]],
    texture2d_array<float> b3 [[texture(3)]],
    sampler material_sampler [[sampler(0)]]
) {
    uint2 px = uint2(pos.xy);
    uint dither = in.mat_dither >> 24;
    if ((bayer(px) ^ view.dither) < dither) discard_fragment();
    Material m = materials[in.mat_dither & 0xffffffu];
    float2 dx = dfdx(in.uv);
    float2 dy = dfdy(in.uv);
    float4 base = sampleBase(m.base_color_texture, in.uv, dx, dy, b0, b1, b2, b3, material_sampler);
    if (base.a * m.base_color_factor.a < cutoffAt(view, m.alpha_cutoff, px)) discard_fragment();
    return in.id;
}
