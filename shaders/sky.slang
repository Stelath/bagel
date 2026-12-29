// The seam for the sky and haze. Shading reaches the sky only through skyRadiance, skyIrradiance and applyHaze,
// which read the tables of Hillaire 2020 (air.slang) that src/render/sky.zig builds from the environment.
//
// This file is the only one with global parameters among those the shading shaders import, and Slang lays
// out imported globals after the importing file's own, so its bindings come last in every pipeline that
// imports it (`sky.bindings` in src/render/sky.zig). skyIrradiance and applyHaze between them use the sky's four,
// shadow.slang's sunVisibility the sun shadows' three after them, and lighting.slang's `shade` calls all three,
// so every pipeline that shades uses every binding, as WebGPU's automatic layouts need.
import shared;
import air;

/// Mirrored by `shared.Sky` in src/render/shared.zig. Illuminance in `light_unit`s (src/render/renderer.zig) of
/// lux, radiance in the same per steradian.
struct Sky {
    float4x4 view_proj; // the frame's, which the haze volume follows
    float4 eye; // xyz, world space
    float4 sun_direction; // xyz: unit vector from the ground towards the sun
    float4 sun_illuminance; // rgb: on a surface facing the sun, at the camera
    float4 ground_albedo; // rgb
    float top_illuminance; // the sun's outside the atmosphere, which the tables are per unit of
    float ground_radius; // km
    float camera_radius; // km, as the sky-view table was built for
    uint _pad0;
};

ConstantBuffer<Sky> sky;
Texture2D<float4> sky_tables; // air.slang's SKY_SIZE: the sky-view table, then the irradiance table
Texture2D<float4> haze; // air.slang's HAZE_ATLAS: HAZE_LAYERS layers of rgb in-scattered light, a mean transmittance
SamplerState sky_sampler; // linear, clamped to the edges

/// The sun's shadows, mirrored by `shadow.Params` in src/render/shadow.zig and read by shadow.slang.
struct ShadowParams {
    float4x4 proj[4]; // cascade k's: x and y -1 to 1 across its square, z 1 nearest the sun
    float4 cascade[4]; // x metres per texel, y metres of depth, z 1 / texels a side
    float4 ground; // the terrain's layer: xy world x and z of its corner, z metres per texel, w texels a side
    float4 ground_depth; // x the height at depth 0, y depth per metre, z metres added to a receiver's height
    float2 screen; // the scene's pixels
    uint count; // cascades to read, 0 without shadows
    uint terrain; // 1 when the terrain's layer is to be read
    uint tint; // 1 tints each cascade's light
    uint frame; // with temporal anti-aliasing, changing every frame; 0 without it
    uint _pad0, _pad1;
};

ConstantBuffer<ShadowParams> shadow;
DepthTexture2DArray shadow_maps; // a layer per cascade, then the terrain's shadow heights
SamplerComparisonState shadow_compare; // linear, clamped to the edges, lit where the reference is greater or equal

// TRIAL (milestone 10): the indirect light shading reads, from shaders/gi.slang's pass.
ConstantBuffer<Gi> gi;
Texture2D<float4> gi_tex; // rgb irradiance (both sides summed for foliage), a the sample's distance from the eye

/// Irradiance from the sky and the ground, not the sun, on a surface facing `normal` (unit, world space).
float3 skyIrradiance(float3 normal) {
    float2 uv = irradianceUv(normal, sunAzimuth(sky.sun_direction.xyz));
    float2 at = float2(uv.x * IRRADIANCE_SIZE / SKY_SIZE.x, (SKY_VIEW_SIZE.y + uv.y * IRRADIANCE_SIZE) / SKY_SIZE.y);
    return sky_tables.SampleLevel(sky_sampler, at, 0).rgb * sky.top_illuminance;
}

