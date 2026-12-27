// Metal 3 mesh shader for the visibility pass (Apple Silicon M1+): one 64-thread mesh threadgroup per selected
// (instance, cluster) pair. Transforms each unique cluster vertex once (2x-4.7x reuse vs non-indexed pull),
// hoists wind evaluation once per cluster, and performs conservative per-triangle frustum, backface, and
// sub-pixel culling before rasterization.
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
    uint4 joints;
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
    float4 through;
    float4 wind;
    float4 finish[5]; // for the shading alone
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
constant float BEND = 0.4f;
constant float GUST_HEIGHT = 10.0f;
constant float BRANCH = 0.3f;
constant float BRANCH_REACH = 4.0f;
constant float FLUTTER = 0.03f;
constant float TWIG = 0.12f;
constant float4 LIMB_LONG = float4(0.6, 1.5, 3, 6);
constant float4 LIMB_GIVES = float4(0.07, 0.3, 0.8, 1);
constant float4 LIMB_BEAT = float4(2, 1.7, 1.15, 0.75);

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
    float detail;
    float2 base;
    uint seed;
    float3 modes;
};

static inline uint windHash(uint x) {
    x *= 0x9e3779b9u;
    x ^= x >> 15;
    x *= 0x2c1b3c6du;
    return x ^ x >> 12;
}

static inline float share(uint x, uint at) {
    return float((x >> at) & 4095u) / 4096.0;
}

static inline float windStrength(Wind w, float3 base) {
    return w.field.y * saturate((w.eye.w - length(base - w.eye.xyz)) * w.field.w);
}

static inline WindAt windAt(Wind w, float3 base) {
    WindAt a;
    a.s = windStrength(w, base);
    a.detail = 1 - smoothstep(0.05, 0.22, length(base - w.eye.xyz) / max(w.eye.w, 1.0));
    a.base = base.xz;
    a.seed = windHash(as_type<uint>(base.x) ^ as_type<uint>(base.z) * 0x85ebca6bu);
    float2 at = base.xz - w.drift.xy;
    float gust = valueNoise(at / GUST_CELL, GUST_PERIOD);
    float eddy = valueNoise((base.xz - w.drift.xy * 0.5) / 8.0, 160);
    // The field as it was a moment ago, for heavy limbs answer late.
    float lag = valueNoise((at + w.field.xz * (4.5 * w.field.y)) / GUST_CELL, GUST_PERIOD);
    float blow = 0.26 + 0.50 * lag + 0.18 * gust + 0.19 * eddy;
    // Drag goes with the square of the air's speed, so a lull is still and a gust stands out.
    float push = 1.1 * blow * blow;
    float turn = share(a.seed, 0) * 2 * PI;
    float cycles = 22 + floor(14 * share(a.seed, 8));
    float2 sway = float2(sin(2 * PI * fract(cycles * w.drift.z + share(a.seed, 16))),
        0.7 * sin(2 * PI * fract((cycles + 1 + floor(3 * share(a.seed, 4))) * w.drift.z + share(a.seed, 20))));
    sway *= 0.08 + 0.24 * push;
    a.lean = w.field.xz * push + float2(cos(turn) * sway.x - sin(turn) * sway.y, sin(turn) * sway.x + cos(turn) * sway.y);
    a.bob = 0.15 + 1.1 * blow * blow;
    uint more = windHash(a.seed + 1);
    a.modes = 2 * PI * fract(float3(40 + floor(16 * share(more, 0)), 58 + floor(22 * share(more, 8)), 30 + floor(12 * share(more, 16))) * w.drift.z + float3(share(more, 4), share(more, 12), share(more, 20)));
    return a;
}

static inline float given(float full, float h) {
    return full / (1.0f + full / (0.8f * clamp(h, 0.01f, 2.0f * GUST_HEIGHT)));
}

static inline float bendAt(float h) {
    return BEND * min(h * h / (GUST_HEIGHT * GUST_HEIGHT), 4.0f);
}

static inline float dropAt(float xz, float h) {
    return 0.5f * xz * xz / max(h, 1.0f);
}

// Rotate two linked levers, first a leaf about its petiole and then
// the branch about the trunk. Limit arc lengths to the culling envelope.
static inline float3 hinge(float3 v, float3 axis, float angle) {
    float3 tangent = cross(axis, v);
    return tangent * angle + cross(axis, tangent) * (0.5f * angle * angle);
}

/// What a vertex turns about in the wind, in its mesh's space: the foot of its leaf, of its twig and of its bough, the last
/// two with the length of the longest limbs of their class in w, 0 for none.
struct Feet {
    float3 leaf;
    float4 twig, bough;
    uint3 seeds; // of the leaf, 0 for none, the twig and the bough
    uint2 classes; // of the twig's length and the bough's
    bool guessed; // nobody says which bough it is on
};

