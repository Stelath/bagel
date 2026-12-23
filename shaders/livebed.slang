// The ground under the live water's window (src/render/live.zig), and the weight of the water that falls into it, a cell
// at a time whenever the window has moved.
import heightfield;
import live;

ConstantBuffer<Live> live;
ConstantBuffer<Terrain> terrain;
[format("r16ui")] Texture2D<uint> heights;
Texture2D<float4> still; // shaders/livestep.slang's, as is
RWStructuredBuffer<float> bed;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    float2 xz = live.corner + (float2(float(id.x % LIVE_SIDE), float(id.x / LIVE_SIDE)) + 0.5) * live.cell;
    float4 stream = still.Load(int3(int(id.x % LIVE_SIDE), int(id.x / LIVE_SIDE), 0));
    float level = stream.w > 0 ? stream.x + live.level : live.map.z;
    bed[id.x] = max(heightAt(heights, terrain, xz), level - LIVE_DEEPEST);
    for (uint p = 0; p < live.posts; p++) {
        if (distance(xz, live.post[p].xy) < max(live.post[p].z, 0.71 * live.cell)) bed[id.x] = LIVE_POST;
    }
    float weight = 0;
    for (uint i = 0; i < live.pours; i++) {
        float2 d = (xz - live.pour[i].xy) / max(live.pour[i].z, 1.5 * live.cell);
        weight += live.pour[i].w * exp(-dot(d, d));
    }
    bed[LIVE_SIDE * LIVE_SIDE + id.x] = weight;
}
