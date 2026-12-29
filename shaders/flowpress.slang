// The air's pressure, by turns over the cells as over a chessboard (red and black Gauss-Seidel, over-relaxed): with FIRST the
// push together and apart it has to undo, and with LAST the air freed of it.
import shared;
#ifdef BASIN
import cascade;
ConstantBuffer<Basin> basin;
#define FLOW_SIZE BOX
#define FLOW_CELL basin.grid.z
uint3 flowCell(uint i) { return uint3(i%128,(i/128)%40,i/5120); }
uint flowAt(uint3 c) { return c.x+128*(c.y+40*c.z); }
#elif defined(PLUME)
import plume;
ConstantBuffer<Plume> plume;
#define FLOW_SIZE plume.size.xyz
#define FLOW_CELL plume.corner.w
uint3 flowCell(uint i) { return uint3(i % plume.size.x, i / plume.size.x % plume.size.y, i / (plume.size.x * plume.size.y)); }
// The box goes on every frame: its pressures stay where they are and it goes round among them.
uint flowAt(uint3 c) { c = (c + plume.turn.xyz) % plume.size.xyz; return c.x + plume.size.x * (c.y + plume.size.y * c.z); }
#else
import flow;

ConstantBuffer<Flow> flow;
#endif
Texture3D<float4> next; // shaders/flowstep.slang's, w below 0 where nothing blows
#ifdef FIRST
RWStructuredBuffer<float2> pressure; // and what is to be undone
#elif defined(LAST)
StructuredBuffer<float2> pressure;
[format("rgba16f")] WTexture3D<float4> air;
#else
RWStructuredBuffer<float2> pressure;
#endif

float4 at(int3 c) {
    return next.Load(int4(clamp(c, int3(0), int3(FLOW_SIZE) - 1), 0));
}

static const int3 SIDES[6] = { int3(1, 0, 0), int3(-1, 0, 0), int3(0, 1, 0), int3(0, -1, 0), int3(0, 0, 1), int3(0, 0, -1) };

/// The pressure beyond side `k` of `c`: outside the box none, inside what stands still its own.
float beyond(int3 c, uint k, float own) {
    int3 n = c + SIDES[k];
    if (any(n < 0) || any(n >= int3(FLOW_SIZE))) return 0;
#ifdef BASIN
    // The air and submerged layer exchange momentum via particles, not pressure across the free surface: to air left to itself it is a floor.
    if ((c.y < 4) != (n.y < 4)) return c.y < 4 ? 0 : basin.clear.w * own;
#endif
    if (at(n).w < 0) return own;
    return pressure[flowAt(uint3(n))].x;
}

#ifdef FIRST
[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    int3 c = int3(flowCell(id.x));
    float apart = 0;
    for (uint a = 0; a < 3; a++) {
        float plus = at(c + SIDES[2 * a])[a], minus = at(c + SIDES[2 * a + 1])[a];
#ifdef BASIN
        if (a == 1 && c.y == 3) plus = at(c).y;
        if (a == 1 && c.y == 4) minus = (1 - 2 * basin.clear.w) * at(c).y;
#endif
        apart += plus - minus;
    }
    // The last frame's is a good beginning where the box has stayed.
#ifdef BASIN
    float p = basin.sun.w>0 ? 0 : 0.9*pressure[id.x].x;
#elif defined(PLUME)
    int3 had = c + plume.shift.xyz;
    float p = plume.turn.w != 0 || any(had < 0) || any(had >= int3(FLOW_SIZE)) ? 0 : pressure[flowAt(uint3(c))].x;
#else
    float p = flow.fresh != 0 || flow.moved != 0 ? 0 : 0.9 * pressure[id.x].x;
#endif
    pressure[flowAt(uint3(c))] = float2(p, 0.5 * FLOW_CELL * apart);
}
#elif defined(LAST)
[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    int3 c = int3(flowCell(id.x));
    float4 v = at(c);
    if (v.w < 0) {
        air.Store(uint3(c), float4(v.xyz, -1 - v.w));
        return;
    }
    float own = pressure[flowAt(uint3(c))].x;
    float3 slope;
    for (uint a = 0; a < 3; a++) slope[a] = beyond(c, 2 * a, own) - beyond(c, 2 * a + 1, own);
    air.Store(uint3(c), float4(v.xyz - slope * (0.5 / FLOW_CELL), v.w));
}
#else
#ifdef TURN
static const int BLACK = 1;
#else
static const int BLACK = 0;
#endif
[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    // Half as many threads as cells: each has a pair along x, and takes one of it.
    int3 c = int3(flowCell(id.x * 2));
    c.x += (c.y + c.z + BLACK) & 1;
    uint i = flowAt(uint3(c));
    float2 p = pressure[i];
    if (at(c).w < 0) return;
    float sum = 0;
    for (uint k = 0; k < 6; k++) sum += beyond(c, k, p.x);
    pressure[i].x = lerp(p.x, (sum - p.y) / 6, 1.7);
}
#endif