static inline float4 footOf(uint code) {
    if (code < 2) return float4(0);
    float3 at = (float3(code >> 22, (code >> 12) & 1023u, (code >> 2) & 1023u) - float3(512, 128, 512)) * 0.04;
    return float4(at, LIMB_LONG[code & 3]);
}

/// Of a vertex whose `joints` these are.
static inline Feet feetOf(uint4 joints) {
    Feet f;
    f.leaf = (float3(joints.x & 0x1fffffu, (joints.x >> 21) | (joints.y & 0x7ffu) << 11, joints.y >> 11) - 1048576.0) * 0.001;
    f.twig = footOf(joints.z);
    f.bough = footOf(joints.w);
    f.seeds = uint3(all(joints.xy == 0) ? 0 : windHash(joints.x ^ joints.y * 0x85ebca6bu) | 1u, windHash(joints.z), windHash(joints.w));
    f.classes = joints.zw & 3;
    f.guessed = joints.w == 0;
    return f;
}

/// How a leaf, its twig and its bough turn, each about its foot, at strength 1: what all of a leaf shares.
struct WindJoint {
    float3 leaf, leaf_axis;
    float4 twig, bough; // w 1 / the limb's length squared
    float3 twig_axis;
    float3 waves; // the bough's own three: along the wind, across it and about the upright
    float shiver, swing;
    float heave; // metres the bough's tip bobs, 0 for none
    bool crown; // moved by the crown's modes in place of a bough's
};

/// A swing `beat` times a second, about, whole in the clock's round, for `seed`.
static inline float swung(Wind w, float beat, uint seed) {
    return sin(2 * PI * fract(floor(64 * beat * (0.85 + 0.3 * share(seed, 0))) * w.drift.z + share(seed, 8)));
}

static inline WindJoint windJoint(Wind w, WindAt a, float4 r, float4 rotation, float scale, Feet f) {
    WindJoint j = {};
    if (!any(r.yz > 0)) return j;
    j.crown = f.guessed;
    float3 across = float3(w.field.z, 0, -w.field.x);
    if (f.bough.w > 0) {
        // Its own three beats, near each other, so that its tip goes round and its swing swells and dies away.
        uint seed = windHash(f.seeds.z ^ a.seed);
        uint more = windHash(seed + 1);
        float beat = LIMB_BEAT[f.classes.y];
        float size = f.bough.w * scale;
        j.bough = float4(rotate_q(rotation, f.bough.xyz) * scale, 1 / (size * size));
        j.waves = float3(0.65 * swung(w, beat, seed) + 0.35 * swung(w, 0.41 * beat, more), swung(w, 1.09 * beat, seed ^ more), swung(w, 0.8 * beat, windHash(more)));
        j.heave = r.y * BRANCH * LIMB_GIVES[f.classes.y];
    }
    if (a.detail <= 0) return j;
    uint twig = windHash(f.seeds.y ^ a.seed);
    if (f.twig.w > 0) {
        // A twig swings about its joint, each at a beat of its own.
        float size = f.twig.w * scale;
        j.twig = float4(rotate_q(rotation, f.twig.xyz) * scale, 1 / (size * size));
        j.twig_axis = normalize(across + float3(share(twig, 12), share(twig, 16), share(twig, 20)) - 0.5);
        j.swing = a.detail * r.y * BRANCH * min(TWIG, 1.5 * LIMB_GIVES[f.classes.x]) * swung(w, LIMB_BEAT[f.classes.x], twig);
    }
    if (r.z > 0 && f.seeds.x != 0) {
        // The leaves of a twig wake together, only now and then, and shiver one a little after the other, as a puff passes along
        // it: each at a beat of its own, they would glitter.
        uint leaf = windHash(f.seeds.x ^ a.seed);
        uint puff = f.twig.w > 0 || f.bough.w > 0 ? windHash(f.seeds.y ^ f.seeds.z ^ a.seed) : leaf;
        float awake = smoothstep(-0.2, 0.9, sin(2 * PI * fract((5 + floor(12 * share(puff, 0))) * w.drift.z + share(puff, 4))));
        j.leaf = rotate_q(rotation, f.leaf) * scale;
        j.leaf_axis = normalize(across + 1.6 * (float3(share(leaf, 16), share(leaf, 20), share(leaf, 2)) - 0.5));
        j.shiver = a.detail * r.z * FLUTTER * awake * sin(2 * PI * fract((140 + floor(120 * share(puff, 8))) * w.drift.z + share(puff, 12) + 0.35 * share(leaf, 12) + dot(f.leaf, float3(0.9, 1.3, 0.7))));
    }
    return j;
}

