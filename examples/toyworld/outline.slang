import shared;

ConstantBuffer<View> view;
Texture2D<float> depth;

static const float REACH = 1.5 / 1440;
static const float CREASE = 0.4;

float beside(int2 at) {
    return depth.Load(int3(clamp(at, 0, int2(view.size) - 1), 0));
}

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    int2 at = int2(position.xy);
    int reach = max(1, int(round(REACH * view.size.y)));
    float here = beside(at);
    float4 near = float4(beside(at - int2(reach, 0)), beside(at + int2(reach, 0)), beside(at - int2(0, reach)), beside(at + int2(0, reach)));
    float most = max(here, max(max(near.x, near.y), max(near.z, near.w)));
    if (most == 0) discard;
    float2 bend = abs(near.xz + near.yw - 2 * here) / most;
    float least = CREASE * reach / view.proj_px;
    return float4(0, 0, 0, smoothstep(least, 2 * least, max(bend.x, bend.y)));
}
