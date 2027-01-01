import shared;

static const uint PLUME_JETS = 16;
static const float PLUME_FACE = 16;
static const uint PLUME_NOISE = 128;
static const float PLUME_TILE = 3.2;

struct PlumeJet {
    float4 at;
    float4 along;
    float4 moved;
    float4 velocity;
};

struct Plume {
    float4 corner;
    float4 was;
    float4 wind;
    float4 colour;
    uint4 size;
    uint4 turn;
    int4 shift;
    float4 clock;
    float4 scene;
    float4 veil[3];
    float4 glow;
    float4 sun;
    PlumeJet jets[PLUME_JETS];
};

float3 plumeSide(Plume p) { return p.corner.w * float3(p.size.xyz); }
float3 plumeUv(Plume p, float3 at) { return (at - p.corner.xyz) / plumeSide(p); }

float within(PlumeJet j, float3 at) {
    float3 q = at - j.at.xyz;
    q += j.moved.xyz * saturate(-dot(q, j.moved.xyz) / max(dot(j.moved.xyz, j.moved.xyz), 1e-6));
    q -= j.along.xyz * clamp(dot(q, j.along.xyz) / max(dot(j.along.xyz, j.along.xyz), 1e-6), -1, 1);
    return 1 - smoothstep(0.55 * j.at.w, j.at.w, length(q));
}

float2 inBox(Plume p, float3 from, float3 way) {
    float3 by = 1 / select(abs(way) < 1e-6, 1e-6, way);
    float3 a = (p.corner.xyz - from) * by, b = (p.corner.xyz + plumeSide(p) - from) * by;
    float3 lo = min(a, b), hi = max(a, b);
    return float2(max(max(lo.x, lo.y), max(lo.z, 0)), min(hi.x, min(hi.y, hi.z)));
}

float plumeWorn(Plume p, float thick, float puffed) {
    float whole = 1 - exp(-thick / 8), least = 1 - whole;
    float kept = lerp(1, saturate((puffed - 0.6 * least) / max(1 - 0.6 * least, 1e-3) * 1.6), p.clock.z * lerp(0.75, 1, whole));
    return thick * kept * lerp(0.35, 2, smoothstep(0.3, 0.6, puffed));
}
