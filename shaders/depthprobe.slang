StructuredBuffer<float4> probes;
DepthTexture2DArray depth;
SamplerComparisonState depth_sampler;

static const float3 caster_corners[12] = {
    float3(-0.75, -0.5, 0.5), float3(-0.25, -0.5, 0.5), float3(-0.25, 0.5, 0.5),
    float3(-0.75, -0.5, 0.5), float3(-0.25, 0.5, 0.5), float3(-0.75, 0.5, 0.5),
    float3(0.25, -0.5, 0.4375), float3(0.75, -0.5, 0.5625), float3(0.75, 0.5, 0.5625),
    float3(0.25, -0.5, 0.4375), float3(0.75, 0.5, 0.5625), float3(0.25, 0.5, 0.4375),
};

[shader("vertex")]
float4 vs_caster(uint vid : SV_VertexID) : SV_Position {
    return float4(caster_corners[vid], 1);
}

[shader("fragment")]
void fs_caster() {}

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return float4(vid == 1 ? 3.0 : -1.0, vid == 2 ? 3.0 : -1.0, 0, 1);
}

[shader("fragment")]
uint fs_main(float4 position : SV_Position) : SV_Target {
    float4 p = probes[uint(position.x)];
    if (p.w < 0) return asuint(depth.Load(int4(int(p.x), int(p.y), int(p.z), 0)));
    return asuint(depth.SampleCmpLevelZero(depth_sampler, p.xyz, p.w));
}
