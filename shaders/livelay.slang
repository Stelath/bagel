// The map of the foam that shaders/livefoam.slang lays: r the share of the water that is white, g how many layers lie there.
import shared;
import live;

ConstantBuffer<Live> live;
StructuredBuffer<uint> laid;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    uint2 c = uint2(position.xy);
    float layers = float(laid[c.y * live.foam_side + c.x]) / 256;
    return float4(1 - exp(-1.4 * layers), layers, 0, 1);
}
