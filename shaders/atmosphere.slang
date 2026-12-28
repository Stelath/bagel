// The passes that build the atmosphere's tables of air.slang, each a full-screen triangle into one table.
// src/render/sky.zig runs them when what they depend on changes. Each entry point uses a prefix of the bindings
// below, as WebGPU's automatic layouts need: transmittance the first, multiple scattering the first three, the sky
// view, the dome and the haze all four.
import shared;
import air;

ConstantBuffer<Air> params;
Texture2D<float4> transmittance;
SamplerState table_sampler; // linear, clamped to the edges
Texture2D<float4> multiscattering;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

/// The share of light that crosses the air from a texel's radius and direction to the top of the atmosphere, by
/// the midpoint rule over steps that grow with the square of the way, as `Atmosphere.transmittance` in
/// src/render/environment.zig does.
[shader("fragment")]
float4 fs_transmittance(float4 position : SV_Position) : SV_Target {
    Air a = params;
    float2 at = transmittanceParams(a.ground_radius, a.top_radius, position.xy / float2(TRANSMITTANCE_SIZE));
    float r = at.x;
    float mu = at.y;
    float d = distanceOut(r, mu, a.top_radius);
    const uint steps = 40; // as the reference's
    float3 depth = 0;
    for (uint i = 0; i < steps; i++) {
        float x = float(i) / steps;
        float dt = d / steps * (2 * x + 1.0 / steps);
        float t = d * x * x + 0.5 * dt;
        depth += dt * medium(a, sqrt(r * r + t * t + 2 * r * t * mu) - a.ground_radius).extinction;
    }
    return float4(exp(-depth), 1);
}

/// Hillaire's multiple scattering: per height and sun angle, the light of all scattering orders past the first
/// that reaches a point, isotropically, per unit of sun illuminance and of scattering coefficient (equations 5 to
/// 10), from 64 directions of 20 steps each, as the reference's `NewMultiScattCS`.
[shader("fragment")]
float4 fs_multiscattering(float4 position : SV_Position) : SV_Target {
    Air a = params;
    float2 uv = position.xy / MULTISCATTERING_SIZE;
    float mu_sun = fromTexels(uv.x, MULTISCATTERING_SIZE) * 2 - 1;
    float r = a.ground_radius + fromTexels(uv.y, MULTISCATTERING_SIZE) * (a.top_radius - a.ground_radius);
    a.sun_direction = float4(sqrt(saturate(1 - mu_sun * mu_sun)), mu_sun, 0, 0);
    float dip = horizonDip(a.ground_radius, r);
    const uint side = 8;
    float3 light = 0;
    float3 multiple = 0;
    for (uint i = 0; i < side; i++) {
        for (uint j = 0; j < side; j++) {
            // Uniform over the sphere.
            float azimuth = 2 * PI * (i + 0.5) / side;
            float mu = 1 - 2 * (j + 0.5) / side;
            float s = sqrt(1 - mu * mu);
            float3 dir = float3(cos(azimuth) * s, mu, sin(azimuth) * s);
            bool ground = mu < -dip;
            float t_max = ground ? distanceToGround(a.ground_radius, r, mu) : distanceOut(r, mu, a.top_radius);
            Scattering o = integrate(a, transmittance, transmittance, table_sampler, float3(0, r, 0), dir, t_max, 20, false, false, false, ground);
            light += o.light;
            multiple += o.multiple;
        }
    }
    // Means over the sphere, each direction weighing the same: the second order and the share f_ms re-scattered.
    light /= side * side;
    multiple /= side * side;
    return float4(light / (1 - multiple), 1);
}

