// The frame's regions from their sums (shaders/eyes.slang), each blended with those about it, and followed over a few
// frames so that nothing small that glitters makes a region flicker.
import shared;
import regions;

StructuredBuffer<uint> sums;
ConstantBuffer<Lens> lens;
RWStructuredBuffer<float4> followed; // how many, then times that: stops from middle grey, the light's red and blue in stops over its luminance

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= uint(REGIONS.x * REGIONS.y * REGIONS.z)) return;
    int3 c = int3(int(id.x) % REGIONS.x, int(id.x) / REGIONS.x % REGIONS.y, int(id.x) / (REGIONS.x * REGIONS.y));
    const float across[3] = { 6.0 / 16, 4.0 / 16, 1.0 / 16 };
    float4 sum = 0;
    for (int z = -1; z <= 1; z++) {
        if (c.z + z < 0 || c.z + z >= REGIONS.z) continue;
        for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
            uint i = 4 * regionIndex(int3(clamp(c.xy + int2(x, y), int2(0), REGIONS.xy - 1), c.z + z));
            sum += across[abs(x)] * across[abs(y)] * (z == 0 ? 0.5 : 0.25) * float4(uint4(sums[i], sums[i + 1], sums[i + 2], sums[i + 3]));
        }
    }
    sum /= REGION_FIXED;
    sum += sum.x * float4(0, DARKEST, -REGION_TINT, -REGION_TINT);
    followed[id.x] = lens.eyes.w < 1 ? lerp(followed[id.x], sum, lens.eyes.w) : sum;
}
