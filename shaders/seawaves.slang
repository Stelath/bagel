import shared;
import live;
import plunge;

static const uint WAVES = 84;
static const uint TILED = 14;
static const uint BAND = 9;
static const float TILE = 32;
static const float TILE_TEXELS = 512;
static const float FINE_TILE = 4;

/// Cox and Munk 1954.
float3 windSlopes(float2 wind) {
    float speed = length(wind);
    float2 axis = wind / max(speed, 1e-4);
    float across = 0.003 + 0.00192 * speed;
    float along = 0.00316 * speed;
    return float3(across, across, 0) + (along - across) * float3(axis * axis, axis.x * axis.y);
}

struct Sea {
    float4 waves[WAVES];
    float4 variance;
    float4 map;
    float4 shore;
    float4 grid;
    float4 tile;
    float4 mesh;
    Plunge plunge;
    float4 silt_absorption;
    float4 silt_scattering;
};

static const uint LOT = 16;
static const uint RINGS[3] = { 90, 600, 110 };
static const float NEAR = 6;
static const float MIDDLE = 160;
static const uint LIFTING = 32;
float ringRadius(Sea sea, uint i) {
    float at = min(float(i) / sea.mesh.x, float(RINGS[0] + RINGS[1] + RINGS[2]));
    if (at <= float(RINGS[0])) return NEAR * at / float(RINGS[0]);
    at -= float(RINGS[0]);
    if (at <= float(RINGS[1])) return NEAR * pow(MIDDLE / NEAR, at / float(RINGS[1]));
    return MIDDLE * pow(sea.grid.z / MIDDLE, (at - float(RINGS[1])) / float(RINGS[2]));
}

float gridSpacing(Sea sea, float r) {
    float ratio = r < MIDDLE ? pow(MIDDLE / NEAR, 1 / (sea.mesh.x * float(RINGS[1]))) : pow(sea.grid.z / MIDDLE, 1 / (sea.mesh.x * float(RINGS[2])));
    return max(r * max(ratio - 1, sea.grid.y), NEAR / (sea.mesh.x * float(RINGS[0])));
}

float lifted(float k, float spacing) {
    return 1 - smoothstep(1.1, 2.4, spacing * k);
}

float shallow(float k, float d) {
    return 1 - exp(-max(d, 0) * (1.5 * k + 3));
}

float carries(float d) {
    return lerp(0.06, 1, smoothstep(0.02, 0.4, d));
}

float2 mapUv(Sea sea, float2 xz) {
    return (xz - sea.map.x) * sea.map.y;
}

static const uint TRAINS = 6;
static const float4 TRAIN[TRAINS] = {
    float4(1, 0.24, 0.1, -0.09), float4(1.1875, 0.21, -0.15, 0.2), float4(0.875, 0.19, 0.04, 0.24),
    float4(1.4375, 0.17, 0.2, 0.38), float4(1.75, 0.14, -0.2, -0.46), float4(2.1875, 0.1, 0.1, -0.6)
};

float2 swellAt(float4 shore, float2 xz, float arrival) {
    float s = (shore.x + arrival) / shore.y + 0.35 * valueNoise(xz / 19, 1024, 71);
    float2 o = 0;
    [unroll] for (uint i = 0; i < TRAINS; i++) {
        float2 turn;
        sincos((2 * PI) * frac(TRAIN[i].x * s) + dot(TRAIN[i].zw, xz), turn.x, turn.y);
        o += TRAIN[i].y * float2(turn.y, -turn.x * (2 * PI) * TRAIN[i].x / shore.y);
    }
    return o;
}

struct ShoreWave {
    float height;
    float slope;
    float foam;
};

/// Green's law.
ShoreWave shoreWave(float4 shore, float2 xz, float arrival, float depth) {
    ShoreWave o = { 0, 0, 0 };
    if (depth <= 0.01 || arrival > 40 || shore.z <= 0) return o;
    depth = min(depth, LIVE_DEEPEST);
    float grown = shore.z * smoothstep(40, 14, arrival) * pow(2 / max(depth, 0.05), 0.25);
    float2 wave = grown * swellAt(shore, xz, arrival);
    float most = 0.6 * depth;
    float h = wave.x * (1 + 0.8 * wave.x / max(grown, 1e-3)) ;
    float kept = most / max(max(h, -0.6 * h), most);
    o.height = h * kept;
    o.slope = wave.y * kept / sqrt(9.81 * depth);
    float broken = smoothstep(0.35, 0.65, h / depth);
    o.foam = broken * smoothstep(0.03, 0.12, h) * (wave.y > 0 ? 0.7 : 0.35);
    return o;
}

