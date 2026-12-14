// The self-test's: the GPU's ground height at a list of points, for comparison with the CPU's `Ground.height`.
import heightfield;

ConstantBuffer<Terrain> terrain;
[format("r16ui")] Texture2D<uint> heights;
StructuredBuffer<float2> points; // world x and z, a whole number of workgroups of them
RWStructuredBuffer<float> results;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    results[id.x] = heightAt(heights, terrain, points[id.x]);
}
