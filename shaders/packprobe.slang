import shared;
import pack;

StructuredBuffer<uint2> heaps;
RWStructuredBuffer<Atomic<int>> found;

[shader("compute")]
[numthreads(256, 1, 1)]
void cs_main(uint3 group : SV_GroupID, uint own : SV_GroupIndex) {
    Heap h = heapOf(heaps[group.x * PACK_IN_TILE + own]);
    int top = h.firm + int(h.loose);
    found[0].add(top);
    found[1].min(top);
    found[2].max(top);
}
