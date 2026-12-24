// Empties what shaders/graindraw.slang laid the last time, in the tiles it reached.
import shared;
import grain;

ConstantBuffer<Flight> flight;
RWStructuredBuffer<uint> sums;
RWStructuredBuffer<uint> reached;

[shader("compute")]
[numthreads(256, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID, uint3 group : SV_GroupID) {
    if (group.x >= flight.tiles.x * flight.tiles.y) return;
    if (flight.fresh != 0) reached[group.x] = 0;
    else if (reached[group.x] + 1 != flight.stamp) return;
    for (uint k = 0; k < GRAIN_WORDS; k++) sums[id.x * GRAIN_WORDS + k] = 0;
}
