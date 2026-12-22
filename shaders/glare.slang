// The lens's glare (src/render/lens.zig): the light halved in size again and again, then added up again from the
// smallest, each size laid over the next with the share that leaves every one of them the same weight. Each octave of
// distance so holds as much of the light, which falls off with the square of the angle, as the glare of eyes and of
// lenses does (Stiles and Holladay's law; Spencer et al. 1995, "Physically-Based Glare Effects for Digital Images").
// The filters are Jimenez 2014's ("Next Generation Post Processing in Call of Duty"), wide enough that a small light
// moving over the pixels does not shimmer.
import shared;

Texture2D<float4> source;
SamplerState source_sampler; // linear, clamped to the edges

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
    // Nothing invalid may spread, and a target's worth of light may not overflow.
    float3 c = source.SampleLevel(source_sampler, uv, 0).rgb;
    return any(isnan(c)) ? 0 : clamp(c, 0, 60000);
}

/// Half the source's size.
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

/// Laid over the next size up, whose own weight is one of as many as there are sizes from it down.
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
    // The sizes stop under 16 rows (`Lens.build`), so the source's height tells how many are left.
    float left = max(int(firstbithigh(uint(size.y))) - 2, 1);
    return float4(c / 16, left / (left + 1));
}
