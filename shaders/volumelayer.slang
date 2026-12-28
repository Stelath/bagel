// The self-test's check of light in a thick cloud (src/render/volumelighttest.zig): a wide flat layer of droplets, a metre thick and
// 17 optical depths, under a sun of strength one straight above. The first build fills its cells, cs_read what comes of it.
import shared;
import volume;

static const uint3 LAYER = uint3(4, 20, 4);
static const float DEPTH = 17;
/// Cells of nothing above and below, and cells a metre.
static const float OPEN = 2, FINE = float(LAYER.y) - 2 * OPEN;

#ifdef READ
RWStructuredBuffer<float> found; // what the lobes add up to over all ways, the light out of its top and its foot, that in its middle,
// and what the ground's ways gather
Texture3D<float4> many;
SamplerState clamped;

struct Layer : IVolume {
    static float thick(float3 p, float wide) { return p.y > 0 && p.y < 1 ? DEPTH : 0; }
    static float coarse(float3 p) { return thick(p, 0); }
    static float3 place(float3 p) { return float3(0.5, (p.y * FINE + OPEN) / float(LAYER.y), 0.5); }
};

float seen(float from, float way) {
    static const uint STEPS = 2000;
    float light = 0, through = 1, by = 1 / float(STEPS);
    [loop] for (uint i = 0; i < STEPS; i++) {
        float3 p = float3(0, from + way * (float(i) + 0.5) * by, 0);
        float pass = exp(-VOLUME_THROWN * Layer::thick(p, 0) * by);
        light += through * (1 - pass) * (volumeDirect(volumeLobes(way), DEPTH * (1 - p.y)) + volumeMany<Layer>(many, clamped, p, float3(0, way, 0), 1 / FINE).x);
        through *= pass;
    }
    return light;
}

[shader("compute")]
[numthreads(1, 1, 1)]
void cs_read(uint3 id : SV_DispatchThreadID) {
    float2 all = 0;
    [loop] for (uint i = 0; i < 4096; i++) all += volumeLobes((float(i) + 0.5) / 2048 - 1) * (2 * PI / 2048);
    found[0] = all.x;
    found[1] = all.y;
    found[2] = seen(1, -1);
    found[3] = seen(0, 1);
    found[4] = many.SampleLevel(clamped, Layer::place(float3(0, 0.5, 0)), 0).x;
    float gathered = 0, share;
    [loop] for (uint k = 0; k < VOLUME_WAYS; k++) {
        float high = volumeWay(k, share).y;
        gathered += share * high;
    }
    found[5] = gathered;
}
#else
[format("rgba16f")] WTexture3D<float4> cells;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    uint3 c = uint3(id.x % LAYER.x, id.x / LAYER.x % LAYER.y, id.x / (LAYER.x * LAYER.y));
    float down = 1 - (float(c.y) + 0.5 - OPEN) / FINE, takes = VOLUME_EVEN * DEPTH;
    cells.Store(c, down > 0 && down < 1 ? float4(float3(takes * exp(-takes * down)), takes) : 0);
}
#endif
