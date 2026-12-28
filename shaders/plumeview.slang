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
import volume;

ConstantBuffer<Plume> plume;
ConstantBuffer<View> view;
Texture2D<float> depth;
Texture2D<float4> picture;
Texture3D<float4> matter;
Texture3D<float4> lit;
Texture3D<float4> many;
Texture3D<float4> noise;
SamplerState clamped;
SamplerState tiled;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

struct Cloud : IVolume {
    static float thick(float3 p, float wide) {
        float3 carried = matter.SampleLevel(clamped, plumeUv(plume, p), 0).yzw;
        float3 q = (p - carried) / PLUME_TILE;
        float4 torn = noise.SampleLevel(tiled, q, 0);
        // What the cells hold, pushed about by what they are too coarse for, and finer where a pixel can show it.
        float fine = saturate(1.5 - wide / 0.012);
        float4 finer = fine > 0 ? noise.SampleLevel(tiled, q * 4.7 + 0.31, 0) : 0;
        p += plume.clock.z * (0.16 * torn.yzw + 0.05 * fine * finer.yzw);
        float m = matter.SampleLevel(clamped, plumeUv(plume, p), 0).x;
        float puffed = lerp(torn.x, 0.55 * torn.x + 0.45 * saturate(1.15 - finer.x), fine);
        if (m < 0.01) return 0;
        // Close by, the clumps of a centimetre or four that thrown snow is made of: some dense, with clear air between.
        float finest = saturate(1.5 - wide / 0.005);
        if (finest > 0) m *= lerp(1, lerp(0.15, 2.3, smoothstep(0.25, 0.7, noise.SampleLevel(tiled, q * 13.3 + 0.62, 0).x)), plume.clock.z * finest);
        return plumeWorn(plume, m, puffed);
    }
    static float coarse(float3 p) {
        float4 m = matter.SampleLevel(clamped, plumeUv(plume, p), 0);
        return plumeWorn(plume, m.x, noise.SampleLevel(tiled, (p - m.yzw) / PLUME_TILE, 0).x);
    }
    static float3 place(float3 p) { return plumeUv(plume, p); }
};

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
    float2 lobes = volumeLobes(dot(dir, sun));
    float3 light = 0;
    float through = 1, wide = 1 / view.proj_px;
    float t = span.x, by = 0;
    t += max(0.015, 0.0015 * t) * gradientNoise(position.xy);
    [loop] for (uint k = 0; k < 1500 && t < span.y && through > 0.004; k++) {
        by = max(0.015, 0.0015 * t);
        float3 p = eye + dir * t;
        float3 l = lit.SampleLevel(clamped, plumeUv(plume, p), 0).xyz;
        if (l.z < 0.002) {
            // Nothing about.
            t += max(0.25, 0.02 * t);
            continue;
        }
        float thick = Cloud::thick(p, t * wide);
        if (thick > 0.003) {
            float pass = exp(-VOLUME_THROWN * thick * by);
            float deep = volumeNear<Cloud>(p, sun, t * wide, float3(0.03, 0.09, 0.2), l.x);
            light += through * (1 - pass) * plume.colour.rgb * (l.y * volumeDirect(lobes, deep) * sky.sun_illuminance.rgb + exp(-VOLUME_EVEN * (deep - l.x)) * volumeMany<Cloud>(many, clamped, p, dir, 2 * plume.corner.w));
            if (through >= 0.5 && through * pass < 0.5) o.depth = length(way) * view.near / t;
            through *= pass;
        }
        t += by;
    }
    o.colour = float4(c.rgb * through + light, through - 2);
    return o;
}
