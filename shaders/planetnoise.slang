// The waves of cloud too short for planetweather.slang's maps, a volume filled once (src/render/planet.zig) that tiles on every
// side: Perlin's gradient noise with lumps of a quarter of it in red, an eighth, a sixteenth and a thirty-second in alpha, a half
// their middle and a sixth their spread.
import shared;

static const uint VOLUME = 128;

[format("rgba16f")] WTexture3D<float4> volume;

/// Three even numbers from 0 to 1 for a lattice point (Jarzynski and Olano 2020, "Hash Functions for GPU Rendering", pcg3d).
float3 scatter(uint3 v, uint salt) {
    v = (v + salt * uint3(97, 57, 131)) * 1664525u + 1013904223u;
    v.x += v.y * v.z;
    v.y += v.z * v.x;
    v.z += v.x * v.y;
    v ^= v >> 16u;
    v.x += v.y * v.z;
    v.y += v.z * v.x;
    v.z += v.x * v.y;
    return float3(v) * 2.3283064e-10;
}

/// Perlin's gradient noise, -1 to 1 at the outside.
float gradient(float3 at, uint period, uint salt) {
    float3 u = at * period;
    int3 cell = int3(floor(u));
    float3 f = u - cell;
    float3 w = f * f * f * (f * (f * 6 - 15) + 10);
    float sum = 0;
    for (int k = 0; k < 8; k++) {
        int3 o = int3(k & 1, k >> 1 & 1, k >> 2);
        float3 slope = normalize(scatter(uint3((cell + o) % int(period)), salt) - 0.5);
        float3 share = lerp(1 - w, w, float3(o));
        sum += share.x * share.y * share.z * dot(slope, f - o);
    }
    return sum;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    uint3 cell = uint3(id.x % VOLUME, id.x / VOLUME % VOLUME, id.x / (VOLUME * VOLUME));
    float3 at = (float3(cell) + 0.5) / VOLUME;
    volume.Store(cell, 0.5 + 0.87 * float4(gradient(at, 4, 1), gradient(at, 8, 2), gradient(at, 16, 3), gradient(at, 32, 4)));
}
