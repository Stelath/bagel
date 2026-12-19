// Writes the terrain's shadow heights, swept by terrainshadow.slang, into the shadow maps' terrain layer as depth,
// which shading compares against (shadow.slang). Apart from the sweep so the heights are read only here: Vulkan
// forbids writable storage in fragment shaders without fragmentStoresAndAtomics.
import shared;
import heightfield;

ConstantBuffer<Sweep> sweep;
StructuredBuffer<float> shade_heights; // row by row, z down the rows

[shader("vertex")]
float4 vs_layer(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float fs_layer(float4 position : SV_Position) : SV_Depth {
    uint2 t = uint2(position.xy);
    return saturate((shade_heights[t.y * sweep.n + t.x] - sweep.base) * sweep.per_metre);
}
