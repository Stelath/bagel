struct Screen {
    float2 size;
    float2 unused;
};

struct Quad {
    float4 rect;
    uint layer;
    uint unused0, unused1, unused2;
};

static const float BLEND_ALPHA = 0.25;

ConstantBuffer<Screen> screen;
Texture2DArray<float4> colors;
SamplerState colors_sampler;
StructuredBuffer<Quad> quads;

struct VsOut {
    float4 position : SV_Position;
    float3 uv : TEXCOORD;
};

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    Quad q = quads[iid];
    float2 corner = float2(vid == 1 || vid == 2 || vid == 4 ? 1.0 : 0.0, vid == 2 || vid == 4 || vid == 5 ? 1.0 : 0.0);
    float2 pixel = q.rect.xy + corner * q.rect.zw;
    VsOut o;
    o.position = float4(pixel.x / screen.size.x * 2 - 1, 1 - pixel.y / screen.size.y * 2, 0, 1);
    o.uv = float3(corner, q.layer);
    return o;
}

[shader("fragment")]
float4 fs_main(VsOut input) : SV_Target {
    return colors.Sample(colors_sampler, input.uv);
}

[shader("fragment")]
float4 fs_blend(VsOut input) : SV_Target {
    return float4(colors.Sample(colors_sampler, input.uv).rgb, BLEND_ALPHA);
}
