import extras;

#ifdef USE_FP16
typedef half hfloat;
typedef half2 hfloat2;
typedef half3 hfloat3;
typedef half4 hfloat4;
#else
typedef float hfloat;
typedef float2 hfloat2;
typedef float3 hfloat3;
typedef float4 hfloat4;
#endif

struct Instance {
    float3 position;
    float scale;
    float4 rotation;
};

struct Motion {
    uint4 key;
    Instance current;
    Instance previous;
};

struct Camera {
    float4x4 view_proj;
    float4 planes[6];
    float4 bounds;
    float4 eye; // xyz; a float3 here would be 16 bytes in Metal and 12 elsewhere
    float4 color;
    uint instance_total;
    uint _pad0, _pad1, _pad2;
};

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

float wideOf(float4x4 view_proj) {
    return WIDE_LENS && any(view_proj[3].xyz != 0) ? view_proj[2].x : 0;
}

float4 throughLens(float4x4 view_proj, float4 clip, float3 p) {
    float wide = wideOf(view_proj);
    if (wide == 0) return clip;
    float3 ahead = view_proj[3].xyz;
    float z = dot(ahead, p);
    float across = sqrt(max(dot(p, p) - z * z, 0));
    float angle = atan2(across, z);
    if (angle > 2.7) return float4(0, 0, -1, 0);
    float c = 1 - wide;
    float r = c > 1e-3 ? tan(min(c * angle, 1.5)) / c : (c < -1e-3 ? sin(min(-c * angle, 0.5 * PI)) / -c : angle);
    float w = angle < 1e-3 ? z : across / r;
    return float4(clip.xy + float2(dot(view_proj[0].xyz, ahead), dot(view_proj[1].xyz, ahead)) * (w - z), clip.z - wide * p.x, w);
}

float4 projected(float4x4 view_proj, float3 eye, float3 world) {
    float4 clip = mul(view_proj, float4(world, 1));
    if (wideOf(view_proj) == 0) return clip;
    float3 p = world - eye;
    clip.z += view_proj[2].x * (p.x - world.x);
    return throughLens(view_proj, clip, p);
}

float3 lensRay(float wide, float3 ahead, float3 way) {
    if (!WIDE_LENS || wide == 0) return way;
    float3 across = way - ahead;
    float c = 1 - wide;
    float r = length(across);
    float angle = c > 1e-3 ? atan(c * r) / c : (c < -1e-3 ? asin(min(-c * r, 1)) / -c : r);
    return ahead * (r < 1e-3 ? 1 : r / tan(angle)) + across;
}

float4 projectRelative(View v, float3 p) {
    if (all(v.view_proj[3].xyz == 0)) return mul(v.view_proj, float4(p + v.eye.xyz, 1));
    return throughLens(v.view_proj, mul(v.view_proj, float4(p, 0)) + float4(0,0,v.near,0), p);
}

static const uint MESH_SLICES = 4;
struct BakedMesh {
    float4 bounds;
    uint cluster_base;
    uint cluster_count;
    uint far_base;
    uint far_levels;
    float size;
    float voxel;
    float switch_px;
    float minimum_px;
    float4 wind;
    float4 slices[2 * MESH_SLICES];
};

struct FarLevel {
    float4 origin;
    float4 bounds;
    uint first;
    uint count;
    float size;
    float switch_px;
    float4 wind;
};

static const uint FAR_SLOTS = 512;
static const uint FAR_HEADER = 4 * FAR_SLOTS;
static const uint FAR_RECORDS = 4 * (FAR_SLOTS / 2);

FarLevel farLevel(StructuredBuffer<uint4> voxels, uint i) {
    uint4 c = voxels[4 * i + 2];
    FarLevel l = { asfloat(voxels[4 * i]), asfloat(voxels[4 * i + 1]), c.x, c.y, asfloat(c.z), asfloat(c.w), asfloat(voxels[4 * i + 3]) };
    return l;
}

struct Splat {
    FarLevel level;
    uint instance, record;
};

Splat splatOf(StructuredBuffer<uint> far_list, StructuredBuffer<uint4> voxels, uint splat) {
    uint base = far_list[2 * FAR_SLOTS + FAR_SLOTS] <= splat ? FAR_SLOTS : 0;
    uint lo = base;
    uint hi = far_list[2 * FAR_SLOTS + base + 16] > splat ? base + 15 : base + FAR_SLOTS - 1;
    while (lo < hi) {
        uint mid = (lo + hi + 1) >> 1;
        if (far_list[2 * FAR_SLOTS + mid] <= splat) lo = mid;
        else hi = mid - 1;
    }
    Splat s;
    s.level = farLevel(voxels, (lo % FAR_SLOTS) / 2);
    uint local = splat - far_list[2 * FAR_SLOTS + lo];
    s.instance = far_list[FAR_HEADER + far_list[lo] + local / s.level.count];
    s.record = s.level.first + local % s.level.count;
    return s;
}

float3 voxelCentre(FarLevel l, Instance inst, uint position) {
    float3 local = l.origin.xyz + (float3(position & 1023, (position >> 10) & 1023, position >> 20) + 0.5) * l.origin.w;
    return inst.position + rotate(inst.rotation, local) * inst.scale;
}
static const uint SLOT_BIT = 23;
static const uint INSTANCE_MASK = (1u << SLOT_BIT) - 1;
static const uint CLUSTER_MASK = (1u << 28) - 1;

struct FarClass {
    bool clusters;
    bool voxels;
    uint level;
    uint dither;
};

float switchOf(View view, float own) {
    return own > 0 && view.switch_px > 0 ? own : view.switch_px;
}

float switchDistance(View view, float size, float switch_px, float scale) {
    return size * scale * view.proj_px / switch_px;
}

uint ditherOf(View view, float into) {
    return 1 + uint(into / view.band * 15);
}

FarClass farClass(View view, BakedMesh m, float scale, float d) {
    FarClass f = { true, false, 0, 0 };
    if (m.minimum_px > 0 && 2 * m.bounds.w * scale * view.proj_px < d * m.minimum_px) {
        f.clusters = false;
        return f;
    }
    float px = switchOf(view, m.switch_px);
    if (m.switch_px < 0 || m.far_levels == 0 || !(px > 0)) return f;
    float into = d - switchDistance(view, m.size, px, scale);
    if (into < 0) return f;
    f.voxels = true;
    if (view.band > 0 && into < view.band) f.dither = ditherOf(view, into);
    else f.clusters = false;
    float voxel_px = m.voxel * scale * view.proj_px / d;
    while (f.level + 1 < m.far_levels && voxel_px <= max(1.0, view.eye.w * 0.5)) {
        voxel_px *= 2;
        f.level++;
    }
    return f;
}

uint handoverOf(View view, float d) {
    if (!(view.handover > 0) || d <= view.handover) return 0;
    return min(1 + uint((d - view.handover) / view.handover_band * 15), 16u);
}

