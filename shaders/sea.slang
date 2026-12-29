// The sea (src/render/sea.zig): the scene as it is, with its depth, into the targets of the water's pass, and over it the
// sea where shaders/seagrid.slang drew it nearer. Its surface is a wind sea's spectrum, summed wave by wave (Bruneton,
// Neyret and Holzschuch 2010, "Real-time Realistic Ocean Lighting using Seamless Transitions from Geometry to BRDF"):
// every wave fades out as it falls under a pixel, its slope's variance going to the roughness that the reflections and
// the sun's glitter take. The sand the last waves wetted is shaded here too, since its pixels are the scene's.
import shared;
import sky;
import shadow;
import lighting;
import shading;
import watermedium;
import waterlight;
import seawaves;
import live;
import livelip;
import froth;

ConstantBuffer<View> view;
ConstantBuffer<Water> water;
ConstantBuffer<Sea> sea;
Texture2D<float4> scene; // this frame's, linear light, before the water
Texture2D<float> depth; // this frame's, reversed
Texture2D<float> sea_depth; // shaders/seagrid.slang's
Texture2D<float4> shore_map; // r seconds a wave takes to the shore, g the ground over the still level, ba the way from the shore
Texture2D<float4> bands; // shaders/seabands.slang's
Texture2D<float4> fine_bands; // those of the waves too short for that tile
SamplerState band_sampler; // linear, repeating
ConstantBuffer<Live> live;
Texture2D<float4> live_shape; // shaders/liveshape.slang's
Texture2D<float4> live_flow;
Texture2D<float4> live_way;
Texture2D<float4> live_nets;
Texture2D<float4> live_foam; // bubbles below the surface, foam above
Texture2D<float4> speckle; // four channels of chance, NOISE_SIDE texels a side
Texture2D<float2> sea_moved; // shaders/seagrid.slang's: metres along x and z the live water is drawn from where it is
#ifdef THROWS
Texture2D<float4> live_moves; // shaders/surfparcel.slang's
#endif

/// The share of a wave a pixel's footprint leaves: exp(-FILTER radians^2 across it), a Gaussian about half a pixel wide.
static const float FILTER = 0.035;
/// The film's glint: its GGX alpha while it is whole, and once it has sunk in between the grains.
static const float FILM_ALPHA = 0.03;
static const float SUNK_ALPHA = 0.3;
/// Metres a second the film runs back down the beach, and for how many seconds its ripples are followed before new ones take over.
static const float FILM_RUNS = 0.25;
static const float FILM_LASTS = 1.6;
/// Tiled waves the grid cannot carry are met by a march along the view ray in this many steps: at the shore's angles the
/// eye sees only crests, each hiding the trough behind it. Past RELIEF_END metres they are under a pixel.
static const uint RELIEF_STEPS = 9;
static const float RELIEF_END = 600;
/// How much the groups of waves too far off to see lean, in the waves' deviations.
static const float FAR_GROUPS = 1.2;
/// Slope variance and area, in square metres, of one of the ripples' facets that flash in the sun.
static const float FACET_SPREAD = 0.0012;
static const float FACET_AREA = 0.000025;
/// Metres across the cells of the foam's net, one hole in each.
static const float3 NET_CELL = float3(0.34, 0.13, 0.045);
/// Metres from the eye past which reflections are the sky's alone.
static const float TRACE_END = 160;

/// Gusts and slicks: patches of rougher and smoother water, drawn out across the wind.
float gusts(float2 xz) {
    float2 w = normalize(sea.waves[0].xy);
    float2 q = float2(dot(xz, w), dot(xz, float2(-w.y, w.x)));
    float n = 0.6 * noises(q / float2(46, 120)).x + 0.4 * noises(q / float2(13, 31)).y;
    return lerp(0.8, 1.12, smoothstep(0.2, 0.8, n));
}

/// What is left to see of waves too small and far for a pixel, `away` metres off where one covers `along` metres of sea:
/// they come in groups, seen edge on as short dashes. -1 to 1, in cells no thinner than a few pixels, about the eye: at
/// that distance they do not seem to follow it.
float groups(float2 to, float away, float pixel, float along) {
    float octave = log2(max(along, 0.5) * 3);
    float turned = atan2(to.y, to.x);
    float o = 0;
    [unroll] for (uint i = 0; i < 2; i++) {
        float size = exp2(floor(octave) + float(i));
        // Wide enough across the view to be a dash, and each gone after some seconds.
        float2 q = float2(away / size, turned * away / (4 * sqrt(size * pixel) + 6 * pixel));
        float beat = water.time / (2 + 0.02 * size);
        float now = frac(beat);
        float n = lerp(valueNoise(q + 17.3 * (floor(beat) % 64), 4096, 106 + i), valueNoise(q + 17.3 * ((floor(beat) + 1) % 64), 4096, 106 + i), now) - 0.5;
        o += (i == 0 ? 1 - frac(octave) : frac(octave)) * 2 * n / sqrt(1 - 2 * now * (1 - now));
    }
    return o;
}

/// The share of the open sky a ray rising by `rise` sees over the waves whose slopes have deviation `sigma` (Smith's
/// shadowing for a Gaussian surface, as Walter et al. 2007 fit it).
float clears(float rise, float sigma) {
    float a = rise / (sqrt(max(1 - rise * rise, 1e-4)) * 1.414 * sigma);
    return a >= 1.6 ? 1 : 1 / (1 + (1 - 1.259 * a + 0.396 * a * a) / (3.535 * a + 2.181 * a * a));
}

/// Poisson limit of a distributed facet count. Each overlapping scale gets its share of the trials.
float flashes(float2 p, float expected) {
    if (expected <= 0 || expected > 12) return expected;
    int2 cell = int2(floor(p));
    float4 random = speckle.Load(int3(cell & 255, 0));
    float beat = water.time * lerp(3, 6, random.y) + random.x;
    float u = hashCell(cell + int2(0, 7919 * (int(floor(beat)) % 64)), 65536, 83);
    float prob = exp(-expected);
    float sum = prob;
    float count = 0;
    [loop] for (uint i = 1; i < 24 && u > sum; i++) {
        prob *= expected / float(i);
        sum += prob;
        count = float(i);
    }
    float pulse = sin(PI * frac(beat));
    return lerp(count * 2 * pulse * pulse, expected, smoothstep(6, 12, expected));
}

/// Quantise the footprint on the moving surface along and across the sun's path, not in screen rows.
float glitter(float2 rest, float pixel, float along, float density) {
    float expected = density * FACET_SPREAD * pixel * along / FACET_AREA;
    if (expected > 12 || expected < 1e-4) return 1;
    float2 axis = normalize(sky.sun_direction.xz + 1e-6);
    float2 p = float2(dot(rest, axis), dot(rest, float2(-axis.y, axis.x)));
    float2 level = log2(float2(along, pixel));
    float2 part = smoothstep(0, 1, frac(level));
    float2 q = p * exp2(-floor(level));
    float count = 0;
    [unroll] for (int i = 0; i < 4; i++) {
        float2 which = float2(i & 1, i >> 1);
        float2 w = lerp(1 - part, part, which);
        count += flashes(q * (1 - 0.5 * which), expected * w.x * w.y);
    }
    return lerp(count / expected, 1, smoothstep(6, 12, expected));
}

/// How much of a wave of number `k` is met by a march in strides of `stride` metres: none shorter than two.
float strided(float k, float stride) {
    return 1 - smoothstep(1.6, 3.2, k * stride);
}

/// The share of wave `i`, of number `k`, that turns the surface's normal: all of it where the grid or the march (`near`, in
/// strides of `stride` metres) gave it a shape. The others turn it only where the eye looks down on them (`level`): at a slant
/// the faces turned to it would cover too few pixels. The rest is roughness.
float keptOf(float k, uint i, float near, float stride, float level, float chop, float thin, float spacing) {
    float shaped = chop * (i >= TILED && i < TILED + 4 * BAND ? lerp(level, 1, near * strided(k, stride)) : level);
    return i < LIFTING ? lerp(shaped, thin * sea.grid.w, lifted(k, spacing)) : shaped;
}

/// How the shore's ground rises along x and z about `uv` of its map.
float2 groundRise(float2 uv) {
    float2 texel = float2(1.0 / 1024, 0);
    float2 rise = float2(shore_map.SampleLevel(sky_sampler, uv + texel, 0).g - shore_map.SampleLevel(sky_sampler, uv - texel, 0).g,
        shore_map.SampleLevel(sky_sampler, uv + texel.yx, 0).g - shore_map.SampleLevel(sky_sampler, uv - texel.yx, 0).g);
    return rise * (0.5 * sea.map.y / texel.x);
}

/// The share of the water at a point that is white, all of it decided here; `foamAt` draws the bubbles. `breaker` is
/// `ShoreWave.foam`, `ring` how near the surface what stands in the sea is, `behind` the metres of height by which the
/// run-up's edge has passed the point, below 0 for not yet.
float foamAmount(float breaker, float ring, float behind) {
    float edge = behind >= 0 ? 0.4 * exp(-behind / 0.006) : 0;
    return saturate(max(max(breaker, 0.5 * ring) * sea.grid.w, edge));
}

/// Whether the sea throws white water. It has a variant of its own, so that without it nothing changes, not by a last bit.
#ifdef THROWS
static const bool THROWN = true;
#else
static const bool THROWN = false;
#endif

float4 noises(float2 p) {
    return noises(speckle, band_sampler, p);
}