float2 runUp(float4 shore, float2 xz, float h) {
    float ragged = 0.022 * (valueNoise(xz / 1.7, 4096, 73) - 0.5) + 0.010 * (valueNoise(xz / 0.45, 4096, 74) - 0.5);
    float2 o = float2(0, 1000);
    float before = 0;
    for (int k = 7; k >= 0; k--) {
        float ago = 0.25 * float(k) * shore.y;
        float edge = shore.w * (0.35 + 1.1 * swellAt(shore, xz, -ago - 0.12 * shore.y).x) + ragged;
        edge = max(edge, before - 0.35 * shore.w);
        before = edge;
        o.x = max(edge, 0);
        if (h < o.x) o.y = ago;
    }
    return o;
}

float dampAt(float tide, float2 xz, float h) {
    float ragged = 0.16 * (valueNoise(xz / 2.3, 4096, 80) - 0.5) + 0.08 * (valueNoise(xz / 0.6, 4096, 86) - 0.5);
    float left = 1 - h / max(tide, 0.01) + ragged;
    // Nolet 2014.
    return 0.3 * smoothstep(0, 0.6, left) + 0.55 * smoothstep(0.32, 0.44, left);
}

struct Foam {
    float cover;
    float2 lean;
    float thick;
};

Foam foamAt(float2 p, float share, float pixel, uint first = 0) {
    static const float CELL[3] = { 0.42, 0.12, 0.03 };
    static const float PART[3] = { 0.45, 0.3, 0.25 };
    float whole = first == 0 ? 1 : 1 / (1 - PART[0]);
    Foam o = { 0, 0, 1 };
    if (share <= 0.01) return o;
    float open = -log(min(share, 0.995)) * whole * (first == 0 ? lerp(0.35, 1.75, smoothstep(0.2, 0.8, valueNoise(p / 0.7, 4096, 98))) : 1);
    float2 bend = float2(valueNoise(p / 0.31, 4096, 87), valueNoise(p / 0.31, 4096, 88)) - 0.5
                + 0.6 * (float2(valueNoise(p / 0.11, 4096, 89), valueNoise(p / 0.11, 4096, 97)) - 0.5);
    o.cover = 1;
    [unroll] for (uint i = 0; i < 3; i++) {
        if (i < first) continue;
        float left = exp(-open * PART[i]);
        float fine = smoothstep(0.2, 0.6, pixel / CELL[i]);
        if (fine >= 1) {
            o.cover *= left;
            continue;
        }
        float radius = sqrt(open * PART[i] / PI);
        float2 q = p / CELL[i] + bend * (i == 0 ? 0.55 : i == 1 ? 0.8 : 1.2);
        int2 at = int2(floor(q));
        float rim = 9;
        float2 out_way = 0;
        [loop] for (int c = 0; c < 9; c++) {
            int2 cell = at + int2(c % 3, c / 3) - 1;
            float2 off = q - float2(cell) - float2(hashCell(cell, 4096, 75 + 3 * i), hashCell(cell, 4096, 76 + 3 * i));
            float d = length(off) - radius * lerp(0.15, 1.75, pow(hashCell(cell, 4096, 77 + 3 * i), 1.5));
            if (d < rim) {
                rim = d;
                out_way = off;
            }
        }
        float soft = max(pixel / CELL[i], i == 2 ? 0.16 : 0.07);
        float web = smoothstep(-soft, soft, rim);
        web *= lerp(0.55, 1, smoothstep(0, 0.22, rim));
        o.cover *= lerp(web, left, fine);
        o.lean -= (i == 0 ? 0.35 : 0.5) * (1 - fine) * web * (1 - smoothstep(0, 0.2, rim)) * out_way / max(length(out_way), 1e-3);
    }
    float bubbles = 1 - smoothstep(0.003, 0.009, pixel);
    if (bubbles > 0) o.cover *= lerp(1, lerp(0.62, 1.1, valueNoise(p / 0.007, 4096, 99)) * lerp(0.8, 1.1, valueNoise(p / 0.019, 4096, 100)), bubbles);
    o.cover = saturate(o.cover);
    return o;
}

/// Vlachos 2010.
Foam foamOn(float2 p, float2 flow, float time, float share, float pixel) {
    static const float TURN = 1.4;
    if (share <= 0.01 || dot(flow, flow) < 1e-4) return foamAt(p, share, pixel);
    float t = frac(time / TURN + valueNoise(p / 3, 4096, 85));
    Foam a = foamAt(p - flow * TURN * (t - 0.5), share, pixel);
    Foam b = foamAt(p + 5.3 - flow * TURN * (frac(t + 0.5) - 0.5), share, pixel);
    float w = 1 - abs(2 * t - 1);
    Foam o;
    o.cover = lerp(b.cover, a.cover, w);
    o.lean = lerp(b.lean, a.lean, w);
    o.thick = 1;
    return o;
}

/// A thick layer sends back about half of what falls on it (Dierssen 2019).
float3 foamLight(Foam foam, float3 n, float3 l, float3 sun, float3 around) {
    float3 face = normalize(n + float3(foam.lean.x, 0, foam.lean.y));
    return 0.55 * foam.thick / PI * (sun * (0.3 + 0.7 * saturate(dot(face, l))) + around);
}
