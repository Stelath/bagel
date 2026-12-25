// The self-test's probe of the sky: pixel x of a one-row target answers probe x, through the seam's own functions
// and the transmittance table, so the checks see what shading sees.
import shared;
import air;
import sky;

/// Mirrored by `shared.Probe` in src/render/shared.zig.
struct Probe {
    // kind 0: transmittance at radius x km and cosine y, with the ground and the top at radii z and w km;
    // 1: skyRadiance along xyz; 2: skyIrradiance facing xyz; 3: applyHaze of `colour` at xyz;
    // 4: the sky's light that indirect light is made of, along xyz; 5: the sun's.
    float4 at;
    float4 colour;
    uint kind;
    uint _pad0, _pad1, _pad2;
};

StructuredBuffer<Probe> probes;
Texture2D<float4> transmittance;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    Probe p = probes[uint(position.x)];
    switch (p.kind) {
    case 0:
        return float4(transmittanceToSun(transmittance, sky_sampler, p.at.z, p.at.w, p.at.x, p.at.y), 1);
    case 1:
        return float4(skyRadiance(p.at.xyz), 1);
    case 2:
        return float4(skyIrradiance(p.at.xyz), 1);
    case 4:
        return float4(skyDiffuse(p.at.xyz) * skyBoost(p.at.xyz), 1);
    case 5:
        return float4(sky.sun_illuminance.rgb * sky.cloud.w, 1);
    default:
        return float4(applyHaze(p.colour.rgb, p.at.xyz), 1);
    }
}