#ifdef THROWS
/// Submerged layers and surface coverage, averaged over half a metre around `uv`.
float2 layersAbout(float2 uv) {
    float2 sum = 0;
    [unroll] for (int i = 0; i < 8; i++) {
        float2 off = i < 4 ? 0.13 * float2(i < 2 ? i * 2 - 1 : 0, i < 2 ? 0 : i * 2 - 5) : 0.21 * float2((i & 1) * 2 - 1, (i & 2) - 1);
        float2 layers = live_foam.SampleLevel(sky_sampler, uv + off / LIVE_WINDOW, 0).rg;
        sum += float2(layers.x, hides(layers.y)) / 8;
    }
    return sum;
}
#else
/// The threads that foam gathers in, as drawn at `rest`: `x` how much of it is there for its share here, `y` the shade of the
/// creases between heaps, `zw` how it leans. `closed` is how far it has closed to a sheet, `fine` how much of each size of
/// thread a pixel can show, `frayed` the metres by which bubbles stand out into a hole. A sheet with round holes of many
/// sizes, which grow and run into one another as the foam thins.
float4 net(float2 rest, float closed, float3 fine, float frayed) {
    float2 bend = noises(rest / 0.19).xy - 0.5 + 0.5 * (noises(rest / 0.06).zw - 0.5);
    // Here the wide holes are the many, a step on the small ones.
    float wide = smoothstep(0.3, 0.7, noises(rest / 0.7).x);
    float3 much = float3(lerp(0.5, 1.15, wide), lerp(0.95, 0.75, wide), lerp(1.3, 0.95, wide)) * lerp(1.35, float3(0.5, 0.6, 0.75), closed);
    float4 o = float4(1, 1, 0, 0);
    [unroll] for (uint i = 0; i < 3; i++) {
        if (fine[i] <= 0) continue;
        float2 q = rest / NET_CELL[i] + bend * (i == 0 ? 0.6 : 1);
        int2 at = int2(floor(q - 0.5));
        float wall = 9;
        float2 way = 0;
        [unroll] for (int c = 0; c < 4; c++) {
            int2 cell = at + int2(c & 1, c >> 1);
            float3 lot = speckle.Load(int3((cell + int(i) * int2(73, 137)) & 255, 0)).xyz;
            float2 off = q - float2(cell) - 0.5 - 0.5 * (lot.xy - 0.5);
            float size = lot.z;
            float from = length(off) - much[i] * lerp(0.1, 0.62, size * size);
            if (from < wall) {
                wall = from;
                way = off;
            }
        }
        wall += frayed / NET_CELL[i];
        // Between two holes a wall is thin, or gone where they have run into one; where three meet it is thick.
        float stands = smoothstep(0, 0.22, wall);
        o.x *= lerp(lerp(0.6, 0.9, closed), lerp(0.05, 1.12, stands), fine[i]);
        o.y *= lerp(1, lerp(0.72, 1.1, smoothstep(0.02, 0.35, wall)), fine[i]);
        o.zw += fine[i] * 0.6 * (1 - smoothstep(0.05, 0.3, wall)) * way;
    }
    return o;
}

/// How much of `rest` a raft of loose bubbles covers where `much` foam lies: all of its middle, ever fewer bubbles outwards.
/// `seen` is 1 where a pixel shows single bubbles.
float raft(float2 rest, float much, float seen) {
    float2 bent = rest + 0.02 * noises(rest / 0.07).xy;
    float2 fine = noises(rest / 0.0065).xy;
    float grain = 0.35 * noises(bent / 0.05).z + 0.35 * noises(bent / 0.017).w + 0.3 * fine.x;
    float held = smoothstep(0.58, 0.8, lerp(0.5, grain, seen) + 0.42 * saturate(much / 1.3));
    return held * lerp(0.35, 1.1, saturate(much / 1.6)) * lerp(1, lerp(0.4, 1.6, fine.y), seen);
}
#endif

/// How high the bubbles stand at `rest`, 0 to 1: from 3 cm down to 5 mm, those as far as `finest` lets them be seen.
float froth(float2 rest, float finest) {
    return smoothstep(0.25, 0.75, 0.35 * noises(rest / 0.026).y + 0.3 * noises(rest / 0.011).x + 0.35 * lerp(0.5, noises(rest / 0.005).z, finest));
}

#ifdef THROWS
/// The froth on the live water at `p`, or on the sand that it has left, seen along `to` by a pixel that covers `pixel` metres across and
/// `along` that way: what shaders/froth.slang draws it from. The flecks say how much there is.
Froth frothLaid(float2 p, float2 to, float pixel, float along) {
    float2 uv = liveUv(live, p);
    float2 cell = float2(1.0 / float(live.side), 0);
    Froth o;
    // How far it is to where the water ends, by how it grows shallower.
    float2 ground = mapUv(sea, p);
    float4 tops; // evened out over a few cells, or each would leave its corner in the front
    [unroll] for (int t = 0; t < 4; t++) tops[t] = live_shape.SampleLevel(sky_sampler, uv + (t & 1 ? -1.3 : 1.3) * (t < 2 ? cell : cell.yx), 0).r;
    float deep = lerp(live_shape.SampleLevel(sky_sampler, uv, 0).r, dot(tops, 0.25), 0.6) - shore_map.SampleLevel(sky_sampler, ground, 0).g;
    float2 grows = float2(tops.x - tops.y, tops.z - tops.w) / (2.6 * live.cell) - groundRise(ground);
    float steep = max(length(grows), 0.01);
    o.inward = grows / steep;
    o.behind = deep / steep;
    // Keep the entire 1.5-cell stencil in the advancing wash. Blend back to the old pattern on the sand.
    float2 offset = o.inward * max(4 * live.cell - o.behind, 0) * smoothstep(-0.3, -0.1, o.behind);
    float2 inside = uv + offset / LIVE_WINDOW;
    float4 ways = live_nets.SampleLevel(sky_sampler, inside, 0);
    float first = frothShare(live.shore.x, noises(p / 1.7).x);
    // Foam is drawn out along the way it drifts.
    float2 drawn_out = lerp(ways.zw, ways.xy, first);
    drawn_out *= 0.16 / max(length(drawn_out), 0.4);
    // The layers that would hide as much, spread evenly.
    float found = 0;
    [unroll] for (int i = 0; i < 4; i++) found += 0.25 * hides(live_foam.SampleLevel(sky_sampler, uv + (to * (along * (float(i) - 1.5) / 4) + drawn_out * (float(i ^ 1) - 1.5) / 4) / LIVE_WINDOW, 0).g);
    float4 flow = live_flow.SampleLevel(sky_sampler, inside, 0);
    float film = live_flow.SampleLevel(sky_sampler, uv, 0).b;
    o.left = smoothstep(0.02, 0.3, film) * saturate(2 * found);
    o.sunk = 1 - smoothstep(0.65, 0.92, film);
    // Average coverage before converting back to layers, so dense rafts leave gaps between them.
    found = lerp(found, layersAbout(uv).y, 0.75);
    found = -log(max(1 - found, 0.002)) / 0.6;
    o.amount = frothOf(found);
    o.piled = 0.03 * smoothstep(-0.25, 0.3, -dot(flow.rg, o.inward)) * smoothstep(-2.4, -1.4, o.amount);
    float4 sides[4];
    [unroll] for (int s = 0; s < 4; s++) sides[s] = live_nets.SampleLevel(sky_sampler, inside + (s & 1 ? -1.5 : 1.5) * (s < 2 ? cell : cell.yx), 0);
    float4 along_x = sides[0] - sides[1];
    float4 along_z = sides[2] - sides[3];
    // Drawn out to twice its length foam looks as it does; more than that, a fold or a bend would comb it.
    float2x2 bent_a = float2x2(1, 0, 0, 1) - float2x2(along_x.xy, along_z.xy) / (3 * live.cell);
    float2x2 bent_b = float2x2(1, 0, 0, 1) - float2x2(along_x.zw, along_z.zw) / (3 * live.cell);
    float2 size_of = float2(length(float2(length(bent_a[0]), length(bent_a[1]))), length(float2(length(bent_b[0]), length(bent_b[1]))));
    float4 bend = abs(sides[0] + sides[1] - 2 * ways) + abs(sides[2] + sides[3] - 2 * ways);
    float2 whole = smoothstep(0.22, 0.45, float2(determinant(bent_a), determinant(bent_b)) / max(size_of, 1e-3)) * (1 - smoothstep(3, 4.5, size_of))
        * (1 - smoothstep(0.3, 0.8, float2(length(bend.xy), length(bend.zw)) / (1.5 * live.cell)));
    o.shows = float3(float2(first, 1 - first) * whole, 0);
    o.shows.z = 1 - o.shows.x - o.shows.y;
    // Several points on the wash can read the same wet sample. Restore the drift at each point.
    ways = foamDisplacement(ways, along_x, along_z, -offset, 3 * live.cell);
    o.rest[0] = p - ways.xy;
    o.rest[1] = p - ways.zw;
    o.rest[2] = p;
    o.drawn[0] = float2x2(bent_a[1].y, -bent_a[0].y, -bent_a[1].x, bent_a[0].x) / max(determinant(bent_a), 0.05);
    o.drawn[1] = float2x2(bent_b[1].y, -bent_b[0].y, -bent_b[1].x, bent_b[0].x) / max(determinant(bent_b), 0.05);
    o.drawn[2] = float2x2(1, 0, 0, 1);
    o.size = sqrt(pixel * along);
    o.heaves = 0;
    return o;
}

/// Metres that the water a breaking wave has churned bulges at most.
static const float BULGES = 0.1;

/// The share of its light that is left to what lies under it.
float3 leftUnder(FrothSeen seen, float3 sun, float3 around) {
    return (sun * seen.sun + around * seen.open) / max(sun + around, 1e-6);
}
#else
/// How high whitewater is heaped at `rest`, 0 to 1.
float heaps(float2 rest, float seen) {
    return 0.35 * noises(rest / 0.43).x + 0.35 * noises(rest / 0.15).y + 0.3 * lerp(0.5, noises(rest / 0.05).z, seen);
}

