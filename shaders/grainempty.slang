// Counts from nothing again: births asked for have been born (shaders/grainborn.slang), and landings are this frame's.
import shared;
import grain;

ConstantBuffer<Flight> flight;
RWStructuredBuffer<uint> tally;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    if (id.x < TALLY_HEADS || ((flight.fresh & 1) != 0 && id.x < TALLY_HEADS + GRAIN_KINDS)) tally[id.x] = id.x == TALLY_TILES + 1 || id.x == TALLY_TILES + 2 ? 1 : 0;
}
