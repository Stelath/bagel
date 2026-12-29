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
constant float TWIG = 0.5f;
constant float UNREST = 0.3f;
constant float BOUGH_UNREST = 0.1f;
constant float LIMB_SWAY = 1.3f;
constant float LIMB_STREAM = 0.6f;
constant float LULL = 0.15f;
constant float PUFFS = 1.7f;
constant float BOB_MOST = 1.5f;
constant float LIMP = 30.0f;
constant float4 LIMB_LONG = float4(0.6, 1.5, 3, 6);
constant float LIMB_USUAL = 0.667f;
constant float4 LIMB_GIVES = float4(0.09, 0.35, 0.92, 1.15);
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
    uint seed;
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

static inline float3 thrice(uint x) {
    return 2 * float3(share(x, 0), share(x, 10), share(x, 20)) - 1;
}
static inline float3 wandering(Wind w, float cycles, uint seed) {
    float u = cycles * w.drift.z;
    float beat = min(floor(u), cycles - 1);
    float f = u - beat;
    uint from = windHash(seed ^ uint(beat) * 0x85ebca6bu);
    uint to = windHash(seed ^ (beat + 1 == cycles ? 0 : uint(beat) + 1) * 0x85ebca6bu);
    float q = f * f * (3 - 2 * f);
    float turn = 2 * PI * f;
    return 1.3 * mix(thrice(from), thrice(to), q) + mix(thrice(windHash(from + 1)), thrice(windHash(to + 1)), q) * cos(turn)
        + mix(thrice(windHash(from + 2)), thrice(windHash(to + 2)), q) * sin(turn);
}
static inline float3 roughly(Wind w, float cycles, uint seed, float unrest = UNREST) {
    if (unrest == 0) return wandering(w, cycles, seed);
    return wandering(w, cycles, seed) + unrest * wandering(w, floor(2.6 * cycles), windHash(seed + 1));
}
static inline float3 tamed(float3 x) {
    return x / sqrt(1 + x * x / (1.4 * 1.4));
}

static inline float3 wander(Wind w, float cycles, uint seed, float unrest = UNREST) {
    return tamed(roughly(w, cycles, seed, unrest));
}
static inline float cyclesOf(float often, uint seed) {
    return floor(64 * often * (0.85 + 0.3 * share(seed, 0)));
}
/// The beats that boughs, twigs and crowns keep, as shaders/shared.slang tells; here each vertex works out its own.
constant uint BEATS = 512;

static inline float4 beatOf(Wind w, uint kind, uint i) {
    uint seed = windHash((kind < 4 ? kind : kind & 6) * BEATS + i + 1);
    if (kind < 4) {
        float cycles = cyclesOf(LIMB_BEAT[kind], seed);
        return float4(wander(w, cycles, seed, BOUGH_UNREST), wander(w, cycles, windHash(seed)).x);
    }
    bool guessed = kind >= 6, turned = (kind & 1) != 0;
    float often = (guessed ? 0.8f : 0.55f) * (turned ? 1.1f : 1);
    return float4(roughly(w, cyclesOf(often, seed), turned ? windHash(seed) : seed, guessed ? UNREST : 0), 0);
}
static inline WindAt windSeen(Wind w, float3 base) {
    WindAt a = {};
    float away = length(base - w.eye.xyz);
    a.s = w.field.y;
    a.shows = w.field.y * w.eye.w / max(away, 1.0);
    a.detail = 1 - smoothstep(0.00257, 0.01026, away / max(w.eye.w, 1.0));
    a.seed = windHash(as_type<uint>(base.x) ^ as_type<uint>(base.z) * 0x85ebca6bu);
    return a;
}

