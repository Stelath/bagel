// Stiles and Holladay's law (Spencer et al. 1995, "Physically-Based Glare Effects for Digital Images"), with the filters of
// Jimenez 2014, "Next Generation Post Processing in Call of Duty".
import shared;

Texture2D<float4> source;
SamplerState source_sampler;

struct Corner {
    float4 position : SV_Position;
    float2 uv : TEXCOORD;
};

[shader("vertex")]
Corner vs_main(uint vid : SV_VertexID) {
    Corner c;
    c.position = fullScreen(vid);
    c.uv = c.position.xy * float2(0.5, -0.5) + 0.5;
    return c;
}

float3 tap(float2 uv) {
    float3 c = source.SampleLevel(source_sampler, uv, 0).rgb;
    return any(isnan(c)) ? 0 : clamp(c, 0, 60000);
}

[shader("fragment")]
float4 fs_down(Corner corner) : SV_Target {
    float2 size;
    source.GetDimensions(size.x, size.y);
    float2 texel = 1 / size;
    float2 uv = corner.uv;
    float3 inner = 0, edges = 0, corners = 0;
    [unroll] for (int k = 0; k < 4; k++) {
        float2 way = float2(k & 1, k >> 1) * 2 - 1;
        inner += tap(uv + way * texel);
        corners += tap(uv + way * 2 * texel);
        edges += tap(uv + (k < 2 ? float2(way.x, 0) : float2(0, k == 2 ? -1 : 1)) * 2 * texel);
    }
    return float4(inner * 0.125 + edges * 0.0625 + corners * 0.03125 + tap(uv) * 0.125, 1);
}

[shader("fragment")]
float4 fs_up(Corner corner) : SV_Target {
    float2 size;
    source.GetDimensions(size.x, size.y);
    float2 texel = 1 / size;
    float2 uv = corner.uv;
    float3 c = tap(uv) * 4;
    [unroll] for (int k = 0; k < 4; k++) {
        float2 way = float2(k & 1, k >> 1) * 2 - 1;
        c += tap(uv + way * texel) + 2 * tap(uv + (k < 2 ? float2(way.x, 0) : float2(0, k == 2 ? -1 : 1)) * texel);
    }
    float left = max(int(firstbithigh(uint(size.y))) - 2, 1);
    return float4(c / 16, left / (left + 1));
}
