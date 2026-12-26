// The layers shaders/livefoam.slang lays, below the surface in r and on it in g.
import shared;
import live;

ConstantBuffer<Live> live;
StructuredBuffer<uint2> laid;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    uint2 c = uint2(position.xy);
    return float4(float2(laid[c.y * live.foam_side + c.x]) / 256, 0, 1);
}
