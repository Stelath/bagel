import shared;

static const uint SIDE = 1024;
static const uint LEVELS = 5;
static const uint FRONTS = 96;

struct Stretch {
    float4 right;
    float4 up;
    float4 ahead;
    float4 weather;
    float4 blows;
    float4 places[FRONTS];
    float4 ends[FRONTS];
    float4 brings[FRONTS];
};

ConstantBuffer<Stretch> stretch;
[format("rgba16f")] WTexture3D<float4> maps;

/// Jarzynski and Olano 2020, "Hash Functions for GPU Rendering", pcg3d.
float3 scatter(int3 at, uint salt) {
    uint3 v = (uint3(at) + salt * uint3(97, 57, 131)) * 1664525u + 1013904223u;
    v.x += v.y * v.z;
    v.y += v.z * v.x;
    v.z += v.x * v.y;
    v ^= v >> 16u;
    v.x += v.y * v.z;
    v.y += v.z * v.x;
    v.z += v.x * v.y;
    return float3(v) * 2.3283064e-10;
}

float bumps(float3 u, uint salt) {
    int3 cell = int3(floor(u));
    float3 f = u - cell;
    float3 w = f * f * f * (f * (f * 6 - 15) + 10);
    float sum = 0;
    for (int k = 0; k < 8; k++) {
        int3 o = int3(k & 1, k >> 1 & 1, k >> 2);
        float3 slope = normalize(scatter(cell + o, salt) - 0.5);
        float3 share = lerp(1 - w, w, float3(o));
        sum += share.x * share.y * share.z * dot(slope, f - o);
    }
    return sum * 5.2;
}

float3 slopeOf(float3 u, uint salt) {
    int3 cell = int3(floor(u));
    float3 f = u - cell;
    float3 w = f * f * f * (f * (f * 6 - 15) + 10), rise = 30 * f * f * (f - 1) * (f - 1);
    float3 sum = 0;
    for (int k = 0; k < 8; k++) {
        int3 o = int3(k & 1, k >> 1 & 1, k >> 2);
        float3 slope = normalize(scatter(cell + o, salt) - 0.5);
        float3 share = lerp(1 - w, w, float3(o)), grows = lerp(-rise, rise, float3(o));
        sum += share.x * share.y * share.z * slope + dot(slope, f - o) * float3(grows.x * share.y * share.z, share.x * grows.y * share.z, share.x * share.y * grows.z);
    }
    return sum * 5.2;
}

float3 turned(float3 p) { return float3(dot(p, float3(0.36, 0.48, -0.8)), dot(p, float3(-0.8, 0.6, 0)), dot(p, float3(0.48, 0.64, 0.6))); }

float waves(float3 p, float longest, float cell, uint salt) {
    float sum = 0, share = 0.82;
    for (uint i = 0; i < 12 && longest > 2 * cell; i++) {
        sum += share * smoothstep(2, 4, longest / cell) * bumps(p / longest, salt + i);
        p = turned(p);
        longest *= 0.5;
        share *= 0.574;
    }
    return sum;
}

float3 stirs(float3 p, float longest, float cell, uint salt) {
    return float3(waves(p, longest, cell, salt), waves(p, longest, cell, salt + 20), waves(p, longest, cell, salt + 40));
}

float3 windAt(float3 n, uint salt) {
    float3 blows = stretch.blows.xyz - n * dot(n, stretch.blows.xyz);
    if (dot(blows, blows) > 1e-6) return normalize(blows);
    float3 east = normalize(cross(float3(0, 1, 0.2), n) + 1e-4), north = cross(n, east);
    float turn = 1.1 * bumps(n * 5, salt) + (abs(n.y) < 0.45 ? PI + 0.5 * sign(n.y) : 0.3 * sign(n.y));
    return east * cos(turn) + north * sin(turn);
}

