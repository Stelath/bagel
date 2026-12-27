// A plume's air a frame on (src/render/plume.zig): it carries itself, is driven by the jets, weighed down by what it holds, and
// stops at the ground. shaders/flowpress.slang then frees it of pressure.
import shared;
import plume;

ConstantBuffer<Plume> plume;
Texture3D<float4> air; // xyz metres a second, w how fast eddies too small for the cells turn
Texture3D<float4> matter; // x how thick, a metre; yzw metres it has been carried
Texture3D<float4> noise;
SamplerState clamped;
SamplerState tiled;
[format("rgba16f")] WTexture3D<float4> next; // w below 0 where nothing blows

/// Metres of the widest eddies the cells leave out.
static const float EDDY = 0.5;

float4 airAt(float3 p) {
    float3 uv = (p - plume.was.xyz) / plumeSide(plume);
    if (plume.turn.w != 0 || any(uv < 0) || any(uv > 1)) return float4(plume.wind.xyz, 0);
    return air.SampleLevel(clamped, uv, 0);
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    uint3 c = uint3(id.x % plume.size.x, id.x / plume.size.x % plume.size.y, id.x / (plume.size.x * plume.size.y));
    float cell = plume.corner.w, dt = plume.clock.x;
    float3 p = plume.corner.xyz + (float3(c) + 0.5) * cell;
    float4 v = airAt(p - dt * airAt(p - 0.5 * dt * airAt(p).xyz).xyz);
    v.w = max(v.w, 0);
    // Shear feeds the eddies, and they wear themselves out.
    float3 dx = airAt(p + float3(cell, 0, 0)).xyz - airAt(p - float3(cell, 0, 0)).xyz;
    float3 dy = airAt(p + float3(0, cell, 0)).xyz - airAt(p - float3(0, cell, 0)).xyz;
    float3 dz = airAt(p + float3(0, 0, cell)).xyz - airAt(p - float3(0, 0, cell)).xyz;
    float shear = length(float3(dy.z - dz.y, dz.x - dx.z, dx.y - dy.x)) / (2 * cell);
    v.w = (v.w + dt * 0.06 * EDDY * shear * shear * 0.1) / (1 + dt * v.w / (2 * EDDY));

    float3 uv = (p - plume.was.xyz) / plumeSide(plume);
    if (plume.turn.w == 0 && all(uv > 0) && all(uv < 1)) {
        float load = matter.SampleLevel(clamped, uv, 0).x / PLUME_FACE;
        v.y -= dt * 9.81 * load / (1.29 + load);
    }
    for (uint i = 0; i < plume.size.w; i++) {
        PlumeJet j = plume.jets[i];
        float w = within(j, p);
        if (w <= 0) continue;
        float3 torn = noise.SampleLevel(tiled, p / PLUME_TILE, 0).yzw, wide = noise.SampleLevel(tiled, p * (0.23 / PLUME_TILE) + 0.37, 0).yzw;
        v.xyz = lerp(v.xyz, j.velocity.xyz * max(1 + j.along.w * (0.7 * torn.x + 0.5 * wide.y), 0.1) + j.moved.w * torn, w);
        v.w = max(v.w, w * j.moved.w);
    }

    // The box is let into the wind.
    float3 rim = min(float3(c), float3(plume.size.xyz - 1 - c)) / 4;
    v = lerp(float4(plume.wind.xyz, 0), v, saturate(min(rim.x, min(rim.y, rim.z))));
    v.xyz = clamp(v.xyz, -40, 40);
    // shortcut: the ground is level, at one height; read the loose ground's tiles once a slope throws one up.
    next.Store(c, p.y < plume.was.w ? float4(0, 0, 0, -1) : v);
}
