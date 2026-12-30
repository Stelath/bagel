import shared;

ConstantBuffer<Tone> tone;
StructuredBuffer<float> adapted;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float fs_main() : SV_Target {
    return tone.exposure * exp2(-adapted[0]);
}