/// The live water's foam at `p`, `deep` metres over the ground, seen along `to` by a pixel that covers `pixel` metres across
/// and `along` that way. The flecks say how much there is, and `net` what of it shows between them.
Foam foamLaid(float2 p, float deep, float2 to, float pixel, float along) {
    float2 uv = liveUv(live, p);
    float side = LIVE_WINDOW;
    Foam o = { 0, 0, 1 };
    if (live.lively == 0) return o;
    float found = 0;
    float4 ways = live_nets.SampleLevel(sky_sampler, uv, 0);
    float first = netShare(live.shore.x, noises(p / 1.7).x);
    // Foam is drawn out along the way it drifts.
    float2 drawn_out = lerp(ways.zw, ways.xy, first);
    drawn_out *= 0.16 / max(length(drawn_out), 0.4);
    [unroll] for (int i = 0; i < 4; i++) found += 0.25 * live_foam.SampleLevel(sky_sampler, uv + (to * (along * (float(i) - 1.5) / 4) + drawn_out * (float(i ^ 1) - 1.5) / 4) / side, 0).g;
    // Behind the lip the water itself is white, until its bubbles have come up and the flecks are what is left.
    float white = smoothstep(0.15, 0.9, live_way.SampleLevel(sky_sampler, uv, 0).b);
    if (max(found, white) < 0.004) return o;
    // A large difference between neighbours would stretch the foam into streaks.
    float2 cell = float2(1.0 / float(live.side), 0);
    float4 along_x = live_nets.SampleLevel(sky_sampler, uv + cell, 0) - ways;
    float4 along_z = live_nets.SampleLevel(sky_sampler, uv + cell.yx, 0) - ways;
    float2 torn = sqrt(float2(dot(along_x.xy, along_x.xy) + dot(along_z.xy, along_z.xy), dot(along_x.zw, along_x.zw) + dot(along_z.zw, along_z.zw))) / live.cell;
    float3 shares = float3(first, 1 - first, 0) * float3(1 - smoothstep(0.35, 0.9, torn), 0);
    shares.z = 1 - shares.x - shares.y;
    float2 rests[3] = { p - ways.xy, p - ways.zw, p };
    float seen = 1 - smoothstep(0.012, 0.04, sqrt(pixel * along));
    float lit = 1;
    // So is it where a front has pushed a bank of it together: that swells and thins, and is broken through.
    float bank = smoothstep(1.5, 4, found);
    if (max(white, bank) > 0) {
        float2 sun = sky.sun_direction.xz * (0.05 / max(length(sky.sun_direction.xz), 0.2));
        float2 high = 0; // here, and a hand towards the sun
        [loop] for (uint h = 0; h < 3; h++) if (shares[h] > 0.01) high += shares[h] * float2(heaps(rests[h], seen), heaps(rests[h] + sun, seen));
        float heaped = high.x;
        found = found * lerp(1, lerp(0.05, 1.1, smoothstep(0.36, 0.62, heaped)), bank) + 2.2 * white * smoothstep(0.38, 0.72, heaped + 0.12 * white);
        lit = lerp(1, clamp(0.55 + 0.7 * heaped + 1.6 * (heaped - high.y), 0.4, 1.2), max(white, bank));
    }
    // The front of a wash carries it in lobes, with next to none between.
    float lobes = lerp(0.1, 1.6, smoothstep(0.35, 0.65, 0.65 * noises(p / 0.9).y + 0.35 * noises(p / 0.23).z));
    found *= lerp(lobes, 1, smoothstep(0.02, 0.08, deep));
    float much = found * smoothstep(0.1, 1, found); // lone flecks are a bubble or two
    float closed = smoothstep(0.3, 2.6, found);
    // Towards a patch's edge its holes grow till the walls break; the walls themselves stay white.
    much = lerp(much, lerp(1, 1.7, closed) * smoothstep(0.08, 0.45, found), 0.7);
    // A net wants foam a few of its cells across, and enough of it: a smaller patch, or what is left of a net, is a raft of bubbles.
    float broad = max(smoothstep(0.4, 1.2, found), white);
    if (broad > white) {
        float round_about = 0;
        [unroll] for (int n = 0; n < 4; n++) round_about += 0.25 * min(live_foam.SampleLevel(sky_sampler, uv + 0.28 * float2(n < 2 ? n * 2 - 1 : 0, n < 2 ? 0 : n * 2 - 5) / side, 0).g, 1.5);
        broad = max(broad * smoothstep(0.25, 0.8, round_about), white);
    }
    float loose = 0;
    if (broad < 1) [loop] for (uint l = 0; l < 3; l++) if (shares[l] > 0.01) loose += shares[l] * raft(rests[l], found, seen);
    float3 fine = 1 - smoothstep(0.15, 0.5, sqrt(pixel * along) / NET_CELL);
    float bubbles = 1 - smoothstep(0.004, 0.011, sqrt(pixel * along));
    float high = 0.5;
    if (bubbles > 0) {
        float2 sun = sky.sun_direction.xz * (0.004 / max(length(sky.sun_direction.xz), 0.2));
        float finest = 1 - smoothstep(0.0015, 0.004, pixel);
        float2 pair = 0;
        [loop] for (uint j = 0; j < 3; j++) if (shares[j] > 0.01)
            pair += shares[j] * float2(froth(rests[j], finest), froth(rests[j] + sun, finest));
        high = pair.x;
        lit *= lerp(1, clamp(lerp(0.6, 1.3, high) + 1.2 * (high - pair.y), 0.35, 1.5), bubbles);
    }
    float4 drawn = float4(1, 1, 0, 0);
    if (fine.x > 0 && broad > 0) {
        drawn = 0;
        [loop] for (uint d = 0; d < 3; d++) if (shares[d] > 0.01) drawn += shares[d] * net(rests[d], closed, fine, 0.03 * bubbles * (high - 0.5));
        // Thin foam is fewer bubbles, not a thinner white.
        float there = much * drawn.x;
        drawn.x *= lerp(1, smoothstep(0.68, 1.12, high + 0.7 * there) * lerp(0.6, 1.5, high), bubbles);
    }
    much = lerp(loose, much * drawn.x, broad);
    drawn = lerp(float4(1, 1, 0, 0), drawn, broad);
    o.cover = 1 - exp(-1.4 * much);
    // It stands the higher the more of it there is, and a low sun leaves the side of a raft that looks away from it in shade.
    float2 sunward = sky.sun_direction.xz * (0.07 / max(length(sky.sun_direction.xz), 0.2));
    float before_sun = live_foam.SampleLevel(sky_sampler, uv + sunward / side, 0).g - found;
    o.thick = lerp(0.35, 1.15, 1 - exp(-0.5 * much)) * drawn.y * lerp(1, 0.6, saturate(0.45 * before_sun)) * lit;
    o.lean = drawn.zw;
    float texel = 1.0 / float(live.foam_side);
    float near = 1 - smoothstep(0.4, 1.2, pixel / (side * texel));
    if (near > 0) {
        o.lean -= 0.5 * near * float2(live_foam.SampleLevel(sky_sampler, uv + float2(texel, 0), 0).g - live_foam.SampleLevel(sky_sampler, uv - float2(texel, 0), 0).g,
            live_foam.SampleLevel(sky_sampler, uv + float2(0, texel), 0).g - live_foam.SampleLevel(sky_sampler, uv - float2(0, texel), 0).g);
    }
    return o;
}
#endif

/// Of light that turns by an angle with cosine `c` in the water, the share a steradian: silt and plankton throw it on ahead
/// (Henyey and Greenstein 1941), so a wave with the sun behind it glows. Over the share `Water.scattering` counts, light that
/// turns far enough to matter: about as much as an even spread for the angles that calm water is seen at.
static const float AHEAD = 0.8;
float thrown(float c) {
    return (1 + AHEAD) / (4 * PI) * pow(1 + AHEAD * AHEAD - 2 * AHEAD * c, -1.5);
}

/// How full of sand the water at `p` is, 0 to 1, over a ground `ground` metres above the still sea. A wave breaks where the
/// water is 1.3 times as deep as it is high, about 2.2 times the swell, and beats the ground up from there to the shore; the
/// sand has not sunk when the next one comes.
/// shortcut: by the depth and the swell alone, until the live water carries sand itself.
float stirred(float2 p, float ground) {
    if (live.lively < 2) return 0;
    return smoothstep(2.4, 0.7, -ground / max(2.2 * sea.shore.z, 0.1)) * lerp(0.45, 1, noises((p + 0.12 * water.time) / 2.7).x);
}

/// The sea's water that is `sandy`, 0 to 1.
Water carrying(float sandy) {
    Water w = water;
    w.absorption.rgb += sandy * sea.silt_absorption.rgb;
    w.scattering.rgb += sandy * sea.silt_scattering.rgb;
    return w;
}

/// The light in the water that comes up at `p` towards the eye, after `path` metres along `ray` at most. The sun's and the
/// sky's light fades on its way down as it does on its way back, and through a thin crest it comes from behind. `height` is
/// the live water's at `p` over the sea, `share` how much of it is drawn, `air` its bubbles, `w` the water.
float3 lit(Water w, float3 p, float3 ray, float path, float3 sun, float3 around, float height, float share, float air) {
    static const uint STEPS_IN = 4;
    // Bubbles scatter all colours, and absorb none.
    float bubbles = 2 * air;
    float3 lost = w.absorption.rgb + w.scattering.rgb + bubbles;
    float mean = max(dot(lost, 1.0 / 3), 1e-6);
    float most = 1 - exp(-mean * path);
    float3 down = refract(-sky.sun_direction.xyz, float3(0, 1, 0), 1 / IOR);
    float3 from_sun = (w.scattering.rgb * thrown(dot(down, -ray)) + bubbles / (4 * PI)) * (1 - fresnelSchlick(saturate(sky.sun_direction.y), float3(0.02)).x) * sun;
    float3 from_sky = (w.scattering.rgb + bubbles) * 2 / (4 * PI) * around;
    float3 sum = 0;
    [unroll] for (uint i = 0; i < STEPS_IN; i++) {
        // As many metres apart as the light that comes from there is worth.
        float s = -log(1 - (float(i) + 0.5) / STEPS_IN * most) / mean;
        float over = -ray.y * s;
        if (share > 0) over += share * (live_shape.SampleLevel(sky_sampler, liveUv(live, p.xz + ray.xz * s + down.xz / down.y * max(over, 0)), 0).r - height);
        over = max(over, 0);
        sum += exp(lost * -s + mean * s) * (from_sun * exp(lost * (over / down.y)) + from_sky * exp(lost * (-1.2 * over)));
    }
    return sum * most / (mean * STEPS_IN);
}