FarClass handOver(View view, FarClass f, float d) {
    uint h = handoverOf(view, d);
    if (h >= 16) {
        f.clusters = false;
        f.voxels = false;
    }
    if (h > 0) f.dither = max(f.dither, h);
    return f;
}

float hash01(uint2 p, uint salt) {
    uint h = p.x * 0x8da6b343u ^ p.y * 0xd8163841u ^ salt * 0xcb1ab31fu;
    h ^= h >> 16;
    h *= 0x7feb352du;
    h ^= h >> 15;
    h *= 0x846ca68bu;
    h ^= h >> 16;
    return float(h >> 8) / 16777216.0;
}

uint bayer(uint2 p) {
    static const uint m[16] = { 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 };
    return m[(p.y & 3) * 4 + (p.x & 3)];
}

struct List {
    uint index;
    uint top;
    uint far_slots;
    uint _pad0;
};

static const uint ALPHA_TESTED_LIST = 2;
static const uint TWO_SIDED_LIST = 1;

static const uint NO_ID = 0xffffffff;
static const uint TERRAIN_ID = 0xfffffffe;
static const uint CANOPY_ID = 0xfffffffd;
static const uint GRASS_ID = 0xf8000000;
bool isGrass(uint id) { return (id >> 26) == (GRASS_ID >> 26); }
static const uint VOXEL_BASE = 1u << 29;
static const uint VOXEL_WOOD = 1u << 30;
bool isWood(uint id) { return (id >> 29) == 3; }
uint splatIn(uint id) { return (id & ~VOXEL_WOOD) - VOXEL_BASE; }


struct DrawArgs {
    uint index_count;
    Atomic<uint> instance_count;
    uint first_index;
    int base_vertex;
    uint first_instance;
};

struct ClusterArgs {
    DrawArgs draw;
    Atomic<uint> pairs;
    Atomic<uint> triangles;
};

struct FarArgs {
    DrawArgs draw;
    Atomic<uint> cursor;
    uint _pad0, _pad1;
};

struct Counts {
    ClusterArgs lists[8];
    Atomic<uint> retest_instances;
    Atomic<uint> retest_pairs;
    Atomic<uint> walk_instances;
    Atomic<uint> far_first;
    Atomic<uint> far_second;
    Atomic<uint> instances;
    uint _pad1, _pad2;
    FarArgs far[2 * FAR_SLOTS];
    uint4 mesh[8];
    uint4 far_mesh[2 * FAR_SLOTS];
};

static const uint CULL_INSTANCES = 1;
static const uint CULL_CLUSTERS = 2;
static const uint CULL_FRUSTUM = 4;
static const uint CULL_CONES = 8;
static const uint SKIP_MOVING = 16;
static const uint SKIP_STILL = 32;

static const uint MOVES = 1u << 31;

uint meshOf(uint entry) {
    return entry & ~MOVES;
}

struct Occlusion {
    float4x4 view_proj;
    float2 size;
    float2 scale;
    float near;
    uint valid;
    uint flags;
    uint levels;
    uint4 level[16];
    float4 region[6];
    float4 sweep;
    float4 finer;
};

struct PyramidLevel {
    uint2 src_size;
    uint2 dst_size;
    uint src_offset;
    uint dst_offset;
    uint count;
    uint tiles_x;
    uint4 levels[4];
};

static const uint RETEST_THREADS = 65536;
static const uint WALK_LANES = 32;
static const uint PART_CLUSTERS = 8192;

uint walkParts(uint clusters) {
    return min((clusters + PART_CLUSTERS - 1) / PART_CLUSTERS, 32);
}

struct Cluster {
    float3 position;
    float scale;
    float4 rotation;
    uint index_offset;
    uint triangle_count_material;
    uint2 _pad;
};

static const float PI = 3.14159265358979;

uint triangleCount(Cluster c) {
    return c.triangle_count_material & 0xff;
}

uint materialIndex(Cluster c) {
    return c.triangle_count_material >> 8;
}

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
    float3 through;
    uint under;
    float4 wind;
    float4 coat;
    float4 cloth;
    float4 skin;
    float4 glow;
    float4 vary;
    float brushed;
    uint _pad0, _pad1, _pad2;
};

float4 underOf(Material m) {
    return float4(m.under >> uint4(0, 8, 16, 24) & 255) / 64;
}

float distributionGGX(float n_dot_h, float alpha) {
    float a2 = alpha * alpha;
    float d = n_dot_h * n_dot_h * (a2 - 1) + 1;
    return a2 / (PI * d * d);
}

float visibilitySmithGGX(float n_dot_v, float n_dot_l, float alpha) {
    float a2 = alpha * alpha;
    float v = n_dot_l * sqrt(n_dot_v * n_dot_v * (1 - a2) + a2);
    float l = n_dot_v * sqrt(n_dot_l * n_dot_l * (1 - a2) + a2);
    return 0.5 / (v + l);
}

static const float USUALLY_THROUGH = 0.62;

float3 leafSends(float3 through) {
    return (1 + USUALLY_THROUGH * through) / (1 + USUALLY_THROUGH);
}

bool isLeaf(Material m) {
    return m.two_sided == 1 && m.alpha_cutoff != 0;
}

bool isHair(Material m) {
    return m.vary.z == 2;
}
static const float HAIR_DEEP = 0.035;

float4 materialTexel(uint texture, float4 none, Texture2DArray<float4> c0, Texture2DArray<float4> c1, Texture2DArray<float4> c2,
                     Texture2DArray<float4> c3, SamplerState s, float2 uv, float2 uv_dx, float2 uv_dy) {
    if (texture == 0) return none;
    float3 at = float3(uv, (texture - 1) >> 2);
    switch ((texture - 1) & 3) {
    case 0: return c0.SampleGrad(s, at, uv_dx, uv_dy);
    case 1: return c1.SampleGrad(s, at, uv_dx, uv_dy);
    case 2: return c2.SampleGrad(s, at, uv_dx, uv_dy);
    default: return c3.SampleGrad(s, at, uv_dx, uv_dy);
    }
}

struct Vertex {
    float3 position;
    float u;
    float3 normal;
    float v;
    uint4 joints;
};

float4 hairsOf(Vertex v) {
    uint2 h = v.joints.xy;
    return float4(f16tof32(h.x), f16tof32(h.x >> 16), f16tof32(h.y), f16tof32(h.y >> 16));
}

float drawnOut(Vertex v) { return f16tof32(v.joints.w >> 16); }

float3 wayBack(Vertex v) {
    uint2 h = v.joints.zw;
    return float3(f16tof32(h.x), f16tof32(h.x >> 16), f16tof32(h.y));
}

struct Move {
    float4 x;
    float4 y;
    float4 z;
};

