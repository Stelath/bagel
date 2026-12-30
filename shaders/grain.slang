import shared;

struct Grain {
    float3 at;
    uint form;
    uint2 flight;
    uint seed;
    float mass;
};

struct GrainKind {
    float4 colour;
    float4 look;
    float4 touch;
    uint first;
    uint count;
    float many;
    uint adrift;
};

struct GrainSource {
    float4 at;
    float4 along;
    float4 moved;
    float4 velocity;
    float2 size;
    uint kind;
    uint first;
    uint count;
    uint seed;
    uint2 pad;
};

struct GrainSolid {
    float4 at;
    float4 half;
    float4 turn;
    float4 velocity;
    float4 spin;
};

static const uint GRAIN_KINDS = 16;

struct Flight {
    GrainKind kinds[GRAIN_KINDS];
    float4 wind;
    float2 scene;
    uint2 tiles;
    float seconds;
    float time;
    float open;
    uint total;
    uint sources;
    uint born;
    uint solids;
    uint known;
    uint fresh;
    uint stamp;
    uint count;
    float ground;
};

static const uint TALLY_BIRTHS = 0;
static const uint TALLY_LANDINGS = 1;
static const uint TALLY_LARGE = 2;
static const uint TALLY_TILES = 3;
static const uint TALLY_ABOUT = 6;
static const uint TALLY_HEADS = 8;

static const uint MAX_BIRTHS = 65536;
static const uint MAX_LANDINGS = 65536;
static const uint MAX_LARGE = 8192;
static const uint MAX_LARGE_TILES = 16384;

struct Landing {
    float3 at;
    float mass;
    float3 velocity;
    uint kind;
};

struct LargeGrain {
    float4 way;
    float4 size;
    float4 sun;
    float4 above;
    float4 below;
    float4 air;
    float4 to_sun;
    float4 up;
};

static const uint GRAIN_TILE = 16;
static const uint GRAIN_WORDS = 5;
static const float THICK_UNIT = 65536;
static const float LIGHT_UNIT = 1024;

static const uint VEIL_SIDE = 2048;
static const float VEIL_TEXEL = 0.006;

float2 veilAt(float3 local, float3 sun) {
    float3 x = normalize(cross(abs(sun.y) < 0.99 ? float3(0, 1, 0) : float3(1, 0, 0), sun));
    return float2(dot(local, x), dot(local, cross(sun, x))) / VEIL_TEXEL + 0.5 * float(VEIL_SIDE);
}

float radiusOf(Grain g) { return f16tof32(g.form & 0xffff) * 0.001; }
uint kindOf(Grain g) { return g.form >> 16 & 0xff; }
bool lies(Grain g) { return (g.form >> 24) != 0; }
float3 velocityOf(Grain g) { return float3(f16tof32(g.flight.x & 0xffff), f16tof32(g.flight.x >> 16), f16tof32(g.flight.y & 0xffff)); }
float ageOf(Grain g) { return f16tof32(g.flight.y >> 16); }
uint formOf(float radius, uint kind, bool still) { return f32tof16(radius * 1000) | kind << 16 | (still ? 1u << 24 : 0); }
uint2 flightOf(float3 v, float age) { return uint2(f32tof16(v.x) | f32tof16(v.y) << 16, f32tof16(v.z) | f32tof16(age) << 16); }

float wideOf(GrainKind k, float age) { return k.touch.z + k.touch.w * sqrt(max(age, 0)); }

bool meet(inout float3 v, float3 n, float3 moves, GrainKind k, out float struck) {
    float3 rush = v - moves;
    float into = -dot(rush, n);
    struck = max(into, 0);
    if (into <= 0) return false;
    float3 slide = rush + n * into;
    float fast = length(slide);
    float held = k.touch.y * (into * (1 + k.touch.x));
    slide *= max(0, 1 - held / max(fast, 1e-4));
    v = moves + slide + n * (into * k.touch.x);
    return length(slide) < 0.12 && into * k.touch.x < 0.12 && n.y > 0.35;
}

float random(inout uint seed) {
    seed = seed * 747796405u + 2891336453u;
    uint h = ((seed >> ((seed >> 28) + 4)) ^ seed) * 277803737u;
    return float(((h >> 22) ^ h) >> 8) / 16777216.0;
}