float drawn(float3 p, float longest, float ratio, bool crests, float cell, uint salt) {
    const float size = 700;
    float3 u = p / size;
    int3 low = int3(floor(u));
    float3 share = smoothstep(0, 1, u - low);
    float sum = 0, square = 0;
    for (int k = 0; k < 8; k++) {
        int3 o = int3(k & 1, k >> 1 & 1, k >> 2);
        float3 side = lerp(1 - share, share, float3(o));
        float weight = side.x * side.y * side.z;
        if (weight < 0.02) continue;
        float3 n = normalize(float3(low + o)), way = windAt(n, salt);
        if (crests) way = cross(way, n);
        sum += weight * waves(p - way * dot(p, way) * (1 - 1 / ratio), longest, cell, salt + 1 + 13 * uint(k));
        square += weight * weight;
    }
    return sum / sqrt(square);
}

float seams(float3 p, float size, float late, uint salt) {
    float ground = stretch.right.w;
    int3 cell = int3(floor(p / size));
    float first = 1e9, second = 1e9;
    for (int k = 0; k < 125; k++) {
        int3 c = cell + int3(k % 5, k / 5 % 5, k / 25) - 2;
        if (abs(length((float3(c) + 0.5) * size) - ground) > 1.37 * size) continue;
        float3 lot = scatter(c, salt);
        uint count = uint(lot.x > 0.368) + uint(lot.x > 0.736) + uint(lot.x > 0.92) + uint(lot.x > 0.981);
        for (uint i = 0; i < count; i++) {
            float3 q = (float3(c) + scatter(c, salt + 1 + i)) * size;
            float high = length(q);
            if (abs(high - ground) > 0.5 * size) continue;
            float away = distance(q * (ground / high), p) + late * scatter(c, salt + 9 + i).y;
            second = min(second, max(first, away));
            first = min(first, away);
        }
    }
    return (second - first) / size;
}

float within(float from, float to, float x) { return smoothstep(from, to, x); }

/// Curl noise (Bridson, Hourihan and Nordenstam 2007, "Curl-Noise for Procedural Fluid Flow"): air that turns in eddies and is nowhere squeezed.
float3 carried(float3 p, float stirred, float longest, uint sizes, float cell, uint salt) {
    float ground = stretch.right.w;
    for (uint i = 0; i < 12; i++) {
        float3 n = p / ground, by = 0;
        float size = longest;
        for (uint k = 0; k < sizes && size > 6 * cell; k++) {
            by += size * cross(n, slopeOf(p / size, salt + k));
            size *= 0.45;
        }
        p = normalize(p + stirred / 12 * by) * ground;
    }
    return p;
}

