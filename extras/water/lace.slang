import shared;
import live;
import livelip;
import froth;

ConstantBuffer<Live> live;
StructuredBuffer<LiveCell> cells;
Texture2D<float4> drift;
Texture2D<float4> before;
SamplerState clamped;
SamplerState wrapped;

static const float3 BOIL = float3(0.95, 0.4, 0.17);
static const float3 PARTS = float3(0.17, 0.14, 0.08);
static const float3 SWIRL = float3(1.7, 0.7, 0.28);
static const float3 TURNS = float3(0.2, 0.15, 0.11);
static const float FRESH = 7;
static const float DRAINED = 1.7;

float lacePass() { return float(foamSteps(live)) * live.step; }

float2 outward(float2 p, float t, uint salt) {
    int2 at = int2(floor(p));
    float near = 9, next = 9;
    float2 way = 0;
    [loop] for (int c = 0; c < 9; c++) {
        int2 cell = at + int2(c % 3, c / 3) - 1;
        float2 lot = float2(hashCell(cell, 4096, salt), hashCell(cell, 4096, salt + 1));
        float2 off = p - float2(cell) - 0.5 - 0.36 * sin(2 * PI * (lot + t * (0.5 + lot.yx)));
        float d = dot(off, off);
        if (d < near) {
            next = near;
            near = d;
            way = off;
        } else next = min(next, d);
    }
    near = sqrt(near);
    return way / max(near, 0.12) * saturate(1.6 * (sqrt(next) - near));
}

float2 swirling(float2 p, uint salt) {
    static const float E = 0.08;
    return float2(valueNoise(p + float2(0, E), 4096) - valueNoise(p - float2(0, E), 4096), valueNoise(p - float2(E, 0), 4096) - valueNoise(p + float2(E, 0), 4096)) / (2 * E);
}

float2 stirred(float2 rest, float t) {
    float2 o = 0;
    [unroll] for (uint i = 0; i < 3; i++) {
        o += PARTS[i] * outward(rest / BOIL[i], t * 0.1 / BOIL[i], 110 + 2 * i);
        o += TURNS[i] * swirling(rest / SWIRL[i] + 0.06 * t * float2(i == 1 ? -1 : 1, i == 2 ? -1 : 1) / SWIRL[i] + 31 * float(i), i);
    }
    return o;
}

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_drift(float4 position : SV_Position) : SV_Target {
    int2 c = int2(position.xy);
    LiveCell own = cells[liveAt(c, live.side)];
    float3 sum = 0;
    float deep = 0;
    [unroll] for (int k = 0; k < 9; k++) {
        int2 off = int2(k % 3, k / 3) - 1;
        float w = 0.0625 * float((2 - abs(off.x)) * (2 - abs(off.y)));
        LiveCell n = cells[liveAt(clamp(c + off, 0, int(live.side) - 1), live.side)];
        deep += w * n.h;
        if (n.h > LIVE_THIN) sum += w * float3(n.qx / n.h, n.qz / n.h, 1);
    }
    if (own.damp <= 0) return float4(0, 0, 0, 30);
    float wet = smoothstep(0.0003, 0.006, deep);
    float left = lerp(1.5, 0.07, smoothstep(0.03, 0.4, own.film));
    if (wet <= 0) return float4(0, 0, 0, -left);
    float t = fmod(live.shore.x, 4096);
    float2 xz = live.corner + position.xy * live.cell;
    float first = frothShare(live.shore.x, valueNoise(xz / 1.7, 4096));
    float2 a = xz - own.net_a, b = xz - own.net_b;
    float2 near = first > 0.5 ? a : b;
    float2 u = (0.75 + 0.5 * valueNoise(near / 0.27 + 13, 4096) + 0.35 * valueNoise(near / 0.11 + 17, 4096)) * sum.xy / max(sum.z, 1e-3);
    float beaten = (0.08 + smoothstep(0.02, 0.6, own.foam)) * smoothstep(0.01, 0.09, deep);
    if (beaten > 0) u += beaten * ((first > 0 ? first * stirred(a, t) : 0) + (first < 1 ? (1 - first) * stirred(b, t) : 0));
    float lumps = 0.5 * valueNoise(near / 0.45 + 7, 4096) + 0.5 * valueNoise(near / 0.13 + 3, 4096);
    float source = 12 * smoothstep(0.08, 0.5, own.air) * lerp(0.05, 1, rolledOver(own.curl)) * smoothstep(0.25, 0.75, lumps + 0.3 * own.air);
    return float4(wet * u, source, lerp(left, lerp(0.05, 0.2, smoothstep(0.1, 0.8, deep)), wet));
}

float textureSide(Texture2D<float4> map) {
    float side;
    map.GetDimensions(side, side);
    return side;
}

float2 placeOf(float2 position) {
    return live.corner + frac(position / textureSide(before) - live.corner / LIVE_WINDOW) * LIVE_WINDOW;
}

