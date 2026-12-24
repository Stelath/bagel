// The marks in the ground about the eye (src/render/marks.zig), from above: each a stamp laid flat, added to what is there.
import shared;

struct Mark {
    float4 place; // x and z, then the cosine and sine of its turn
    float4 shape; // half its length and width, metres; metres its heights stand for; its stamp
};

struct Square {
    float2 corner; // world x and z
    float side;
    float pad;
};

ConstantBuffer<Square> square;
StructuredBuffer<Mark> marks;
Texture2DArray<float4> stamps;
SamplerState linear_sampler;

struct VsOut {
    float4 position : SV_Position;
    float2 uv : UV;
    nointerpolation float2 mark : MARK; // its stamp and its depth
};

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    static const float2 corners[6] = { float2(-1, -1), float2(1, -1), float2(1, 1), float2(-1, -1), float2(1, 1), float2(-1, 1) };
    Mark m = marks[iid];
    float2 c = corners[vid];
    float2 along = c * m.shape.xy;
    float2 at = m.place.xy + float2(m.place.z * along.x - m.place.w * along.y, m.place.w * along.x + m.place.z * along.y);
    float2 uv = (at - square.corner) / square.side;
    VsOut o;
    o.position = float4(uv.x * 2 - 1, 1 - uv.y * 2, 0, 1);
    o.uv = c * 0.5 + 0.5;
    o.mark = m.shape.wz;
    return o;
}

[shader("fragment")]
float4 fs_main(VsOut input) : SV_Target {
    float2 s = stamps.Sample(linear_sampler, float3(input.uv, input.mark.x)).rg;
    return float4((s.r * 255 - 128) / 127 * input.mark.y, s.g, 0, 0);
}
