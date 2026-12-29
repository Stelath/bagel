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
    uint weather; // trial: 1 when any of the below is on
    float4 fog; // trial: density per metre at the base, base height, falloff height, the sun's mean share through clouds
    float4 mist; // trial: as fog
    float4 cloud; // trial: cover, optical depth of a full cloud, layer height in metres, wetness
    float4 cloud_offset; // trial: scroll in metres, x and z; tile in metres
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
    if (sky.weather == 0) return radiance;
    if (sky.cloud.x > 0 && direction.y > 0) {
        // Trial: a 2D cloud layer at sky.cloud.z: optical depth from the map with detail, through the slab as 1 / cos;
        // its base lit by the sun through it, diffusely (two-stream, 1 / (1 + 3/4 (1 - g) tau)), plus single forward
        // scattering at thin edges, plus the ground's light it reflects; hazed to its distance, faded to the horizon.
        float t = min((sky.cloud.z - sky.eye.y) / direction.y, 200000);
        float3 p = sky.eye.xyz + t * direction;
        // Far off the map's texels shrink below a pixel: towards the mean depth there, so the horizon does not sparkle.
        float mean = saturate((0.5 + sky.cloud.x - 1) * 3);
        float tau = lerp(cloudDepth(p.xz, true), mean * mean * sky.cloud.y, saturate(t / 40000));
        float tv = tau / max(direction.y, 0.01);
        float alpha = 1 - exp(-tv);
        float3 l = sky.sun_direction.xyz;
        float mu = max(l.y, 0);
        float through = 1 / (1 + 0.75 * 0.15 * tau);
        float towards = exp(-cloudDepth(p.xz + l.xz / max(l.y, 0.05) * 300, false) / max(mu, 0.05));
        float3 sun = sky.sun_illuminance.rgb;
        float3 base = sun * (mu * through / PI + hgPhase(0.6, dot(direction, l)) * min(tv, 1) * exp(-tv) * towards)
                    + skyIrradiance(float3(0, -1, 0)) * (1 - through) / PI;
        float3 cloud = hazeOnly(base, sky.eye.xyz + min(t, HAZE_KM * 1000 * 0.99) * direction);
        radiance = radiance * (1 - alpha) + cloud * alpha;
    }
    return applyFog(radiance, direction, 1e6);
}

/// `colour`, the radiance leaving `world_position` towards the camera, as the camera sees it through the air: the
/// haze volume at the point's place on screen, its layers blended by hand by distance, fading to nothing at the eye.
float3 applyHaze(float3 colour, float3 world_position) {
    if (sky.weather == 0) return hazeOnly(colour, world_position);
    float3 to = world_position - sky.eye.xyz;
    float d = length(to);
    return applyFog(hazeOnly(colour, world_position), to / max(d, 1e-6), d);
}

/// The haze alone; trial: under cloud lit by the overcast's even light, not the sun, by the sun's mean share.
float3 hazeOnly(float3 colour, float3 world_position) {
    float4 clip = mul(sky.view_proj, float4(world_position, 1));
    float2 uv = float2(clip.x / clip.w * 0.5 + 0.5, 0.5 - clip.y / clip.w * 0.5);
    // Layer k holds the haze over HAZE_KM ((k + 1) / HAZE_LAYERS)^2 km, so s is k + 1 there.
    float s = sqrt(length(world_position - sky.eye.xyz) / (HAZE_KM * 1000)) * HAZE_LAYERS;
    float k = clamp(floor(s) - 1, 0, HAZE_LAYERS - 2);
    float4 near = haze.SampleLevel(sky_sampler, hazeUv(uv, uint(k)), 0);
    float4 far = haze.SampleLevel(sky_sampler, hazeUv(uv, uint(k) + 1), 0);
    // Short of the first layer, haze grows linearly with distance, as in the reference.
    float4 h = s < 1 ? lerp(float4(0, 0, 0, 1), near, s * s) : lerp(near, far, saturate(s - 1 - k));
    if (sky.weather == 0 || sky.fog.w >= 1) return colour * h.a + h.rgb * sky.top_illuminance;
    float3 even = (skyIrradiance(float3(0, 1, 0)) + skyIrradiance(float3(0, -1, 0))) / (2 * PI);
    return colour * h.a + h.rgb * sky.top_illuminance * sky.fog.w + (1 - h.a) * (1 - sky.fog.w) * even;
}

/// Trial: the cloud map at world (x, z): r its shape, g its detail.
float4 cloudMap(float2 xz) {
    float2 c = frac((xz - sky.cloud_offset.xy) / sky.cloud_offset.z);
    float2 at = (1 + c * CLOUD_TEXELS) / float2(SKY_SIZE.x, SKY_SIZE.y) + float2(0, float(CLOUD_ROW) / SKY_SIZE.y);
    return sky_tables.SampleLevel(sky_sampler, at, 0);
}

/// Trial: the clouds' optical depth straight through the layer at world (x, z), from the shape the map gives and the cover.
float cloudDepth(float2 xz, bool detail) {
    float4 m = cloudMap(xz);
    float n = m.r;
    if (detail) n -= 0.12 * cloudMap(xz * 5.37 + 1234.5).g;
    float cover = sky.cloud.x;
    // Thin towards the edges, as Schneider 2015's height and coverage remaps thin a cloud's sides.
    float d = saturate((n + cover - 1) * 3);
    return d * d * sky.cloud.y;
}

/// Trial: the share of sunlight reaching `position` through the clouds.
float cloudShadow(float3 position) {
    if (sky.cloud.x <= 0) return 1;
    float3 l = sky.sun_direction.xyz;
    float mu = max(l.y, 0.05);
    float2 xz = position.xz + l.xz / mu * (sky.cloud.z - position.y);
    return exp(-cloudDepth(xz, false) / mu);
}

/// Trial: fog's optical depth along `length` metres from `eye` along unit `dir`, for density d exp(-(y - base) / falloff)
/// in closed form (Wenzel 2006; Quilez, "Better fog").
float fogDepth(float4 f, float3 eye, float3 dir, float length) {
    if (f.x <= 0) return 0;
    // Both ends' densities in one exponent each, so a deep look down from far above the fog is 0 * huge, never 0 * inf.
    float h = (eye.y - f.y) / f.z;
    float x = length * dir.y / f.z;
    if (abs(x) < 1e-4) return f.x * exp(-h) * length;
    return f.x * length * (exp(-max(h, -80)) - exp(-max(h + x, -80))) / x;
}

float hgPhase(float g, float c) {
    return (1 - g * g) / (4 * PI * pow(1 + g * g - 2 * g * c, 1.5));
}

/// Trial: `colour`, seen from the eye over `length` metres along `dir`, through the fog and the mist: lit by the sun
/// (shared by the clouds, unshadowed) through a forward phase, and by the sky and the ground as an even field.
float3 applyFog(float3 colour, float3 dir, float length) {
    float tau = fogDepth(sky.fog, sky.eye.xyz, dir, length) + fogDepth(sky.mist, sky.eye.xyz, dir, length);
    if (tau <= 0) return colour;
    float t = exp(-tau);
    float3 even = (skyIrradiance(float3(0, 1, 0)) + skyIrradiance(float3(0, -1, 0))) / (2 * PI);
    float3 sun = sky.sun_illuminance.rgb * sky.fog.w * lerp(1 / (4 * PI), hgPhase(0.7, dot(dir, sky.sun_direction.xyz)), 0.5);
    return colour * t + (1 - t) * (even + sun);
}