/// The sky around the camera by direction, in the sun's frame (its azimuth along +x): in-scattered light per unit
/// of sun illuminance outside the atmosphere, with the sunlit ground where the ray meets it, as the reference's
/// `SkyViewLutPS`; alpha is the mean transmittance to the ground, 0 for the sky, so the sky's light on the ground
/// can be added where the table is read.
/// Deviation from the reference: a fixed 32 steps instead of 4 to 14 by length, since the table is rebuilt only
/// when the sun or the air changes, and a fixed count leaves no steps between texels.
[shader("fragment")]
float4 fs_sky_view(float4 position : SV_Position) : SV_Target {
    Air a = params;
    float r = a.camera_radius;
    bool ground;
    float2 at = skyViewParams(a.ground_radius, r, position.xy / float2(SKY_VIEW_SIZE), ground);
    float mu = at.x;
    float s = sqrt(saturate(1 - mu * mu));
    float3 dir = float3(s * at.y, mu, s * sqrt(saturate(1 - at.y * at.y)));
    float mu_sun = a.sun_direction.y;
    a.sun_direction = float4(sqrt(saturate(1 - mu_sun * mu_sun)), mu_sun, 0, 0);
    float t_max = ground ? distanceToGround(a.ground_radius, r, mu) : distanceOut(r, mu, a.top_radius);
    float3 eye = float3(0, r, 0);
    if (r > a.top_radius) {
        // From space, the air alone.
        float2 air = across(r, mu, a.top_radius);
        if (air.y <= air.x) return 0;
        eye += air.x * dir;
        t_max = (ground ? t_max : air.y) - air.x;
    }
    Scattering o = integrate(a, transmittance, multiscattering, table_sampler, eye, dir, t_max, 32, r <= a.top_radius, true, true, ground);
    return float4(o.light, ground ? dot(o.transmittance, 1.0 / 3) : 0);
}

/// The whole sky's light on level ground, by `domeUv`: the illuminance of its upper half per unit of the sun's outside the
/// atmosphere, for what is lit far from the camera.
[shader("fragment")]
float4 fs_dome(float4 position : SV_Position) : SV_Target {
    Air a = params;
    float2 x = float2(fromTexels(position.x / DOME_SIZE, DOME_SIZE), fromTexels(position.y / DOME_SIZE, DOME_SIZE));
    float r = a.ground_radius + x.y * x.y * (a.top_radius - a.ground_radius);
    float side = 2 * x.x - 1, mu_sun = side * abs(side);
    a.sun_direction = float4(sqrt(saturate(1 - mu_sun * mu_sun)), mu_sun, 0, 0);
    const uint n = 12;
    float3 light = 0;
    for (uint i = 0; i < n; i++) {
        for (uint j = 0; j < n; j++) {
            // Half of the sky, for the other is its mirror image, each direction standing for as much of level ground's light.
            float mu = sqrt((j + 0.5) / n), azimuth = PI * (i + 0.5) / n;
            float3 dir = float3(cos(azimuth) * sqrt(1 - mu * mu), mu, sin(azimuth) * sqrt(1 - mu * mu));
            light += integrate(a, transmittance, multiscattering, table_sampler, float3(0, r, 0), dir, distanceOut(r, mu, a.top_radius), 20, true, true, true, false).light;
        }
    }
    return float4(light * PI / (n * n), 1);
}

/// The haze volume's layers, into the seam's texture from row HAZE_TOP: per texel of the view, the light scattered
/// in along the view ray up to the layer's distance, per unit of sun illuminance outside the atmosphere, and the mean
/// transmittance over it, as the reference's `RenderCameraVolumePS`.
[shader("fragment")]
float4 fs_haze(float4 position : SV_Position) : SV_Target {
    Air a = params;
    float2 at = position.xy - float2(0, HAZE_TOP);
    if (at.y < 0 || at.x >= HAZE_ATLAS.x) discard; // the tables', drawn when the sun moves
    if (at.y >= HAZE_ATLAS.y) discard; // the cloud map's, written once
    uint2 tile = uint2(at) / HAZE_SIZE;
    uint k = tile.y * HAZE_ROW + tile.x;
    float2 uv = (at - tile * HAZE_SIZE) / HAZE_SIZE;
    float3 dir = normalize(lensRay(a.ray_z.w, a.ray_z.xyz, a.ray_z.xyz + (uv.x * 2 - 1) * a.ray_x.xyz + (1 - uv.y * 2) * a.ray_y.xyz));
    float3 origin = float3(0, a.camera_radius, 0);
    float x = float(k + 1) / HAZE_LAYERS;
    float t_max = HAZE_KM * x * x;
    // A point under the ground moves up onto it, as in the reference.
    float3 end = origin + t_max * dir;
    if (length(end) < a.ground_radius) {
        end = normalize(end) * a.ground_radius;
        dir = normalize(end - origin);
        t_max = length(end - origin);
    }
    Scattering o = integrate(a, transmittance, multiscattering, table_sampler, origin, dir, t_max, 2 * (k + 1), false, true, true, false);
    return float4(o.light, dot(o.transmittance, 1.0 / 3));
}
