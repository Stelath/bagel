// The self-test's checks of how other shaders bear grains and take up what lands (src/render/graintest.zig): cs_ask lays a
// square of clods a metre up in `births`; cs_take (built with TAKE) counts those that came to rest, and those of them that
// did so under where they were born.
import shared;
import grain;

static const uint SIDE = 20;
static const float APART = 0.2;
static const float RADIUS = 0.01;
float2 placeOf(uint i) { return (float2(i % SIDE, i / SIDE) - 0.5 * float(SIDE - 1)) * APART; }

#ifdef TAKE
StructuredBuffer<Landing> landings;
StructuredBuffer<uint> tally;
RWStructuredBuffer<Atomic<uint>> found;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= min(tally[TALLY_LANDINGS], MAX_LANDINGS)) return;
    Landing l = landings[id.x];
    if (l.mass <= 0) return;
    found[0].add(1);
    uint i = uint(l.mass + 0.5) - 1;
    if (i < SIDE * SIDE && all(abs(l.at.xz - placeOf(i)) < 0.1) && abs(l.at.y - RADIUS) < 0.01) found[1].add(1);
}
#else
RWStructuredBuffer<Grain> births;
RWStructuredBuffer<uint> tally;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= SIDE * SIDE) return;
    Grain g;
    float2 p = placeOf(id.x);
    g.at = float3(p.x, 1, p.y);
    g.form = formOf(RADIUS, 0, false);
    g.flight = flightOf(0, 0);
    g.seed = id.x;
    g.mass = float(id.x + 1); // which one it is, for cs_take
    births[id.x] = g;
    if (id.x == 0) tally[TALLY_BIRTHS] = SIDE * SIDE;
}
#endif
