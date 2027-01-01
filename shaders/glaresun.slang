import shared;

ConstantBuffer<Lens> lens;
Texture2D<float4> scene;
Texture2D<float> depth;
RWStructuredBuffer<float> seen;

static const uint SAMPLES = 32;

[shader("compute")]
[numthreads(1, 1, 1)]
void cs_main() {
    float2 size;
    scene.GetDimensions(size.x, size.y);
    float sum = 0;
    for (uint i = 0; i < SAMPLES; i++) {
        float angle = i * 2.39996323;
        float2 uv = lens.sun_at.xy + lens.sun_at.zw * 0.85 * sqrt((i + 0.5) / SAMPLES) * float2(cos(angle), sin(angle));
        int3 p = int3(clamp(int2(floor(uv * size)), int2(0), int2(size) - 1), 0);
        if (all(uv >= 0) && all(uv < 1)) {
            sum += saturate(dot(scene.Load(p).rgb, float3(0.2126, 0.7152, 0.0722)) / lens.sun.w);
        } else {
            sum += depth.Load(p) == 0 ? lens.sun_glare.w : 0;
        }
    }
    sum /= SAMPLES;
    seen[0] = isnan(sum) ? seen[0] : lerp(seen[0], sum, lens.sun_rate);
}
