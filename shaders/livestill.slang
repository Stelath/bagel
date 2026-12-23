// The streams' ribbon (src/render/water.zig) from straight above into the live water's window (src/render/live.zig): how
// high the unmoved water stands over live.level, how it flows, and 1 for that there is any.
import live;

ConstantBuffer<Live> live;
StructuredBuffer<float4> vertices; // shaders/water.slang's

struct VsOut {
    float4 position : SV_Position;
    float3 water : WATER;
};

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID) {
    float3 p = vertices[2 * vid].xyz;
    float2 uv = liveUv(live, p.xz);
    VsOut o;
    o.position = float4(uv.x * 2 - 1, 1 - uv.y * 2, 0.5, 1);
    o.water = float3(p.y - live.level, vertices[2 * vid + 1].xy);
    return o;
}

[shader("fragment")]
float4 fs_main(VsOut input) : SV_Target {
    // The sea has flooded it.
    if (input.water.x + live.level < live.map.z) discard;
    return float4(input.water, 1);
}
