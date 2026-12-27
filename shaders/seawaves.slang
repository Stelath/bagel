// The sea's shape at the shore (src/render/sea.zig), shared by its grid (shaders/seagrid.slang), its surface and the sand
// it wets (shaders/sea.slang). No globals.
import shared;
import live;
import plunge;

static const uint WAVES = 84;
/// Four bands of BAND waves each, from wave TILED on, repeat every TILE metres, so a texture holds them. Mirrored in
/// src/render/sea.zig.
static const uint TILED = 14;
static const uint BAND = 9;
static const float TILE = 32;
static const float TILE_TEXELS = 512;
/// The shorter ones, in four bands as well, repeat every FINE_TILE metres and have a texture of their own.
static const float FINE_TILE = 4;

/// Texels a side of the sea's `speckle`, four channels of chance.
static const float NOISE_SIDE = 256;

/// Along-wind and crosswind mean square slopes (Cox and Munk 1954), rotated into world x, z, xz.
float3 windSlopes(float2 wind) {
    float speed = length(wind);
    float2 axis = wind / max(speed, 1e-4);
    float across = 0.003 + 0.00192 * speed;
    float along = 0.00316 * speed;
    return float3(across, across, 0) + (along - across) * float3(axis * axis, axis.x * axis.y);
}

/// Mirrored by `sea.Uniform` in src/render/sea.zig.
struct Sea {
    float4 waves[WAVES]; // longest first: xy the wave number along x and z, z the amplitude, w the phase at the eye
    float4 variance; // of the open sea's slopes: x along x, y along z, z between them, w the shortest wave's number
    float4 map; // x the shore map's corner on both axes, y 1 / its side in metres, z the still level, w the earth's radius
    float4 shore; // x seconds on the shore waves' clock, y seconds between them, z their height in metres, w metres the last of them runs up
    float4 grid; // x the first column's angle, y radians a column, z metres to the last ring, w 1 for waves, 0 for a flat sea
    float4 tile; // xy the eye's place in the tile, metres; z metres over the still level the ground is damp to
    float4 mesh; // x how many times RINGS the grid has, y its lots side by side, z 1 where it has sides, 0 all the way round
    Plunge plunge; // the wave that turns over, `at.w` 0 for none
    float4 silt_absorption; // what water full of the ground adds to its own, per metre
    float4 silt_scattering;
};

/// The grid: rings every 7 cm to NEAR metres, then in even ratios to MIDDLE, where waves stand a few pixels high, then
/// to the horizon, `Sea.mesh.x` times as many of each. Drawn in lots of LOT by LOT cells. Mirrored in src/render/sea.zig.
static const uint LOT = 16;
static const uint RINGS[3] = { 90, 600, 110 };
static const float NEAR = 6;
static const float MIDDLE = 160;
/// The longest waves, which move the grid; the rest only turn its normal.
static const uint LIFTING = 32;
float ringRadius(Sea sea, uint i) {
    float at = min(float(i) / sea.mesh.x, float(RINGS[0] + RINGS[1] + RINGS[2]));
    if (at <= float(RINGS[0])) return NEAR * at / float(RINGS[0]);
    at -= float(RINGS[0]);
    if (at <= float(RINGS[1])) return NEAR * pow(MIDDLE / NEAR, at / float(RINGS[1]));
    return MIDDLE * pow(sea.grid.z / MIDDLE, (at - float(RINGS[1])) / float(RINGS[2]));
}

/// Metres between the grid's vertices `r` metres from the eye.
float gridSpacing(Sea sea, float r) {
    float ratio = r < MIDDLE ? pow(MIDDLE / NEAR, 1 / (sea.mesh.x * float(RINGS[1]))) : pow(sea.grid.z / MIDDLE, 1 / (sea.mesh.x * float(RINGS[2])));
    return max(r * max(ratio - 1, sea.grid.y), NEAR / (sea.mesh.x * float(RINGS[0])));
}

/// How much of a wave of number `k` a grid of `spacing` metres can carry.
float lifted(float k, float spacing) {
    return 1 - smoothstep(1.1, 2.4, spacing * k);
}

/// How much of a wave of number `k` stands in water `d` metres deep: the longer, the sooner it feels the bottom.
float shallow(float k, float d) {
    return 1 - exp(-max(d, 0) * (1.5 * k + 3));
}

/// How much of the wind's waves stand on a sheet of water `d` metres deep in all: it is too thin for them, and lies smooth.
float carries(float d) {
    return lerp(0.06, 1, smoothstep(0.02, 0.4, d));
}

float2 mapUv(Sea sea, float2 xz) {
    return (xz - sea.map.x) * sea.map.y;
}

