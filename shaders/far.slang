// Sorts one pass's far entries from shaders/select.slang into the far list by voxel draw: a counting sort, the
// counts already made by selection. Each workgroup sums the counts itself, so the pass needs no pass of its own
// before it; the first writes where each draw starts into the list's header for shaders/voxel.slang.
import shared;

ConstantBuffer<View> view;
ConstantBuffer<List> pass; // `top` is the pass: 0 for one, 1 for two
RWStructuredBuffer<Counts> counts;
StructuredBuffer<uint> retest; // as shaders/select.slang's
RWStructuredBuffer<uint> far_list; // FAR_HEADER words, then instance indices

groupshared uint starts[FAR_SLOTS];

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID, uint lane : SV_GroupIndex) {
    uint p = pass.top;
    uint first = counts[0].far_first.load();
    uint base = p == 0 ? 0 : first;
    uint n = p == 0 ? first : counts[0].far_second.load();
    if (lane == 0) {
        uint sum = base;
        for (uint s = 0; s < FAR_SLOTS; s++) {
            starts[s] = sum;
            sum += counts[0].far[p * FAR_SLOTS + s].draw.instance_count.load();
        }
    }
    GroupMemoryBarrierWithGroupSync();
    if (id.x < FAR_SLOTS) far_list[p * FAR_SLOTS + id.x] = starts[id.x];
    for (uint i = id.x; i < n; i += RETEST_THREADS) {
        uint entry = retest[2 * view.instance_total + base + i];
        uint slot = entry >> 25;
        far_list[FAR_HEADER + starts[slot] + counts[0].far[p * FAR_SLOTS + slot].cursor.add(1)] = entry & INSTANCE_MASK;
    }
}
