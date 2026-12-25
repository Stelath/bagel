// How the sun and the light from all about reach each cell of the air through what flies and hangs in it (src/render/flow.zig).
import shared;
import sky;
import shadow;
import lighting;
import shading;
import drops;
import flow;

ConstantBuffer<Flow> flow;
Texture3D<float4> thick;
SamplerState air_sampler;
[format("rgba16f")] WTexture3D<float4> lit; // `Lit`

/// What lies along unit `way` from `uv`, in optical depths, over `steps` steps that grow.
float along(float3 uv, float3 way, uint steps, float first) {
    float3 by = way * FLOW_CELL / (FLOW_CELL * float3(FLOW_SIZE));
    float sum = 0;
    float t = 0;
    float step = first;
    [loop] for (uint i = 0; i < steps; i++) {
        float3 q = uv + by * (t + 0.5 * step);
        if (any(q < 0) || any(q > 1)) break;
        sum += dot(thick.SampleLevel(air_sampler, q, 0).xy, 1) * step;
        t += step;
        step *= 1.18;
    }
    return sum * FLOW_CELL;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    uint3 c = flowCell(id.x);
    float3 uv = (float3(c) + 0.5) / float3(FLOW_SIZE);
    float3 p = flow.corner.xyz + uv * FLOW_CELL * float3(FLOW_SIZE);
    float3 sun = sky.sun_direction.xyz;
    float deep = along(uv, sun, 14, 1);
    float behind = along(uv, -sun, 5, 1.5);
    float above = along(uv, float3(0, 1, 0), 6, 1.5);
    float sides = 0;
    float open = exp(-0.7 * above) * 0.4;
    [unroll] for (uint k = 0; k < 4; k++) {
        float3 way = k < 2 ? float3(k == 0 ? 0.94 : -0.94, 0.34, 0) : float3(0, 0.34, k == 2 ? 0.94 : -0.94);
        float t = along(uv, way, 4, 1.8);
        sides += t / 4;
        open += 0.15 * exp(-0.7 * t);
    }
    lit.Store(c, float4(deep, sunAt(sky.eye.xyz, p), open, 0.25 * (deep + behind + above + sides)));
}