/// How the waves over `q`, `deep` metres down, gather the sun's light there or spread it, 1 on average.
float gathered(float2 q, float deep) {
    float2 uv = (sea.tile.xy + q - view.eye.xz) / TILE;
    float e = 1.5 / 512;
    float4 bend = bands.SampleLevel(band_sampler, uv + float2(e, 0), 0) + bands.SampleLevel(band_sampler, uv - float2(e, 0), 0) + bands.SampleLevel(band_sampler, uv + float2(0, e), 0)
        + bands.SampleLevel(band_sampler, uv - float2(0, e), 0) - 4 * bands.SampleLevel(band_sampler, uv, 0);
    float lens = dot(bend, 1) / (e * TILE * e * TILE);
    return clamp(1 / max(1 + 0.25 * deep * lens, 0.3), 0.55, 2.6);
}

/// What the lip of a breaking wave sends to the eye along `v`: a sheet of water thinner than a hand at its edge, that
/// the light behind it comes through. `ripple` is the slope of what stands on it.
float3 lipLight(Water w, Lip lip, float3 p, float3 v, float2 ripple, float3 sun, float3 around) {
    float3 n = normalize(lip.normal - 0.35 * float3(ripple.x, 0, ripple.y));
    if (dot(n, v) < 0) n = normalize(n - 1.02 * v * dot(n, v));
    float fresnel = fresnelSchlick(saturate(dot(n, v)), float3(0.02)).x;
    float3 dark = 0.12 * skyDiffuse(float3(0, 1, 0), false);
    float3 r = reflect(-v, n);
    float3 reflected = lerp(dark, skyDiffuse(normalize(float3(r.x, max(r.y, 0.02), r.z)), false), smoothstep(-0.15, 0.15, r.y));
    float3 l = sky.sun_direction.xyz;
    float3 h = normalize(v + l);
    float facing = saturate(dot(n, l));
    float3 glint = distributionGGX(saturate(dot(n, h)), 0.02) * visibilitySmithGGX(max(dot(n, v), 1e-3), max(facing, 1e-3), 0.02) * fresnelSchlick(saturate(dot(v, h)), float3(0.02)) * facing * sun;
    float3 ray = refract(-v, n, 1 / IOR);
    // Behind the hollow and under the crest is the whole wave.
    float thick = lerp(0.06 * lip.high, 1.5, lip.along < LIP_EDGE ? smoothstep(0.7 * LIP_EDGE, 0, lip.along) : smoothstep(LIP_EDGE, LIP_EDGE + 0.1, lip.along));
    float3 behind = lerp(dark, skyDiffuse(normalize(float3(ray.x, max(ray.y, 0.02), ray.z)), false), smoothstep(-0.2, 0.2, ray.y));
    // The lip hangs before the sky there.
    float seen = 1 - 0.8 * lip.hollow;
    return seen * fresnel * reflected + glint + (1 - fresnel) * (lerp(1, 0.7, lip.hollow) * lit(w, p, ray, thick, sun, around, p.y - sea.map.z, 1, 0) + (1 - lip.hollow) * transmittance(w, thick) * behind);
}