struct Selectable {
    float4 self_sphere;
    float4 parent_sphere;
    float self_error;
    float parent_error;
    uint triangles;
    uint list;
    float4 sphere;
    float4 cone;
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

static const float FLT_MAX = 3.402823466e+38;

uint listOf(Material m) {
    return (m.alpha_cutoff != 0 ? ALPHA_TESTED_LIST : 0) + (m.two_sided != 0 ? TWO_SIDED_LIST : 0);
}

float3 rotate(float4 q, float3 v) {
    return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v);
}

uint findMotion(StructuredBuffer<Motion> objects, uint count, uint key) {
    uint lo = 0, hi = count;
    while (lo < hi) {
        uint mid = (lo + hi) / 2;
        uint id = objects[mid].key.x;
        if (id == key) return mid;
        if (id < key) lo = mid + 1;
        else hi = mid;
    }
    return count;
}

/// What the remainder of less than 0 is Vulkan leaves to the card.
uint2 cellOf(int2 c, uint period) {
    return uint2(c + int(1024 * period)) % period;
}

float valueNoise(float2 p, uint period) {
    float2 i = floor(p);
    float2 f = p - i;
    f = f * f * (3 - 2 * f);
    uint2 c = cellOf(int2(i), period);
    uint2 n = (c + 1) % period;
    float a = hash01(c, 3);
    float b = hash01(uint2(n.x, c.y), 3);
    float d = hash01(uint2(c.x, n.y), 3);
    float e = hash01(n, 3);
    return lerp(lerp(a, b, f.x), lerp(d, e, f.x), f.y);
}

// Sousa 2007, GPU Gems 3 ch. 16. A tree in leaf sways at 0.50 and 0.52 Hz (Burcham et al. 2025); leaves stir with the
// square of the gust (Goldshmid et al. 2025).
static const float GUST_CELL = 40;
static const uint GUST_PERIOD = 64;
static const float BEND = 0.4;
static const float GUST_HEIGHT = 10;
static const float BRANCH = 0.3;
static const float BRANCH_REACH = 4;
static const float FLUTTER = 0.03;
static const float TWIG = 0.5;
static const float WANDERS = 1.3;
static const float UNREST = 0.3;
static const float BOUGH_UNREST = 0.1;
static const float LIMB_SWAY = 1.3;
static const float LIMB_STREAM = 0.6;
static const float LULL = 0.15;
static const float PUFFS = 1.7;
static const float LIMP = 30;
static const float FRONDS = 1.7;
static const float FROND_WAVES = 6;
/// 2.55 L^-0.59 a second for a limb of L metres (Habel et al. 2009).
static const float4 LIMB_LONG = float4(0.6, 1.5, 3, 6);
static const float FROND_OFTEN = 3.3;
static const float LIMB_USUAL = 0.667;
static const float4 LIMB_GIVES = float4(0.09, 0.35, 0.92, 1.15);
static const float4 LIMB_BEAT = float4(2, 1.7, 1.15, 0.75);
static const float LEAN_MOST = 2.08;
static const float BOB_MOST = 1.5;
static const float BRANCH_MOST = (1.6 * LIMB_GIVES.w + 1.66 * LIMB_SWAY + WANDERS * TWIG) * BRANCH;
static const float LIMP_MOST = 3.3;
static const float FRONDS_MOST = FRONDS * BRANCH * LIMB_SWAY * 1.4 * 1.733;
static const float TILT_BEND = 4 * BEND / GUST_HEIGHT * LEAN_MOST;
static const float TILT_BRANCH = WANDERS * BRANCH * (2 * LIMB_SWAY / BRANCH_REACH + 2);

struct WindAt {
    float s;
    float shows;
    float2 lean;
    float bob;
    float detail;
    uint seed;
};

uint windHash(uint x) {
    x *= 0x9e3779b9u;
    x ^= x >> 15;
    x *= 0x2c1b3c6du;
    return x ^ x >> 12;
}

float share(uint x, uint at) {
    return float((x >> at) & 4095u) / 4096.0;
}

float windDetail(Wind w, float away) {
    return 1 - smoothstep(0.00257, 0.01026, away / max(w.eye.w, 1.0));
}

float shown(WindAt a, float metres) {
    return smoothstep(1, 3, metres * a.shows);
}

float3 thrice(uint x) {
    return 2 * float3(share(x, 0), share(x, 10), share(x, 20)) - 1;
}

float3 wandering(Wind w, float cycles, uint seed) {
    float u = cycles * w.drift.z;
    float beat = min(floor(u), cycles - 1);
    float f = u - beat;
    uint from = windHash(seed ^ uint(beat) * 0x85ebca6bu);
    uint to = windHash(seed ^ (beat + 1 == cycles ? 0 : uint(beat) + 1) * 0x85ebca6bu);
    float q = f * f * (3 - 2 * f);
    float turn = 2 * PI * f;
    return 1.3 * lerp(thrice(from), thrice(to), q) + lerp(thrice(windHash(from + 1)), thrice(windHash(to + 1)), q) * cos(turn)
        + lerp(thrice(windHash(from + 2)), thrice(windHash(to + 2)), q) * sin(turn);
}

float3 roughly(Wind w, float cycles, uint seed, float unrest = UNREST) {
    if (unrest == 0) return wandering(w, cycles, seed);
    return wandering(w, cycles, seed) + unrest * wandering(w, floor(2.6 * cycles), windHash(seed + 1));
}

float3 tamed(float3 x) {
    return x / sqrt(1 + x * x / (1.4 * 1.4));
}

float3 wander(Wind w, float cycles, uint seed, float unrest = UNREST) {
    return tamed(roughly(w, cycles, seed, unrest));
}

float cyclesOf(float often, uint seed) {
    return floor(64 * often * (0.85 + 0.3 * share(seed, 0)));
}

static const uint BEATS = 512;
static const uint BEAT_KINDS = 10;
static const uint FROND_BEATS = 8;

float4 beatOf(Wind w, uint kind, uint i) {
    uint seed = windHash((kind < 4 ? kind : kind & 14) * BEATS + i + 1);
    if (kind < 4) {
        float cycles = cyclesOf(LIMB_BEAT[kind], seed);
        return float4(wander(w, cycles, seed, BOUGH_UNREST), wander(w, cycles, windHash(seed)).x);
    }
    bool guessed = kind >= 6, turned = (kind & 1) != 0;
    if (kind >= FROND_BEATS) return float4(wander(w, cyclesOf(FROND_OFTEN, seed), turned ? windHash(seed) : seed, BOUGH_UNREST), 0);
    float often = (guessed ? 0.8 : 0.55) * (turned ? 1.1 : 1);
    return float4(roughly(w, cyclesOf(often, seed), turned ? windHash(seed) : seed, guessed ? UNREST : 0), 0);
}

