// What a plume does to the light about it, into the sky's texture, which every surface reads anyhow. How much of the sun it lets
// through, seen from the sun (`throughVeil` in shaders/shadow.slang): x the depth of what lies along the light, y that times
// where its middle lies, z that times how far it is spread. And the light it sends down on the ground (`fromVeil`), which beside
// a wall of it is most of what lights its shade; w the share of the sky it hides.
import shared;
import air;
import flow;
import plume;
import volume;

ConstantBuffer<Plume> plume;
Texture3D<float4> matter;
Texture3D<float4> lit; // the last frame's
Texture3D<float4> many; // likewise
SamplerState clamped;

static const uint STEPS = 96;

struct Cloud : IVolume {
    static float thick(float3 p, float wide) { return coarse(p); }
    static float coarse(float3 p) { return matter.SampleLevel(clamped, plumeUv(plume, p), 0).x; }
    static float3 place(float3 p) { return (p - plume.was.xyz) / plumeSide(plume); }
};

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    static const float2 corners[6] = { float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 0), float2(1, 1), float2(0, 1) };
    float2 at = vid < 6 ? float2(0, VEIL_ROW) + corners[vid] * float2(VEIL_MAP) : float2(0, GLOW_ROW) + corners[vid - 6] * float2(GLOW_MAP);
    at /= float2(SKY_SIZE);
    return float4(2 * at.x - 1, 1 - 2 * at.y, 0, 1);
}

float4 letsThrough(float2 uv) {
    float3 at = float3(uv, 0), p = 0;
    [unroll] for (uint i = 0; i < 3; i++) p += plume.veil[i].xyz * ((at[i] - plume.veil[i].w) / dot(plume.veil[i].xyz, plume.veil[i].xyz));
    float whole = 1 / length(plume.veil[2].xyz);
    float3 sun = plume.veil[2].xyz * whole;
    float2 span = inBox(plume, p, sun);
    if (span.y <= span.x) return 0;
    float by = (span.y - span.x) / float(STEPS);
    float sum = 0, first = 0, second = 0;
    [loop] for (uint k = 0; k < STEPS; k++) {
        float t = span.x + (float(k) + 0.5) * by;
        float m = Cloud::coarse(p + sun * t);
        t /= whole;
        sum += m;
        first += m * t;
        second += m * t * t;
    }
    if (sum <= 0) return 0;
    float middle = first / sum;
    return float4(1, middle, sqrt(max(second / sum - middle * middle, 0)), 0) * (min(sum * by, 200) * VOLUME_THROWN);
}

float4 sendsDown(float2 uv) {
    float3 p = float3(plume.glow.x + uv.x / plume.glow.z, plume.was.w + 0.05, plume.glow.y + uv.y / plume.glow.w);
    float3 sun = normalize(plume.veil[2].xyz);
    float3 light = 0;
    float hidden = 0;
    if (plume.turn.w != 0) return 0;
    // Forty ways, each as much of what level ground gathers as the next.
    [loop] for (uint k = 0; k < 40; k++) {
        float rise = sqrt((float(k / 8) + 0.5) / 5), s, c;
        sincos((float(k % 8) + 0.5 * float(k / 8 & 1)) * (PI / 4), s, c);
        float flat = sqrt(1 - rise * rise);
        float3 way = float3(c * flat, rise, s * flat);
        float2 span = inBox(plume, p, way);
        if (span.y <= span.x) continue;
        float2 lobes = volumeLobes(dot(way, sun));
        float t = span.x, by = 0.12, through = 1;
        [loop] for (uint i = 0; i < 14 && t < span.y; i++) {
            float3 q = p + way * (t + 0.5 * by);
            float pass = exp(-VOLUME_THROWN * Cloud::coarse(q) * by);
            float2 l = lit.SampleLevel(clamped, Cloud::place(q), 0).xy;
            light += through * (1 - pass) * (l.y * volumeDirect(lobes, l.x) * plume.sun.rgb + volumeMany<Cloud>(many, clamped, q, way, 2 * plume.corner.w));
            through *= pass;
            t += by;
            by *= 1.3;
        }
        hidden += 1 - through;
    }
    return float4(light * plume.colour.rgb * (PI / 40), hidden / 40);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    return position.y < float(GLOW_ROW) ? letsThrough((position.xy - float2(0, VEIL_ROW)) / float2(VEIL_MAP)) : sendsDown((position.xy - float2(0, GLOW_ROW)) / float2(GLOW_MAP));
}