/// The sea's light at pixel `at`, whose surface lies at depth `d` before `behind`, the scene there at depth `behind_d`.
float4 surface(float2 at, float d, float3 behind, float behind_d) {
    float3 eye = view.eye.xyz;
    float3 bed = worldAt(view, at, behind_d);
    float3 p = worldAt(view, at, d);
    float away = length(p - eye);
    float3 v = (eye - p) / away;
    float2 to = normalize(v.xz + 1e-6);
    // Metres a pixel covers across the view, and along it were the sea level.
    float pixel = away / view.proj_px;
    float level_along = pixel / max(v.y, 0.005);
    // Along it on the surface as it stands, from the pixels about it: many times more behind a crest than before it, and
    // sideways too where the crest runs aslant.
    float along = 0;
    if (away > 8) [unroll] for (uint j = 0; j < 4; j++) {
        int2 side = int2(j < 2, j >= 2) * ((j & 1) != 0 ? 1 : -1);
        float beside = sea_depth.Load(int3(int2(at) + side, 0));
        float gap = beside > 0 ? abs(dot(worldAt(view, at + float2(side), beside).xz - p.xz, to)) : j < 2 ? 0 : level_along;
        along += 0.5 * min(gap, 8 * level_along);
    }
    along = clamp(along, pixel, 8 * level_along);
    float spacing = gridSpacing(sea, length(p.xz - eye.xz));
    float4 m = shore_map.SampleLevel(sky_sampler, mapUv(sea, p.xz), 0);
    float deep = max(-m.g, 0);
    float under = max(p.y - bed.y, 0);

    // The waves that run in, where the water seen here comes from.
    float share = liveShare(live, p.xz);
    ShoreWave s = {};
    if (share < 1) s = shoreWave(sea.shore, p.xz, m.r, deep);
    float2 rise = s.slope * m.ba;
    float2 drift = 0;
    float2 from = p.xz - sea_moved.Load(int3(int2(at), 0));
    float uneven = 0; // the variance of its slope along the view within the pixel
    if (share > 0) {
        float4 shape = 0;
        [unroll] for (uint i = 0; i < 4; i++) {
            float4 tap = live_shape.SampleLevel(sky_sampler, liveUv(live, from + to * (along * (float(i) - 1.5) / 4)), 0);
            shape += 0.25 * tap;
            uneven += 0.25 * dot(tap.gb, to) * dot(tap.gb, to);
        }
        uneven = share * max(uneven - dot(shape.gb, to) * dot(shape.gb, to), 0);
        s.height = lerp(s.height, shape.r, share);
        rise = lerp(rise, shape.gb, share);
        s.foam = lerp(s.foam, shape.a, share);
        drift = share * live_flow.SampleLevel(sky_sampler, liveUv(live, from), 0).rg;
    }
    // Near the eye, a triangle's depth derivative would stamp its edges into every reflection.
    float projected = pixel / max(abs(v.y - dot(rise, v.xz)), 0.05);
    along = lerp(clamp(projected, pixel, 8 * level_along), along, smoothstep(8, 24, away));
    // A sheet of water a few millimetres deep lies on the ground as the film past its edge does.
    if (under < 0.04) rise = lerp(groundRise(mapUv(sea, p.xz)), rise, smoothstep(0.005, 0.04, under));

    // The slopes a pixel resolves, and the variance of those it does not. Breaking waves leave slicks in the shallows, and
    // short waves draw together on a crest that runs under them and apart in the trough.
    float chop = lerp(gusts(p.xz), 0.95, smoothstep(8, 40, level_along)) * sea.grid.w;
    chop *= lerp(lerp(0.7, 1, smoothstep(0.3, 0.7, noises(p.xz / 5).z)), 1, smoothstep(1.5, 7, m.r));
    chop *= clamp(1.15 + 1.8 * s.height / max(deep, 0.2), 0.6, 2);
    // Wind ripples cross the still shoreline with the run-up, just as on the grid.
    deep = max(s.height - m.g, 0);
    float thin = carries(deep);
    chop *= thin;
    // The long waves' slope, and where the water they moved here rests.
    float2 rest = from - eye.xz;
    float2 carried = 0;
    // Those that lift the grid beside them move it by a hand at most, and cost as much as the rest of this.
    [loop] for (uint j = 0; j < TILED; j++) {
        float4 w = sea.waves[j];
        float k = length(w.xy);
        if (spacing * k > 2.4) break; // the rest are shorter: `lifted` has them at 0
        float a = thin * lifted(k, spacing) * w.z * shallow(k, deep) * sin(dot(w.xy, rest) + w.w);
        carried -= a * w.xy;
    }
    float near = 1 - smoothstep(0.5 * RELIEF_END, RELIEF_END, away);
    float stride = 0;
    if (near > 0 && chop > 0) {
        // Each band by the wave in its middle.
        float4 band = 0;
        float left = 0;
        [unroll] for (uint b = 0; b < 4; b++) {
            uint middle = TILED + b * BAND + BAND / 2;
            float k = length(sea.waves[middle].xy);
            band[b] = chop * shallow(k, deep) * (1 - (middle < LIFTING ? lifted(k, spacing) : 0));
            left += band[b] * band[b] * 0.5 * BAND * sea.waves[middle].z * sea.waves[middle].z;
        }
        // The ray falls `fall` metres a metre against the long waves' own slope; it can meet the others this far each way.
        float fall = max(v.y / length(v.xz) - dot(rise * sea.grid.w + carried, to), 0.08);
        float reach = min(1.8 * sqrt(left) / fall, 1.2);
        float step = 2 * reach / RELIEF_STEPS;
        stride = step;
        [unroll] for (uint b = 0; b < 4; b++) band[b] *= strided(length(sea.waves[TILED + b * BAND + BAND / 2].xy), stride);
        float u = -reach - step * gradientNoise(at + 5.588238 * float(shadow.frame & 63));
        float over = 1;
        [loop] for (uint j = 0; j < RELIEF_STEPS + 1; j++) {
            float next = -u * fall - dot(band, bands.SampleLevel(band_sampler, (sea.tile.xy + rest - to * u) / TILE, 0));
            if (next <= 0) {
                u -= step * saturate(-next / max(over - next, 1e-4));
                break;
            }
            over = next;
            u += step;
        }
        rest -= to * (u * near);
    }
    float2 slope = 0;
    float2 lift = 0; // of those waves here, and its variance
    float level = lerp(0.9, 1, smoothstep(0.08, 0.5, v.y));
    float3 wind = lerp(sea.variance.xyz, windSlopes(live.wind), smoothstep(1, 3, length(live.wind)));
    float spectrum = max(sea.variance.x + sea.variance.y, 1e-6);
    float strength = chop * chop * shallow(sea.variance.w, deep);
    float3 spread = wind * strength;
    float resolvedPower = 0;
    // Any wave can stand in a ray's way, also those the pixel resolves.
    float rough = sqrt(max(to.x * to.x * spread.x + to.y * to.y * spread.y + 2 * to.x * to.y * spread.z, 1e-6));
    // Of a small crest's face, which is turned to the eye, a pixel covers less than of the level; behind a large one, no less.
    float steep = lerp(1, lerp(0.3, 1, saturate(1.2 * (along / level_along - 1))), near);
    // Up close the bands' map has them ready, each band taken as the wave in its middle; further off a pixel tells their own
    // waves apart.
    bool ready = along * steep < 0.05;
    if (ready) {
        float2 at_tile = sea.tile.xy + rest;
        float e = TILE / TILE_TEXELS;
        float4 x1 = bands.SampleLevel(band_sampler, (at_tile + float2(e, 0)) / TILE, 0);
        float4 x0 = bands.SampleLevel(band_sampler, (at_tile - float2(e, 0)) / TILE, 0);
        float4 z1 = bands.SampleLevel(band_sampler, (at_tile + float2(0, e)) / TILE, 0);
        float4 z0 = bands.SampleLevel(band_sampler, (at_tile - float2(0, e)) / TILE, 0);
        [unroll] for (uint b = 0; b < 4; b++) {
            uint middle = TILED + b * BAND + BAND / 2;
            float4 w = sea.waves[middle];
            float k = length(w.xy);
            float2 across = float2((w.x * to.y - w.y * to.x) * pixel, dot(w.xy, to) * along * steep);
            float a = keptOf(k, middle, near, stride, level, chop, thin, spacing) * shallow(k, deep) * exp(-FILTER * dot(across, across));
            // The differences lose a little of the shorter ones.
            float part = a * (k * e) / sin(k * e) / (2 * e);
            slope += part * float2(x1[b] - x0[b], z1[b] - z0[b]);
            float power = 0.5 * float(BAND) * a * a * w.z * w.z;
            lift += float2(a * 0.25 * (x1[b] + x0[b] + z1[b] + z0[b]), power);
            resolvedPower += power * k * k;
        }
    }
    [loop] for (uint i = 0; i < (ready ? TILED : TILED + 4 * BAND); i++) {
        float4 w = sea.waves[i];
        float k = length(w.xy);
        // A crest's face is turned to the eye, so a pixel covers less of it than of the level.
        float2 across = float2((w.x * to.y - w.y * to.x) * pixel, dot(w.xy, to) * along * steep);
        float blur = FILTER * dot(across, across);
        if (blur > 5) {
            if (0.09 * FILTER * k * k * pixel * pixel > 5) break; // and so are all shorter ones
            continue;
        }
        float a = w.z * exp(-blur) * shallow(k, deep) * keptOf(k, i, near, stride, level, chop, thin, spacing);
        float2 turn;
        sincos(dot(w.xy, rest) + w.w, turn.x, turn.y);
        slope -= a * turn.x * w.xy;
        lift += float2(a * turn.y, 0.5 * a * a);
        resolvedPower += 0.5 * a * a * k * k;
    }
    // A sum of sines is as round above as below. Wind waves are sharp at their crests and flat between them.
    slope *= clamp(1.15 + 0.5 * lift.x / sqrt(max(lift.y, 1e-8)), 0.35, 2.2);
    // None stands steeper than about 25 degrees: it would break.
    slope /= sqrt(1 + dot(slope, slope) / 0.08);
    // The short waves ride the moving surface. Transfer only the slope power a pixel resolves
    // out of the reflection lobe. Both bands use the same filter at all viewing distances.

    float2 broken = live.lively != 0 && share > 0 ? live_way.SampleLevel(sky_sampler, liveUv(live, from), 0).ba : 0;
    // No air is under a lip that has not landed yet.
    float air = broken.x * (THROWN ? lerp(0.1, 1, rolledOver(broken.y)) : 1);
    float fresh = air;
    float churn = lerp(smoothstep(0, 0.35, s.foam), smoothstep(0, 0.6, air), share) * thin * sea.grid.w;
    float footprint = length(float2(pixel, along * steep)) * 0.7071;
    float2 k = float2(length(sea.waves[TILED + 5 * BAND].xy), length(sea.waves[TILED + 7 * BAND].xy));
    float2 resolved = exp(-FILTER * k * k * footprint * footprint);
    float close = resolved.y * (1 - smoothstep(0.004, 0.012, pixel));
    if (resolved.x > 0.01 && chop > 0) {
        float2 coord = sea.tile.xy + rest - 0.05 * drift - 0.04 * slope;
        float4 ripples = fine_bands.SampleLevel(band_sampler, coord / FINE_TILE, 0);
        float2 a = resolved * chop * float2(shallow(k.x, deep), shallow(k.y, deep));
        slope += a.x * ripples.xy + a.y * ripples.zw;
        float2 amplitude = float2(sea.waves[TILED + 5 * BAND].z, sea.waves[TILED + 7 * BAND].z);
        float2 energy = a * k * amplitude;
        resolvedPower += dot(float2(BAND, 0.5 * (WAVES - TILED - 6 * BAND)), energy * energy);
        // The shortest waves on a breaking face run across the background sea.
        if (churn > 0) {
            float4 broken = fine_bands.SampleLevel(band_sampler, float2(-from.y, from.x) / FINE_TILE, 0);
            float2 turn = resolved.x * broken.xy + resolved.y * broken.zw;
            slope += churn * float2(turn.y, -turn.x);
        }
    }
    // Keep the wave normals and the unresolved slopes on the same measured energy budget.
    slope *= sqrt((wind.x + wind.y) / spectrum);
    spread = wind * max(strength - resolvedPower / spectrum, 0.06 * strength) + uneven * float3(to * to, to.x * to.y);
    slope += rise * sea.grid.w;
    float far = smoothstep(1.5, 8, level_along) * thin;
    if (far > 0) slope += to * (far * FAR_GROUPS * rough * groups(to, away, pixel, level_along));
    // Read the suspended bubbles independently of the foam. Deep beds see only the aerated upper layer.
    if (live.lively != 0 && share > 0) {
#ifdef THROWS
        // Only submerged flecks make a haze. Fresh air forms moving clouds below, and surfaced flecks have their own cover.
        air = 1 - exp(-0.8 * layersAbout(liveUv(live, from)).x);
#else
        float2 layers = live_foam.SampleLevel(sky_sampler, liveUv(live, from), 0).rg;
        air = 1 - (1 - air) * exp(-dot(layers, float2(0.8, 0.18)));
#endif
    }
    // A sheet as thin as the film shows the sand's grain as that does.
    spread.xy = max(spread.xy, lerp(0.0025, 4e-5, smoothstep(0.01, 0.08, under))) + 0.015 * churn;
    spread.z = clamp(spread.z, -0.9 * sqrt(spread.x * spread.y), 0.9 * sqrt(spread.x * spread.y));

    float4 clip = mul(sky.view_proj, float4(p, 1));
    float2 uv = clip.xy / clip.w * float2(0.5, -0.5) + 0.5;
    uint cascade;
    float3 sun = sky.sun_illuminance.rgb * sunVisibilityUv(p, float3(0, 1, 0), uv, cascade);
    float3 open = skyIrradiance(float3(0, 1, 0));
    float3 around = gi.on != 0 ? giAtUv(p, uv) : open;
    float kept = gi.on != 0 ? giKept(around, open) : 1;

    // What the facets in the pixel reflect, over the slopes along the view, each by its Fresnel and by how much of it the
    // eye sees: at grazing angles those that lean towards it, which mirror higher sky. Gauss and Legendre's points from
    // the first slope the eye sees to three deviations: within 7% of the integral, where points over all slopes gave the
    // horizon's glare up to half too much weight.
    float sigma = sqrt(max(to.x * to.x * spread.x + to.y * to.y * spread.y + 2 * to.x * to.y * spread.z, 1e-6));
    // Up close, where few are hidden, three do.
    static const float AT[8] = { 0.0469, 0.2308, 0.5, 0.7692, 0.9531, 0.1127, 0.5, 0.8873 };
    static const float WEIGHT[8] = { 0.1185, 0.2393, 0.2844, 0.2393, 0.1185, 0.2778, 0.4444, 0.2778 };
    // None that shows faces away: what stands before it would hide it.
    slope -= to * max(dot(slope, to) - v.y / length(v.xz) - 1.5 * sigma, 0);
    float least = clamp((dot(slope, to) - v.y / length(v.xz)) / sigma, -3, 2);
    float3 reflected = 0;
    float seen = 0;
    float mirror = 0;
    float3 n = 0;
    // A ray that rises little meets another wave, which is as dark as the sea seen from above.
    float3 low = 0.12 * skyClear(normalize(float3(-to.x, 1, -to.y)));
    [loop] for (uint k = along < 0.6 ? 5 : 0; k < (along < 0.6 ? 8 : 5); k++) {
        float lean = lerp(least, 3, AT[k]);
        float2 z = slope - to * (sigma * lean);
        float3 facet = normalize(float3(-z.x, 1, -z.y));
        float cosine = dot(facet, v);
        if (cosine <= 0) continue;
        float share = 0.3989 * (3 - least) * WEIGHT[k] * exp(-0.5 * lean * lean) * cosine / facet.y;
        float f = fresnelSchlick(cosine, float3(0.02)).x;
        float3 r = reflect(-v, facet);
        r = normalize(float3(r.x, max(r.y, 0.02), r.z));
        reflected += share * f * lerp(low, skyClear(r), clears(r.y, rough));
        mirror += share * f;
        seen += share;
        n += share * facet;
    }
    float fresnel = mirror / max(seen, 1e-6);
    reflected /= max(mirror, 1e-6);
    n = normalize(n);
    float3 middle = reflect(-v, n);
    middle = normalize(float3(middle.x, max(middle.y, 0.02), middle.z));
#ifdef WEATHER
    // The clouds once, for the middle of them all, before the sky that the facets mirror: five times over they cost more than the waves.
    reflected = cloudy(reflected, middle, false);
#endif
    reflected *= kept;
    float shows = smoothstep(TRACE_END, 0.6 * TRACE_END, away) * smoothstep(0.025, 0.045, fresnel);
    if (shows > 0) {
        float3 hit;
        float fade;
        if (trace(view, scene, depth, p, middle, gradientNoise(at + 5.588238 * float(shadow.frame & 63)), hit, fade))
            reflected = lerp(reflected, hit, fade * shows);
    }

    // The sun off the facets at the half vector's slope.
    float3 l = sky.sun_direction.xyz;
    float3 h = normalize(v + l);
    float3 glint = 0;
    if (l.y > 0 && h.y > 0.05) {
        float2 z = -h.xz / h.y - slope;
        // Far off the sun's path is narrower than that variance has it, as the sea is darker there.
        float3 facets = spread * lerp(1, 0.6, smoothstep(1, 12, along));
        float2 var = facets.xy + 5e-6; // the sun's disc
        float det = var.x * var.y - facets.z * facets.z;
        float e = (z.x * z.x * var.y + z.y * z.y * var.x - 2 * z.x * z.y * facets.z) / det;
        float density = exp(-0.5 * e) / (2 * PI * sqrt(det));
        glint = min(density * fresnelSchlick(saturate(dot(v, h)), float3(0.02)).x / (4 * pow(h.y, 4) * max(seen, 0.01)), 4000) * sun;
        if (close < 0.99) glint *= lerp(glitter(from, pixel, along, density), 1, close);
        glint *= clears(l.y, rough);
    }

    float path;
    float3 through = refracted(view, scene, depth, p, n, v, d, under, bed, behind, path);
    float3 ray = refract(-v, n, 1 / IOR);
    Lip lip = {};
    if (share > 0) lip = lipAt<THROWN>(live, live_shape, live_way, sky_sampler, from, -m.ba, m.g, spacing);
    float aeration = share * air * min(1, 0.25 / max(path, 1e-4));
    Water here = water;
    if (THROWN) here = carrying(stirred(from, m.g));
    float3 body = lit(here, p, ray, path, sun, around, s.height, share, aeration);
#ifdef THROWS
    Froth over = {};
    if (share > 0) over = frothLaid(from, to, pixel, along);
    // Its own water turns white where it falls and slides down, and the streaks go with it.
    float turned = 0;
    float2 slid = share > 0 ? live_moves.SampleLevel(sky_sampler, liveUv(live, from), 0).ba : 0;
    if (slid.y > 0) {
        float2 crestwise = float2(dot(from, float2(m.a, -m.b)), slid.x);
        float streaks = 0.6 * noises(crestwise / float2(0.11, 0.35)).x + 0.4 * noises(crestwise / float2(0.04, 0.2) + 7.1).y;
        turned = share * whitened(slid, streaks, 0.6 * noises(from / 1.3).x + 0.4 * noises(from / 0.4).z);
    }
    // Preserve the layer in shallow wash where flecks cannot sink.
    over.amount -= 1.5 * smoothstep(0.1, 0.6, fresh) * smoothstep(0.03, 0.2, s.height - m.g);
    over.amount = max(over.amount, lerp(-3.5, 0.5, turned));
    // Water on a face that goes over is clear until the white has come down to it: its air lit it all over at once, as a grey sheet.
    fresh = max(fresh * (1 - slid.y), turned * turned);
    air *= lerp(1, turned, slid.y);
    // A face as steep as this has its own roll before it, white and mostly in the sun, which lights it from below.
    float3 all_round = around + 0.2 * (sun * saturate(l.y) + around) * smoothstep(0.2, 0.6, length(rise));
    // What tumbles is loose, and the sun shines through its lumps.
    all_round += 0.12 * turned * sun;
    // The eddies in water that has just broken lift its surface by their speed squared over twice the pull of the earth, some centimetres,
    // until they have died down (Brocchini and Peregrine 2001). Froth lies on that in lumps.
    // A thin wash cannot support the full relief, even where the bed is almost level.
    float churned = share * smoothstep(0.05, 0.55, fresh + 0.25 * s.foam) * (1 - smoothstep(0.03, 0.09, pixel)) * smoothstep(0, 2 * BULGES, deep);
    churned *= smoothstep(-2.5, -1, over.amount);
    if (churned > 0.01) over.heaves = BULGES * churned;
    // Froth that a front pushes before itself is as lumpy as it is thick, however thin the water. Its edge stays where it is: there it starts from nothing.
    over.heaves = max(over.heaves, 1.2 * share * over.piled * smoothstep(0.03, 0.12, over.behind) * (1 - smoothstep(0.2, 0.6, over.behind)) * (1 - smoothstep(0.03, 0.09, pixel)));
    // Froth beats bubbles into the first hands of water, which take no light and send much of it back: two streams through a
    // layer 20 deep, where one ray in seven is turned. Milk, tinted by the water it goes through.
    // A sixth of the first hands under a breaking crest is air, in bubbles about a millimetre large (Deane and Stokes 2002): so many metres of
    // it on the way down send back as much as the same over 6 mm more.
    // It lies in clouds as the eddies have it, which go with the water.
    float clouds = 0;
    [loop] for (uint c = 0; c < 3; c++) if (over.shows[c] > 0.01) clouds += over.shows[c] * (0.55 * noises(over.rest[c] / 0.6 + 3.7).x + 0.45 * noises(over.rest[c] / 0.21 + 1.3).y);
    float milk = share * (1.5 * air + 7 * smoothstep(0, 1, fresh) * smoothstep(0.3, 0.75, clouds)) * saturate(under / 0.25);
    // A face that looks away from the sun is a little darker: most comes to it through the wave.
    // Light goes the less far in it the more bubbles turn it round, and takes on the less colour: what so deep a layer of both sends back (Kubelka and Munk).
    float3 dyes = here.absorption.rgb / max(4 * milk, 1e-3);
    milk /= 1 + milk;
    body = lerp(body, 0.9 / PI * (sun * lerp(saturate(l.y), saturate(dot(normalize(float3(-rise.x, 1, -rise.y)), l)), 0.17) + all_round) * (1 + dyes - sqrt(dyes * (dyes + 2))), milk);
#endif
    // What lies on the bottom is lit through the water, in the net of light that the waves above it make.
    float sunk = path * saturate(-ray.y);
    through *= transmittance(here, 1.2 * sunk);
    float net = (1 - smoothstep(0.01, 0.04, pixel)) * smoothstep(0, 0.06, sunk) * exp(-2 * sunk) * thin;
    if (net > 0.01) {
        float3 low_sun = sun * saturate(l.y);
        through *= lerp(1, gathered(p.xz + ray.xz * path, sunk), net * dot(low_sun, 1) / max(dot(low_sun + around, 1), 1e-6));
    }

    // Foam rides the breakers, and rings whatever stands in the sea.
    float ground = shore_map.SampleLevel(sky_sampler, mapUv(sea, bed.xz), 0).g + sea.map.z;
    float ring = (1 - smoothstep(0.01, 0.07, under)) * smoothstep(0.1, 0.25, bed.y - ground);
    Foam foam = { 0, 0, 1 };
    if (share < 1) foam = foamOn(from, drift, water.time, foamAmount(s.foam, ring, -1), pixel / sqrt(max(dot(n, v), 0.05)));
#ifdef THROWS
    FrothSeen froth_ = { 0, float3(0), 1, 1, 0, 0 };
    // Only the mesh slope moves the ray through the foam. The small eddies tilt its lighting.
    if (share > 0) froth_ = seeFroth(speckle, band_sampler, over, rise, normalize(float3(-rise.x, 1, -rise.y)), v, pixel, l, sun, all_round);
    foam.cover *= 1 - share;
    reflected = lerp(reflected, froth_.light, share * froth_.rims);
    glint *= 1 - share * froth_.rims;
#else
    if (share > 0) {
        Foam laid = foamLaid(from, under, to, pixel, along);
        foam.cover = lerp(foam.cover, laid.cover, share);
        foam.lean = lerp(foam.lean, laid.lean, share);
        foam.thick = lerp(1, laid.thick, share);
    }
#endif
    float3 white = foamLight(foam, n, l, sun, around);
    if (share > 0) {
        // The hollow is new water, drawn out from under the foam.
        float swept = 1 - saturate(6 * lip.much) * smoothstep(LIP_EDGE + 0.02, LIP_EDGE + 0.12, lip.along);
        foam.cover *= swept;
#ifdef THROWS
        froth_.cover *= share * max(swept, turned);
#endif
        // Its edge comes apart into foam.
        if (lip.much > 0) foam.cover = max(foam.cover, lip.much * foamAt(from / float2(0.6), 0.75 * smoothstep(0.22, 0, abs(lip.along - LIP_EDGE)), pixel).cover);
    }

    float4 before = airTo(p, uv);
    float3 clear = fresnel * reflected + glint + (1 - fresnel) * body;
    // Its back is the sea's until it thins.
    float sheet = lip.much * smoothstep(0.4 * LIP_EDGE, 0.95 * LIP_EDGE, lip.along);
    if (sheet > 0) clear = lerp(clear, lipLight(here, lip, p, v, slope - rise, sun, around), sheet);
    float3 surface = lerp(clear, white, foam.cover);
#ifdef THROWS
    float3 dimmed = leftUnder(froth_, sun * saturate(l.y), around);
    surface = lerp(surface * dimmed, froth_.light, froth_.cover);
    through = before.rgb + dimmed * (through - before.rgb);
    foam.cover = 1 - (1 - foam.cover) * (1 - froth_.cover);
#endif
    float bottom = lerp(WET_SAND, SOAKED, smoothstep(0, 0.12, under));
    float3 colour = seenThrough(before, surface) + (1 - lip.much) * (1 - foam.cover) * (1 - fresnel) * transmittance(here, path) * exp(-2 * aeration * path) * ((through - before.rgb) * bottom)
#ifdef THROWS
        * (1 - milk)
#endif
        ;
    // Ripples run about 8 mm a frame. Where that is under a pixel the last frames still hold, and smooth crests thinner than one.
    return float4(colour, 1 + water.responsive * lerp(0.45, 1, smoothstep(0.4, 1.5, 0.008 / pixel)));
}

