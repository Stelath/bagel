// Relight a world-aligned volume from the same extinction and bounced
// radiance cells as the per-pixel cone gather. One thread per cosine lobe.
import shared;
import cones;
import sky;

ConstantBuffer<Gi> params;
StructuredBuffer<float4> grid;
RWStructuredBuffer<float4> probes;

struct Cells : IGrid {
    float4 cell(uint index) { return grid[index]; }
};

[shader("compute")]
[numthreads(64,1,1)]
void cs_main(uint3 tid : SV_DispatchThreadID) {
    int index = int(tid.x) / 6;
    int3 coord = int3(index % PROBE_DIM.x, index / PROBE_DIM.x % PROBE_DIM.y, index / (PROBE_DIM.x * PROBE_DIM.y));
    int3 world = coord + params.probe_origin.xyz;
    float3 point = (2 * float3(world) + 1) * params.cell.x;
    uint face = tid.x % 6;
    float3 n = 0;
    n[face / 2] = (face & 1) == 0 ? 1 : -1;
    // A fixed rotation per world cell prevents changes when the clipmap scrolls.
    Gi settings = params;
    settings.frame = 0;
    settings.cones = 8;
    Cells cells;
    float3 light = gather(cells,settings,point,n,asuint(world.xz),asuint(world.y)*7u+face);
    int i = cellIndex(params,0,point);
    float visibility = i < 0 ? 0 : exp(-grid[max(i,0)].a * params.cell.x);
    probes[probeIndex(world) + face] = float4(light,visibility);
}