/// Radiance arriving at the camera from the sky along `direction` (unit, world space): the sky-view table, the
/// ground below the horizon lit by the sun and the sky, and the sun's disc.
float3 skyRadiance(float3 direction) {
    float dip = horizonDip(sky.ground_radius, sky.camera_radius);
    float l = length(direction.xz);
    float c = l > 1e-6 ? dot(direction.xz / l, sunAzimuth(sky.sun_direction.xyz)) : 1;
    float2 uv = skyViewUv(sky.ground_radius, sky.camera_radius, direction.y, c);
    float4 t = sky_tables.SampleLevel(sky_sampler, float2(uv.x, uv.y * SKY_VIEW_SIZE.y / SKY_SIZE.y), 0);
    float3 radiance = t.rgb * sky.top_illuminance + t.a * sky.ground_albedo.rgb / PI * skyIrradiance(float3(0, 1, 0));
    if (direction.y >= -dip && dot(direction, sky.sun_direction.xyz) > cos(SUN_RADIUS)) {
        // shortcut: a flat disc without limb darkening, scaled down to fit well inside the 16-bit float target
        // with its colour kept; darken its limb when the sun is seen through a telescope or bloom spreads it.
        float solid_angle = 4 * PI * sin(SUN_RADIUS / 2) * sin(SUN_RADIUS / 2);
        float3 disc = sky.sun_illuminance.rgb / solid_angle;
        radiance += disc * min(1, 30000 / max(max(disc.r, disc.g), max(disc.b, 1e-6)));
    }
    return radiance;
}

/// `colour`, the radiance leaving `world_position` towards the camera, as the camera sees it through the air: the
/// haze volume at the point's place on screen, its layers blended by hand by distance, fading to nothing at the eye.
float3 applyHaze(float3 colour, float3 world_position) {
    float4 clip = mul(sky.view_proj, float4(world_position, 1));
    float2 uv = float2(clip.x / clip.w * 0.5 + 0.5, 0.5 - clip.y / clip.w * 0.5);
    // Layer k holds the haze over HAZE_KM ((k + 1) / HAZE_LAYERS)^2 km, so s is k + 1 there.
    float s = sqrt(length(world_position - sky.eye.xyz) / (HAZE_KM * 1000)) * HAZE_LAYERS;
    float k = clamp(floor(s) - 1, 0, HAZE_LAYERS - 2);
    float4 near = haze.SampleLevel(sky_sampler, hazeUv(uv, uint(k)), 0);
    float4 far = haze.SampleLevel(sky_sampler, hazeUv(uv, uint(k) + 1), 0);
    // Short of the first layer, haze grows linearly with distance, as in the reference.
    float4 h = s < 1 ? lerp(float4(0, 0, 0, 1), near, s * s) : lerp(near, far, saturate(s - 1 - k));
    return colour * h.a + h.rgb * sky.top_illuminance;
}

/// TRIAL: indirect irradiance at `world` from the gi texture, a depth-aware bilinear of its 4 nearest texels;
/// w 0 where none matched.
float4 giAt(float3 world) {
    float4 clip = mul(sky.view_proj, float4(world, 1));
    float2 px = float2(clip.x / clip.w * 0.5 + 0.5, 0.5 - clip.y / clip.w * 0.5) * gi.scene_size / float(gi.factor) - 0.5;
    float d = length(world - sky.eye.xyz);
    int2 i = int2(floor(px));
    float2 f = px - float2(i);
    int2 hi = int2(gi.scene_size / float(gi.factor)) - 1;
    float4 sum = 0;
    for (int k = 0; k < 4; k++) {
        int2 o = int2(k & 1, k >> 1);
        float4 t = gi_tex.Load(int3(clamp(i + o, int2(0, 0), hi), 0));
        float w = (o.x == 1 ? f.x : 1 - f.x) * (o.y == 1 ? f.y : 1 - f.y);
        w *= exp(-abs(t.a - d) / (0.03 * d + 0.05)) + 1e-4;
        sum += float4(t.rgb * w, w);
    }
    return float4(sum.rgb / max(sum.w, 1e-6), sum.w);
}
