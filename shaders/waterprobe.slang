// The self-test's probe of the water (src/render/watertest.zig): its transmittance over given path lengths, as
// shaders/water.slang takes it.
import watermedium;

ConstantBuffer<Water> water;
StructuredBuffer<float> paths; // metres, a whole number of workgroups of them
RWStructuredBuffer<float4> results;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    results[id.x] = float4(transmittance(water, paths[id.x]), 0);
}
