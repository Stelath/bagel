import shared;

ConstantBuffer<View> view;
ConstantBuffer<List> pass;
RWStructuredBuffer<Counts> counts;
StructuredBuffer<uint> retest;
RWStructuredBuffer<uint> far_list;

groupshared uint starts[FAR_SLOTS];

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID, uint lane : SV_GroupIndex) {
    uint p = pass.top;
    uint first = counts[0].far_first.load();
    uint base = p == 0 ? 0 : first;
    uint n = p == 0 ? first : counts[0].far_second.load();
    if (lane == 0) {
        if (id.x == 0) {
            for (uint l = 0; l < 4; l++) {
                uint c = counts[0].lists[p * 4 + l].draw.instance_count.load();
                uint y = c > 0 ? (c + 65534u) / 65535u : 1u;
                uint x = y > 1u ? 65535u : c;
                counts[0].mesh[p * 4 + l] = uint4(x, y, 1, 0);
            }
        }
        uint sum = 0;
        uint splats = 0;
        for (uint s = 0; s < (p + 1) * FAR_SLOTS; s++) {
            if (s % FAR_SLOTS >= pass.far_slots) {
                if (id.x == 0 && s >= p * FAR_SLOTS) far_list[2 * FAR_SLOTS + s] = splats;
                continue;
            }
            uint cnt = counts[0].far[s].draw.instance_count.load();
            uint recs = counts[0].far[s].draw.index_count / 3;
            if (s >= p * FAR_SLOTS) {
                starts[s % FAR_SLOTS] = sum;
                if (id.x == 0) {
                    far_list[s] = sum;
                    far_list[2 * FAR_SLOTS + s] = splats;
                    uint groups = (cnt * recs + 63u) / 64u;
                    uint gy = groups > 0 ? (groups + 65534u) / 65535u : 1u;
                    uint gx = gy > 1u ? 65535u : groups;
                    counts[0].far_mesh[s] = uint4(gx, gy, 1, 0);
                }
            }
            sum += cnt;
            splats += cnt * recs;
        }
    }
    GroupMemoryBarrierWithGroupSync();
    for (uint i = id.x; i < n; i += RETEST_THREADS) {
        uint entry = retest[view.instance_total + base + i];
        uint slot = entry >> SLOT_BIT;
        far_list[FAR_HEADER + starts[slot] + counts[0].far[p * FAR_SLOTS + slot].cursor.add(1)] = entry & INSTANCE_MASK;
    }
}
