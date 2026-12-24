// Loose ground that is ploughed, pressed, piled up and slides (src/render/pack.zig): what its shaders share; no globals.
// Two squares of cells go with the eye, each cell always at the same place in them, whatever part of the world it stands
// for: a fine one that moves, and a coarse one that keeps what happened further off. Matter is counted in whole units of
// height, so that none is lost as it goes from cell to cell.
import shared;

static const int PACK_SIDE = 2048;
static const int PACK_TILE = 16;
static const int PACK_TILES = 128;
static const uint PACK_IN_TILE = 256;
/// Fine cells along a coarse one.
static const int PACK_FAR = 4;
/// Metres of height.
static const float PACK_UNIT = 1.0 / 16000;
/// Parts of a unit that what falls on a cell is counted in.
static const uint PACK_PART = 256;
/// Tiles that can slide at once.
static const uint PACK_MOVING = 4096;

/// A kind of grain that flies off as it is ploughed.
struct PackFlyer {
    uint kind;
    float part; // of what is ploughed aside
    float2 size; // radii in metres, smallest and largest
};

/// Mirrored by `Row` in src/render/pack.zig.
struct Pack {
    float4 ground; // xy world x and z of the first height, z metres between them, w one over that
    float4 look; // rgb the share of light it sends on, w its roughness
    float4 ways; // x the slope loose matter stays on, y the one settled matter does, z the share that packs down when pressed, w metres down to the firm ground
    int2 corner; // the fine square's first tile
    uint2 size; // heights along x and z
    uint solids;
    float seconds;
    uint frame; // from 1
    uint fresh; // 1 to begin with it all undisturbed
    float uneven; // metres its undisturbed surface goes up and down over a few centimetres
    float weighs; // kilograms a cubic metre of it, loose
    uint flyers;
    float cell; // metres along a fine cell, by the quality
    PackFlyer flies[4];
    float detail; // grains thrown for each that a card in the middle throws
    uint _pad0, _pad1, _pad2;
};

/// A cell: the top of what is settled over the undisturbed surface, units, and how much lies loose on it; then how broken up
/// it is and how pressed.
struct Heap {
    int firm;
    uint loose;
    float churned;
    float pressed;
};

uint2 packHeap(Heap h) {
    return uint2((uint(clamp(h.firm, -32768, 32767)) & 0xffff) | min(h.loose, 65535) << 16, uint(saturate(h.churned) * 255 + 0.5) | uint(saturate(h.pressed) * 255 + 0.5) << 8);
}

Heap heapOf(uint2 v) {
    Heap h;
    h.firm = int(v.x << 16) >> 16;
    h.loose = v.x >> 16;
    h.churned = float(v.y & 255) / 255;
    h.pressed = float(v.y >> 8 & 255) / 255;
    return h;
}

uint slotOf(int2 tile) { return uint((tile.y & (PACK_TILES - 1)) * PACK_TILES + (tile.x & (PACK_TILES - 1))); }
uint slotAt(int2 cell) { return slotOf(cell >> 4); }
uint heapAt(int2 cell) { return slotAt(cell) * PACK_IN_TILE + uint((cell.y & 15) * 16 + (cell.x & 15)); }
bool inSquare(Pack p, int2 cell) {
    int2 t = (cell >> 4) - p.corner;
    return all(t >= 0) && all(t < PACK_TILES);
}

/// Which of the places that share a coarse cell it holds.
float farTag(int2 far_cell) {
    int2 k = far_cell >> 11;
    return float(((k.x * 31 + k.y * 57) & 1023) + 1);
}

/// The weights of a cubic B-spline at `f` between its middle two points, and of its slope.
float4 splineAt(float f) {
    float g = 1 - f;
    return float4(g * g * g, 4 - 6 * f * f + 3 * f * f * f, 4 - 6 * g * g + 3 * g * g * g, f * f * f) / 6;
}
float4 splineSlope(float f) {
    float g = 1 - f;
    return float4(-g * g, 3 * f * f - 4 * f, 4 * g - 3 * g * g, f * f) / 2;
}

/// The undisturbed surface at `xz`, metres: x its height, yz its slope along x and z.
float3 laidAt(Texture2D<float> heights, Pack p, float2 xz) {
    float2 at = clamp((xz - p.ground.xy) * p.ground.w, 0, float2(p.size) - 1);
    int2 c = int2(floor(at));
    float2 f = at - float2(c);
    float4 wx = splineAt(f.x), wy = splineAt(f.y), sx = splineSlope(f.x), sy = splineSlope(f.y);
    float3 sum = 0;
    [unroll] for (int j = 0; j < 4; j++) {
        float4 row;
        [unroll] for (int i = 0; i < 4; i++) row[i] = heights.Load(int3(clamp(c + int2(i, j) - 1, 0, int2(p.size) - 1), 0));
        float h = dot(row, wx);
        sum += float3(h * wy[j], dot(row, sx) * wy[j], h * sy[j]);
    }
    return float3(sum.x, sum.yz * p.ground.w);
}

/// What has become of the surface at a place.
struct Lie {
    float height; // metres over the undisturbed surface
    float2 slope; // of that along x and z
    float churned;
    float pressed;
    float loose; // metres of loose matter
};

Lie readLie(Texture2D<float4> shape, float2 xz, float cell, bool far) {
    float2 at = xz / cell - 0.5;
    int2 c = int2(floor(at));
    float2 f = at - float2(c);
    float4 wx = splineAt(f.x), wy = splineAt(f.y), sx = splineSlope(f.x), sy = splineSlope(f.y);
    float4 sum = 0;
    float2 slope = 0;
    [unroll] for (int j = 0; j < 4; j++) {
        float4 row = 0;
        float along = 0;
        [unroll] for (int i = 0; i < 4; i++) {
            int2 k = c + int2(i, j) - 1;
            float4 v = shape.Load(int3(k & (PACK_SIDE - 1), 0));
            if (far) v = v.w == farTag(k) ? float4(v.xyz, 0) : 0;
            row += v * wx[i];
            along += v.x * sx[i];
        }
        sum += row * wy[j];
        slope += float2(along * wy[j], row.x * sy[j]);
    }
    Lie l;
    l.height = sum.x;
    l.slope = slope / cell;
    l.churned = sum.y;
    l.pressed = sum.z;
    l.loose = sum.w;
    return l;
}

/// 1 in the fine square, 0 from its edge on.
float inFine(Pack p, float2 xz) {
    float2 d = abs(xz / (p.cell * float(PACK_SIDE)) - (float2(p.corner) / float(PACK_TILES) + 0.5));
    return smoothstep(0.495, 0.44, max(d.x, d.y));
}

Lie lieAt(Texture2D<float4> shape, Texture2D<float4> farther, Pack p, float2 xz) {
    float fine = inFine(p, xz);
    Lie l = { 0, float2(0), 0, 0, 0 };
    if (fine > 0) l = readLie(shape, xz, p.cell, false);
    if (fine < 1) {
        Lie k = readLie(farther, xz, p.cell * float(PACK_FAR), true);
        if (fine <= 0) return k;
        l.height = lerp(k.height, l.height, fine);
        l.slope = lerp(k.slope, l.slope, fine);
        l.churned = lerp(k.churned, l.churned, fine);
        l.pressed = lerp(k.pressed, l.pressed, fine);
        l.loose = lerp(k.loose, l.loose, fine);
    }
    return l;
}
