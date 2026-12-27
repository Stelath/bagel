// Where the glass bends the picture (`Lens.distortion`), as a map for what works on the finished one with the depth and the
// motion of the unbent one (src/render/between.zig): rg from a point of the picture as shown to where its light came from, ba
// from a point of the unbent one to where it is shown; both as offsets, in shares of the picture, y down.
import shared;

ConstantBuffer<Lens> lens;

struct Point {
    float4 position : SV_Position;
    float2 uv : TEXCOORD0;
};

[shader("vertex")]
Point vs_main(uint vid : SV_VertexID) {
    Point o;
    o.position = fullScreen(vid);
    o.uv = float2(o.position.x, -o.position.y) * 0.5 + 0.5;
    return o;
}

[shader("fragment")]
float4 fs_main(Point p) : SV_Target {
    float2 ndc = float2(p.uv.x * 2 - 1, 1 - p.uv.y * 2);
    float2 from = unbent(lens.bend, ndc);
    // The other way by Newton's method: the bend moves a point along its radius alone.
    float t = sqrt((ndc.x * ndc.x * lens.bend.y + ndc.y * ndc.y) / (1 + lens.bend.y));
    float r = t;
    for (uint i = 0; i < 4; i++) r -= (r * (1 + lens.bend.x * (r * r - 1)) - t) / (1 - lens.bend.x + 3 * lens.bend.x * r * r);
    float2 to = ndc * (t > 0 ? r / t : 1);
    return float4(from - ndc, to - ndc) * float2(0.5, -0.5).xyxy;
}