/// The swell is wave trains that cross at small angles: where they agree a crest stands high for a few metres, and where
/// they do not there is none, so no crest runs along the whole shore, and high waves come in sets. x waves a period
/// (sixteenths, so the clock's turn is whole waves), y the height over `Sea.shore`'s, zw the wave number along x and z that
/// turns it from the way straight in, radians a metre. Mirrored in src/audio/shore.zig.
static const uint TRAINS = 6;
static const float4 TRAIN[TRAINS] = {
    float4(1, 0.24, 0.1, -0.09), float4(1.1875, 0.21, -0.15, 0.2), float4(0.875, 0.19, 0.04, 0.24),
    float4(1.4375, 0.17, 0.2, 0.38), float4(1.75, 0.14, -0.2, -0.46), float4(2.1875, 0.1, 0.1, -0.6)
};

/// Those trains together, `arrival` seconds before they reach the shore: x their height over `shore`'s, `Sea.shore`, y how
/// fast it rises, per second.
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
    float height; // metres over the still level
    float slope; // its rise per metre away from the shore
    float foam; // share of the surface that is white
};

/// The waves that run in over water `depth` metres deep, `arrival` seconds before they reach the shore: they grow as the
/// water shoals (Green's law) until their crests stand 0.6 of its depth over it, then break and lose height with it. The live
/// water takes them at its sides; past those they are drawn as they are here.
ShoreWave shoreWave(float4 shore, float2 xz, float arrival, float depth) {
    ShoreWave o = { 0, 0, 0 };
    if (depth <= 0.01 || arrival > 40 || shore.z <= 0) return o;
    depth = min(depth, LIVE_DEEPEST);
    float grown = shore.z * smoothstep(40, 14, arrival) * pow(2 / max(depth, 0.05), 0.25);
    float2 wave = grown * swellAt(shore, xz, arrival);
    // Sharp above and flat below.
    float most = 0.6 * depth;
    float h = wave.x * (1 + 0.8 * wave.x / max(grown, 1e-3)) ;
    float kept = most / max(max(h, -0.6 * h), most);
    o.height = h * kept;
    o.slope = wave.y * kept / sqrt(9.81 * depth);
    // White on the front, which the water rises on, and in patches behind.
    float broken = smoothstep(0.35, 0.65, h / depth);
    o.foam = broken * smoothstep(0.03, 0.12, h) * (wave.y > 0 ? 0.7 : 0.35);
    return o;
}

/// Where the last waves have run up the sand to, as a height: x the water's edge now, y the seconds since the sand at
/// `h` metres was last under it (1000 for never).
float2 runUp(float4 shore, float2 xz, float h) {
    float ragged = 0.022 * (valueNoise(xz / 1.7, 4096, 73) - 0.5) + 0.010 * (valueNoise(xz / 0.45, 4096, 74) - 0.5);
    float2 o = float2(0, 1000);
    // It goes up with a crest and drains behind it over half a period: now, and as it was before.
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

/// How damp the ground is at `h` metres over the still water where the tide has fallen by `tide`: a soaked strip, and above
/// it ground that dries from the top down, in patches.
float dampAt(float tide, float2 xz, float h) {
    float ragged = 0.16 * (valueNoise(xz / 2.3, 4096, 80) - 0.5) + 0.08 * (valueNoise(xz / 0.6, 4096, 86) - 0.5);
    float left = 1 - h / max(tide, 0.01) + ragged;
    // Dark at a small share of water already, so most of the change comes at one line (Nolet 2014). What a wave has just left is darker still.
    return 0.3 * smoothstep(0, 0.6, left) + 0.55 * smoothstep(0.32, 0.44, left);
}

struct Foam {
    float cover; // share of the pixel that is white
    float2 lean; // how far its bubbles' faces lean along x and z, 1 at a rim
    float thick; // 1 for a layer as deep as light goes, less for a thin one
};

/// Foam covering about `share` of the water at `p`: a white sheet that round holes open in, the large ones and then
/// smaller ones in what they leave, until only flecks between them are left. Holes of radius r about one point a cell
/// leave exp(-PI r^2) of it, so each size gets its part of the share, and where it is finer than `pixel` metres just that.
/// `first` 1 leaves the large holes out, for a share that has them already.
Foam foamAt(float2 p, float share, float pixel, uint first = 0) {
    static const float CELL[3] = { 0.42, 0.12, 0.03 };
    static const float PART[3] = { 0.45, 0.3, 0.25 };
    // Without the largest holes the others take their part.
    float whole = first == 0 ? 1 : 1 / (1 - PART[0]);
    Foam o = { 0, 0, 1 };
    if (share <= 0.01) return o;
    // Thick here and thin there.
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
    o.thick = 1;
    return o;
}

/// What foam on water facing `n` sends out: domes the sun shines on and, from behind, through. A thick layer sends back
/// about half of what falls on it (Dierssen 2019).
float3 foamLight(Foam foam, float3 n, float3 l, float3 sun, float3 around) {
    float3 face = normalize(n + float3(foam.lean.x, 0, foam.lean.y));
    return 0.55 * foam.thick / PI * (sun * (0.3 + 0.7 * saturate(dot(face, l))) + around);
}
