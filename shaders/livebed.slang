// The ground under the live water's window (src/render/live.zig), and the weight of the water that falls into it, a cell
// at a time whenever the window has moved.
import heightfield;
import live;

ConstantBuffer<Live> live;
ConstantBuffer<Terrain> terrain;
[format("r16ui")] Texture2D<uint> heights;
RWStructuredBuffer<float> bed; // shaders/livestep.slang's

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    float2 xz = live.corner + (float2(float(id.x % LIVE_SIDE), float(id.x / LIVE_SIDE)) + 0.5) * live.cell;
    bed[id.x] = heightAt(heights, terrain, xz);
    float weight = 0;
    for (uint i = 0; i < live.pours; i++) {
        float2 d = (xz - live.pour[i].xy) / max(live.pour[i].z, 1.5 * live.cell);
        weight += live.pour[i].w * exp(-dot(d, d));
    }
    bed[LIVE_SIDE * LIVE_SIDE + id.x] = weight;
}
