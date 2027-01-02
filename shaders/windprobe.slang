import shared;

RWStructuredBuffer<float> results;
ConstantBuffer<View> view;
ConstantBuffer<Wind> last_wind;
StructuredBuffer<Instance> instances;

static const float STRENGTH = 2;
static const float STEP = 1.0 / 60;

Wind windOf(float scroll, float clock) {
    Wind w = { float4(1, STRENGTH, 0, 0), float4(scroll, 0, frac(clock), 0), float4(0, 0, 0, 1e9) };
    return w;
}

float apart(Wind w, float4 r, float3 m, Feet feet) {
    if (w.field.w == 0 || w.field.y == 0) return 1e9;
    Wind alone = w;
    alone.field.w = 0;
    float4 turn = instances[0].rotation;
    return distance(windOffset(w, instances, windStood(w, instances, 0, r.x), r, turn, 1, m, feet),
        windOffset(alone, instances, windStood(alone, instances, 0, r.x), r, turn, 1, m, feet));
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    bool low = id.x % 4 == 3;
    float4 r = low ? float4(125, 1, 0, 0) : 0;
    if (!low) r[id.x % 4] = 1;
    float3 most = 0;
    for (uint n = 0; n < 512; n++) {
        float x[11];
        for (uint k = 0; k < 11; k++) x[k] = hash01(uint2(id.x, n), k);
        float3 m = float3(16 * x[0] - 8, 0.5 + 14.5 * x[1], 16 * x[2] - 8) * (low ? 0.1 : 1);
        uint2 kind = uint2(id.x + n, n / 4) & 3;
        Feet feet = { m + 0.1 * (float3(x[4], x[5], x[3]) - 0.5), float4(m + float3(x[3], x[4], x[5]) - 0.5, LIMB_LONG[kind.x]),
            (n & 1) != 0 ? 0 : float4(m + 4 * (float3(x[5], x[3], x[4]) - 0.5), LIMB_LONG[kind.y]), uint3(n + 1, 3 * n, 7 * n), kind, (n & 1) != 0 };
        float3 base = float3(GUST_CELL * GUST_PERIOD * x[6], 0, GUST_CELL * GUST_PERIOD * x[7]);
        float scroll = GUST_CELL * GUST_PERIOD * x[8];
        Wind last = windOf(scroll, x[9]);
        Wind now = windOf(scroll + 10 * STRENGTH * STEP, x[9] + STEP / 64);
        float4 turn = float4(0, sin(PI * x[10]), 0, cos(PI * x[10]));
        float3 there = windOffset(now, instances, windAt(now, base, r.x), r, turn, 1, m, feet);
        float3 moved = there - windOffset(last, instances, windAt(last, base, r.x), r, turn, 1, m, feet);
        float3 far = farOffset(now, instances, windAt(now, base, r.x), r, m, m);
        float3 far_moved = far - farOffset(last, instances, windAt(last, base, r.x), r, m, m);
        most = max(most, float3(max(length(moved), length(far_moved)) / STEP / windSpeed(STRENGTH, r, m.y), max(length(there), length(far)) / windReach(STRENGTH, float4(r.x, 0, r.yz), m.y),
            max(apart(view.wind, r, m, feet), apart(last_wind, r, m, feet))));
    }
    for (int k = 0; k < 3; k++) results[3 * id.x + k] = most[k];
}
