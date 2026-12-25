// Empties the grains' shadows (shaders/graindraw.slang).
RWStructuredBuffer<uint> veil;

[shader("compute")]
[numthreads(256, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    veil[id.x] = 0;
}
