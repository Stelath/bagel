// Which tiles of loose ground wake (src/render/pack.zig): those that come into the square, those a solid is about to touch,
// and those that still move. With LIST, those and their neighbours make the list the other shaders go through.
import shared;
import grain;
import pack;

ConstantBuffer<Pack> pack;
#ifdef LIST
StructuredBuffer<uint> stirred;
RWStructuredBuffer<uint> runs; // of a slot, 0 or one over its place in the list
RWStructuredBuffer<uint> list; // slots, the top bit for one new to the square
RWStructuredBuffer<Atomic<uint>> args;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    int2 at = int2(int(id.x) % PACK_TILES, int(id.x) / PACK_TILES);
    uint slot = slotOf(pack.corner + at);
    uint own = stirred[slot];
    bool wakes = own != 0;
    [unroll] for (int k = 0; k < 9; k++) {
        int2 n = at + int2(k % 3, k / 3) - 1;
        if (all(n >= 0) && all(n < PACK_TILES)) wakes = wakes || (stirred[slotOf(pack.corner + n)] & 1) != 0;
    }
    runs[slot] = 0;
    if (!wakes) return;
    uint n = args[0].add(1);
    list[n] = slot | (own & 2) << 30;
    runs[slot] = n + 1;
}
#else
Texture2D<float> heights;
StructuredBuffer<GrainSolid> solids;
RWStructuredBuffer<int2> places; // the tile of the world each slot holds
RWStructuredBuffer<uint> lively; // the frame until which a slot moves
RWStructuredBuffer<uint> stirred; // bit 0 moves, bit 1 new to the square
RWStructuredBuffer<uint> fallen;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    int2 tile = pack.corner + int2(int(id.x) % PACK_TILES, int(id.x) / PACK_TILES);
    uint slot = slotOf(tile);
    bool comes = pack.fresh != 0 || any(places[slot] != tile);
    places[slot] = tile;
    if (comes) {
        lively[slot] = 0;
        // Now, before others of this frame throw onto it.
        for (uint k = 0; k < PACK_IN_TILE; k++) fallen[slot * PACK_IN_TILE + k] = 0;
    }
    float side = PACK_CELL * float(PACK_TILE);
    float2 middle = (float2(tile) + 0.5) * side;
    for (uint i = 0; i < pack.solids; i++) {
        GrainSolid s = solids[i];
        float3 swept = s.velocity.xyz * pack.seconds;
        float3 at = s.at.xyz - 0.5 * swept;
        float3 reach = abs(rotate(s.turn, float3(s.half.x, 0, 0))) + abs(rotate(s.turn, float3(0, s.half.y, 0))) + abs(rotate(s.turn, float3(0, 0, s.half.z))) + s.at.w + 0.12 + 0.5 * abs(swept);
        if (any(abs(middle - at.xz) > reach.xz + 0.5 * side)) continue;
        // What is piled up stands higher than what was laid.
        if (at.y - reach.y < laidAt(heights, pack, middle).x + 0.6) lively[slot] = max(lively[slot], pack.frame + 2);
    }
    stirred[slot] = (lively[slot] >= pack.frame ? 1 : 0) | (comes ? 2 : 0);
}
#endif
