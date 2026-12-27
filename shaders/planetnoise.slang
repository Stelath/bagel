// The volume the clouds of planet.slang are cut from, filled once (src/render/planet.zig) and tiling on every side: red
// billows, rounded lobes in three sizes; green finer ones; blue and alpha two soft fractal noises. All about 0 to 1, their
// middle at a half.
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

/// As clouds.zig's `billows`: 1 at the points of a jittered lattice of `period` cells, falling away from the nearest.
float billows(float3 at, uint period, uint salt) {
    float3 u = at * period;
    int3 cell = int3(floor(u));
    float nearest = 9;
    for (int k = 0; k < 27; k++) {
        int3 o = int3(k % 3, k / 3 % 3, k / 9) - 1;
        float3 d = o + scatter(uint3((cell + o + int(period)) % int(period)), salt) - (u - cell);
        nearest = min(nearest, dot(d, d));
    }
    return 1 - sqrt(nearest);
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

/// Four octaves of it from `period` cells across, each half the last.
float soft(float3 at, uint period, uint salt) {
    float sum = 0;
    for (uint i = 0; i < 4; i++) sum += gradient(at, period << i, salt + i) * exp2(-float(i));
    return saturate(0.5 + 0.8 * sum);
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    uint3 cell = uint3(id.x % VOLUME, id.x / VOLUME % VOLUME, id.x / (VOLUME * VOLUME));
    float3 at = (float3(cell) + 0.5) / VOLUME;
    float coarse = 0.625 * billows(at, 4, 1) + 0.25 * billows(at, 9, 2) + 0.125 * billows(at, 18, 3);
    float fine = 0.625 * billows(at, 10, 4) + 0.25 * billows(at, 21, 5) + 0.125 * billows(at, 42, 6);
    volume.Store(cell, float4(saturate(coarse), saturate(fine), soft(at, 4, 11), soft(at, 4, 21)));
}
