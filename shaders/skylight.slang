// One texture with the haze, so that every shader reaching the sky uses all of the bindings, as WebGPU's automatic layouts
// need.
import shared;
import air;

ConstantBuffer<Air> params;
Texture2D<float4> sky_view;
SamplerState table_sampler;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    int2 p = int2(position.xy);
    if (p.y >= HAZE_TOP) discard;
    if (p.y < SKY_VIEW_SIZE.y) return p.x < SKY_VIEW_SIZE.x ? sky_view.Load(int3(p, 0)) : 0;
    if (p.x >= IRRADIANCE_SIZE) return 0;
    float2 angles = float2(fromTexels((p.x + 0.5) / IRRADIANCE_SIZE, IRRADIANCE_SIZE), fromTexels((p.y - SKY_VIEW_SIZE.y + 0.5) / IRRADIANCE_SIZE, IRRADIANCE_SIZE)) * PI;
    float3 n = float3(sin(angles.y) * cos(angles.x), cos(angles.y), sin(angles.y) * sin(angles.x));
    const uint rings = 32;
    const uint segments = 64;
    float3 sky = 0;
    float ground = 0;
    float3 up = 0;
    for (uint j = 0; j < rings; j++) {
        float mu = 1 - 2 * (j + 0.5) / rings;
        float s = sqrt(1 - mu * mu);
        for (uint i = 0; i < segments; i++) {
            float azimuth = 2 * PI * (i + 0.5) / segments;
            float3 dir = float3(s * cos(azimuth), mu, s * sin(azimuth));
            float4 l = sky_view.SampleLevel(table_sampler, skyViewUv(params.ground_radius, params.camera_radius, mu, cos(azimuth)), 0);
#ifdef WEATHER
            l.rgb = mu > 0 ? lerp(l.rgb, params.cloud_base.rgb, params.cloud_base.a * (1 - exp(-params.cloud.x / mu))) : l.rgb * params.cloud.y;
#endif
            float w = max(0, dot(n, dir));
            sky += l.rgb * w;
            ground += l.a * w;
            up += l.rgb * max(0, mu);
        }
    }
    float solid_angle = 4 * PI / (rings * segments);
    return float4((sky + params.ground_albedo.rgb / PI * up * solid_angle * ground) * solid_angle, 1);
}
