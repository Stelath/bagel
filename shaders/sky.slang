// The seam for the sky and haze. Shading reaches the sky only through skyRadiance, skyIrradiance and
// applyHaze, so the atmosphere replaces their bodies and the data below without touching the shading code.
// For now they are constants the renderer derives from the environment (`skyUniform` in
// src/render/renderer.zig): a flat sky, light from it weighted by how far a surface faces up, no haze.
//
// This file is the only one with global parameters among those the shading shaders import, and Slang lays
// out imported globals after the importing file's own, so its bindings come last in every pipeline that
// imports it (`sky_bindings` in src/render/renderer.zig).
import shared;

/// Mirrored by `shared.Sky` in src/render/shared.zig. Illuminance in `light_unit`s (src/render/renderer.zig) of
/// lux, radiance in the same per steradian.
struct Sky {
    float4 sun_direction; // xyz: unit vector from the ground towards the sun
    float4 sun_illuminance; // rgb: on a surface facing the sun, at the ground
    float4 sky_irradiance; // rgb: the whole sky's on a surface facing straight up
    float4 ground_irradiance; // rgb: the lit ground's on a surface facing straight down
};

ConstantBuffer<Sky> sky;

/// Radiance arriving at the camera from the sky along `direction` (unit, world space).
float3 skyRadiance(float3 direction) {
    return sky.sky_irradiance.rgb / PI;
}

/// Irradiance from the sky and the ground, not the sun, on a surface facing `normal` (unit, world space).
float3 skyIrradiance(float3 normal) {
    return lerp(sky.ground_irradiance.rgb, sky.sky_irradiance.rgb, normal.y * 0.5 + 0.5);
}

/// `colour`, the radiance leaving `world_position` towards the camera, as the camera sees it through the air.
float3 applyHaze(float3 colour, float3 world_position) {
    return colour;
}