float4 beatIn(Wind w, StructuredBuffer<Instance> instances, uint kind, uint seed) {
    uint i = seed % BEATS;
    if (w.field.w == 0) return beatOf(w, kind, i);
    Instance beat = instances[2 * uint(w.field.w) + kind * BEATS + i];
    return w.drift.w == 0 ? float4(beat.position, beat.scale) : beat.rotation;
}

float grassPress(Wind w, float2 at, float own, float wide = 0) {
    float gust = lerp(valueNoise((at - w.drift.xy) / GUST_CELL, GUST_PERIOD), 0.5, smoothstep(0.3 * GUST_CELL, GUST_CELL, wide));
    float2 spot = 2 * float2(valueNoise(at / 5, 512), valueNoise(at / 5 + 77, 512)) - 1;
    float swell = saturate(0.5 + 0.7 * dot(spot, wander(w, 27, 1).xy) * (1 - smoothstep(1.5, 5, wide)));
    return (0.12 + 0.88 * gust) * (0.15 + 0.65 * swell + 0.15 * own);
}

float grassWave(Wind w, float2 at) {
    return 3.2 * valueNoise((at - w.drift.xy * 0.5) / 2.5, 512) - 1.6;
}

static const float GRASS_PRESS = 0.27;

float grassSheen(float press, float s) {
    return 1 + 0.8 * min(s, 1) * (press - GRASS_PRESS);
}

WindAt windSeen(Wind w, float3 base) {
    WindAt a = (WindAt)0;
    float away = length(base - w.eye.xyz);
    a.s = w.field.y;
    a.shows = w.field.y * w.eye.w / max(away, 1);
    a.detail = windDetail(w, away);
    a.seed = windHash(asuint(base.x) ^ asuint(base.z) * 0x85ebca6bu);
    return a;
}

WindAt windStood(Wind w, StructuredBuffer<Instance> instances, uint i, float bends) {
    float3 base = instances[i].position;
    Instance stood = instances[uint(w.field.w) + i];
    if (w.field.w == 0 || (stood.scale > 0) != (bends > LIMP)) return windAt(w, base, bends);
    WindAt a = windSeen(w, base);
    float3 gust = w.drift.w == 0 ? stood.position : stood.rotation.xyz;
    a.lean = gust.xy;
    a.bob = gust.z;
    return a;
}

WindAt windAt(Wind w, float3 base, float bends) {
    WindAt a = windSeen(w, base);
    float2 at = base.xz - w.drift.xy;
    float gust = valueNoise(at / GUST_CELL, GUST_PERIOD);
    float eddy = valueNoise((base.xz - w.drift.xy * 0.5) / 8.0, 160);
    float lag = valueNoise((at + w.field.xz * (4.5 * w.field.y)) / GUST_CELL, GUST_PERIOD);
    float blow = 0.26 + 0.50 * lag + 0.18 * gust + 0.19 * eddy;
    float push = 1.1 * blow * blow;
    float turn = share(a.seed, 0) * 2 * PI;
    float cycles = 22 + floor(14 * share(a.seed, 8));
    float2 sway = wander(w, cycles, a.seed).xy * float2(1, 0.7) * (0.08 + 0.24 * push);
    a.lean = w.field.xz * push + float2(cos(turn) * sway.x - sin(turn) * sway.y, sin(turn) * sway.x + cos(turn) * sway.y);
    a.bob = min(0.15 + 1.1 * blow * blow, BOB_MOST);
    if (bends > LIMP) {
        float2 own = 0.45 * wander(w, cyclesOf(1.4, a.seed), a.seed).xy;
        float press = grassPress(w, base.xz, grassWave(w, base.xz));
        a.lean = 1.8 * press * ((1 + own.x) * w.field.xz + own.y * float2(w.field.z, -w.field.x));
    }
    return a;
}

float bendAt(float h) {
    return BEND * min(h * h * (1 / (GUST_HEIGHT * GUST_HEIGHT)), 4);
}

float given(float full, float h) {
    return full / (1 + full / (0.8 * clamp(h, 0.01, 2 * GUST_HEIGHT)));
}

float dropAt(float xz, float h) {
    return 0.5 * xz * xz / max(h, 1);
}

float shadowDepth(float z, bool gives) {
    return asfloat(gives ? asuint(z) | 1u : asuint(z) & ~1u);
}

float3 hinge(float3 arm, float3 spin) {
    float angle = max(length(spin), 1e-4);
    float3 moved = cross(spin, arm);
    return moved * (sin(angle) / angle) + cross(spin, moved) * ((1 - cos(angle)) / (angle * angle));
}

Vertex standing(Cluster cl, Vertex v) {
    if (cl.scale == 0) return v;
    v.position = cl.position + rotate(cl.rotation, v.position) * cl.scale;
    v.normal = rotate(cl.rotation, v.normal);
    return v;
}

struct Feet {
    float3 leaf;
    float4 twig, bough;
    uint3 seeds;
    uint2 classes;
    bool guessed;
};

float4 footOf(Cluster cl, uint code) {
    if (code < 2) return 0;
    float3 at = (float3(code >> 22, (code >> 12) & 1023u, (code >> 2) & 1023u) - float3(512, 128, 512)) * 0.04;
    float long = LIMB_LONG[code & 3];
    return cl.scale == 0 ? float4(at, long) : float4(cl.position + rotate(cl.rotation, at) * cl.scale, long * cl.scale);
}

Feet feetOf(Cluster cl, uint4 joints) {
    Feet f;
    f.leaf = (float3(joints.x & 0x1fffffu, (joints.x >> 21) | (joints.y & 0x7ffu) << 11, joints.y >> 11) - 1048576.0) * 0.001;
    if (cl.scale != 0) f.leaf = cl.position + rotate(cl.rotation, f.leaf) * cl.scale;
    f.twig = footOf(cl, joints.z);
    f.bough = footOf(cl, joints.w);
    uint place = cl.scale == 0 ? 0 : windHash(asuint(cl.position.x) ^ asuint(cl.position.y) * 0x85ebca6bu ^ asuint(cl.position.z) * 0xc2b2ae35u);
    f.seeds = uint3(all(joints.xy == 0) ? 0 : windHash(joints.x ^ joints.y * 0x85ebca6bu ^ place) | 1u, windHash(joints.z ^ place), windHash(joints.w ^ place));
    f.classes = joints.zw & 3;
    f.guessed = joints.w == 0;
    return f;
}

struct WindJoint {
    float3 leaf, leaf_axis;
    float4 twig, bough;
    float3 twig_axis;
    float3 waves;
    float3 sway, turned;
    float shiver, swing;
    float heave;
    float limb;
};

