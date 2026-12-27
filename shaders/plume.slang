// A thick cloud thrown up fast, as powder snow, dust or ash (src/render/plume.zig): air in cells, and what it carries in cells
// half as wide. What its shaders share; no globals.
import shared;

static const uint PLUME_JETS = 16;
/// Square metres that a kilogram of it hides: powder snow of 0.2 mm (3 / (917 kg/m3 * 0.2 mm)).
static const float PLUME_FACE = 16;
/// Cells a side of the noise its finest shapes are cut from, and metres that tile spans.
static const uint PLUME_NOISE = 128;
static const float PLUME_TILE = 3.2;

/// Where it is thrown up this frame.
struct PlumeJet {
    float4 at; // xyz the middle, w metres round about
    float4 along; // xyz to either end, w how uneven
    float4 moved; // xyz the way it has gone since the last frame, w metres a second of its own turmoil
    float4 velocity; // xyz metres a second, w how thick it leaves, a metre
};

/// Mirrored by `Row` in src/render/plume.zig.
struct Plume {
    float4 corner; // world metres of the box's lowest, w metres of an air cell
    float4 was; // likewise the last frame's, w the ground's height
    float4 wind; // metres a second, w the share a second of its matter that thins out
    float4 colour; // rgb the share of light it sends on, w the share of the sun's it sends forwards
    uint4 size; // air cells, w jets
    uint4 turn; // where the box's lowest cell is kept among the pressures, w 1 to begin with the wind alone
    int4 shift; // cells the box has gone since the last frame
    float4 clock; // x seconds since the last frame, y metres a second that it sinks through still air, z how much finer its edges are torn, w how deep its shadow is
    float4 scene; // xy pixels of the depth, z seconds it has gone on
    float4 veil[3]; // as the shadows' (shaders/sky.slang)
    float4 glow; // likewise
    float4 sun; // its light
    PlumeJet jets[PLUME_JETS];
};

float3 plumeSide(Plume p) { return p.corner.w * float3(p.size.xyz); }
float3 plumeUv(Plume p, float3 at) { return (at - p.corner.xyz) / plumeSide(p); }

/// The share of a cell at `at` that the jet fills.
float within(PlumeJet j, float3 at) {
    float3 q = at - j.at.xyz;
    q += j.moved.xyz * saturate(-dot(q, j.moved.xyz) / max(dot(j.moved.xyz, j.moved.xyz), 1e-6));
    q -= j.along.xyz * clamp(dot(q, j.along.xyz) / max(dot(j.along.xyz, j.along.xyz), 1e-6), -1, 1);
    return 1 - smoothstep(0.55 * j.at.w, j.at.w, length(q));
}

/// Where the ray from `from` along `way` is in the box: from x to y.
float2 inBox(Plume p, float3 from, float3 way) {
    float3 by = 1 / select(abs(way) < 1e-6, 1e-6, way);
    float3 a = (p.corner.xyz - from) * by, b = (p.corner.xyz + plumeSide(p) - from) * by;
    float3 lo = min(a, b), hi = max(a, b);
    return float2(max(max(lo.x, lo.y), max(lo.z, 0)), min(hi.x, min(hi.y, hi.z)));
}

/// The share of the sun's light a steradian that its grains send on at cosine `c` from the way it went.
float plumePhase(Plume p, float c) {
    return lerp(0.08, 0.85 * hgPhase(0.72, c) + 0.15 * hgPhase(-0.2, c), p.colour.w);
}
/// How fast what they only bend is lost on its way through, against what goes every way at once.
float plumeLoses(Plume p) { return 0.8 * (1 - 0.8 * p.colour.w); }
