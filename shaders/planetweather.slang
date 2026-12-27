// The weather of planet.slang's planet as maps: how far each place is past the point where cloud begins, and what kind of
// cloud it would be. Squares round one place, each twice as wide as the last, made once and again when the eye has gone far
// from there (src/render/planet.zig). Nothing here knows the camera, so a cloud is the same from the ground and from space.
//
// A cloud field has no size of its own: waves of every length, each weaker than the longer ones by the cube root of theirs,
// cut at a level after they are added up (Wood and Field 2011). What tells its kinds apart is a pattern of some tens of km
// laid on that: random points with seams between them, closed and thin or open and walled, or rings that run into one another
// (Haerter 2019). Wind and the stillness of the low air choose the kind (Bony 2020), and kinds mix before the cut.
import shared;

static const uint SIDE = 1024;
static const uint LEVELS = 5;

/// Mirrored by `Stretch` in src/render/planet.zig.
struct Stretch {
    float4 right; // the map's x on the ground, in the planet's frame; w km from the planet's middle to the ground
    float4 up; // the place in the maps' middle; w km across a cell of the finest
    float4 ahead; // the map's y; w free
    float4 weather; // x cover, 0 to 1; y the wind, m/s; z how still the low air is, K; w free
};

ConstantBuffer<Stretch> stretch;
/// The levels, twice: x how far past the cut, y how strong the waves too short for the map are, z how far past it a cloud has
/// 0.63 of its full height and w that height, over the tallest's; then x ripples on its top, km, z the same as x for the ice
/// high up and w how far the tops heave, km; y how much of a heap it is, with steep round sides, and not a sheet that thins out.
[format("rgba16f")] WTexture3D<float4> maps;

/// Three even numbers from 0 to 1 for a lattice point (Jarzynski and Olano 2020, "Hash Functions for GPU Rendering", pcg3d).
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

/// Perlin's gradient noise with a spread of 1 and lumps about a unit across.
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

float3 turned(float3 p) { return float3(dot(p, float3(0.36, 0.48, -0.8)), dot(p, float3(-0.8, 0.6, 0)), dot(p, float3(0.48, 0.64, 0.6))); }

/// Waves from `longest` km down to where `cell` km can no longer show them, their strengths as in real cloud, the spread 1.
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

/// Three such for a way to be carried.
float3 stirs(float3 p, float longest, float cell, uint salt) {
    return float3(waves(p, longest, cell, salt), waves(p, longest, cell, salt + 20), waves(p, longest, cell, salt + 40));
}

/// The wind at the unit direction `n`: along the circles of latitude, one way near the middle of the globe and the other farther
/// out, and turned from that by weather some thousand km wide.
float3 windAt(float3 n, uint salt) {
    float3 east = normalize(cross(float3(0, 1, 0.2), n) + 1e-4), north = cross(n, east);
    float turn = 1.1 * bumps(n * 5, salt) + (abs(n.y) < 0.45 ? PI + 0.5 * sign(n.y) : 0.3 * sign(n.y));
    return east * cos(turn) + north * sin(turn);
}

/// Waves as `waves`, `ratio` times as long down the wind as across it, or with `crests` across it. The wind is one of its own at
/// each corner of a lattice, and what the corners make is blended so that its spread stays 1: drawn out by a wind that turns from
/// place to place, waves would shear apart.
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

