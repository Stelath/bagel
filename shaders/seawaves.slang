// The sea's shape at the shore (src/render/sea.zig), shared by its grid (shaders/seagrid.slang), its surface and the sand
// it wets (shaders/sea.slang). No globals.
import shared;
import live;

static const uint WAVES = 84;
/// Four bands of BAND waves each, from wave TILED on, repeat every TILE metres, so a texture holds them. Mirrored in
/// src/render/sea.zig.
static const uint TILED = 14;
static const uint BAND = 9;
static const float TILE = 32;
static const float TILE_TEXELS = 512;

/// Mirrored by `sea.Uniform` in src/render/sea.zig.
struct Sea {
    float4 waves[WAVES]; // longest first: xy the wave number along x and z, z the amplitude, w the phase at the eye
    float4 variance; // of the open sea's slopes: x along x, y along z, z between them, w the shortest wave's number
    float4 map; // x the shore map's corner on both axes, y 1 / its side in metres, z the still level, w the earth's radius
    float4 shore; // x seconds on the shore waves' clock, y seconds between them, z their height in metres, w metres the last of them runs up
    float4 grid; // x the first column's angle, y radians a column, z metres to the last ring, w 1 for waves, 0 for a flat sea
    float4 tile; // xy the eye's place in the tile, metres; z metres over the still level the ground is damp to
};

/// The grid: rings every 0.15 m to NEAR metres, then in even ratios to MIDDLE, where waves stand a few pixels high, then
/// to the horizon. Mirrored in src/render/sea.zig.
static const uint COLUMNS = 256;
static const uint RINGS[3] = { 30, 460, 110 };
static const float NEAR = 6;
static const float MIDDLE = 160;
/// The longest waves, which move the grid; the rest only turn its normal.
static const uint LIFTING = 32;
float ringRadius(Sea sea, uint i) {
    if (i <= RINGS[0]) return NEAR * float(i) / float(RINGS[0]);
    i -= RINGS[0];
    if (i <= RINGS[1]) return NEAR * pow(MIDDLE / NEAR, float(i) / float(RINGS[1]));
    return MIDDLE * pow(sea.grid.z / MIDDLE, float(i - RINGS[1]) / float(RINGS[2]));
}

/// Metres between the grid's vertices `r` metres from the eye.
float gridSpacing(Sea sea, float r) {
    float ratio = r < MIDDLE ? pow(MIDDLE / NEAR, 1.0 / float(RINGS[1])) : pow(sea.grid.z / MIDDLE, 1.0 / float(RINGS[2]));
    return max(r * max(ratio - 1, sea.grid.y), NEAR / float(RINGS[0]));
}

/// How much of a wave of number `k` a grid of `spacing` metres can carry.
float lifted(float k, float spacing) {
    return 1 - smoothstep(1.1, 2.4, spacing * k);
}

/// How much of a wave of number `k` stands in water `d` metres deep: the longer, the sooner it feels the bottom.
float shallow(float k, float d) {
    return 1 - exp(-max(d, 0) * (1.5 * k + 3));
}

float2 mapUv(Sea sea, float2 xz) {
    return (xz - sea.map.x) * sea.map.y;
}

/// Along the shore every wave comes a little early or late and is higher or lower than the last.
/// `shore` is `Sea.shore`, here and below.
float shorePhase(float4 shore, float2 xz, float arrival) {
    return (shore.x + arrival) / shore.y + 0.35 * valueNoise(xz / 19, 1024, 71);
}

float shoreSize(float2 xz, float wave) {
    return lerp(0.25, 1.3, smoothstep(0.2, 0.8, valueNoise(xz / 7 + 7.31 * fmod(wave, 512), 1024, 72)));
}

struct ShoreWave {
    float height; // metres over the still level
    float slope; // its rise per metre away from the shore
    float foam; // share of the surface that is white
    float mean; // its height over the whole of its period
};

/// The waves that run in over water `depth` metres deep, `arrival` seconds before they reach the shore: solitary crests
/// (sech squared) that grow as the water shoals (Green's law) until they stand 0.7 of its depth, then break, lose height
/// with the depth and carry foam on their steep front and behind it.
ShoreWave shoreWave(float4 shore, float2 xz, float arrival, float depth) {
    ShoreWave o = { 0, 0, 0, 0 };
    if (depth <= 0.01 || arrival > 40 || shore.z <= 0) return o;
    depth = min(depth, LIVE_DEEPEST);
    float s = shorePhase(shore, xz, arrival);
    float n = floor(s);
    float size = shore.z * shoreSize(xz, n) * smoothstep(40, 14, arrival);
    float grown = size * pow(2 / max(depth, 0.05), 0.25);
    float h = min(grown, 0.7 * depth);
    float broken = smoothstep(0.62, 0.95, grown / depth);
    float speed = sqrt(9.81 * (depth + h));
    // Metres behind the crest, which leads by enough of the period for the front to fit.
    float x = (s - n - 0.3) * shore.y * speed;
    float wide = max(sqrt(4 * depth * depth * depth / (3 * max(h, 0.01))), 0.35) + 0.25;
    float before = wide * lerp(0.75, 0.32, broken);
    float after = wide * lerp(1, 1.7, broken);
    float w = x < 0 ? before : after;
    o.mean = h * (before + after) / (shore.y * speed);
    float e = 1 / cosh(clamp(x / w, -8, 8));
    o.height = h * e * e;
    o.slope = -2 * o.height * tanh(x / w) / w;
    // Ripples whiten little. White from the front's foot to a little behind the crest, then patches that thin out over a few metres.
    float whole = smoothstep(0.03, 0.16, h);
    o.foam = broken * whole * (0.5 * smoothstep(-0.9 * w, -0.1 * w, x) * (x < 0 ? 1 : exp(-x / 0.3)) + (x > 0 ? 0.14 * exp(-x / 2.5) : 0));
    return o;
}