/// `c`, the scene's light at `q`, just over the still sea: a film of the last waves lies on the sand and mirrors the sky,
/// and past its edge the sand stays damp.
float4 wetted(float2 at, float4 c, float3 q, float under) {
    float h = q.y - sea.map.z;
    float2 uv = mapUv(sea, q.xz);
    float top = max(1.4 * sea.tile.z, 4 * sea.shore.w) + 0.05;
    if (h > top || h < -0.3 || any(uv < 0) || any(uv > 1)) return c;
    float ground = shore_map.SampleLevel(sky_sampler, uv, 0).g;
    float damp = dampAt(sea.tile.z, q.xz, h);
    float share = liveShare(live, q.xz);
    float left = 0;
    float white = 0;
    if (share < 1) {
        float2 edge = runUp(sea.shore, q.xz, h);
        left = exp(-edge.y / LIVE_DRAIN);
        white = foamAmount(0, 0, edge.x - h);
    }
    if (share > 0) {
        // Offset samples would pull wetness ahead of the shoreline.
        float4 flow = live_flow.SampleLevel(sky_sampler, liveUv(live, q.xz), 0);
        left = lerp(left, flow.b, share);
        damp = max(damp, share * flow.a);
    }
    // Grains interrupt the leading millimetres of the sheet.
    float edge = under > 0 ? under - LIVE_THIN * noises(q.xz / 0.045).y : 0;
    float contact = smoothstep(0, LIVE_THIN, edge);
    left = max(left, contact);
    damp = max(damp, contact);
    float3 v = normalize(view.eye.xyz - q);
    float3 bg = soaked(c.rgb, q, damp);
    // Its wet grains mirror a little of the sky, each its own way.
    if (damp > 0.01) bg += 0.03 * damp * damp * skyDiffuse(normalize(float3(-v.x, 0.7, -v.z)), false) * skyKept(q);
    // The film lies on the ground alone. It is a millimetre deep, so straw and pebbles stand dry in it, with a rim about each.
    float covers = length(view.eye.xyz - q) / view.proj_px / sqrt(max(v.y, 0.05));
    float2 fall = groundRise(uv);
    float2 rim = 0;
    float2 lower = 0; // how far it falls away from here to each side, the least of both ways
    float seen = 1 - smoothstep(0.006, 0.014, covers);
    if (left > 0.01 && seen > 0) {
        [unroll] for (uint i = 0; i < 8; i++) {
            float2 way = float2(cos(0.5 * PI * float(i) + 0.4), sin(0.5 * PI * float(i) + 0.4));
            float reach = i < 4 ? 0.015 : 0.007;
            float4 c4 = mul(view.view_proj, float4(q + reach * float3(way.x, dot(way, fall), way.y), 1));
            int2 px = clamp(int2(toPixel(view, c4)), 0, int2(view.size) - 1);
            float d = depth.Load(int3(px, 0));
            if (d <= 0) continue;
            float3 there = worldAt(view, float2(px) + 0.5, d) - q;
            float rise = there.y - dot(there.xz, fall);
            if (i < 4) lower[i & 1] = i < 2 ? -rise : min(lower[i & 1], -rise);
            else rim -= way * clamp(rise, 0, 0.006);
        }
    }
    float dry = seen * smoothstep(0.003, 0.007, max(lower.x, lower.y));
    // The sand under it lies in ripples along the shore, and the film sinks from their crests first: `ripple` is their slope
    // down the beach. They follow the ground's height, bent a little, so they run with the water's edge.
    float steep = max(length(fall), 0.015);
    float2 bent = q.xz / 0.7;
    float ripples = (1 - smoothstep(0.03, 0.08, covers)) * sea.grid.w;
    float line = ground / (0.075 * steep) + 7 * noises(bent).x + 2 * noises(q.xz / 0.17).y;
    float2 crest = float2(line, dot(q.xz, float2(0.8, 0.6)) / 0.6);
    float ripple = noises(crest).z - 0.5;
    float hollow = 0.6 * noises(bent * 0.55 + 31).w + 0.4 * lerp(0.5, noises(crest + float2(0.5, 0)).z, ripples);
    // It thins for some seconds, so its edge draws back down the beach after the water and leaves dark sand behind.
    float film = smoothstep(0.42, 0.72, left + 0.3 * (hollow - 0.5)) * (1 - dry) * (1 - smoothstep(0.05, 0.12, abs(h - ground)));
    if (film > 0.01) {
        // The rounded edge of the wash turns the reflection down the beach.
        float2 uphill = fall / steep;
        float bead = contact * (1 - smoothstep(LIVE_THIN, 0.014, edge)) * seen;
        fall -= bead * (0.14 * uphill + 0.12 * (noises(q.xz / 0.033).xy - 0.5));
        // What it mirrors is that of the level sheet: bent by the ripples, thin clouds and the steps to what stands near show as rings.
        float3 level = reflect(-v, normalize(float3(-fall.x, 1, -fall.y)));
        level = normalize(float3(level.x, max(level.y, 0.02), level.z));
        // While it is whole it is all but a mirror, and as it sinks it takes on the shape of what is under it.
        float shaped = lerp(0.13, 0.045, smoothstep(0.3, 0.65, left));
        // The sun's glints come off lumps of a centimetre or two, which run down the beach with it: two sets by turns, each new
        // while the other shows. Those too small for the pixel make the film rougher.
        float4 runs = 0;
        float evens = 0;
        [unroll] for (uint i = 0; i < 2; i++) {
            float turn = frac(water.time / FILM_LASTS + 0.5 * float(i));
            float shown = 1 - abs(2 * turn - 1);
            float2 from = q.xz + uphill * FILM_RUNS * FILM_LASTS * (turn - 0.5) + 7.3 * float(i);
            runs += shown * (float4(noises(from / 0.022).xy, noises(from / 0.008).zw) - 0.5);
            evens += shown * shown;
        }
        runs *= shaped * rsqrt(evens);
        float2 lumps = float2(1 - smoothstep(0.006, 0.016, covers), 1 - smoothstep(0.002, 0.006, covers)) * sea.grid.w;
        fall += uphill * (shaped * ripples * ripple) + 15 * seen * rim;
        // Its share of the sky is the smooth sheet's, or it would be mottled.
        float fresnel = fresnelSchlick(saturate(dot(v, normalize(float3(-fall.x, 1, -fall.y)))), float3(0.02)).x * film;
        fall += lumps.x * runs.xy + lumps.y * runs.zw;
        float hidden = 0.041 * shaped * shaped * (3 - ripples - lumps.x - lumps.y);
        float3 up = normalize(float3(-fall.x, 1, -fall.y));
        float cosine = saturate(dot(v, up));
        float3 reflected = skyDiffuse(level, false) * skyKept(q);
        float3 hit;
        float fade;
        float shows = smoothstep(0.025, 0.045, fresnel); // looked down on, it mirrors next to nothing
        // From past the straw at its foot, which is too thin for the steps.
        if (shows > 0 && trace(view, scene, depth, q + float3(0, 0.04, 0) + 0.15 * level, level, gradientNoise(at + 5.588238 * float(shadow.frame & 63)), hit, fade)) reflected = lerp(reflected, hit, fade * shows);
        float3 l = sky.sun_direction.xyz;
        float3 light = skyIrradiance(float3(0, 1, 0));
        uint cascade;
        float sunlit = sunVisibility(q, up, cascade);
        float facing = saturate(dot(up, l));
        float3 sun = sky.sun_illuminance.rgb * sunlit * facing;
        float3 mid = normalize(v + l);
        // Grains stand through it everywhere, and more as it sinks.
        float sunk = lerp(SUNK_ALPHA, FILM_ALPHA, smoothstep(0.2, 0.55, left));
#ifdef THROWS
        // Where it ends grains stand through it one by one: the sun's glare grows dull there before it ends.
        sunk = max(sunk, lerp(0.25, FILM_ALPHA, sqrt(film)));
#endif
        float alpha = sqrt(sunk * sunk + 2 * hidden);
        float3 glint = distributionGGX(saturate(dot(mid, up)), alpha) * visibilitySmithGGX(max(cosine, 1e-3), facing, alpha) * fresnelSchlick(saturate(dot(v, mid)), float3(0.02)) * sun * film;
        // A thin line of foam at the water's edge, and what the water left lying.
        float pixel = length(view.eye.xyz - q) / view.proj_px;
        Foam foam = { 0, 0, 1 };
        if (share < 1) foam = foamAt(q.xz, white, pixel / sqrt(max(v.y, 0.05)));
#ifdef THROWS
        foam.cover *= 1 - share;
#else
        if (share > 0) {
            Foam laid = foamLaid(q.xz, 0, normalize(v.xz + 1e-6), pixel, pixel / max(v.y, 0.05));
            foam.cover = lerp(foam.cover, laid.cover, share);
            foam.lean = lerp(foam.lean, laid.lean, share);
            foam.thick = lerp(1, laid.thick, share);
        }
#endif
        // It goes with the film, not at one line.
        foam.cover *= smoothstep(0.01, 0.25, film);
        float3 surface = lerp(fresnel * reflected + glint, foamLight(foam, up, l, sky.sun_illuminance.rgb * sunlit, light), foam.cover);
        float4 before = airTo(q);
        bg = seenThrough(before, surface) + (1 - fresnel) * (1 - foam.cover) * (bg - before.rgb);
    }
#ifdef THROWS
    if (share > 0) {
        // Froth lies on the sand and stands out over it past the water's edge.
        float pixel = length(view.eye.xyz - q) / view.proj_px;
        float2 to = normalize(v.xz + 1e-6);
        Froth froth_ = frothLaid(q.xz + v.xz / max(v.y, 0.1) * max(under, 0), to, pixel, pixel / max(v.y, 0.05));
        if (froth_.amount > -4) {
            float2 rise = groundRise(uv);
            float3 n = normalize(float3(-rise.x, 1, -rise.y));
            uint cascade;
            float3 l = sky.sun_direction.xyz;
            float3 sun = sky.sun_illuminance.rgb * sunVisibility(q, n, cascade);
            float3 light = skyIrradiance(float3(0, 1, 0)) * skyKept(q);
            FrothSeen seen = seeFroth(speckle, band_sampler, froth_, rise, n, v, pixel, l, sun, light);
            seen.cover *= share;
            float4 before = airTo(q);
            bg = seenThrough(before, seen.cover * seen.light) + (1 - seen.cover) * lerp(float3(1), leftUnder(seen, sun * saturate(dot(n, l)), light), share) * (bg - before.rgb);
            film = max(film, seen.cover);
        }
    }
#endif
    // Moving water is on it: as the sea's surface writes.
    return float4(bg, 1 + water.responsive * film);
}

