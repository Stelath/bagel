// Jimenez et al. 2016, "Practical Real-Time Strategies for Accurate Indirect Occlusion"; Therrien et al. 2023, "Screen
// Space Indirect Lighting with Visibility Bitmask".
import shared;
import fromdepth;

ConstantBuffer<View> view;
Texture2D<float> depth;
ConstantBuffer<Gi> params;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    int2 px = int2(position.xy);
    float z = depth.Load(int3(px, 0));
    if (z <= 0) return 1;
    float3 p = relativeAt(view, px, z);
    float3 n = surfaceNormal(depth, view, px, p);
    return openAbout(depth, view, px, p, n, max(params.lines, 1), uint2(px), 0);
}
