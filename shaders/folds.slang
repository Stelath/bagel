// How much of the light about it reaches each pixel past what stands within a hand's breadth or two, as in a gap, a fold or
// under a chair's foot, for light indoors (src/render/shadow.zig, `Settings.folds`): the light found from cells and
// lookouts (shaders/lookouts.slang) knows nothing that small. From the depth buffer, as the last share of the light, laid on
// after everything that is kept from frame to frame, so that it can neither lag nor boil: every pixel looks along one line
// through it, a square of four by four shares sixteen lines, always the same ones, and the average of the square, on the
// pixel's own surface, is the answer (Jimenez et al. 2016, "Practical Real-Time Strategies for Accurate Indirect
// Occlusion"). Along a line a thing hides the light only as far as it is thick (Therrien et al. 2023, "Screen Space Indirect
// Lighting with Visibility Bitmask").
import shared;
import fromdepth;

ConstantBuffer<View> view;
Texture2D<float> depth; // reversed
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
    // One of sixteen lines and one of sixteen starts, by its place in the square; with more lines the rest evenly between.
    return openAbout(depth, view, px, p, n, max(params.lines, 1), uint2(px), 0); // the last frame's, and none before the first
}
