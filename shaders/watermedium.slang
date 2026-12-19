// The stream's water as a medium, shared by its shader (shaders/water.slang) and the self-test's probe
// (shaders/waterprobe.slang), so the probe evaluates what the water draws with. No globals.

/// Mirrored by `water.Uniform` in src/render/water.zig.
struct Water {
    float4 absorption; // rgb, per metre
    float4 scattering; // rgb, per metre
    float time; // seconds on the water's clock
    float ripples; // 1, or 0 for flat water
    float responsive; // the alpha over 1 the water writes: the anti-aliasing takes at least that much of the frame
    uint _pad0;
};

/// The share of light that crosses `path` metres of the water: Beer and Lambert, by absorption and scattering out.
float3 transmittance(Water w, float path) {
    return exp(-(w.absorption.rgb + w.scattering.rgb) * path);
}

/// Radiance the water scatters towards the eye along `path` metres lit by `illuminance` (the sun's and the sky's),
/// once, with an isotropic phase function: what is scattered out of the light lost on the way, (1 - T) sigma_s /
/// sigma_t, spread evenly over the sphere.
float3 inScattered(Water w, float path, float3 illuminance) {
    float3 sigma_t = max(w.absorption.rgb + w.scattering.rgb, 1e-6);
    return w.scattering.rgb / sigma_t * (1 - transmittance(w, path)) * illuminance / (4 * 3.14159265358979);
}