WindJoint windJoint(Wind w, StructuredBuffer<Instance> instances, WindAt a, float4 r, float4 rotation, float scale, Feet f) {
    WindJoint j = (WindJoint)0;
    if (!any(r.yz > 0)) return j;
    j.limb = r.y * BRANCH * (f.guessed ? 1 : LIMB_SWAY);
    j.limb *= shown(a, j.limb);
    if (r.y > 0) {
        uint seed = windHash(a.seed + 1);
        uint kind = r.x > LIMP ? FROND_BEATS : (f.guessed ? 6 : 4);
        j.sway = beatIn(w, instances, kind, seed).xyz;
        j.turned = beatIn(w, instances, kind + 1, seed).xyz;
    }
    float3 across = float3(w.field.z, 0, -w.field.x);
    float held = 1;
    if (f.bough.w > 0) {
        uint seed = windHash(f.seeds.z ^ a.seed);
        float long = LIMB_USUAL * f.bough.w * scale;
        j.bough = float4(rotate(rotation, f.bough.xyz) * scale, 1 / (long * long));
        j.waves = beatIn(w, instances, f.classes.y, seed).xyz;
        j.heave = r.y * BRANCH * LIMB_GIVES[f.classes.y];
        j.heave *= shown(a, j.heave);
        held = puffAt(j.bough.xyz, j.sway, j.turned);
        j.heave *= held;
        j.limb *= held;
    }
    float gives = r.y * BRANCH * min(f.guessed ? 0.11 : TWIG, 2 * LIMB_GIVES[f.classes.x]);
    gives *= f.guessed ? a.detail : shown(a, gives);
    if (f.twig.w > 0 && gives > 0) {
        uint twig = windHash(f.seeds.y ^ a.seed);
        float long = (f.guessed ? 1 : LIMB_USUAL) * f.twig.w * scale;
        j.twig = float4(rotate(rotation, f.twig.xyz) * scale, 1 / (long * long));
        j.twig_axis = normalize(across + float3(share(twig, 12), share(twig, 16), share(twig, 20)) - 0.5);
        j.swing = gives * held * beatIn(w, instances, f.classes.x, twig).w;
    }
    if (r.z > 0 && f.seeds.x != 0 && a.detail > 0) {
        uint leaf = windHash(f.seeds.x ^ a.seed);
        uint puff = f.twig.w > 0 || f.bough.w > 0 ? windHash(f.seeds.y ^ f.seeds.z ^ a.seed) : leaf;
        float awake = smoothstep(-0.2, 0.9, sin(2 * PI * frac((5 + floor(12 * share(puff, 0))) * w.drift.z + share(puff, 4))));
        j.leaf = rotate(rotation, f.leaf) * scale;
        j.leaf_axis = normalize(across + 1.6 * (float3(share(leaf, 16), share(leaf, 20), share(leaf, 2)) - 0.5));
        j.shiver = a.detail * r.z * FLUTTER * awake * sin(2 * PI * frac((140 + floor(120 * share(puff, 8))) * w.drift.z + share(puff, 12) + 0.35 * share(leaf, 12) + dot(f.leaf, float3(0.9, 1.3, 0.7))));
    }
    return j;
}

float3 windOffset(Wind w, StructuredBuffer<Instance> instances, WindAt a, float4 r, float4 rotation, float scale, float3 position, Feet f) {
    return windOffsetAt(w, a, r, windJoint(w, instances, a, r, rotation, scale, f), rotate(rotation, position) * scale);
}

float3 windBend(WindAt a, float bends, float h) {
    float bend = given(bends * a.s * bendAt(h), h);
    return float3(a.lean.x * bend, -dropAt(bend * length(a.lean), h), a.lean.y * bend);
}

float3 standingWave(float3 m, float3 one, float3 other) {
    float3 at = float3(dot(m, float3(0.55, 0.40, -0.35)), dot(m, float3(-0.50, 0.30, 0.65)), dot(m, float3(0.25, 0.60, 0.30)));
    return tamed(sin(at) * one + cos(at) * other);
}

float puffAt(float3 foot, float3 sway, float3 turned) {
    float puff = smoothstep(-0.9, 0.9, standingWave(PUFFS * foot, turned, sway).x);
    return lerp(LULL, 1, puff * sqrt(puff));
}

float3 windOffsetAt(Wind w, WindAt a, float4 r, WindJoint j, float3 m) {
    float h = max(m.y, 0.0);
    float3 o = windBend(a, r.x, h);
    if (r.x > LIMP && j.limb > 0) o += (FRONDS * j.limb * length(a.lean) * given(r.x * a.s * bendAt(h), h)) * standingWave(FROND_WAVES * m, j.sway, j.turned);
    float strength = a.s * a.bob * smoothstep(0.0, 0.65, h);
    float3 across = float3(w.field.z, 0, -w.field.x);
    float3 along = float3(w.field.x, 0, w.field.z);
    float3 tip = m;
    if (j.shiver != 0) {
        float3 arm = m - j.leaf;
        tip += hinge(arm, j.leaf_axis * (j.shiver * strength * min(a.bob, 0.8) / max(length(arm), 0.13)));
    }
    if (j.swing != 0) {
        float3 arm = tip - j.twig.xyz;
        float far = length(arm);
        tip += hinge(arm, j.twig_axis * (j.swing * strength * min(far * j.twig.w, 1 / max(far, 1e-3))));
    }
    if (j.heave != 0) {
        float3 arm = tip - j.bough.xyz;
        float far = length(arm);
        float3 spin = cross(arm, along) * (LIMB_STREAM / max(far, 1e-3)) + across * (0.50 * j.waves.x) + along * (0.50 * j.waves.y) + float3(0, 0.45 * j.waves.z, 0);
        tip += hinge(arm, spin * (j.heave * strength * min(far * j.bough.w, 1 / max(far, 1e-3))));
    }
    if (j.limb <= 0) return o + (tip - m);
    float3 foot = j.bough.w > 0 ? j.bough.xyz : m;
    float reach = length(foot.xz);
    float3 arm = foot - float3(0, max(0.0, foot.y - 0.35 * reach), 0);
    float3 wave = standingWave(foot, j.sway, j.turned);
    float3 spin = cross(arm, along) * (LIMB_STREAM / max(length(arm), 1e-3)) + across * (0.50 * wave.x) + float3(foot.z, 0, -foot.x) * (0.50 * wave.y / max(reach, 1.0)) + float3(0, 0.45 * wave.z, 0);
    spin *= 0.73 * j.limb * strength * saturate(reach / BRANCH_REACH) / max(length(arm), 3.5);
    float3 moved = cross(spin, arm);
    return o + (tip - m) + moved + 0.5 * cross(spin, moved);
}

static const float FAR_PIECE = 1.2;
static const float3 FAR_BOUGH = float3(2.2, 0.23, 0.23);
static const float3 FAR_TWIG = float3(5, 0.17, 0);

float3 farStir(Wind w, StructuredBuffer<Instance> instances, WindAt a, float gives, float3 like, uint kind, float3 piece) {
    float far = gives * like.y;
    far *= shown(a, far);
    if (far <= 0) return 0;
    uint seed = windHash(a.seed + kind);
    float3 wave = standingWave(piece * like.x, beatIn(w, instances, kind, seed).xyz, beatIn(w, instances, kind, windHash(seed)).xyz);
    return far * (wave + float3(w.field.x, 0, w.field.z) * (like.z / like.y));
}

