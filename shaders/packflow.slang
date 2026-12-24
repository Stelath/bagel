// Loose ground slides where it lies too steep, and settled walls crumble (src/render/pack.zig): first what each cell sends to its four
// neighbours, and with MOVE the sums. What leaves one is what reaches the other, to the unit.
import shared;
import pack;

ConstantBuffer<Pack> pack;
Texture2D<float> heights;
StructuredBuffer<int2> places;
StructuredBuffer<uint> list;
StructuredBuffer<uint> runs;
#ifdef MOVE
StructuredBuffer<uint4> flows;
RWStructuredBuffer<uint2> heaps;
#else
StructuredBuffer<uint2> heaps;
RWStructuredBuffer<uint4> flows; // xy to its neighbours at `WAYS`, 16 bits each, z what crumbles
RWStructuredBuffer<Atomic<uint>> lively;
#endif

static const int2 WAYS[4] = { int2(1, 0), int2(-1, 0), int2(0, 1), int2(0, -1) };

/// The place in the list of the tile that holds `cell`, or `PACK_MOVING` where it is not there.
uint placeOf(int2 cell) {
    return inSquare(pack, cell) ? min(runs[slotAt(cell)] - 1, PACK_MOVING) : PACK_MOVING;
}

[shader("compute")]
[numthreads(256, 1, 1)]
void cs_main(uint3 group : SV_GroupID, uint own : SV_GroupIndex) {
    if (group.x >= PACK_MOVING) return;
    uint slot = list[group.x] & 0xffff;
    int2 cell = places[slot] * PACK_TILE + int2(int(own & 15), int(own >> 4));
    uint i = slot * PACK_IN_TILE + own;
    uint f = group.x * PACK_IN_TILE + own;
    Heap h = heapOf(heaps[i]);
#ifdef MOVE
    uint4 mine = flows[f];
    uint gone = (mine.x & 0xffff) + (mine.x >> 16) + (mine.y & 0xffff) + (mine.y >> 16);
    uint come = 0;
    [unroll] for (uint k = 0; k < 4; k++) {
        int2 n = cell + WAYS[k];
        uint at = placeOf(n);
        if (at >= PACK_MOVING) continue;
        uint2 v = flows[at * PACK_IN_TILE + uint((n.y & 15) * 16 + (n.x & 15))].xy;
        uint back = k ^ 1;
        come += (back < 2 ? v.x : v.y) >> (16 * (back & 1)) & 0xffff;
    }
    if (gone + come + mine.z == 0) return;
    h.loose = h.loose + come + mine.z - gone;
    h.firm -= int(mine.z);
    h.churned = lerp(h.churned, 1, saturate(float(come + mine.z) / 64));
    h.pressed *= 1 - saturate(float(come + mine.z) / 64);
    heaps[i] = packHeap(h);
#else
    float2 slope = laidAt(heights, pack, (float2(cell) + 0.5) * pack.cell).yz;
    float top = float(h.firm + int(h.loose));
    float out_[4];
    float total = 0;
    float steepest = 0;
    [unroll] for (uint k = 0; k < 4; k++) {
        out_[k] = 0;
        int2 n = cell + WAYS[k];
        if (placeOf(n) >= PACK_MOVING) continue;
        Heap o = heapOf(heaps[heapAt(n)]);
        float drop = top - float(o.firm + int(o.loose)) - dot(slope, float2(WAYS[k])) * (pack.cell / PACK_UNIT);
        steepest = max(steepest, drop);
        out_[k] = max(drop - pack.ways.x * (pack.cell / PACK_UNIT), 0) * 0.22;
        total += out_[k];
    }
    float scale = min(1, float(h.loose) / max(total, 1));
    uint4 whole = uint4(uint(out_[0] * scale), uint(out_[1] * scale), uint(out_[2] * scale), uint(out_[3] * scale));
    // What was pressed stands steeper.
    uint falls = uint(max(steepest - pack.ways.y * (pack.cell / PACK_UNIT) * (1 + 3 * h.pressed), 0) * 0.2);
    flows[f] = uint4(whole.x | whole.y << 16, whole.z | whole.w << 16, min(falls, 65535 - h.loose), 0);
    if (falls > 2 || any(whole > 2)) lively[slot].max(pack.frame + 12);
#endif
}