struct Out {
    float4 colour : SV_Target;
    float depth : SV_Depth;
};

/// Seen from below, the sky fits inside Snell's window. Outside it the surface is a mirror.
float3 submerged(float3 ray, float3 p, float path, float3 light, bool surfaceHit) {
    float3 sun = sky.sun_illuminance.rgb * saturate(sky.sun_direction.y);
    float3 incident = sun + skyIrradiance(float3(0, 1, 0));
    float3 extinction = max(water.absorption.rgb + water.scattering.rgb, 1e-5);
    float3 deep = incident * water.scattering.rgb / extinction / (4 * PI);
    if (surfaceHit) {
        float2 uv = sea.tile.xy + (p.xz - view.eye.xz);
        float4 ripple = fine_bands.SampleLevel(band_sampler, uv / FINE_TILE, 0);
        float2 slope = ripple.xy + ripple.zw + liveShare(live, p.xz) * live_shape.SampleLevel(sky_sampler, liveUv(live, p.xz), 0).gb;
        float3 n = normalize(float3(slope.x, -1, slope.y));
        float3 through = refract(ray, n, IOR);
        light = deep * 0.45;
        if (through.y > 0) {
            float reflected = fresnelSchlick(saturate(dot(through, -n)), float3(0.02)).x;
            light = lerp(skyRadiance(through), light, reflected);
        }
    } else {
        float down = max(sea.map.z - p.y, 0);
        float3 sunward = refract(-sky.sun_direction.xyz, float3(0, 1, 0), 1 / IOR);
        float2 hit = p.xz - sunward.xz * (down / max(-sunward.y, 0.1));
        float focus = gathered(hit, down);
        light *= transmittance(water, down) * lerp(1, focus, saturate(sun / max(incident, 1e-5)) * exp(-0.14 * down));
    }
    float3 transmitted = transmittance(water, path);
    float3 scatter = deep * lerp(0.035, 2.45, smoothstep(-0.5, 0.95, ray.y));
    return light * transmitted + scatter * (1 - transmitted);
}