float3 farOffset(Wind w, StructuredBuffer<Instance> instances, WindAt a, float4 r, float3 m, float3 piece) {
    float strength = a.s * a.bob * smoothstep(0.0, 0.65, m.y) * saturate(length(m.xz) / 2);
    float gives = r.y * BRANCH;
    WindJoint j = windJoint(w, instances, a, r, float4(0, 0, 0, 1), 1, (Feet)0);
    float held = puffAt(piece, j.sway, j.turned);
    j.limb *= held;
    return windOffsetAt(w, a, r, j, m)
        + strength * held * (farStir(w, instances, a, gives, FAR_BOUGH, 2, piece) + farStir(w, instances, a, gives, FAR_TWIG, 1, piece));
}

float3 voxelIn(Wind w, StructuredBuffer<Instance> instances, uint i, FarLevel l, Instance inst, uint position) {
    float3 p = voxelCentre(l, inst, position);
    if (w.field.y <= 0 || !any(l.wind > 0)) return p;
    WindAt a = windStood(w, instances, i, l.wind.x);
    uint own = windHash(position ^ a.seed);
    float3 piece = floor(float3(position & 1023, (position >> 10) & 1023, position >> 20) * (l.origin.w / FAR_PIECE) + 0.5 * float3(share(own, 0), share(own, 10), share(own, 20))) * FAR_PIECE;
    return p + farOffset(w, instances, a, float4(l.wind.xzw, 0), p - inst.position, piece);
}

float windReach(float s, float4 mw, float top) {
    float lean = mw.x + mw.y > LIMP ? LIMP_MOST * (1 + FRONDS_MOST * mw.z) : LEAN_MOST;
    float most = s * (mw.x + mw.y) * lean;
    float peak = clamp(top, 0, 2 * GUST_HEIGHT);
    float ends = lean * given(s * (mw.x + mw.y) * bendAt(max(top, 0)), max(top, 0));
    return min(most * bendAt(max(top, 0)), ends) + min(dropAt(most * bendAt(peak), peak), 0.5 * ends * ends) + s * BOB_MOST * (mw.z * BRANCH_MOST + mw.w * FLUTTER);
}

static const float3 FASTEST = float3(2.8, 15, 2.2);
static const float FASTEST_LIMP = 40;

float windSpeed(float s, float4 r, float h) {
    return s * ((r.x > LIMP ? FASTEST_LIMP : FASTEST.x) * r.x * bendAt(h) + (FASTEST.y * r.y + FASTEST.z * r.z) * BRANCH);
}

float4 windSphere(WindAt a, float4 mw, float3 c, float r, float3 world) {
    float l = length(a.lean);
    float h = max(c.y, 0);
    float3 moved = windBend(a, mw.x, h);
    float b_lo = a.s * bendAt(max(c.y - r, 0)) * l;
    float b_hi = a.s * bendAt(max(c.y + r, 0)) * l;
    float peak = clamp(2 * GUST_HEIGHT, max(c.y - r, 0), max(c.y + r, 0));
    float most = mw.x + mw.y;
    float ends = l * given(most * a.s * bendAt(max(c.y + r, 0)), max(c.y + r, 0));
    float spread = min(most * (b_hi - b_lo) + mw.y * b_hi, ends) + min(most * most * dropAt(a.s * bendAt(peak) * l, peak), 0.5 * ends * ends);
    if (mw.x - mw.y <= LIMP && most > LIMP) spread += 2 * LIMP_MOST * given(most * a.s * bendAt(max(c.y + r, 0)), max(c.y + r, 0));
    if (most > LIMP) spread += FRONDS_MOST * mw.z * ends;
    return float4(world + moved, r + spread + a.s * a.bob * (mw.z * BRANCH_MOST + mw.w * FLUTTER));
}

float relaxed(View view, float d) {
    return 1 + min(d * view.ray_z.w, 3.0);
}

float pixels(View view, Instance inst, float4 sphere, float error) {
    float3 centre = inst.position + rotate(inst.rotation, sphere.xyz) * inst.scale;
    float d = max(length(centre - view.eye.xyz) - sphere.w * inst.scale, view.near);
    return error * inst.scale * view.proj_px / (d * relaxed(view, d));
}

float4 fullScreen(uint vid) {
    return float4(vid == 1 ? 3.0 : -1.0, vid == 2 ? 3.0 : -1.0, 0, 1);
}

struct Barycentrics {
    float3 at;
    float3 dx;
    float3 dy;
};

Barycentrics barycentrics(float4 c0, float4 c1, float4 c2, float2 ndc, float2 size) {
    float3 inv_w = 1 / float3(c0.w, c1.w, c2.w);
    float2 p0 = c0.xy * inv_w.x;
    float2 p1 = c1.xy * inv_w.y;
    float2 p2 = c2.xy * inv_w.z;
    float2 a = p2 - p1;
    float2 b = p0 - p1;
    float inv_det = 1 / (a.x * b.y - a.y * b.x);
    float3 ddx = float3(p1.y - p2.y, p2.y - p0.y, p0.y - p1.y) * inv_det * inv_w;
    float3 ddy = float3(p2.x - p1.x, p0.x - p2.x, p1.x - p0.x) * inv_det * inv_w;
    float ddx_sum = ddx.x + ddx.y + ddx.z;
    float ddy_sum = ddy.x + ddy.y + ddy.z;
    float2 d = ndc - p0;
    float interp_inv_w = inv_w.x + d.x * ddx_sum + d.y * ddy_sum;
    float interp_w = 1 / interp_inv_w;
    float3 w_at = float3(inv_w.x, 0, 0) + d.x * ddx + d.y * ddy;
    Barycentrics o;
    o.at = interp_w * w_at;
    float2 pixel = float2(2, -2) / size;
    ddx *= pixel.x;
    ddy *= pixel.y;
    ddx_sum *= pixel.x;
    ddy_sum *= pixel.y;
    o.dx = (w_at + ddx) / (interp_inv_w + ddx_sum) - o.at;
    o.dy = (w_at + ddy) / (interp_inv_w + ddy_sum) - o.at;
    return o;
}

float3 viewWay(View view, float2 ndc) {
    float wide = wideOf(view.view_proj);
    float3 way = view.ray_z.xyz + ndc.x * view.ray_x.xyz + ndc.y * view.ray_y.xyz;
    return lensRay(wide, view.view_proj[3].xyz, way);
}

float3 viewRay(View view, float2 pixel) {
    float2 ndc = float2(pixel.x / view.size.x * 2 - 1, 1 - pixel.y / view.size.y * 2);
    return normalize(viewWay(view, ndc));
}

struct GrassLayer {
    float4 colour;
    float4 far;
    float4 flowers;
    float4 ears;
};

