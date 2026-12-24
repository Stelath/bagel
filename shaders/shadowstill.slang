// Lays what stands still, drawn once into a depth texture of its own, into a cascade before what moves is drawn over it
// (src/render/shadow.zig).
import shared;

Texture2D<float> still;

[shader("vertex")]
float4 vs_still(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float fs_still(float4 position : SV_Position) : SV_Depth {
    return still.Load(int3(int2(position.xy), 0));
}