/// How far `p` is from a seam between random points a mean `size` km apart on the ground, over `size`: 0 on it, 0.3 and more
/// inside. With `late` km the points are middles of rings that began to spread up to so much later than the first.
float seams(float3 p, float size, float late, uint salt) {
    float ground = stretch.right.w;
    int3 cell = int3(floor(p / size));
    float first = 1e9, second = 1e9;
    for (int k = 0; k < 125; k++) {
        int3 c = cell + int3(k % 5, k / 5 % 5, k / 25) - 2;
        // Only boxes that the ground passes through: what stands within half a box of it is laid down on it.
        if (abs(length((float3(c) + 0.5) * size) - ground) > 1.37 * size) continue;
        float3 lot = scatter(c, salt);
        // A Poisson number of points, one in the mean.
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

void make(uint3 at) {
    float cell = stretch.up.w * float(1u << at.z);
    // Km along the ground from the middle, whichever way: true along every line through it.
    float2 flat = (float2(at.xy) + 0.5 - SIDE / 2) * cell;
    float ground = stretch.right.w;
    float arc = length(flat);
    float2 way = arc > 0 ? flat / arc : float2(0, 0);
    float3 n = stretch.up.xyz * cos(arc / ground) + (stretch.right.xyz * way.x + stretch.ahead.xyz * way.y) * sin(arc / ground);
    float3 here = n * ground;

    // Weather is carried about: what was round is drawn out into arms and bands.
    float3 p = here + 160 * stirs(here, 1400, cell, 100);
    p += 45 * stirs(p, 300, cell, 200);
    p = normalize(p) * ground;
    float torn = waves(p, 60, cell, 300);
    // Whole regions of some hundred km are clear, thin or full.
    float wet = waves(p, 450, cell, 330);
    float damp = 1.9 * (stretch.weather.x - 0.5) + 0.7 * waves(p, 1600, cell, 320) + 0.8 * wet;
    // What kind of cloud grows is one thing over hundreds of km, with a torn border some tens wide to the next.
    float still = stretch.weather.z + 1.6 * waves(p, 900, cell, 340) + 0.25 * torn;
    float windy = stretch.weather.y - 8 + 2 * waves(p, 1100, cell, 360) + 0.25 * torn;
    float calm = 1 - within(-0.4, 0.4, windy);
    float loose = 1 - within(-0.3, 0.3, still);
    float capped = within(2.2, 2.8, still); // a cold sea's lid, under which cells close
    float sugar = calm * (1 - capped);
    float gravel = (1 - calm) * loose * (1 - capped);
    float flowers = (1 - calm) * (1 - loose) * (1 - capped);
    float open = capped * (1 - within(-0.3, 0.3, damp + 0.2 * torn));
    float streets = (capped - open) * within(1, 2, windy); // wind under a lid combs them into lanes
    float closed = capped - open - streets;

    float middling = waves(p, 30, cell, 400);
    float e = seams(p + 4 * stirs(p, 32, cell, 420), 32, 0, 500);
    float rings = seams(p + 5 * stirs(p, 45, cell, 440), 45, 18, 520);
    // Heaps come in all sizes and run together: their waves fall off slowly, from 36 km down to those the clouds themselves add.
    float clumps = 0.45 * waves(p, 36, cell, 590) + 0.35 * waves(p, 9, cell, 610);
    float broad = waves(p, 140, cell, 460);
    // Each kind before the cut, 0 where cloud begins and 1 where it is as thick as its kind gets.
    float x_closed = 0.8 + 0.7 * broad + 0.25 * middling + 0.8 * min(damp, 0);
    float x_open = lerp(0.9, -0.5, within(0.0, 0.4, e + 0.08 * torn)) * exp(0.5 * middling) + 0.5 * damp;
    float x_gravel = 1.6 * (1 - within(0, 0.4, rings + 0.05 * torn)) + 0.55 * torn + clumps - 2 + damp;
    float x_streets = 0.55 * waves(p, 120, cell, 470) + 0.6 * drawn(p, 22, 6, false, cell, 800) + 0.35 * waves(p, 12, cell, 475) + 0.5 + 0.8 * min(damp, 0);
    float x_sugar = 0.45 * drawn(p, 50, 3, false, cell, 480) + clumps - 1.1 + damp;
    float big = waves(p, 110, cell, 540) + damp;
    float x_flowers = max(1.3 * within(0.6, 1.5, big + 0.15 * torn) * exp(0.5 * middling), x_sugar - 0.4);


    float x = closed * x_closed + streets * x_streets + open * x_open + gravel * x_gravel + sugar * x_sugar + flowers * x_flowers;
    float heap = gravel + sugar;
    // A sheet frays into puffs where it ends.
    float frayed = 1 - within(0, 0.4, x);
    float rough = closed * (0.03 + 0.25 * frayed) + (open + streets) * (0.3 + 0.2 * frayed) + heap * 0.42 + flowers * 0.2;
    // The water in a sheet differs three- to fivefold within some tens of km, seen from high up by day all its shading, and is most in
    // its middle.
    float full = (closed * 0.12 + (open + streets) * 0.15 + flowers * 0.25) * exp(0.4 * broad) + heap * 0.61;
    float grows = closed * 0.9 + streets * 0.8 + (open + flowers) * 1.6 + heap * 0.6;
    // Some regions are smooth and some are rough.
    float relief = 0.026 * exp(0.6 * waves(p, 200, cell, 560));

    // Waves of the air over the lid, side by side, on some of a sheet.
    float ripples = 0.01 * (closed + 0.5 * streets) * within(-0.5, 1, waves(p, 90, cell, 570)) * drawn(p, 4.5, 5, true, cell, 900);

    // The ice high up trails down a wind of its own in soft streaks, combed into fibres, thickest over wet weather: so heaps, sheets and veils stand one over
    // the other.
    float3 aloft = here + 60 * stirs(here, 900, cell, 600);
    float ice = 0.7 * drawn(aloft, 70, 4, false, cell, 1000) + 0.35 * drawn(aloft, 16, 5, false, cell, 1000) + 0.35 * waves(here, 900, cell, 660) + 0.6 * wet - 0.3;

    maps.Store(at, float4(x, rough, grows, full));
    maps.Store(at + uint3(0, 0, LEVELS), float4(ripples, heap, ice, relief));
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    for (uint level = 0; level < LEVELS; level++) make(uint3(id.x % SIDE, id.x / SIDE, level));
}
