// The self-test's probe of the indirect light (src/render/gitest.zig): the irradiance the gather's cones find at
// given points and normals, both sides' for foliage, as shaders/gi.slang gathers it.
import shared;
import cones;
import sky;

ConstantBuffer<Gi> params;
StructuredBuffer<float4> grid;
StructuredBuffer<float4> points; // per probe: xyz the point, then xyz the normal, w 1 for both sides
RWStructuredBuffer<float4> results;

struct Cells : IGrid {
    float4 cell(uint index) {
        return grid[index];
    }
};

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    float3 p = points[2 * id.x].xyz;
    float4 n = points[2 * id.x + 1];
    Cells cells;
    float3 e = gather(cells, params, p, n.xyz, uint2(id.x, 0), 11);
    if (n.w != 0) e += gather(cells, params, p, -n.xyz, uint2(id.x, 0), 13);
    results[id.x] = float4(e, 0);
}