void make(uint3 at) {
    float cell = stretch.up.w * float(1u << at.z);
    float2 flat = (float2(at.xy) + 0.5 - SIDE / 2) * cell;
    float ground = stretch.right.w;
    float arc = length(flat);
    float2 way = arc > 0 ? flat / arc : float2(0, 0);
    float3 n = stretch.up.xyz * cos(arc / ground) + (stretch.right.xyz * way.x + stretch.ahead.xyz * way.y) * sin(arc / ground);
    float3 here = n * ground;

    float3 p = carried(here, 0.03, 45, 3, cell, 700);
    float4 brought = 0;
    for (uint i = 0; i < uint(stretch.ahead.w); i++) {
        float3 from = stretch.places[i].xyz * ground, way = stretch.ends[i].xyz * ground - from;
        float3 near = from + way * saturate(dot(p - from, way) / max(dot(way, way), 1e-6));
        float away = distance(p, normalize(near) * ground) / stretch.places[i].w;
        brought += stretch.brings[i] * exp(-away * away * away * away);
    }
    float wander = stretch.weather.w;
    p = carried(p, 0.55 * wander, 1200, 4, cell, 710);
    float gathered = wander * waves(p, 280, cell, 350);
    float torn = waves(p, 60, cell, 300);
    float wet = wander * waves(p, 450, cell, 330);
    float damp = 1.9 * (stretch.weather.x - 0.5) + 0.7 * wander * waves(p, 1600, cell, 320) + 0.8 * wet + brought.x;
    float still = stretch.weather.z + brought.y + 1.6 * wander * waves(p, 900, cell, 340) + 0.25 * torn;
    float windy = stretch.weather.y - 8 + brought.w + 2 * wander * waves(p, 1100, cell, 360) + 0.25 * torn;
    float calm = 1 - within(-0.4, 0.4, windy);
    float loose = 1 - within(-0.3, 0.3, still);
    float capped = within(2.2, 2.8, still);
    float sugar = calm * (1 - capped);
    float gravel = (1 - calm) * loose * (1 - capped);
    float flowers = (1 - calm) * (1 - loose) * (1 - capped);
    float streets = capped * within(1, 2, windy);
    float open = (capped - streets) * (1 - within(-0.3, 0.3, damp + 0.2 * torn));
    float closed = capped - open - streets;

    float middling = waves(p, 30, cell, 400);
    float e = seams(p + 4 * stirs(p, 32, cell, 420), 32, 0, 500);
    float rings = seams(p + 5 * stirs(p, 45, cell, 440), 45, 18, 520);
    float lanes = drawn(p, 9, 6, false, cell, 840);
    float x_closed = 1.3 + 1.1 * waves(p, 140, max(cell, 10), 460) + 0.2 * waves(p, 30, max(cell, 3), 400) + 0.1 * lanes + 0.8 * min(damp, 1.5);
    float x_open = lerp(1.1, -0.5, within(0.03, 0.3, e + 0.08 * torn)) * exp(0.5 * middling) + 0.5 * damp + 2 * min(damp + 0.3, 0);
    float x_gravel = 1.6 * (1 - within(0, 0.4, rings + 0.05 * torn)) + 0.55 * torn - 2.3 + damp + 1.7 * gathered;
    float x_streets = 0.55 * waves(p, 120, cell, 470) + 0.6 * drawn(p, 22, 6, false, cell, 800) + 0.6 * lanes + 0.5 + 0.8 * min(damp, 1.5);
    float x_sugar = 0.45 * drawn(p, 50, 3, false, cell, 480) - 1.6 + damp + 1.7 * gathered;
    float big = waves(p, 110, cell, 540) + damp;
    float x_flowers = max(1.3 * within(0.6, 1.5, big + 0.15 * torn) * exp(0.5 * middling), x_sugar - 0.4);


    float x = closed * x_closed + streets * x_streets + open * x_open + gravel * x_gravel + sugar * x_sugar + flowers * x_flowers;
    float heap = gravel + sugar;
    float rough = closed * 0.03 + (open + streets) * 0.3 + heap * 0.65 + flowers * 0.2;
    float full = (closed * 0.15 + streets * 0.2) * exp(0.15 * waves(p, 120, max(cell, 10), 580)) + (open * 0.2 + flowers * 0.25) * exp(0.45 * waves(p, 120, cell, 580)) + heap * 0.61;
    float grows = closed * 0.1 + streets * 0.3 + (open + flowers) * 1.6 + heap * 0.6;
    float relief = (0.026 - 0.020 * closed - 0.016 * streets) * exp(0.6 * waves(p, 200, cell, 560));

    float ripples = (closed + 0.5 * streets) * (0.012 * lanes + 0.006 * within(-0.5, 1, waves(p, 90, cell, 570)) * drawn(p, 4.5, 5, true, cell, 900));

    float ice = 0.8 * drawn(here + 60 * stirs(here, 900, cell, 600), 22, 14, false, cell, 1000) + 0.35 * wander * waves(here, 900, cell, 660) + 0.6 * wet - 0.3 + brought.z;

    maps.Store(at, float4(x, rough, grows, full));
    maps.Store(at + uint3(0, 0, LEVELS), float4(ripples, heap, ice, relief));
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    for (uint level = 0; level < LEVELS; level++) make(uint3(id.x % SIDE, id.x / SIDE, level));
}