struct Grass {
    GrassLayer layers[8];
    float4 sun;
    uint4 first;
    uint layer_count;
    uint batch;
    float tile;
    float near;
    float density;
    float radius;
    float lod1;
    float lod2;
};

static const float GRASS_SWAY = 0.9;
static const float TUFTS[2] = { 0.35, 0.9 };

static const uint BLADE_LEAF = 1;
static const uint BLADE_FLOWER = 2;
static const uint BLADE_ROSETTE = 3;
static const uint BLADE_LONG = 4;
static const uint BLADE_STALK = 5;
static const uint BLADE_TURF = 6;
static const uint BLADE_FINE = 7;

float bladeHeight(uint w) { return float(w & 1023) * 0.002; }
float bladeAngle(uint w) { return float((w >> 10) & 63) * (2 * PI / 64); }
uint bladeVariant(uint w) { return (w >> 21) & 7; }

float bladeBend(uint4 b) {
    uint variant = bladeVariant(b.w);
    float h = hash01(b.xz, 12);
    if (variant == BLADE_LONG) return 0.56 + 0.40 * h;
    if (variant == BLADE_STALK) return 0.06 + 0.20 * h;
    if (variant == BLADE_TURF) return 0.40 + 0.45 * h;
    if (variant == BLADE_FINE) return 0.34 + 0.56 * h;
    if (variant == BLADE_ROSETTE) return 0.62 + 0.28 * hash01(uint2(b.x, (b.w >> 10) & 63), 44);
    float bend = 0.21 + 0.57 * h;
    if (variant == BLADE_LEAF) bend += 0.22;
    if (variant == BLADE_FLOWER) bend *= 0.4 * min(1, 0.45 / max(bladeHeight(b.w), 0.01));
    return bend;
}

float3 bladeTip(float2 rest, float2 push) {
    float2 v = rest + push;
    float len = length(v);
    float bend = min(len, 0.9);
    float2 tip = v * (bend / max(len, 1e-6));
    return float3(tip.x, 1 - 0.5 * bend, tip.y);
}

float grassFlex(uint4 b) {
    uint kind = bladeVariant(b.w);
    float flex = kind == BLADE_ROSETTE ? 0.12 : (kind == BLADE_FLOWER || kind == BLADE_STALK ? 0.62 : 1.0);
    flex *= 0.7 + 0.6 * hash01(b.xz, 37);
    return flex * (1 - 0.24 * float((b.w >> 16) & 3));
}

uint grassSway(Wind w, uint4 b) {
    float3 root = asfloat(b.xyz);
    float strength = w.field.y;
    if (strength <= 0) return 0;
    return uint(saturate(strength * grassFlex(b) * grassPress(w, root.xz, grassWave(w, root.xz)) / GRASS_SWAY) * 255 + 0.5);
}

// A stem gives way along the wind with each gust and swings across it at a rate of its own, whatever the wind's speed
// (Monti et al. 2023, https://arxiv.org/abs/2303.10009).
float2 grassPush(Wind w, uint4 b, float sway) {
    uint blade = windHash(b.x ^ b.z * 0x85ebca6bu);
    float2 ragged = 0.3 * float2(share(blade, 0), share(blade, 10));
    float late = 0.1 * share(blade, 20);
    uint kind = bladeVariant(b.w);
    float often = kind == BLADE_FLOWER || kind == BLADE_STALK ? 1.3 : 2.0;
    float2 swing = 0;
    for (uint i = 0; i < 2; i++) {
        int2 tuft = int2(floor(asfloat(b.xz) / TUFTS[i] + ragged));
        uint seed = windHash(uint(tuft.x) ^ uint(tuft.y) * 0x85ebca6bu) + i;
        float cycles = floor(64 * often * (0.65 + 0.6 * share(seed, 0)));
        swing += sin(2 * PI * frac(cycles * w.drift.z + float2(share(seed, 4), share(seed, 8)) + late));
    }
    return sway * ((1 + 0.28 * swing.x) * w.field.xz + 0.33 * swing.y * float2(w.field.z, -w.field.x));
}

static const float GRASS_SHRINK = 0.25;
static const float GRASS_THIN = 0.7;

float grassKept(Grass g, float d) {
    return lerp(1, GRASS_THIN, smoothstep(g.lod2, 2 * g.lod2, d)) * lerp(1, 0.4, g.sun.w * smoothstep(2.5 * g.lod2, 6 * g.lod2, d));
}

float grassBlend(Grass g, float d) {
    return smoothstep(0.6 * g.radius, 0.97 * g.radius, d);
}

static const uint GI_LEVELS = 6;
static const int3 GI_DIM = int3(64, 32, 64);
static const uint GI_CELLS = 64 * 32 * 64;
#ifdef WIDE_LIGHT
static const int2 GI_SIZE = int2(5120, 1440);
#else
static const int2 GI_SIZE = int2(1920, 640);
#endif
static const int GI_GLOSS = GI_SIZE.x / 2;
static const float HISTORY_BLEND = 1.0 / 16;
static const float GLOSS_SPREAD = 0.012;
static const float GLOSS_BLEND = 1.0 / 10;
static const float GLOSS_WIDEST = 7.65;

float glossBlur(float alpha, float reach, float dist, float bend, float texel) {
    float turn = 2 * bend * dist * texel;
    float blur = 2 * alpha / (texel * (1 + dist / max(reach, 1e-6)) + turn);
    return lerp(min(blur / GLOSS_WIDEST, 1), 1, smoothstep(0.04, 0.12, turn));
}

float glossShare(float blur) {
    float third = blur * GLOSS_WIDEST / 3;
    return min((sqrt(4 + 18 * third * third) - 2) / 9, 1);
}

float glossPast(float s) {
    float h = s * (1 / GLOSS_BLEND - 1);
    return h / (1 + h);
}

float glossBeside(float s) {
    return s / (4 - 2 * s);
}

float3 withShare(float3 light, float share, float chance) {
    uint level = uint(7 * share + chance);
    return asfloat(asuint(light) | uint3(level & 1, level >> 1 & 1, level >> 2) << 31);
}

float shareIn(float3 light) {
    return dot(float3(asuint(light) >> 31), float3(1, 2, 4)) / 7;
}

float foldShare(float3 left, float y) {
    float most = y / max(left.x, 0.2);
    float slope = clamp((left.z - left.x * y + 0.001 * most) / (left.y - left.x * left.x + 0.001), 0, most);
    return slope / max(y + slope * (1 - left.x), 1e-6);
}

float filmShare(float roughness) { return clamp(1.15 - 2.1 * roughness, 0.15, 0.6); }

static const float DEEP_LEAF = 0.19;
static const int2 GI_LOOKS = int2(1024, GI_SIZE.y);

struct Tone {
    float exposure;
    uint curve;
    float follow;
    float rate;
    float most;
    float regain;
    uint _pad0, _pad1;
};

