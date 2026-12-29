// What the tone pass will multiply the light with, in a texture of one pixel: vendors' libraries ask for it (src/steps.zig).
import shared;

ConstantBuffer<Tone> tone;
StructuredBuffer<float> adapted; // shaders/meter.slang's

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float fs_main() : SV_Target {
    return tone.exposure * exp2(-adapted[0]);
}
