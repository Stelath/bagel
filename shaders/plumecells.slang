// What each cell of a plume's light begins with (src/render/volume.zig), a cell two of its air's wide: what of the sun's light it
// throws, and where there is none of the cloud, what falls on it from there, the sky's or the ground's.
import shared;
import sky;
import flow;
import plume;
import volume;

ConstantBuffer<Plume> plume;
Texture3D<float4> matter;
Texture3D<float4> lit;
Texture3D<float4> many; // the last frame's
SamplerState clamped;
[format("rgba16f")] WTexture3D<float4> cells;

float thickAt(float3 p) { return matter.SampleLevel(clamped, plumeUv(plume, p), 0).x; }

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    uint3 size = plume.size.xyz / 2;
    uint3 c = uint3(id.x % size.x, id.x / size.x % size.y, id.x / (size.x * size.y));
    if (c.z >= size.z) return;
    float h = 2 * plume.corner.w, ground = plume.was.w;
    float3 p = plume.corner.xyz + (float3(c) + 0.5) * h;
    float m = 0;
    float3 out_of = 0; // the way out of the cloud
    [unroll] for (uint i = 0; i < 8; i++) {
        float3 by = float3(i & 1, i >> 1 & 1, i >> 2) * 2 - 1;
        m += 0.125 * thickAt(p + 0.25 * h * by);
        out_of -= by * thickAt(p + h * by);
    }
    float takes = VOLUME_EVEN * m;
    float3 sun = sky.sun_illuminance.rgb;
    if (p.y > ground && takes * h > 0.01) {
        float4 l = lit.SampleLevel(clamped, plumeUv(plume, p), 0);
        cells.Store(c, float4(takes * l.y * exp(-VOLUME_EVEN * l.x) * plume.colour.rgb * sun, takes));
        return;
    }
    // What the ground there throws back of the sun's and of what comes down on it.
    float3 foot = float3(p.x, ground + plume.corner.w, p.z);
    float4 l = lit.SampleLevel(clamped, plumeUv(plume, foot), 0);
    float3 up = sky.ground_albedo.rgb * (l.y * exp(-VOLUME_EVEN * l.x) * sky.sun_direction.y * sun + (plume.turn.w != 0 ? skyIrradiance(float3(0, 1, 0)) : 0.25 * many.SampleLevel(clamped, plumeUv(plume, foot + float3(0, 0.5 * h, 0) + plume.corner.w * float3(plume.shift.xyz)), 0).rgb));
    float3 falls = p.y <= ground ? up : lerp(up, skyIrradiance(float3(0, 1, 0)), 0.5 + 0.5 * out_of.y / (length(out_of) + 1e-3));
    cells.Store(c, float4(4 * falls, 0));
}
