// What the air about the eye adds to and takes from the view, up to each of a stack of slices (src/render/flow.zig): the
// near part of puffs, which the eye may be inside, and all that hangs.
import shared;
import sky;
import shadow;
import lighting;
import shading;
import drops;
import flow;

ConstantBuffer<Flow> flow;
ConstantBuffer<View> view;
Texture3D<float4> thick;
Texture3D<float4> lit;
SamplerState air_sampler;
[format("rgba16f")] WTexture3D<float4> frost; // rgb the light before a slice, w what comes through

/// Metres to read the air aside by, so that its edges billow finer than its cells are; it goes with the wind.
float3 billows(float3 p) {
    float3 q = p - flow.carried.xyz + 500;
    float a = valueNoise(q.xz * 2.1 + q.y * float2(1.7, -1.2), 4096, 121);
    float b = valueNoise(q.xy * 2.3 + q.z * float2(-1.5, 1.9), 4096, 122);
    float c = valueNoise(q.zy * 7.1 + q.x * float2(4.3, -5.1), 4096, 123);
    float d = valueNoise(q.xy * 6.3 + q.z * float2(-4.9, 3.7), 4096, 124);
    return 0.7 * (float3(a, b, 1 - a) - 0.5) + 0.22 * (float3(c, d, 1 - c) - 0.5);
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    uint2 c = uint2(id.x % FROST_SIZE.x, id.x / FROST_SIZE.x);
    if (c.y >= FROST_SIZE.y) return;
    float2 uv = (float2(c) + 0.5) / float2(FROST_SIZE.xy);
    float2 ndc = float2(uv.x * 2 - 1, 1 - uv.y * 2);
    float3 ray = view.ray_z.xyz + ndc.x * view.ray_x.xyz + ndc.y * view.ray_y.xyz;
    float3 dir = normalize(ray);
    float d = dot(dir, sky.sun_direction.xyz);
    float phase = lerp(0.08, 0.85 * hgPhase(0.72, d) + 0.15 * hgPhase(-0.2, d), flow.colour.w);
    // From all over the picture: each place has it from what is seen behind, the ground or the sky, whose edge would show.
    float3 around = 0;
    float weight = 0;
    [unroll] for (uint j = 0; j < 12; j++) {
        float2 o = (float2(j % 4, j / 4) + 0.5) / float2(2, 1.5) - 1;
        float w = exp(-3 * dot(o - ndc, o - ndc));
        around += w * giAt(view.eye.xyz + 4 * normalize(view.ray_z.xyz + o.x * view.ray_x.xyz - o.y * view.ray_y.xyz));
        weight += w;
    }
    around /= PI * weight;
    float3 light = 0;
    float through = 1;
    float last = 0;
    [loop] for (uint k = 0; k < FROST_SIZE.z; k++) {
        float s = (float(k) + 1) / float(FROST_SIZE.z);
        float ahead = FROST_REACH * s * s;
        float mid = 0.5 * (last + ahead);
        float3 at = flowUv(flow, view.eye.xyz + ray * mid);
        if (inFlow(at)) {
            float2 t = thick.SampleLevel(air_sampler, at, 0).xy;
            if (t.y > 1e-3) t.y = thick.SampleLevel(air_sampler, flowUv(flow, view.eye.xyz + ray * mid + billows(view.eye.xyz + ray * mid)), 0).y;
            float dense = t.x * asAir(mid) * 0.65 + t.y;
            if (dense > 1e-4) {
                Lit l = litOf(lit.SampleLevel(air_sampler, at, 0));
                float pass = exp(-dense * (ahead - last) * length(ray));
                float3 sent = flow.colour.rgb * (sky.sun_illuminance.rgb * scattered(l, phase) + around * lerp(1, l.open, 0.8));
                light += through * (1 - pass) * sent;
                through *= pass;
            }
        }
        last = ahead;
        frost.Store(uint3(c, k), float4(light, through));
    }
}