/// A plunging sheet with an elliptical cross section. Its thickness decreases from the face to the falling lip.
/// shortcut: a prescribed curl without fluid feedback, replace with simulated cross sections for interacting riders.
float inBarrel(float3 ray, inout Out o) {
    float radius = sea.barrel.z;
    float2 across = length(live.wind) > 0.001 ? normalize(live.wind) : float2(1, 0);
    float2 along = float2(across.y, -across.x);
    float2 offset = view.eye.xz - sea.barrel.xy;
    float2 eye = float2(dot(offset, across) / 1.28, view.eye.y - sea.map.z - 0.93 * radius);
    float2 dir = float2(dot(ray.xz, across) / 1.28, ray.y);
    float a = dot(dir, dir);
    float b = dot(eye, dir);
    float det = b * b - a * (dot(eye, eye) - radius * radius);
    if (det <= 0 || a < 1e-6) return 0;
    float t = (-b + sqrt(det)) / a;
    if (t <= 0) return 0;
    float z = dot(offset + ray.xz * t, along);
    // The face steepens towards the breaking end and the roof sags towards the lip.
    float phase = z / radius + 1.6 * water.time;
    float2 centre = float2(0.16 * sin(phase * 0.7), 0.12 * sin(phase + 1.2)) * radius;
    float2 radial = normalize(eye + t * dir - centre);
    float reach = radius * (1 + 0.13 * radial.x * radial.y + 0.055 * sin(2.4 * phase + 2 * radial.x));
    t += (dot(centre, radial) + reach - radius) / max(dot(dir, radial), 0.12);
    if (t <= 0) return 0;
    z = dot(offset + ray.xz * t, along);
    float roll = atan2(radial.x, radial.y);
    float speed = sqrt(9.81 * radius);
    float2 flow = float2(roll * radius - speed * water.time, z + 0.55 * speed * water.time);
    float4 fold = noises(flow * float2(1.8, 0.95));
    float4 chop = noises(flow * float2(9, 4) + fold.xy);
    float lip = smoothstep(0.05, 1.35, roll);
    float extent = sea.barrel.w * (0.82 - 0.24 * radial.x) + radius * (fold.x - 0.5 + 0.32 * (chop.x - 0.5));
    float coverage = smoothstep(0, 0.24 * radius, extent - z) * smoothstep(-0.5, -0.35, z / sea.barrel.w);
    coverage *= 1 - smoothstep(2.05, 2.85, abs(roll));
    if (coverage <= 0) return 0;
    t *= 1 + 0.05 * (fold.z - 0.5) + 0.014 * (chop.y - 0.5);
    float3 point = view.eye.xyz + t * ray;
    float4 clip = mul(view.view_proj, float4(point, 1));
    if (clip.w < view.near || view.near / clip.w <= o.depth) return 0;
    float4 fine = fine_bands.SampleLevel(band_sampler, flow / FINE_TILE, 0);
    float2 streaks = float2(flow.x * 0.7, flow.y + fold.z * 0.48 + chop.w * 0.06);
    float4 lines = noises(streaks * float2(4, 12));
    float2 tilt = (0.3 + lip) * (fine.xy + fine.zw) + 0.16 * (chop.zw - 0.5) + float2(0.02, 0.24) * (lines.xy - 0.5);
    float2 side = across * (-radial.x / 1.28 + radial.y * tilt.x) + along * tilt.y;
    float3 n = normalize(float3(side.x, -radial.y - radial.x * tilt.x, side.y));
    float f = fresnelSchlick(saturate(-dot(ray, n)), float3(0.02)).x;
    float3 r = reflect(ray, n);
    float3 ambient = skyIrradiance(float3(0, 1, 0));
    float3 sun = sky.sun_illuminance.rgb;
    float3 mirror = skyDiffuse(normalize(float3(r.x, max(r.y, 0.02), r.z)), false);
    float thick = radius * lerp(3.8, 0.11, smoothstep(-2.4, 1.2, roll)) * (0.42 + 0.86 * fold.y + 0.36 * lines.z);
    float3 through = transmittance(water, thick);
    float3 glow = (ambient + sun * saturate(dot(-n, sky.sun_direction.xyz))) / PI;
    float3 body = glow * through * (0.14 + 0.42 * lip) + inScattered(water, thick, ambient + sun) * (0.25 + 0.75 * saturate(radial.y + 0.7));
    float3 colour = lerp(body, mirror, f * (0.2 + 0.8 * smoothstep(0, 0.8, r.y)));
    colour *= 0.52 + 0.48 * smoothstep(-0.9, 0.3, radial.y) + 0.19 * (lines.z - 0.5) + 0.58 * (fold.z - 0.5) + 0.18 * (chop.x - 0.5);
    float frothy = smoothstep(0.35, 0.94, lip * 0.66 + fold.w * 0.28 + chop.x * 0.32 + 0.3 * (1 - smoothstep(0, 0.4, extent - z)));
    float grain = froth(flow, 1 - smoothstep(0.002, 0.008, t / view.proj_px));
    float white = smoothstep(0.44, 1.2, frothy * (0.24 + 0.72 * fold.y) + 0.24 * grain + 0.29 * lines.w);
    o.colour = float4(lerp(colour, (ambient + 0.48 * sun) * (0.07 + 0.10 * grain) * (0.55 + 0.9 * fold.x), white), 1 + water.responsive);
    o.depth = view.near / clip.w;
    return coverage;
}

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
Out fs_main(float4 position : SV_Position) {
    int3 px = int3(int2(position.xy), 0);
    Out o;
    o.colour = scene.Load(px);
    o.depth = depth.Load(px);
    float d = sea_depth.Load(px);
    float cover = 0;
    Out sheet = o;
    if (view.eye.y < sea.map.z || sea.barrel.z > 0) {
        float3 dir = normalize(worldAt(view, position.xy, view.near) - view.eye.xyz);
        if (view.eye.y < sea.map.z) {
            bool surfaceHit = d > o.depth;
            o.depth = max(d, o.depth);
            float3 point = worldAt(view, position.xy, o.depth);
            float path = min(length(point - view.eye.xyz), 500);
            o.colour = float4(submerged(dir, view.eye.xyz + dir * path, path, o.colour.rgb, surfaceHit), 1 + water.responsive);
            return o;
        }
        cover = inBarrel(dir, sheet);
        if (cover >= 1) return sheet;
    }
    if (d > o.depth) {
        // Where it is as thin as the film the last wave left, it is that film.
        float3 ground = worldAt(view, position.xy, o.depth);
        float under = o.depth > 0 ? worldAt(view, position.xy, d).y - ground.y : 1;
        float4 wash = o.colour;
        if (under < 0.02) wash = wetted(position.xy, o.colour, ground, under);
        if (under > 0.008) wash = lerp(wash, surface(position.xy, d, o.colour.rgb, o.depth), smoothstep(0.008, 0.02, under));
        o.colour = wash;
        o.depth = d;
    } else if (o.depth > 0) {
        o.colour = wetted(position.xy, o.colour, worldAt(view, position.xy, o.depth), 0);
    }
    if (cover > 0) {
        o.colour = lerp(o.colour, sheet.colour, cover);
        if (cover > 0.5) o.depth = sheet.depth;
    }
    return o;
}
