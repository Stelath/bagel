import shared;

Texture2D<float4> finer;
SamplerState finer_sampler;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    uint2 size;
    finer.GetDimensions(size.x, size.y);
    float2 at = position.xy * 2;
    float sum = 0;
    [unroll] for (int i = 0; i < 4; i++) sum += 0.25 * finer.SampleLevel(finer_sampler, (at + 0.75 * float2((i & 1) * 2 - 1, (i >> 1) * 2 - 1)) / float2(size), 0).r;
    return float4(sum, 0, 0, 1);
}
