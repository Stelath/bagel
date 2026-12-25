// The shape of loose ground as it is drawn, of the tiles that woke, and what the coarse square keeps of them
// (src/render/pack.zig). With CLEAR the coarse square from nothing.
import shared;
import pack;

#ifdef CLEAR
[format("rgba16f")] WTexture2D<float4> farther;

[shader("compute")]
[numthreads(256, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    farther.Store(uint2(id.x % uint(PACK_SIDE), id.x / uint(PACK_SIDE)), 0);
}
#else
StructuredBuffer<int2> places;
StructuredBuffer<uint> list;
StructuredBuffer<uint2> heaps;
[format("rgba16f")] WTexture2D<float4> shape; // as `Lie`: height, churned, pressed, loose
[format("rgba16f")] WTexture2D<float4> farther; // height, churned, pressed, `farTag`

[shader("compute")]
[numthreads(256, 1, 1)]
void cs_main(uint3 group : SV_GroupID, uint own : SV_GroupIndex) {
    uint slot = list[group.x] & 0xffff;
    int2 cell = places[slot] * PACK_TILE + int2(int(own & 15), int(own >> 4));
    uint i = slot * PACK_IN_TILE + own;
    Heap h = heapOf(heaps[i]);
    // Drawn smoothed over its neighbours: a wall that crosses the cells aslant would show them as teeth.
    float drawn = 0;
    [unroll] for (uint n = 0; n < 9; n++) {
        int2 by = int2(int(n % 3), int(n / 3)) - 1;
        int2 k = cell + by;
        Heap o = h;
        if (all(places[slotAt(k)] == k >> 4)) o = heapOf(heaps[heapAt(k)]);
        drawn += float(o.firm + int(o.loose)) * PACK_UNIT / float(4 << (abs(by.x) + abs(by.y)));
    }
    shape.Store(uint2(cell & (PACK_SIDE - 1)), float4(drawn, h.churned, h.pressed, float(h.loose) * PACK_UNIT));
    if (((own | own >> 4) & 3) != 0) return;
    float3 sum = 0;
    [unroll] for (uint k = 0; k < 16; k++) {
        Heap o = heapOf(heaps[i + (k & 3) + (k >> 2) * 16]);
        sum += float3(float(o.firm + int(o.loose)) * PACK_UNIT, o.churned, o.pressed) / 16;
    }
    int2 far = cell >> 2;
    farther.Store(uint2(far & (PACK_SIDE - 1)), float4(sum, farTag(far)));
}
#endif
