// The self-test's probe of the wind (src/render/windtest.zig): the fastest that `windOffset` moves any of many points from
// one frame to the next, as a share of what `windSpeed` says, and the farthest it moves one, as a share of `windReach`.
import shared;

RWStructuredBuffer<float> results; // a whole number of workgroups of pairs, speed and reach: in turn the bend's, the boughs' and the leaves'

static const float STRENGTH = 2; // 20 m/s, as the test's other checks
static const float STEP = 1.0 / 60;

/// The wind along x, `scroll` metres and `clock` of a round in, as src/render/wind.zig gives it, with the eye so near that all of it shows.
Wind windOf(float scroll, float clock) {
    Wind w = { float4(1, STRENGTH, 0, 0), float4(scroll, 0, frac(clock), 0), float4(0, 0, 0, 1e9) };
    return w;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    float4 r = 0;
    r[id.x % 3] = 1;
    float2 most = 0;
    for (uint n = 0; n < 512; n++) {
        float x[11];
        for (uint k = 0; k < 11; k++) x[k] = hash01(uint2(id.x, n), k);
        // A point in a crown 15 m high and 16 wide, on a leaf that turns near it, on a twig that does within a metre, and on a bough
        // whose foot is within four or, for every other one, on none that is known.
        float3 m = float3(16 * x[0] - 8, 0.5 + 14.5 * x[1], 16 * x[2] - 8);
        uint2 kind = uint2(id.x + n, n / 4) & 3;
        Feet feet = { m + 0.1 * (float3(x[4], x[5], x[3]) - 0.5), float4(m + float3(x[3], x[4], x[5]) - 0.5, LIMB_LONG[kind.x]),
            (n & 1) != 0 ? 0 : float4(m + 4 * (float3(x[5], x[3], x[4]) - 0.5), LIMB_LONG[kind.y]), uint3(n + 1, 3 * n, 7 * n), kind, (n & 1) != 0 };
        float3 base = float3(GUST_CELL * GUST_PERIOD * x[6], 0, GUST_CELL * GUST_PERIOD * x[7]);
        float scroll = GUST_CELL * GUST_PERIOD * x[8];
        Wind last = windOf(scroll, x[9]);
        Wind now = windOf(scroll + 10 * STRENGTH * STEP, x[9] + STEP / 64);
        float4 turn = float4(0, sin(PI * x[10]), 0, cos(PI * x[10]));
        float3 there = windOffset(now, windAt(now, base, r.x), r, turn, 1, m, feet);
        float3 moved = there - windOffset(last, windAt(last, base, r.x), r, turn, 1, m, feet);
        most = max(most, float2(length(moved) / STEP / windSpeed(STRENGTH, r, m.y), length(there) / windReach(STRENGTH, float4(r.x, 0, r.yz), m.y)));
    }
    results[2 * id.x] = most.x;
    results[2 * id.x + 1] = most.y;
}