struct Lens {
    float4 ray_x;
    float4 ray_y;
    float4 ray_z;
    float4 sun;
    float4 sun_glare;
    float4 sun_at;
    float4 mix_r;
    float4 mix_g;
    float4 mix_b;
    float4 slope;
    float4 offset;
    float4 power;
    float4 white;
    float sun_rate;
    float glare;
    float blur;
    float sharp;
    float blur_most;
    float softness;
    float corner_softness;
    float vignette;
    float grain;
    float grain_cell;
    uint frame;
    float blur_follow;
    float4 eyes;
    float4 bend;
};

float2 unbent(float4 bend, float2 ndc) {
    return ndc * (1 + bend.x * ((ndc.x * ndc.x * bend.y + ndc.y * ndc.y) / (1 + bend.y) - 1));
}

struct Gi {
    float4x4 last_view_proj;
    float4 last_eye;
    int4 origin[GI_LEVELS];
    int4 old_origin;
    float4 planes[6];
    float4 furnace;
    float2 size;
    float2 scene;
    uint factor;
    uint frame;
    uint level;
    uint history;
    uint cones;
    uint bounce;
    uint ground;
    uint on;
    uint screen_bounce;
    float inverse_world;
    float2 jitter;
    int4 probe_origin;
    float4 cell;
    uint tile;
    uint turns;
    uint lines;
    uint gloss_factor;
    int2 at;
    int2 last_at;
    uint leaf_folds;
    uint moved;
};

float raysFind(Gi g, float dist) {
    return g.cell.z == 0 ? 1 : 1 - smoothstep(0.7, 1, dist / g.cell.z);
}

uint lookTile(Gi g) {
    return uint(max(float(g.tile), max(ceil(g.scene.x / 160), ceil(g.scene.y / 90))));
}

uint2 lookGrid(Gi g) {
    return uint2(ceil(g.scene / float(lookTile(g))));
}

void basis(float3 n, out float3 t, out float3 b) {
    t = normalize(cross(abs(n.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0), n));
    b = cross(n, t);
}

float luminance(float3 c) {
    return dot(c, float3(0.2126, 0.7152, 0.0722));
}

float2 packUnit(float3 n) {
    n /= abs(n.x) + abs(n.y) + abs(n.z);
    return n.z >= 0 ? n.xy : (1 - abs(n.yx)) * float2(n.x < 0 ? -1 : 1, n.y < 0 ? -1 : 1);
}

float3 unpackUnit(float2 e) {
    float3 n = float3(e, 1 - abs(e.x) - abs(e.y));
    if (n.z < 0) n.xy = (1 - abs(n.yx)) * float2(n.x < 0 ? -1 : 1, n.y < 0 ? -1 : 1);
    return normalize(n);
}

/// After Valve's ambient cube (McTaggart 2004).
struct Sides {
    float3 on[6];
    float3 slope[2];
};

float3x3 sideAxes(float3 own) {
    float3 t, b;
    basis(own, t, b);
    return float3x3(own, t, b);
}

float3 sidesOn(Sides s, float3x3 axes, float3 n) {
    float3 c = mul(axes, n);
    // Not by a computed index: that has the array kept in memory, a millisecond a frame on Apple's chips.
    float3 e = c.x * c.x * (c.x < 0 ? s.on[1] : s.on[0]) + c.y * c.y * (c.y < 0 ? s.on[3] : s.on[2]) + c.z * c.z * (c.z < 0 ? s.on[5] : s.on[4]);
    return max(e + max(c.x, 0) * (c.y * s.slope[0] + c.z * s.slope[1]), 0.25 * e);
}

float hashCell(int2 c, uint period, uint salt) {
    uint2 p = cellOf(c, period);
    uint h = p.x * 0x8da6b343u ^ p.y * 0xd8163841u ^ salt * 0xcb1ab31fu;
    h ^= h >> 16;
    h *= 0x7feb352du;
    h ^= h >> 15;
    h *= 0x846ca68bu;
    h ^= h >> 16;
    return float(h >> 8) / 16777216.0;
}

float valueNoise(float2 p, uint period, uint salt) {
    float2 i = floor(p);
    float2 f = p - i;
    f = f * f * (3 - 2 * f);
    int2 c = int2(i);
    float a = hashCell(c, period, salt);
    float b = hashCell(c + int2(1, 0), period, salt);
    float d = hashCell(c + int2(0, 1), period, salt);
    float e = hashCell(c + int2(1, 1), period, salt);
    return lerp(lerp(a, b, f.x), lerp(d, e, f.x), f.y);
}

float tussock(float2 p, bool mixed) {
    return 1 + (mixed ? 1.08 : 0.45) * (-0.5 + smoothstep(0.22, 0.78, 0.65 * valueNoise(p * 0.8, 4096, 47) + 0.35 * valueNoise(p * 1.9, 4096, 48)));
}

float swardDepth(float d) {
    return lerp(0.80, 1, smoothstep(80, 260, d));
}

float flowerValley(float2 p) {
    return smoothstep(0.25, 0.75, 0.5 + 0.5 * sin(dot(p, float2(0.00042, -0.00042))));
}

bool seedPlume(float2 p) {
    return flowerValley(p) > 0.5 && hash01(asuint(p), 14) > 0.35 && valueNoise(p * 0.23, 4096, 49) > 0.78;
}

float bareCover(float2 p, float weight) {
    return smoothstep(0.14, 0.46, weight + 0.16 * (valueNoise(p * 2, 1024, 136) - 0.5));
}

struct Glazing {
    float4 corner;
    float4 across;
    float4 up;
};

float paneMirrors(float sheets, float slant) {
    float f = 0.042 + 0.958 * pow(1 - slant, 5);
    float faces = 2 * sheets;
    return faces * f / (1 + (faces - 1) * f);
}

float screenPasses(float share, float slant) {
    return pow(1 - share, 1 / max(slant, 0.12));
}

float3 facing(Glazing p, float3 eye) {
    float3 n = normalize(cross(p.across.xyz, p.up.xyz));
    return dot(eye - p.corner.xyz, n) < 0 ? -n : n;
}

struct MirrorOut {
    float4 position : SV_Position;
    float3 world : WORLD;
    nointerpolation uint pane : PANE;

    __init(View view, StructuredBuffer<Glazing> glazing, uint vid) {
        static const float2 corners[6] = { float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 0), float2(1, 1), float2(0, 1) };
        pane = vid / 6;
        Glazing p = glazing[pane];
        world = p.corner.xyz + corners[vid % 6].x * p.across.xyz + corners[vid % 6].y * p.up.xyz;
        position = projectRelative(view, world - view.eye.xyz);
    }
};

float hgPhase(float g, float c) {
    return (1 - g * g) / (4 * PI * pow(1 + g * g - 2 * g * c, 1.5));
}
