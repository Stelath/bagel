// The self-test's probe of the water (src/render/watertest.zig): its transmittance over given path lengths, as
// shaders/water.slang takes it.
import watermedium;
import live;
import seawaves;

ConstantBuffer<Water> water;
StructuredBuffer<float> paths; // metres, a whole number of workgroups of them
RWStructuredBuffer<float4> results;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    // A ramp from dry ground to 31 mm of water, in the spare channel.
    float h = float(id.x % 32) * 0.001;
    results[id.x] = float4(transmittance(water, paths[id.x]), id.x < 32 ? drawnDepth(h, LIVE_THIN) : coveredBy(h));
    if (id.x == 3) results[id.x].rgb = windSlopes(float2(10, 0));
    if (id.x == 4) results[id.x].rgb = windSlopes(float2(0, 10));
    if (id.x == 6) results[id.x].x = drawnDepth(0, 0);
    if (id.x == 5) results[id.x].xy = liveLean(float2(6, -6), 0.2, 0.125);
}
