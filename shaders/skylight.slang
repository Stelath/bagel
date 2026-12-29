// Draws the seam's sky texture (air.slang's SKY_SIZE), after the sky-view table is built: a copy of that table on
// top, and below it the irradiance table integrated from it, which shaders/sky.slang's skyIrradiance reads. The
// two share one texture so that every shader reaching the sky uses all of the seam's bindings, as WebGPU's
// automatic layouts need; the copy is the price of not drawing into a texture a pass reads.
import shared;
import air;

ConstantBuffer<Air> params;
Texture2D<float4> sky_view;
SamplerState table_sampler; // linear, clamped to the edges

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

/// The irradiance table: per surface direction, in the sky-view table's frame (the sun's azimuth along +x), the
/// sky's irradiance per unit of sun illuminance outside the atmosphere, from 2048 directions spread evenly over
/// the sphere. Where a direction meets the ground, the ground reflects by its albedo the sunlight the sky-view
/// table already holds, and the sky's light on it, which is the sum over the upper directions.
[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    int2 p = int2(position.xy);
    if (p.y < SKY_VIEW_SIZE.y) return sky_view.Load(int3(p, 0));
    if (p.y >= CLOUD_ROW) return cloudTexel(int2(p.x, p.y - CLOUD_ROW));
    if (p.x >= IRRADIANCE_SIZE) return 0;
    float2 angles = float2(fromTexels((p.x + 0.5) / IRRADIANCE_SIZE, IRRADIANCE_SIZE), fromTexels((p.y - SKY_VIEW_SIZE.y + 0.5) / IRRADIANCE_SIZE, IRRADIANCE_SIZE)) * PI;
    float3 n = float3(sin(angles.y) * cos(angles.x), cos(angles.y), sin(angles.y) * sin(angles.x));
    const uint rings = 32;
    const uint segments = 64;
    float3 sky = 0; // the table's light, cosine-weighted
    float ground = 0; // the transmittance to the ground, cosine-weighted
    float3 up = 0; // the sky's light on a surface facing up
    for (uint j = 0; j < rings; j++) {
        float mu = 1 - 2 * (j + 0.5) / rings;
        float s = sqrt(1 - mu * mu);
        for (uint i = 0; i < segments; i++) {
            float azimuth = 2 * PI * (i + 0.5) / segments;
            float3 dir = float3(s * cos(azimuth), mu, s * sin(azimuth));
            float4 l = sky_view.SampleLevel(table_sampler, skyViewUv(params.ground_radius, params.camera_radius, mu, cos(azimuth)), 0);
            if (mu > 0 && params.cloud_cover > 0) {
                // Trial: the clouds' mean over the sky, by cover and depth through the layer at this angle.
                float a = params.cloud_cover * (1 - exp(-params.cloud.w / max(mu, 0.02)));
                l.rgb = l.rgb * (1 - a) + params.cloud.rgb * a;
            }
            float w = max(0, dot(n, dir));
            sky += l.rgb * w;
            ground += l.a * w;
            up += l.rgb * max(0, mu);
        }
    }
    float solid_angle = 4 * PI / (rings * segments);
    return float4((sky + params.ground_albedo.rgb / PI * up * solid_angle * ground) * solid_angle, 1);
}

/// Trial: texel `p` of the cloud map: a tile of CLOUD_TEXELS, wrapped, so texel 0 and the last hold the far sides.
/// r: fbm of value noise from 3 to 48 cells a tile; g: fbm from 8 to 64, for detail.
float4 cloudTexel(int2 p) {
    float2 c = (float2(p) - 0.5) / CLOUD_TEXELS;
    float shape = 0;
    float detail = 0;
    float amp = 0.5;
    uint cells = 3;
    for (uint k = 0; k < 5; k++) {
        shape += amp * valueNoise(c * cells, cells, 11 + k);
        amp *= 0.5;
        cells *= 2;
    }
    amp = 0.5;
    cells = 8;
    for (uint k = 0; k < 4; k++) {
        detail += amp * valueNoise(c * cells, cells, 31 + k);
        amp *= 0.5;
        cells *= 2;
    }
    return float4(shape / 0.96875, detail / 0.9375, 0, 1);
}
