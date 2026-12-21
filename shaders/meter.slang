// The exposure meter (src/render/meter.zig): how many EV below open ground the frame's light sits, at the exposure
// the sky's meter gives, followed over frames for the tone pass to lift by.
import shared;

ConstantBuffer<Tone> tone;
Texture2D<float4> scene;
RWStructuredBuffer<float> adapted;

static const uint THREADS = 256;
static const uint2 GRID = uint2(64, 32);
/// The mean log2 luminance after exposure of a frame of open ground under the sky's meter: the forest's views from
/// the air and the hilltop read -3.5 to -4.3 at noon and 07:00, and are left as the sky's meter has them.
static const float OPEN_LOG = -4.5;
/// The most the exposure follows a dark scene, in EV.
static const float MOST_EV = 3;

groupshared float sums[THREADS];

[shader("compute")]
[numthreads(THREADS, 1, 1)]
void cs_meter(uint3 id : SV_GroupThreadID) {
    uint2 size;
    scene.GetDimensions(size.x, size.y);
    float sum = 0;
    for (uint i = id.x; i < GRID.x * GRID.y; i += THREADS) {
        uint2 px = (uint2(i % GRID.x, i / GRID.x) * 2 + 1) * size / (GRID * 2);
        float l = dot(scene.Load(int3(px, 0)).rgb, float3(0.2126, 0.7152, 0.0722)) * tone.exposure;
        sum += log2(clamp(isnan(l) ? 0 : l, 1e-5, 1e5));
    }
    sums[id.x] = sum;
    GroupMemoryBarrierWithGroupSync();
    for (uint s = THREADS / 2; s > 0; s >>= 1) {
        if (id.x < s) sums[id.x] += sums[id.x + s];
        GroupMemoryBarrierWithGroupSync();
    }
    if (id.x == 0) {
        // Keep the detail curve's shaded midtones above its steeper toe.
        float target = tone.curve == 3 ? -3.35 : OPEN_LOG;
        // It closes too, by less, when bright cloud fills the frame.
        float under = clamp(sums[0] / (GRID.x * GRID.y) - target, -MOST_EV, tone.curve == 3 ? 0.8 : 0) * tone.follow;
        adapted[0] = lerp(adapted[0], under, tone.rate);
    }
}