[shader("fragment")]
float4 fs_run(float4 position : SV_Position) : SV_Target {
    if (live.fresh != 0 && cells[live.cells].h <= float(foamSteps(live))) return 0;
    float2 p = placeOf(position.xy);
    float dt = lacePass();
    float2 uv = liveUv(live, p), cell = float2(1.0 / float(live.side), 0);
    float2 half_ = drift.SampleLevel(clamped, uv, 0).rg;
    float2 u = drift.SampleLevel(clamped, uv - 0.5 * dt * half_ / LIVE_WINDOW, 0).rg;
    float parts = (drift.SampleLevel(clamped, uv + cell, 0).r - drift.SampleLevel(clamped, uv - cell, 0).r + drift.SampleLevel(clamped, uv + cell.yx, 0).g - drift.SampleLevel(clamped, uv - cell.yx, 0).g) / (2 * live.cell);
    float side = textureSide(before);
    float2 at = (p - dt * u) / LIVE_WINDOW * side;
    float2 middle = floor(at - 0.5) + 0.5;
    float2 f = at - middle;
    float2 w0 = f * (-0.5 + f * (1 - 0.5 * f)), w1 = 1 + f * f * (-2.5 + 1.5 * f), w2 = f * (0.5 + f * (2 - 1.5 * f)), w3 = f * f * (-0.5 + 0.5 * f);
    float2 w12 = w1 + w2;
    float2 p0 = (middle - 1) / side, p3 = (middle + 2) / side, p12 = (middle + w2 / w12) / side;
    float2 o = w12.x * w12.y * before.SampleLevel(wrapped, p12, 0).rg
        + w12.x * w0.y * before.SampleLevel(wrapped, float2(p12.x, p0.y), 0).rg + w0.x * w12.y * before.SampleLevel(wrapped, float2(p0.x, p12.y), 0).rg
        + w3.x * w12.y * before.SampleLevel(wrapped, float2(p3.x, p12.y), 0).rg + w12.x * w3.y * before.SampleLevel(wrapped, float2(p12.x, p3.y), 0).rg;
    o /= w12.x * w12.y + w12.x * w0.y + w0.x * w12.y + w3.x * w12.y + w12.x * w3.y;
    return float4(max(o, 0) / clamp(1 + dt * parts, 0.6, 1.6), 0, 1);
}

[shader("fragment")]
float4 fs_knit(float4 position : SV_Position) : SV_Target {
    float2 o = before.Load(int3(int2(position.xy), 0)).rg;
    float2 p = placeOf(position.xy);
    float dt = lacePass();
    float2 uv = liveUv(live, p);
    float4 d = drift.SampleLevel(clamped, uv, 0);
    float added = 1 - exp(-d.b * dt);
    o.x = (o.x + (1 - o.x) * added) * exp(-dt / 1.3);
    if (o.y < FRESH) o.y += (FRESH - o.y) * added;
    if (o.y < 1e-3) return float4(o.x, 0, 0, 1);
    if (o.y > DRAINED) {
        float texel = 1 / textureSide(before);
        float round_ = 0;
        [unroll] for (uint i = 0; i < 4; i++) round_ += 0.25 * before.SampleLevel(wrapped, position.xy * texel + 1.5 * texel * float2((i & 1) != 0 ? 1 : -1, (i & 2) != 0 ? 1 : -1), 0).g;
        o.y += saturate(dt * 2.5 * (o.y - DRAINED)) * min(round_ - o.y, 0);
    }
    o.y *= exp(-abs(d.a) * dt);
    o.y -= dt * (d.a < 0 ? 1.5 : 0.3) * max(o.y - DRAINED, 0);
    float x = o.y / DRAINED;
    if (x < 1) {
        LiveCell own = cells[liveAt(clamp(int2(uv * float(live.side)), 0, int(live.side) - 1), live.side)];
        float2 rest = p - (frothShare(live.shore.x, valueNoise(p / 1.7, 4096)) > 0.5 ? own.net_a : own.net_b);
        float weak = 0.4 * valueNoise(rest / 0.03 + 21, 4096) + 0.35 * valueNoise(rest / 0.07 + 11, 4096) + 0.25 * valueNoise(rest / 0.19 + 5, 4096);
        x += dt * (6 * x * (x - 0.5) * (1 - x) - 1.2 * x * smoothstep(0.42, 0.7, weak));
        o.y = DRAINED * max(x, 0);
    }
    return float4(o, 0, 1);
}

[shader("fragment")]
float4 fs_less(float4 position : SV_Position) : SV_Target {
    float side = textureSide(before);
    float2 sum = 0;
    [unroll] for (uint i = 0; i < 4; i++) {
        float2 o = before.SampleLevel(clamped, (4 * position.xy + float2((i & 1) != 0 ? 1 : -1, (i & 2) != 0 ? 1 : -1)) / side, 0).rg;
        sum += 0.25 * float2(o.x, hides(o.y));
    }
    return float4(sum.x, -log(max(1 - sum.y, 1e-4)) / 0.6, 0, 1);
}
