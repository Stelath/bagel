struct VsOut {
    float4 position : SV_Position;
    float3 color : COLOR0;
};

static const float2 positions[3] = { float2(0.0, 0.5), float2(-0.5, -0.5), float2(0.5, -0.5) };
static const float3 colors[3] = { float3(1, 0, 0), float3(0, 1, 0), float3(0, 0, 1) };

[shader("vertex")]
VsOut vs_main(uint id : SV_VertexID) {
    VsOut o;
    o.position = float4(positions[id], 0.0, 1.0);
    o.color = colors[id];
    return o;
}

[shader("fragment")]
float4 fs_main(VsOut input) : SV_Target {
    return float4(input.color, 1.0);
}