float3 anyWay(inout uint seed) {
    float z = 2 * random(seed) - 1;
    float a = 2 * PI * random(seed);
    return float3(sqrt(1 - z * z) * float2(cos(a), sin(a)), z);
}

/// Schiller and Naumann 1933.
float dragOn(float radius, float density, float rush) {
    float across = 2 * radius;
    float reynolds = max(rush * across / 1.33e-5, 1e-3);
    float drag = reynolds < 1000 ? 24 / reynolds * (1 + 0.15 * pow(reynolds, 0.687)) : 0.44;
    return 0.75 * 1.29 / density * drag / across * max(rush, 1e-3 * 1.33e-5 / across);
}

uint sumAt(uint2 p, uint2 tiles) {
    uint2 t = p / GRAIN_TILE;
    uint2 i = p % GRAIN_TILE;
    return ((t.y * tiles.x + t.x) * GRAIN_TILE * GRAIN_TILE + i.y * GRAIN_TILE + i.x) * GRAIN_WORDS;
}

float hides(float2 p, float2 from, float2 to, float radius, out float2 q) {
    float2 way = to - from;
    float far = length(way);
    float2 along = far > 1e-3 ? way / far : float2(1, 0);
    float2 d = p - from;
    float s = dot(d, along);
    float off = dot(d, float2(-along.y, along.x));
    q = (d - along * clamp(s, 0, far)) / radius;
    float h = sqrt(max(radius * radius - off * off, 0)) + 0.25;
    float shared_way = min(s + h, far + 0.5) - max(s - h, -0.5);
    return saturate(shared_way / (far + 1)) * saturate(radius + 0.5 - abs(off));
}

float lattice(int3 c, uint seed) {
    return hash01(uint2(c.x + c.z * 57, c.y - c.z * 113), seed);
}

float4 lumps(float3 p, uint seed) {
    float3 i = floor(p);
    float3 f = p - i;
    float3 u = f * f * (3 - 2 * f);
    float3 du = 6 * f * (1 - f);
    int3 c = int3(i);
    float v[8];
    [unroll] for (uint k = 0; k < 8; k++) v[k] = lattice(c + int3(k & 1, k >> 1 & 1, k >> 2), seed);
    float4 z = lerp(float4(v[0], v[1], v[2], v[3]), float4(v[4], v[5], v[6], v[7]), u.z);
    float2 y = lerp(z.xy, z.zw, u.y);
    float2 dz0 = lerp(float2(v[4] - v[0], v[5] - v[1]), float2(v[6] - v[2], v[7] - v[3]), u.y);
    return float4(lerp(y.x, y.y, u.x), (y.y - y.x) * du.x, lerp(z.z - z.x, z.w - z.y, u.x) * du.y, lerp(dz0.x, dz0.y, u.x) * du.z);
}

float4 lumpAt(LargeGrain g, float2 q) {
    uint seed = uint(g.to_sun.w);
    float3 n;
    float there = 1;
    float hollow = 1;
    if (g.size.x < 1.8) {
        n = float3(q, sqrt(max(1 - dot(q, q), 0)));
    } else {
        float s, c;
        sincos(g.sun.w, s, c);
        float3x3 turned = float3x3(c, 0, s, 0, 1, 0, -s, 0, c);
        float3 p = float3(q, sqrt(max(1.05 - dot(q, q), 0)));
        float gap = 0;
        float4 big = 0;
        [loop] for (uint k = 0; k < 5; k++) {
            big = lumps(mul(turned, p) * 1.7 + 17, seed);
            gap = length(p) - (0.66 + 0.42 * big.x);
            p.z -= 0.85 * gap;
        }
        there = saturate(0.5 - gap * g.size.x);
        float4 fine = lumps(mul(turned, p) * 6.5 + 5, seed + 1);
        float3 slope = 0.42 * 1.7 * big.yzw + 0.05 * 6.5 * fine.yzw;
        n = normalize(normalize(p) - mul(slope, turned));
        hollow = 0.55 + 0.45 * smoothstep(0.1, 0.6, 0.6 * big.x + 0.4 * fine.x);
    }
    float sun = saturate((dot(n, g.to_sun.xyz) + 0.2) / 1.2);
    float3 light = g.sun.rgb * sun + lerp(g.below.rgb, g.above.rgb, 0.5 + 0.5 * dot(n, g.up.xyz)) * hollow;
    return float4(light * g.air.a + g.air.rgb, there);
}
