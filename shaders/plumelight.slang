// How the sun and the light from all about reach each cell of a plume's air through what it carries (src/render/plume.zig), as
// shaders/flowlight.slang has it for the air about the eye.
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
SamplerState clamped;
[format("rgba16f")] WTexture3D<float4> lit; // `Lit`

/// What lies along unit `way` from `p`, in optical depths, over `steps` steps that grow from `step` metres.
float along(float3 p, float3 way, uint steps, float step, float more) {
    float sum = 0, t = 0;
    [loop] for (uint i = 0; i < steps; i++) {
        float3 uv = plumeUv(plume, p + way * (t + 0.5 * step));
        if (any(uv < 0) || any(uv > 1)) break;
        sum += matter.SampleLevel(clamped, uv, 0).x * step;
        t += step;
        step *= more;
    }
    return sum;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    uint3 c = uint3(id.x % plume.size.x, id.x / plume.size.x % plume.size.y, id.x / (plume.size.x * plume.size.y));
    float cell = plume.corner.w;
    veils = false;
    float3 p = plume.corner.xyz + (float3(c) + 0.5) * cell;
    float3 sun = sky.sun_direction.xyz;
    float deep = along(p, sun, 28, 0.7 * cell, 1.09);
    float behind = along(p, -sun, 8, cell, 1.3);
    float above = along(p, float3(0, 1, 0), 8, cell, 1.3);
    float sides = 0, open = exp(-0.35 * above) * 0.4;
    [unroll] for (uint k = 0; k < 4; k++) {
        float3 way = k < 2 ? float3(k == 0 ? 0.94 : -0.94, 0.34, 0) : float3(0, 0.34, k == 2 ? 0.94 : -0.94);
        float t = along(p, way, 6, cell, 1.4);
        sides += t / 4;
        open += 0.15 * exp(-0.35 * t);
    }
    lit.Store(c, float4(deep, sunAt(sky.eye.xyz, p), open, 0.25 * (deep + behind + above + sides)));
}