/// `windOffset` at `m`, metres from the instance's base along the world's axes.
static inline float3 windOffsetAt(Wind w, WindAt a, float4 r, WindJoint j, float3 m) {
    float h = max(m.y, 0.0);
    float bend = given(r.x * a.s * bendAt(h), h);
    float3 o = float3(a.lean.x * bend, -dropAt(bend * length(a.lean), h), a.lean.y * bend);
    // Puffs a few metres long pass through the crown with the wind: two waves, whole on the gusts' tile as `drift` is.
    float2 puff = (a.base + m.xz - w.drift.xy) / (GUST_CELL * GUST_PERIOD);
    float eddy = 0.5 + 0.25 * (sin(2 * PI * fract(dot(puff, float2(331, 190)))) + sin(2 * PI * fract(dot(puff, float2(-157, 283)))));
    float blow = min(a.bob * (0.3 + 1.2 * eddy), 1.5);
    float strength = a.s * blow * smoothstep(0.0, 0.65, h);
    float3 across = float3(w.field.z, 0, -w.field.x);
    float3 tip = m;
    if (j.shiver != 0) {
        float3 arm = m - j.leaf;
        tip += hinge(arm, j.leaf_axis, j.shiver * strength * min(blow, 0.8) / max(length(arm), 0.13));
    }
    // Limbs bend, the more the further out: by the square of the distance from their foot, up to their length.
    if (j.swing != 0) {
        float3 arm = tip - j.twig.xyz;
        float far = length(arm);
        tip += hinge(arm, j.twig_axis, j.swing * strength * min(far * j.twig.w, 1 / max(far, 1e-3)));
    }
    if (j.heave != 0) {
        float3 arm = tip - j.bough.xyz;
        float far = length(arm);
        float3 spin = across * (0.30 + 0.50 * j.waves.x) + float3(w.field.x, 0, w.field.z) * (0.50 * j.waves.y) + float3(0, 0.45 * j.waves.z, 0);
        spin *= j.heave * strength * min(far * j.bough.w, 1 / max(far, 1e-3));
        float3 moved = cross(spin, arm);
        tip += moved + 0.5 * cross(spin, moved);
    }
    if (!j.crown) return o + (tip - m);
    // Where nobody says which bough it is on, by the crown's own modes: along the wind, up and down, and about the trunk. Each is
    // a smooth field over the crown, so whatever hangs from a bough goes with it, and its far sides move apart.
    float reach = length(m.xz);
    float3 arm = tip - float3(0, max(0.0, m.y - 0.35 * reach), 0);
    float3 wave = sin(a.modes + float3(dot(m, float3(0.55, 0.40, -0.35)), dot(m, float3(-0.50, 0.30, 0.65)), dot(m, float3(0.25, 0.60, 0.30))));
    float3 spin = across * (0.30 + 0.50 * wave.x) + float3(m.z, 0, -m.x) * (0.50 * wave.y / max(reach, 1.0)) + float3(0, 0.45 * wave.z, 0);
    spin *= r.y * BRANCH * strength * saturate(reach / BRANCH_REACH) / max(length(arm), 3.5);
    float3 moved = cross(spin, arm);
    return o + (tip - m) + moved + 0.5 * cross(spin, moved);
}

static inline float3 windOffset(Wind w, WindAt a, float4 r, float4 rotation, float scale, float3 position, Feet f) {
    return windOffsetAt(w, a, r, windJoint(w, a, r, rotation, scale, f), rotate_q(rotation, position) * scale);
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
        float3 world = (inst.pos_scale.xyz - view.eye.xyz) + rotate_q(inst.rotation, v.pos_u.xyz) * inst.pos_scale.w;
#ifdef WIND
        if (tg_moves) world += windOffset(view.wind, tg_wind, tg_resp, inst.rotation, inst.pos_scale.w, v.pos_u.xyz, feetOf(v.joints));
#endif
        s_clip[i] = view.view_proj * float4(world, 0.0f) + float4(0,0,view.near,0);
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
        float3 world = (inst.pos_scale.xyz - view.eye.xyz) + rotate_q(inst.rotation, v.pos_u.xyz) * inst.pos_scale.w;
#ifdef WIND
        if (tg_moves) world += windOffset(view.wind, tg_wind, tg_resp, inst.rotation, inst.pos_scale.w, v.pos_u.xyz, feetOf(v.joints));
#endif
        s_clip[i] = view.view_proj * float4(world, 0.0f) + float4(0,0,view.near,0);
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
    // Projection jitter already samples the leaf outline. Limit stochastic
    // coverage changes on backlit foliage with nearly constant mip alpha.
    float threshold = cutoffAt(view, m.alpha_cutoff, px);
    if (m.two_sided != 0) threshold = mix(m.alpha_cutoff, threshold, 0.18f);
    if (base.a * m.base_color_factor.a < threshold) discard_fragment();
    return in.id;
}
