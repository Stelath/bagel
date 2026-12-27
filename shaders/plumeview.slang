// A plume before what the scene shows (src/render/plume.zig): the way to each pixel gone along through it, step by step, its
// edges torn finer than its cells.
import shared;
import fromdepth;
import sky;
import shadow;
import lighting;
import shading;
import drops;
import flow;
import plume;

ConstantBuffer<Plume> plume;
ConstantBuffer<View> view;
Texture2D<float> depth;
Texture2D<float4> picture;
Texture3D<float4> matter;
Texture3D<float4> lit;
Texture3D<float4> noise;
SamplerState clamped;
SamplerState tiled;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

/// How thick it is at `p`, a metre, where a pixel is `pixel` metres wide; and in y from 0 in a crease to 1 on a bulge.
float2 thickAt(float3 p, float pixel) {
    float3 carried = matter.SampleLevel(clamped, plumeUv(plume, p), 0).yzw;
    float3 q = (p - carried) / PLUME_TILE;
    float4 torn = noise.SampleLevel(tiled, q, 0);
    // What the cells hold, pushed about by what they are too coarse for, and finer where a pixel can show it.
    float fine = saturate(1.5 - pixel / 0.012);
    float4 finer = fine > 0 ? noise.SampleLevel(tiled, q * 4.7 + 0.31, 0) : 0;
    p += plume.clock.z * (0.07 * torn.yzw + 0.02 * fine * finer.yzw);
    float m = matter.SampleLevel(clamped, plumeUv(plume, p), 0).x;
    float puffed = lerp(torn.x, 0.6 * torn.x + 0.4 * finer.x, fine);
    if (m < 0.01) return float2(0, puffed);
    // Bulges and wisps are worn out of it where it is thin, but never all of it: a cloud ends in a long tail that one sees through,
    // where to take the noise away from it would leave a row of knobs. A thick core stays whole and has its bulges within.
    float whole = 1 - exp(-m / 4), least = 1 - whole;
    float kept = lerp(1, saturate((puffed - 0.6 * least) / max(1 - 0.6 * least, 1e-3) * 1.6), plume.clock.z * lerp(0.75, 1, whole));
    return float2(m * kept * lerp(0.35, 2, smoothstep(0.3, 0.6, puffed)), puffed);
}

struct Seen {
    float4 colour : SV_Target; // a: 2 less than the share of the scene that shows through, so under 0 where shaders/grainlay.slang must know of it
    float depth : SV_Depth; // the scene's, or where half of what is behind is hidden
};

[shader("fragment")]
Seen fs_main(float4 position : SV_Position) {
    float4 c = picture.Load(int3(int2(position.xy), 0));
    View seen = view; // over the depth's pixels
    seen.size = plume.scene.xy;
    int2 q = int2(position.xy * seen.size / view.size);
    float d = depth.Load(int3(q, 0));
    float3 way = viewWay(view, position.xy / view.size * float2(2, -2) + float2(-1, 1));
    float3 dir = normalize(way);
    float3 eye = view.eye.xyz;
    float3 sun = sky.sun_direction.xyz;
    float reach = d > 0 ? length(way) * view.near / d : 1e6;

    float2 span = inBox(plume, eye, dir);
    span.y = min(span.y, reach);
    Seen o;
    o.colour = c;
    o.depth = d;
    if (span.y <= span.x) return o;
    float phase = plumePhase(plume, dot(dir, sun));
    float3 up = skyIrradiance(float3(0, 1, 0)), down = max(giAt(eye + dir * min(reach, 4) ), 0) * 0.8;
    float3 light = 0;
    float through = 1, wide = 1 / view.proj_px;
    float t = span.x, by = 0;
    t += max(0.015, 0.0015 * t) * gradientNoise(position.xy);
    [loop] for (uint k = 0; k < 1500 && t < span.y && through > 0.004; k++) {
        by = max(0.015, 0.0015 * t);
        float3 p = eye + dir * t;
        Lit l = litOf(lit.SampleLevel(clamped, plumeUv(plume, p), 0));
        if (l.among < 0.002) {
            // Nothing about.
            t += max(0.25, 0.02 * t);
            continue;
        }
        float2 here = thickAt(p, t * wide);
        float thick = here.x;
        if (thick > 0.003) {
            // The bulges' own shade, which the light's cells are too coarse for, in place of as much of theirs.
            float own = 0, coarse = 0;
            static const float3 STEPS = float3(0.03, 0.09, 0.2);
            [unroll] for (uint j = 0; j < 3; j++) {
                float3 there = p + sun * STEPS[j];
                own += thickAt(there, t * wide).x * (j == 0 ? 0.05 : (j == 1 ? 0.08 : 0.14));
                coarse += matter.SampleLevel(clamped, plumeUv(plume, there), 0).x * (j == 0 ? 0.05 : (j == 1 ? 0.08 : 0.14));
            }
            l.deep = max(l.deep + 3 * (own - coarse), own);
            float pass = exp(-thick * by);
            float3 around = lerp(down, up, 0.5) / PI * lerp(0.5, 1, l.open);
            // Less gets to the bottom of a crease from all about, which no cell of the light is fine enough to know.
            float crease = lerp(1 - 0.95 * plume.clock.z, 1.15, smoothstep(0.2, 0.7, here.y));
            light += through * (1 - pass) * plume.colour.rgb * (crease * sky.sun_illuminance.rgb * scattered(l, phase, plumeLoses(plume)) + sqrt(crease) * around);
            if (through >= 0.5 && through * pass < 0.5) o.depth = length(way) * view.near / t;
            through *= pass;
        }
        t += by;
    }
    o.colour = float4(c.rgb * through + light, through - 2);
    return o;
}
