// Sums up the frame's regions (shaders/regions.slang) before the anti-aliasing, from every fourth pixel each way: how
// many there are, how bright, and the colour of the light on what they show, which the indirect light knows.
// Each entry point uses a prefix of the bindings, as WebGPU's automatic layouts need.
import shared;
import regions;

RWStructuredBuffer<Atomic<uint>> sums; // four to a region, in 1 / REGION_FIXED
ConstantBuffer<Tone> tone;
StructuredBuffer<float> adapted;
Texture2D<float4> scene;
ConstantBuffer<Gi> gi;
Texture2D<float4> gi_light;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_clear(uint3 id : SV_DispatchThreadID) {
    if (id.x < 4 * uint(REGIONS.x * REGIONS.y * REGIONS.z)) sums[id.x].store(0);
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_sum(uint3 id : SV_DispatchThreadID) {
    uint2 size;
    scene.GetDimensions(size.x, size.y);
    uint columns = (size.x + 1) / 4;
    uint2 px = 4 * uint2(id.x % columns, id.x / columns) + 2;
    if (any(px >= size)) return;
    float3 c = scene.Load(int3(px, 0)).rgb * (tone.exposure * exp2(-adapted[0]));
    if (any(isnan(c))) return;
    float level = stops(c);
    float2 tint = 0;
    if (gi.on != 0) {
        float4 light = gi_light.Load(int3(min(px / max(gi.factor, 1), uint2(gi.size) - 1), 0));
        // The sky has no surface and keeps its colour.
        float y = dot(light.rgb, LUMA);
        if (abs(light.a) < 60000 && y > 0) tint = clamp(log2(max(light.rb, 1e-6 * y) / y), -REGION_TINT, REGION_TINT);
    }
    int3 at = clamp(int3(int2(px * uint2(REGIONS.xy) / size), int((level - DARKEST) / SPAN)), int3(0), REGIONS - 1);
    uint i = 4 * regionIndex(at);
    sums[i].add(uint(REGION_FIXED));
    sums[i + 1].add(uint(clamp(level - DARKEST, 0, 32) * REGION_FIXED));
    sums[i + 2].add(uint((tint.x + REGION_TINT) * REGION_FIXED));
    sums[i + 3].add(uint((tint.y + REGION_TINT) * REGION_FIXED));
}
