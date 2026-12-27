// What every Metal shader of the baked geometry knows of the wind: as shaders/shared.slang, whose comments say why. build.zig puts it
// before each of them.
#include <metal_stdlib>
using namespace metal;

struct Wind {
    float4 field;
    float4 drift;
    float4 eye;
};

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
    float shows;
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

static inline float shown(WindAt a, float metres) {
    return smoothstep(1.0f, 3.0f, metres * a.shows);
}

static inline WindAt windAt(Wind w, float3 base) {
    WindAt a;
    float away = length(base - w.eye.xyz);
    a.s = w.field.y;
    a.shows = w.field.y * w.eye.w / max(away, 1.0f);
    a.detail = 1 - smoothstep(0.00257, 0.01026, away / max(w.eye.w, 1.0));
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
        j.heave *= shown(a, j.heave);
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

/// The bend's part of `windOffset`, `h` metres above the base of what answers it by `bends`: all of it for far voxels.
static inline float3 windBend(WindAt a, float bends, float h) {
    float bend = given(bends * a.s * bendAt(h), h);
    return float3(a.lean.x * bend, -dropAt(bend * length(a.lean), h), a.lean.y * bend);
}

/// `windOffset` at `m`, metres from the instance's base along the world's axes.
static inline float3 windOffsetAt(Wind w, WindAt a, float4 r, WindJoint j, float3 m) {
    float h = max(m.y, 0.0);
    float3 o = windBend(a, r.x, h);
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
    spin *= r.y * BRANCH * shown(a, r.y * BRANCH) * strength * saturate(reach / BRANCH_REACH) / max(length(arm), 3.5);
    float3 moved = cross(spin, arm);
    return o + (tip - m) + moved + 0.5 * cross(spin, moved);
}

static inline float3 windOffset(Wind w, WindAt a, float4 r, float4 rotation, float scale, float3 position, Feet f) {
    return windOffsetAt(w, a, r, windJoint(w, a, r, rotation, scale, f), rotate_q(rotation, position) * scale);
}
