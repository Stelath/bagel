// A bilateral grid (Chen, Paris and Durand 2007).
import shared;

static const int3 REGIONS = int3(48, 27, 12);
static const float DARKEST = -10;
static const float SPAN = 16.0 / 12;
static const float REGION_FIXED = 256;
static const float REGION_TINT = 6;
static const float3 LUMA = float3(0.2126, 0.7152, 0.0722);

uint regionIndex(int3 c) {
    return uint((c.z * REGIONS.y + c.y) * REGIONS.x + c.x);
}

float stops(float3 c) {
    return log2(clamp(dot(c, LUMA), 1e-5, 1e5) / 0.18);
}

float3 seen(StructuredBuffer<float4> regions, float4 eyes, float3 c, float2 uv) {
    float3 q = clamp(float3(uv * float2(REGIONS.xy), (stops(c) - DARKEST) / SPAN) - 0.5, 0, float3(REGIONS) - 1.001);
    int3 b = int3(q);
    float3 f = q - float3(b);
    float4 sum = 0;
    for (int i = 0; i < 8; i++) {
        int3 o = int3(i & 1, i >> 1 & 1, i >> 2);
        float3 w = select(o == 1, f, 1 - f);
        sum += w.x * w.y * w.z * regions[regionIndex(b + o)];
    }
    float3 found = sum.yzw / max(sum.x, 1e-4);
    float level = found.x;
    float bright = 0.8 * log2(1 + exp2(1.25 * (level - 1.2)));
    float dark = 0.8 * log2(1 + exp2(1.25 * (-level - 1.6)));
    float gain = (1 - eyes.y) * dark - (1 - eyes.x) * bright;
    float2 tint = found.yz;
    float green = log2(max((1 - LUMA.r * exp2(tint.x) - LUMA.b * exp2(tint.y)) / LUMA.g, 0.05));
    return c * exp2(gain - eyes.z * (1 - smoothstep(0, 2, level)) * float3(tint.x, green, tint.y));
}