static inline WindAt windAt(Wind w, float3 base, float bends) {
    WindAt a = windSeen(w, base);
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
    float2 sway = wander(w, cycles, a.seed).xy * float2(1, 0.7) * (0.08 + 0.24 * push);
    a.lean = w.field.xz * push + float2(cos(turn) * sway.x - sin(turn) * sway.y, sin(turn) * sway.x + cos(turn) * sway.y);
    a.bob = min(0.15 + 1.1 * blow * blow, BOB_MOST);
    if (bends > LIMP) {
        // Grass lies down under a gust as it comes over the field. Within it patches a few metres wide swell and die where they
        // are, each a mix of its own of the same two swings, and every tuft stirs by itself.
        float2 spot = 2 * float2(valueNoise(base.xz / 5, 512), valueNoise(base.xz / 5 + 77, 512)) - 1;
        float swell = saturate(0.5 + 0.7 * dot(spot, wander(w, 27, 1).xy));
        float2 own = wander(w, cyclesOf(1.4, a.seed), a.seed).xy;
        float press = (0.12 + 0.88 * gust) * (0.15 + 0.65 * swell + 0.15 * own.x);
        a.lean = 1.5 * press * (w.field.xz + 0.25 * own.y * float2(w.field.z, -w.field.x));
    }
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

static inline float3 hinge(float3 arm, float3 spin) {
    float angle = max(length(spin), 1e-4f);
    float3 moved = cross(spin, arm);
    return moved * (sin(angle) / angle) + cross(spin, moved) * ((1 - cos(angle)) / (angle * angle));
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

static inline float3 standingWave(float3 m, float3 one, float3 other) {
    float3 at = float3(dot(m, float3(0.55, 0.40, -0.35)), dot(m, float3(-0.50, 0.30, 0.65)), dot(m, float3(0.25, 0.60, 0.30)));
    return tamed(sin(at) * one + cos(at) * other);
}

/// The share of its swing that what hangs at `foot`, metres from the crown's base, has just now, by the crown's own six beats.
static inline float puffAt(float3 foot, float3 sway, float3 turned) {
    float puff = smoothstep(-0.9f, 0.9f, standingWave(PUFFS * foot, turned, sway).x);
    return mix(LULL, 1.0f, puff * sqrt(puff));
}

/// How a leaf, its twig and its bough turn, each about its foot, at strength 1: what all of a leaf shares.
struct WindJoint {
    float3 leaf, leaf_axis;
    float4 twig, bough; // w 1 / the limb's length squared
    float3 twig_axis;
    float3 waves; // the bough's own three: along the wind, across it and about the upright
    float3 sway, turned; // the crown's three, and its other three
    float shiver, swing;
    float heave; // metres the bough's tip bobs, 0 for none
    float limb; // metres the crown's shapes move what is far out, 0 for none
};

static inline WindJoint windJoint(Wind w, WindAt a, float4 r, float4 rotation, float scale, Feet f) {
    WindJoint j = {};
    if (!any(r.yz > 0)) return j;
    // Where nobody says which bough a leaf is on, the crown's shapes are all that moves it. Else they are the thick limbs' sway.
    j.limb = r.y * BRANCH * (f.guessed ? 1.0f : LIMB_SWAY);
    j.limb *= shown(a, j.limb);
    if (r.y > 0) {
        uint seed = windHash(a.seed + 1);
        uint kind = f.guessed ? 6 : 4;
        j.sway = beatOf(w, kind, seed % BEATS).xyz;
        j.turned = beatOf(w, kind + 1, seed % BEATS).xyz;
    }
    float3 across = float3(w.field.z, 0, -w.field.x);
    float held = 1;
    if (f.bough.w > 0) {
        uint seed = windHash(f.seeds.z ^ a.seed);
        float size = LIMB_USUAL * f.bough.w * scale;
        j.bough = float4(rotate_q(rotation, f.bough.xyz) * scale, 1 / (size * size));
        j.waves = beatOf(w, f.classes.y, seed % BEATS).xyz;
        j.heave = r.y * BRANCH * LIMB_GIVES[f.classes.y];
        j.heave *= shown(a, j.heave);
        // All of a bough is in the same puff.
        held = puffAt(j.bough.xyz, j.sway, j.turned);
        j.heave *= held;
        j.limb *= held;
    }
    // A twig swings about its joint, each at a beat of its own. One that is only guessed may be all the wood of a bush: it swings
    // less, and near by alone.
    float gives = r.y * BRANCH * min(f.guessed ? 0.11f : TWIG, 2.0f * LIMB_GIVES[f.classes.x]);
    gives *= f.guessed ? a.detail : shown(a, gives);
    if (f.twig.w > 0 && gives > 0) {
        uint twig = windHash(f.seeds.y ^ a.seed);
        float size = (f.guessed ? 1.0f : LIMB_USUAL) * f.twig.w * scale;
        j.twig = float4(rotate_q(rotation, f.twig.xyz) * scale, 1 / (size * size));
        j.twig_axis = normalize(across + float3(share(twig, 12), share(twig, 16), share(twig, 20)) - 0.5);
        j.swing = gives * held * beatOf(w, f.classes.x, twig % BEATS).w;
    }
    if (r.z > 0 && f.seeds.x != 0 && a.detail > 0) {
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
    float strength = a.s * a.bob * smoothstep(0.0, 0.65, h);
    float3 across = float3(w.field.z, 0, -w.field.x);
    float3 along = float3(w.field.x, 0, w.field.z);
    float3 tip = m;
    if (j.shiver != 0) {
        float3 arm = m - j.leaf;
        tip += hinge(arm, j.leaf_axis * (j.shiver * strength * min(a.bob, 0.8) / max(length(arm), 0.13)));
    }
    // Limbs bend, the more the further out: by the square of the distance from their foot, up to their length.
    if (j.swing != 0) {
        float3 arm = tip - j.twig.xyz;
        float far = length(arm);
        tip += hinge(arm, j.twig_axis * (j.swing * strength * min(far * j.twig.w, 1 / max(far, 1e-3))));
    }
    if (j.heave != 0) {
        float3 arm = tip - j.bough.xyz;
        float far = length(arm);
        float3 spin = cross(arm, along) * (LIMB_STREAM / max(far, 1e-3f)) + across * (0.50 * j.waves.x) + along * (0.50 * j.waves.y) + float3(0, 0.45 * j.waves.z, 0);
        tip += hinge(arm, spin * (j.heave * strength * min(far * j.bough.w, 1 / max(far, 1e-3))));
    }
    if (j.limb <= 0) return o + (tip - m);
    // The crown's own shapes: along the wind, up and down, and about the trunk. Each is a smooth field over the crown, of which a
    // bough takes what its foot has, so that it stays on its limb, and the crown's far sides move apart. They stand, a sine and a
    // cosine that wander each by itself: a phase that grows over the crown would run through it as a wave.
    float3 foot = j.bough.w > 0 ? j.bough.xyz : m;
    float reach = length(foot.xz);
    float3 arm = foot - float3(0, max(0.0, foot.y - 0.35 * reach), 0);
    float3 wave = standingWave(foot, j.sway, j.turned);
    float3 spin = cross(arm, along) * (LIMB_STREAM / max(length(arm), 1e-3f)) + across * (0.50 * wave.x) + float3(foot.z, 0, -foot.x) * (0.50 * wave.y / max(reach, 1.0)) + float3(0, 0.45 * wave.z, 0);
    // Two of the three may add up: 0.73 keeps them within BRANCH_MOST.
    spin *= 0.73 * j.limb * strength * saturate(reach / BRANCH_REACH) / max(length(arm), 3.5);
    float3 moved = cross(spin, arm);
    return o + (tip - m) + moved + 0.5 * cross(spin, moved);
}

static inline float3 windOffset(Wind w, WindAt a, float4 r, float4 rotation, float scale, float3 position, Feet f) {
    return windOffsetAt(w, a, r, windJoint(w, a, r, rotation, scale, f), rotate_q(rotation, position) * scale);
}
