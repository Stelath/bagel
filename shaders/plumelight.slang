// How much of a plume lies between each cell of its air and the sun (src/render/plume.zig).
import shared;
import sky;
import shadow;
import lighting;
import shading;
import drops;
import flow;
import plume;

ConstantBuffer<Plume> plume;
Texture3D<float4> matter;
Texture3D<float4> noise;
SamplerState clamped;
SamplerState tiled;
[format("rgba16f")] WTexture3D<float4> lit; // x how much, in optical depths, y the share of the sun that other things leave it, z how thick it is about there

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    uint3 c = uint3(id.x % plume.size.x, id.x / plume.size.x % plume.size.y, id.x / (plume.size.x * plume.size.y));
    float cell = plume.corner.w;
    veils = false;
    float3 p = plume.corner.xyz + (float3(c) + 0.5) * cell;
    float3 sun = sky.sun_direction.xyz;
    float deep = 0, t = 0, step = 0.7 * cell;
    [loop] for (uint i = 0; i < 28; i++) {
        float3 there = p + sun * (t + 0.5 * step), uv = plumeUv(plume, there);
        if (any(uv < 0) || any(uv > 1)) break;
        float4 m = matter.SampleLevel(clamped, uv, 0);
        if (m.x > 0.01) deep += plumeWorn(plume, m.x, noise.SampleLevel(tiled, (there - m.yzw) / PLUME_TILE, 0).x) * step;
        t += step;
        step *= 1.09;
    }
    float about = 0;
    [unroll] for (uint k = 0; k < 8; k++) about += 0.125 * matter.SampleLevel(clamped, plumeUv(plume, p + cell * (float3(k & 1, k >> 1 & 1, k >> 2) * 2 - 1)), 0).x;
    lit.Store(c, float4(deep, sunAt(sky.eye.xyz, p), about, 0));
}
