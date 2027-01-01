// Vulkan forbids writable storage in fragment shaders without fragmentStoresAndAtomics.
import shared;
import heightfield;

ConstantBuffer<Sweep> sweep;
StructuredBuffer<float> shade_heights;

[shader("vertex")]
float4 vs_layer(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float fs_layer(float4 position : SV_Position) : SV_Depth {
    uint2 t = uint2(position.xy);
    return saturate((shade_heights[t.y * sweep.n + t.x] - sweep.base) * sweep.per_metre);
}
