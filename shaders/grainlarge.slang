// The grains many pixels wide that shaders/graindraw.slang lit, each in tiles, a group to one: with FRONT the way to the
// nearest solid thing in each pixel, and then what lies there of it.
import shared;
import grain;

ConstantBuffer<Flight> flight;
ConstantBuffer<View> view;
Texture2D<float> depth;
StructuredBuffer<LargeGrain> large;
StructuredBuffer<uint2> large_tiles;
RWStructuredBuffer<Atomic<uint>> tally;
RWStructuredBuffer<Atomic<uint>> sums;
#ifndef FRONT
RWStructuredBuffer<uint> reached;
#endif

[shader("compute")]
[numthreads(256, 1, 1)]
void cs_main(uint3 group : SV_GroupID, uint own : SV_GroupIndex) {
    if (group.x >= min(tally[TALLY_TILES].load(), MAX_LARGE_TILES)) return;
    uint2 it = large_tiles[group.x];
    if (it.x >= MAX_LARGE) return;
    LargeGrain g = large[it.x];
    uint2 px = uint2(it.y % flight.tiles.x, it.y / flight.tiles.x) * GRAIN_TILE + uint2(own % GRAIN_TILE, own / GRAIN_TILE);
    float2 p = float2(px) + 0.5;
    if (any(p >= view.size)) return;
    float2 q;
    float hidden = g.size.w * hides(p, g.way.xy, g.way.zw, g.size.x, q);
    if (hidden <= 0.002) return;
    float d = depth.Load(int3(int2(p * flight.scene / view.size), 0));
    if (d > 0) hidden *= saturate(1.5 + (view.near / d - 1 / g.size.y) / (g.size.z + 0.002 / g.size.y));
    float4 lump = lumpAt(g, q * float2(1, -1));
    hidden *= lump.a;
    if (hidden <= 0.002) return;
    uint i = sumAt(px, flight.tiles);
#ifdef FRONT
    if (hidden > 0.5) sums[i + 4].max(asuint(g.size.y));
#else
    if (g.size.y * 1.002 < asfloat(sums[i + 4].load())) return;
    uint t = uint(-log(1 - min(hidden, 0.996)) * THICK_UNIT);
    uint3 l = uint3(min(lump.rgb, 400) * (float(t) / THICK_UNIT * LIGHT_UNIT));
    reached[it.y] = flight.stamp;
    sums[i].add(t);
    sums[i + 1].add(l.r);
    sums[i + 2].add(l.g);
    sums[i + 3].add(l.b);
#endif
}
