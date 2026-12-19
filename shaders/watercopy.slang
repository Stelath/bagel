// The scene as it is, into the target the water is drawn over (src/render/water.zig), in the same pass.
import shared;

Texture2D<float4> scene;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    return scene.Load(int3(int2(position.xy), 0));
}
