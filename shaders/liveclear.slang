// Empties what shaders/livefoam.slang laid.
import live;

RWStructuredBuffer<uint2> laid;

[shader("compute")]
[numthreads(256, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    laid[id.x] = 0;
}