/// Where the last waves have run up the sand to, as a height: x the water's edge now, y the seconds since the sand at
/// `h` metres was last under it (1000 for never).
float2 runUp(float4 shore, float2 xz, float h) {
    float s = shorePhase(shore, xz, 0) - 0.3;
    float n = floor(s);
    float f = s - n;
    float ragged = 0.022 * (valueNoise(xz / 1.7, 4096, 73) - 0.5) + 0.010 * (valueNoise(xz / 0.45, 4096, 74) - 0.5);
    float low = 0.12 * shore.w;
    float2 o = float2(low, 1000);
    // Up in the first quarter, back over the rest; this wave and the two before it.
    for (uint k = 0; k < 3; k++) {
        float high = shore.w * lerp(0.6, 1.1, smoothstep(0.35, 1.25, shoreSize(xz, n - k))) + ragged;
        float t = f + k;
        float up = saturate(t / 0.25);
        float down = saturate((t - 0.25) / 0.95);
        float edge = lerp(low, high, t < 0.25 ? sin(0.5 * PI * up) : 1 - down * down);
        o.x = max(o.x, t < 1.2 ? edge : low);
        if (h < edge && t < 1.2) o.y = 0;
        else if (t > 0.25 && h < high) o.y = min(o.y, max(0, (t - 0.25 - 0.95 * sqrt(saturate(1 - (h - low) / max(high - low, 1e-3)))) * shore.y));
    }
    return o;
}

/// How damp the ground is at `h` metres over the still water where the tide has fallen by `tide`: a soaked strip, and above
/// it ground that dries from the top down, in patches.
float dampAt(float tide, float2 xz, float h) {
    float ragged = 0.16 * (valueNoise(xz / 2.3, 4096, 80) - 0.5) + 0.08 * (valueNoise(xz / 0.6, 4096, 86) - 0.5);
    float left = 1 - h / max(tide, 0.01) + ragged;
    return 0.6 * smoothstep(0, 0.6, left) + 0.4 * smoothstep(0.3, 0.5, left);
}

struct Foam {
    float cover; // share of the pixel that is white
    float2 lean; // how far its bubbles' faces lean along x and z, 1 at a rim
};

/// Foam covering about `share` of the water at `p`: a white sheet that round holes open in, the large ones and then
/// smaller ones in what they leave, until only flecks between them are left. Holes of radius r about one point a cell
/// leave exp(-PI r^2) of it, so each size gets its part of the share, and where it is finer than `pixel` metres just that.
Foam foamAt(float2 p, float share, float pixel) {
    static const float CELL[3] = { 0.42, 0.12, 0.03 };
    static const float PART[3] = { 0.45, 0.3, 0.25 };
    Foam o = { 0, 0 };
    if (share <= 0.01) return o;
    // Thick here and thin there.
    float open = -log(min(share, 0.995)) * lerp(0.35, 1.75, smoothstep(0.2, 0.8, valueNoise(p / 0.7, 4096, 98)));
    float2 bend = float2(valueNoise(p / 0.31, 4096, 87), valueNoise(p / 0.31, 4096, 88)) - 0.5
                + 0.6 * (float2(valueNoise(p / 0.11, 4096, 89), valueNoise(p / 0.11, 4096, 97)) - 0.5);
    o.cover = 1;
    [unroll] for (uint i = 0; i < 3; i++) {
        float left = exp(-open * PART[i]);
        float fine = smoothstep(0.2, 0.6, pixel / CELL[i]);
        if (fine >= 1) {
            o.cover *= left;
            continue;
        }
        float radius = sqrt(open * PART[i] / PI);
        float2 q = p / CELL[i] + bend * (i == 0 ? 0.55 : i == 1 ? 0.8 : 1.2);
        int2 at = int2(floor(q));
        // The nearest hole's edge, in cells, and the way from its middle.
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
        // Its threads are thin and let the water through; it is thick where they meet.
        web *= lerp(0.55, 1, smoothstep(0, 0.22, rim));
        o.cover *= lerp(web, left, fine);
        o.lean -= (i == 0 ? 0.35 : 0.5) * (1 - fine) * web * (1 - smoothstep(0, 0.2, rim)) * out_way / max(length(out_way), 1e-3);
    }
    // Bubbles of a few millimetres, no two alike.
    float bubbles = 1 - smoothstep(0.003, 0.009, pixel);
    if (bubbles > 0) o.cover *= lerp(1, lerp(0.62, 1.1, valueNoise(p / 0.007, 4096, 99)) * lerp(0.8, 1.1, valueNoise(p / 0.019, 4096, 100)), bubbles);
    o.cover = saturate(o.cover);
    return o;
}

/// `foamAt` on water that moves at `flow` metres a second: its bubbles ride along for a while at a time, in two turns
/// that take over from each other (Vlachos 2010).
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
    return o;
}

/// What foam on water facing `n` sends out: white domes the sun shines on and, from behind, through.
float3 foamLight(Foam foam, float3 n, float3 l, float3 sun, float3 around) {
    float3 face = normalize(n + float3(foam.lean.x, 0, foam.lean.y));
    return 0.8 / PI * (sun * (0.3 + 0.7 * saturate(dot(face, l))) + around);
}
