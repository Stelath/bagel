// The noise a plume is torn by (src/render/plume.zig), once: a tile of it that repeats. x from 0 in a crease to 1 on a bulge, as
// the tops of clouds have them; yzw a push any way that nowhere draws together or apart.
import shared;
import plume;

[format("rgba16f")] WTexture3D<float4> noise;

float3 point(int3 c, int n) {
    c = ((c % n) + n) % n;
    uint2 k = uint2(c.x + 977 * c.y, c.z + 53 * n);
    return float3(hash01(k, 201), hash01(k, 202), hash01(k, 203));
}

/// One less the way to the nearest of points strewn one to a cell, `n` cells a side.
float bulges(float3 p, int n) {
    p *= float(n);
    int3 c = int3(floor(p));
    float near = 9;
    [loop] for (int k = 0; k < 27; k++) {
        int3 o = c + int3(k % 3, k / 3 % 3, k / 9) - 1;
        float3 d = float3(o) + point(o, n) - p;
        near = min(near, dot(d, d));
    }
    return 1 - saturate(sqrt(near));
}

/// The slope of smooth noise `n` cells a side, by cell.
float3 slope(float3 p, int n, uint seed) {
    p *= float(n);
    int3 i = int3(floor(p));
    float3 f = p - float3(i), u = f * f * (3 - 2 * f), du = 6 * f * (1 - f);
    float v[8];
    [unroll] for (uint k = 0; k < 8; k++) v[k] = point(i + int3(k & 1, k >> 1 & 1, k >> 2), n)[seed];
    float x = lerp(lerp(v[1] - v[0], v[3] - v[2], u.y), lerp(v[5] - v[4], v[7] - v[6], u.y), u.z) * du.x;
    float y = lerp(lerp(v[2] - v[0], v[3] - v[1], u.x), lerp(v[6] - v[4], v[7] - v[5], u.x), u.z) * du.y;
    float z = lerp(lerp(v[4] - v[0], v[5] - v[1], u.x), lerp(v[6] - v[2], v[7] - v[3], u.x), u.y) * du.z;
    return float3(x, y, z);
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    uint3 c = uint3(id.x % PLUME_NOISE, id.x / PLUME_NOISE % PLUME_NOISE, id.x / (PLUME_NOISE * PLUME_NOISE));
    float3 p = (float3(c) + 0.5) / float(PLUME_NOISE);
    float puffed = 0.55 * bulges(p, 6) + 0.3 * bulges(p, 13) + 0.15 * bulges(p, 27);
    float3 push = cross(slope(p, 5, 0), slope(p, 5, 1)) + 0.5 * cross(slope(p, 11, 0), slope(p, 11, 1)) + 0.25 * cross(slope(p, 23, 0), slope(p, 23, 1));
    noise.Store(c, float4(puffed, 2.5 * push));
}
