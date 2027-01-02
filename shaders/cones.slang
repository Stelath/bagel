import shared;
import sky;

interface IGrid {
    float4 cell(uint index);
}

static const int3 PROBE_DIM = GI_DIM / 2;

int probeIndex(int3 at) {
    at &= PROBE_DIM - 1;
    return 6 * ((at.z * PROBE_DIM.y + at.y) * PROBE_DIM.x + at.x);
}

struct Cone {
    float3 light;
    float kept;
};

static const uint GI_ACCUM = 8;
static const float GI_FIXED = 65536;

static const float CONE_END = 0.03;
static const uint CONE_STEPS = 20;

static const float INV_CELL_SIDE[GI_LEVELS] = { 1.0, 0.5, 0.25, 0.125, 0.0625, 0.03125 };

float cellSide(Gi g, uint level) {
    return g.cell.x * float(1u << level);
}

int cellIndex(Gi g, uint level, float3 q) {
    int4 o = g.origin[level];
    if (o.w == 0) return -1;
    int3 c = int3(floor(q * (g.cell.y * INV_CELL_SIDE[level])));
    if (any(c < o.xyz) || any(c >= o.xyz + GI_DIM)) return -1;
    int3 s = c & (GI_DIM - 1);
    return int(level * GI_CELLS) + (s.z * GI_DIM.y + s.y) * GI_DIM.x + s.x;
}

float finestSide(Gi g, float3 p) {
    for (uint level = 0; level < GI_LEVELS - 1; level++) if (cellIndex(g, level, p) >= 0) return cellSide(g, level);
    return cellSide(g, GI_LEVELS - 1);
}

Cone march<G : IGrid>(G grid, Gi g, float3 p, float3 dir, float tangent, float t0, uint first) {
    Cone c = { float3(0), 1 };
    float t = t0;
    for (uint step = 0; step < CONE_STEPS && c.kept > CONE_END; step++) {
        float3 q = p + dir * t;
        uint level = uint(clamp(ceil(log2(max(t * tangent * g.cell.y, 0.5))), 0.0, float(GI_LEVELS - 1)));
        level = max(level, first);
        int index = -1;
        for (; level < GI_LEVELS; level++) {
            index = cellIndex(g, level, q);
            if (index >= 0) break;
        }
        if (index < 0) break;
        float4 v = grid.cell(uint(index));
        float side = cellSide(g, level);
        if (v.a > 0) {
            float a = 1 - exp(-v.a * side);
            c.light += c.kept * a * v.rgb;
            c.kept *= 1 - a;
        }
        t += side;
    }
    return c;
}

bool isNew(Gi g, int3 c) {
    int4 old = g.old_origin;
    return old.w == 0 || any(c < old.xyz) || any(c >= old.xyz + GI_DIM);
}

int3 cellAt(Gi g, uint i) {
    int3 s = int3(i % GI_DIM.x, (i / GI_DIM.x) % GI_DIM.y, i / (GI_DIM.x * GI_DIM.y));
    int3 o = g.origin[g.level].xyz;
    return o + ((s - o) & (GI_DIM - 1));
}

float3 openIrradiance(Gi g, float3 n) {
    return g.furnace.a != 0 ? PI * g.furnace.rgb : skyIrradiance(n);
}

float3 openRadiance(Gi g, float3 d) {
    return g.furnace.a != 0 ? g.furnace.rgb : skyDiffuse(d) * skyBoost(d);
}

float3 sunLight(Gi g) {
#ifdef MEAN_CLOUDS
    return g.furnace.a != 0 ? float3(0) : sky.sun_illuminance.rgb * sky.cloud.w;
#else
    return g.furnace.a != 0 ? float3(0) : sky.sun_illuminance.rgb;
#endif
}

static const float GATHER_TANGENT = 0.6;

float hash(uint2 p, uint salt) {
    uint h = p.x * 0x8da6b343u ^ p.y * 0xd8163841u ^ salt * 0xcb1ab31fu;
    h ^= h >> 16;
    h *= 0x7feb352du;
    h ^= h >> 15;
    h *= 0x846ca68bu;
    h ^= h >> 16;
    return float(h >> 8) / 16777216.0;
}

float3 gather<G : IGrid>(G grid, Gi g, uint cones, float3 p, float3 n, uint2 seed, uint salt) {
    float3 t, b;
    basis(n, t, b);
    float2 r = frac(float2(hash(seed, salt), hash(seed, salt + 1)) + float(g.frame) * float2(0.7548777, 0.5698403));
    float3 light = 0;
    float kept = 0;
    float sky_total = 0;
    float side = finestSide(g, p);
    for (uint k = 0; k < cones; k++) {
        float u = (k + r.x) / cones;
        float phi = 2 * PI * frac(k * 0.618034 + r.y);
        float s_phi, c_phi;
        sincos(phi, s_phi, c_phi);
        float3 d = (t * c_phi + b * s_phi) * sqrt(u) + n * sqrt(max(1 - u, 0));
        Cone c = march(grid, g, p + n * (0.5 * side), d, GATHER_TANGENT, side, 0);
        float l = luminance(openRadiance(g, d));
        light += c.light;
        kept += c.kept * l;
        sky_total += l;
    }
    return PI * light / cones + openIrradiance(g, n) * kept / max(sky_total, 1e-6);
}
