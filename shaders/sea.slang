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
Texture2D<float4> live_foam; // shaders/livelay.slang's
Texture2D<float4> speckle; // four channels of chance, NOISE_SIDE texels a side
Texture2D<float2> sea_moved; // shaders/seagrid.slang's: metres along x and z the live water is drawn from where it is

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
static const float NOISE_SIDE = 256;
/// Metres across the cells of the foam's net, one hole in each.
static const float3 NET_CELL = float3(0.34, 0.13, 0.045);
/// Metres from the eye past which reflections are the sky's alone.
static const float TRACE_END = 160;

/// Gusts and slicks: patches of rougher and smoother water, drawn out across the wind.
float gusts(float2 xz) {
    float2 w = normalize(sea.waves[0].xy);
    float2 q = float2(dot(xz, w), dot(xz, float2(-w.y, w.x)));
    float n = 0.6 * valueNoise(q / float2(46, 120), 4096, 78) + 0.4 * valueNoise(q / float2(13, 31), 4096, 79);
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

/// The sun's glitter as flashes where `expected` facets of a pixel mirror it on average: a Poisson count over it, new
/// several times a second. Cells are a pixel of the angle about the eye, in the world's directions, so they do not turn
/// with the camera; each row starts elsewhere, or the pixels' beat with them would show as columns.
float flashes(float3 v, float expected) {
    if (expected > 12) return 1;
    float row = floor(asin(v.y) * view.proj_px);
    float start = 64 * hashCell(int2(int(row), 0), 65536, 84);
    int2 cell = int2(int(floor(atan2(v.z, v.x) * cos(row / view.proj_px) * view.proj_px + start)), int(row));
    float2 random = float2(hashCell(cell, 65536, 81), hashCell(cell, 65536, 82));
    float beat = water.time * lerp(3, 6, random.y) + random.x;
    float u = hashCell(cell + int2(0, 7919 * (int(floor(beat)) % 64)), 65536, 83);
    float p = exp(-expected);
    float sum = p;
    float count = 0;
    [loop] for (uint i = 1; i < 24 && u > sum; i++) {
        p *= expected / float(i);
        sum += p;
        count = float(i);
    }
    float pulse = sin(PI * frac(beat));
    return lerp(count / max(expected, 1e-4) * 2 * pulse * pulse, 1, smoothstep(6, 12, expected));
}

/// How much of a wave of number `k` is met by a march in strides of `stride` metres: none shorter than two.
float strided(float k, float stride) {
    return 1 - smoothstep(1.6, 3.2, k * stride);
}

float4 bandsAt(uint fine, float2 uv) {
    return fine != 0 ? fine_bands.SampleLevel(band_sampler, uv, 0) : bands.SampleLevel(band_sampler, uv, 0);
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

/// Three numbers from one hash, in steps of 1/256 but the last.
float3 threeOf(int2 c, uint salt) {
    return frac(hashCell(c, 4096, salt) * float3(1, 256, 65536));
}

/// Four channels of smooth noise, 1 a cell, at the price of one look: worked out, foam's took 2 ms at 2560x1440 on an RTX 5060.
float4 noises(float2 p) {
    float2 i = floor(p);
    float2 f = p - i;
    return speckle.SampleLevel(band_sampler, (i + f * f * (3 - 2 * f) + 0.5) / NOISE_SIDE, 0);
}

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
            float3 lot = threeOf(cell, 75 + i);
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

/// How high the bubbles stand at `rest`, 0 to 1: from 3 cm down to 5 mm, those as far as `finest` lets them be seen.
float froth(float2 rest, float finest) {
    return smoothstep(0.25, 0.75, 0.35 * noises(rest / 0.026).y + 0.3 * noises(rest / 0.011).x + 0.35 * lerp(0.5, noises(rest / 0.005).z, finest));
}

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
    float2 found = 0;
    float4 ways = live_nets.SampleLevel(sky_sampler, uv, 0);
    float first = netShare(live.shore.x, noises(p / 1.7).x);
    // A path that differs much from its neighbours' would draw the foam out to dashes: there it lies by the ground's own place.
    float2 cell = float2(1.0 / float(live.side), 0);
    float4 along_x = live_nets.SampleLevel(sky_sampler, uv + cell, 0) - ways;
    float4 along_z = live_nets.SampleLevel(sky_sampler, uv + cell.yx, 0) - ways;
    float2 torn = sqrt(float2(dot(along_x.xy, along_x.xy) + dot(along_z.xy, along_z.xy), dot(along_x.zw, along_x.zw) + dot(along_z.zw, along_z.zw))) / live.cell;
    float3 shares = float3(first, 1 - first, 0) * float3(1 - smoothstep(0.35, 0.9, torn), 0);
    shares.z = 1 - shares.x - shares.y;
    float2 rests[3] = { p - ways.xy, p - ways.zw, p };
    // Foam is drawn out along the way it drifts.
    float2 drawn_out = lerp(ways.zw, ways.xy, first);
    drawn_out *= 0.16 / max(length(drawn_out), 0.4);
    [unroll] for (int i = 0; i < 4; i++) found += 0.25 * live_foam.SampleLevel(sky_sampler, uv + (to * (along * (float(i) - 1.5) / 4) + drawn_out * (float(i ^ 1) - 1.5) / 4) / side, 0).rg;
    // Behind the lip the water itself is white, until its bubbles have come up and the flecks are what is left.
    float white = smoothstep(0.15, 0.9, live_way.SampleLevel(sky_sampler, uv, 0).b);
    if (max(found.g, white) < 0.004) return o;
    float seen = 1 - smoothstep(0.012, 0.04, sqrt(pixel * along));
    float lit = 1;
    // So is it where a front has pushed a bank of it together: that swells and thins, and is broken through.
    float bank = smoothstep(1.5, 4, found.g);
    if (max(white, bank) > 0) {
        float2 sun = sky.sun_direction.xz * (0.05 / max(length(sky.sun_direction.xz), 0.2));
        float2 high = 0; // here, and a hand towards the sun
        [loop] for (uint h = 0; h < 3; h++) if (shares[h] > 0.01) high += shares[h] * float2(heaps(rests[h], seen), heaps(rests[h] + sun, seen));
        float heaped = high.x;
        found.g = found.g * lerp(1, lerp(0.05, 1.1, smoothstep(0.36, 0.62, heaped)), bank) + 2.2 * white * smoothstep(0.38, 0.72, heaped + 0.12 * white);
        lit = lerp(1, clamp(0.55 + 0.7 * heaped + 1.6 * (heaped - high.y), 0.4, 1.2), max(white, bank));
    }
    // The front of a wash carries it in lobes, with next to none between.
    float lobes = lerp(0.1, 1.6, smoothstep(0.35, 0.65, 0.65 * noises(p / 0.9).y + 0.35 * noises(p / 0.23).z));
    found.g *= lerp(lobes, 1, smoothstep(0.02, 0.08, deep));
    float much = found.g * smoothstep(0.1, 1, found.g); // lone flecks are a bubble or two
    float closed = smoothstep(0.3, 2.6, found.g);
    // Towards a patch's edge its holes grow till the walls break; the walls themselves stay white.
    much = lerp(much, lerp(1, 1.7, closed) * smoothstep(0.08, 0.45, found.g), 0.7);
    // A net wants foam a few of its cells across, and enough of it: a smaller patch, or what is left of a net, is a raft of bubbles.
    float broad = max(smoothstep(0.4, 1.2, found.g), white);
    if (broad > white) {
        float round_about = 0;
        [unroll] for (int n = 0; n < 4; n++) round_about += 0.25 * min(live_foam.SampleLevel(sky_sampler, uv + 0.28 * float2(n < 2 ? n * 2 - 1 : 0, n < 2 ? 0 : n * 2 - 5) / side, 0).g, 1.5);
        broad = max(broad * smoothstep(0.25, 0.8, round_about), white);
    }
    float loose = 0;
    if (broad < 1) [loop] for (uint l = 0; l < 3; l++) if (shares[l] > 0.01) loose += shares[l] * raft(rests[l], found.g, seen);
    float3 fine = 1 - smoothstep(0.15, 0.5, sqrt(pixel * along) / NET_CELL);
    float4 drawn = float4(1, 1, 0, 0);
    if (fine.x > 0 && broad > 0) {
        drawn = 0;
        float bubbles = 1 - smoothstep(0.004, 0.011, pixel);
        float high = 0.5;
        float lee = 0.5; // half a bubble towards the sun
        if (bubbles > 0) {
            float2 rest = rests[shares.x > 0.5 ? 0 : shares.y > 0.5 ? 1 : 2];
            float finest = 1 - smoothstep(0.0015, 0.004, pixel);
            high = froth(rest, finest);
            lee = froth(rest + sky.sun_direction.xz * (0.004 / max(length(sky.sun_direction.xz), 0.2)), finest);
        }
        [loop] for (uint d = 0; d < 3; d++) if (shares[d] > 0.01) drawn += shares[d] * net(rests[d], closed, fine, 0.03 * bubbles * (high - 0.5));
        // Thin foam is fewer bubbles, not a thinner white.
        float there = much * drawn.x;
        drawn.x *= lerp(1, smoothstep(0.68, 1.12, high + 0.7 * there) * lerp(0.6, 1.5, high), bubbles);
        drawn.y *= lerp(1, clamp(lerp(0.6, 1.3, high) + 1.2 * (high - lee), 0.35, 1.5), bubbles);
    }
    much = lerp(loose, much * drawn.x, broad);
    drawn = lerp(float4(1, 1, 0, 0), drawn, broad);
    o.cover = 1 - exp(-1.4 * much);
    // It stands the higher the more of it there is, and a low sun leaves the side of a raft that looks away from it in shade.
    float2 sunward = sky.sun_direction.xz * (0.07 / max(length(sky.sun_direction.xz), 0.2));
    float before_sun = live_foam.SampleLevel(sky_sampler, uv + sunward / side, 0).g - found.g;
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

/// Of light that turns by an angle with cosine `c` in the water, the share a steradian: silt and plankton throw it on ahead
/// (Henyey and Greenstein 1941), so a wave with the sun behind it glows. Over the share `Water.scattering` counts, light that
/// turns far enough to matter: about as much as an even spread for the angles that calm water is seen at.
static const float AHEAD = 0.8;
float thrown(float c) {
    return (1 + AHEAD) / (4 * PI) * pow(1 + AHEAD * AHEAD - 2 * AHEAD * c, -1.5);
}

/// The light in the water that comes up at `p` towards the eye, after `path` metres along `ray` at most. The sun's and the
/// sky's light fades on its way down as it does on its way back, and through a thin crest it comes from behind. `height` is
/// the live water's at `p` over the sea, `share` how much of it is drawn, `air` its bubbles.
float3 lit(float3 p, float3 ray, float path, float3 sun, float3 around, float height, float share, float air) {
    static const uint STEPS_IN = 4;
    // Bubbles scatter all colours, and absorb none.
    float bubbles = 0.5 * air;
    float3 lost = water.absorption.rgb + water.scattering.rgb + bubbles;
    float mean = dot(lost, 1.0 / 3);
    float most = 1 - exp(-mean * path);
    float3 down = refract(-sky.sun_direction.xyz, float3(0, 1, 0), 1 / IOR);
    float3 from_sun = (water.scattering.rgb * thrown(dot(down, -ray)) + bubbles / (4 * PI)) * (1 - fresnelSchlick(saturate(sky.sun_direction.y), float3(0.02)).x) * sun;
    float3 from_sky = (water.scattering.rgb + bubbles) * 2 / (4 * PI) * around;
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
float3 lipLight(Lip lip, float3 p, float3 v, float2 ripple, float3 sun, float3 around) {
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
    return seen * fresnel * reflected + glint + (1 - fresnel) * (lerp(1, 0.7, lip.hollow) * lit(p, ray, thick, sun, around, p.y - sea.map.z, 1, 0) + (1 - lip.hollow) * transmittance(water, thick) * behind);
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
    [unroll] for (uint j = 0; j < 4; j++) {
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
    ShoreWave s = shoreWave(sea.shore, p.xz, m.r, deep);
    float2 rise = s.slope * m.ba;
    float2 drift = 0;
    float share = liveShare(live, p.xz);
    float2 from = p.xz;
    float uneven = 0; // the variance of its slope along the view within the pixel
    if (share > 0) {
        from -= sea_moved.Load(int3(int2(at), 0));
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
    // A sheet of water a few millimetres deep lies on the ground as the film past its edge does.
    if (under < 0.04) rise = lerp(groundRise(mapUv(sea, p.xz)), rise, smoothstep(0.005, 0.04, under));

    // The slopes a pixel resolves, and the variance of those it does not. Breaking waves leave slicks in the shallows, and
    // short waves draw together on a crest that runs under them and apart in the trough.
    float chop = lerp(gusts(p.xz), 0.95, smoothstep(8, 40, level_along)) * sea.grid.w;
    chop *= lerp(lerp(0.7, 1, smoothstep(0.3, 0.7, valueNoise(p.xz / 5, 4096, 92))), 1, smoothstep(1.5, 7, m.r));
    chop *= clamp(1.15 + 1.8 * s.height / max(deep, 0.2), 0.6, 2);
    float thin = carries(s.height - m.g);
    chop *= thin;
    // The long waves' slope, and where the water they moved here rests.
    float2 rest = p.xz - eye.xz;
    float2 carried = 0;
    float2 moved = 0;
    // Those that lift the grid beside them move it by a hand at most, and cost as much as the rest of this.
    [loop] for (uint j = 0; j < TILED; j++) {
        float4 w = sea.waves[j];
        float k = length(w.xy);
        if (spacing * k > 2.4) break; // the rest are shorter: `lifted` has them at 0
        float a = thin * lifted(k, spacing) * w.z * shallow(k, deep) * sin(dot(w.xy, rest) + w.w);
        carried -= a * w.xy;
        moved -= a / k * w.xy;
    }
    rest -= moved * sea.grid.w;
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
    float3 spread = sea.variance.xyz * chop * chop * shallow(sea.variance.w, deep);
    // Any wave can stand in a ray's way, also those the pixel resolves.
    float rough = sqrt(max(to.x * to.x * spread.x + to.y * to.y * spread.y + 2 * to.x * to.y * spread.z, 1e-6));
    // Of a small crest's face, which is turned to the eye, a pixel covers less than of the level; behind a large one, no less.
    float steep = lerp(1, lerp(0.3, 1, saturate(1.2 * (along / level_along - 1))), near);
    // Up close the bands' map has them ready, each band taken as the wave in its middle; further off a pixel tells their own
    // waves apart.
    bool ready = along * steep < 0.05;
    if (ready) {
        float2 at_tile = sea.tile.xy + rest;
        [unroll] for (uint t = 0; t < 2; t++) {
            float side = t == 0 ? TILE : FINE_TILE;
            uint first = TILED + t * 4 * BAND;
            float e = side / TILE_TEXELS;
            float4 x1 = bandsAt(t, (at_tile + float2(e, 0)) / side);
            float4 x0 = bandsAt(t, (at_tile - float2(e, 0)) / side);
            float4 z1 = bandsAt(t, (at_tile + float2(0, e)) / side);
            float4 z0 = bandsAt(t, (at_tile - float2(0, e)) / side);
            [unroll] for (uint b = 0; b < 4; b++) {
                uint many = min(BAND, WAVES - first - b * BAND);
                uint middle = first + b * BAND + many / 2;
                float4 w = sea.waves[middle];
                float k = length(w.xy);
                float2 across = float2((w.x * to.y - w.y * to.x) * pixel, dot(w.xy, to) * along * steep);
                float a = keptOf(k, middle, near, stride, level, chop, thin, spacing) * shallow(k, deep) * exp(-FILTER * dot(across, across));
                // The differences lose a little of the shorter ones.
                float part = a * (k * e) / sin(k * e) / (2 * e);
                slope += part * float2(x1[b] - x0[b], z1[b] - z0[b]);
                float power = 0.5 * float(many) * a * a * w.z * w.z;
                lift += float2(a * 0.25 * (x1[b] + x0[b] + z1[b] + z0[b]), power);
                spread -= power * k * k / max(sea.variance.x + sea.variance.y, 1e-6) * sea.variance.xyz;
            }
        }
    }
    [loop] for (uint i = 0; i < (ready ? TILED : WAVES); i++) {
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
        spread -= 0.5 * a * a * float3(w.x * w.x, w.y * w.y, w.x * w.y);
    }
    spread = float3(max(spread.xy, 0), spread.z) + uneven * float3(to * to, to.x * to.y);
    // A sum of sines is as round above as below. Wind waves are sharp at their crests and flat between them.
    slope *= clamp(1.15 + 0.5 * lift.x / sqrt(max(lift.y, 1e-8)), 0.35, 2.2);
    // None stands steeper than about 25 degrees: it would break.
    slope /= sqrt(1 + dot(slope, slope) / 0.08);
    // Up close the shortest ripples, a finger wide, are seen one by one as well.
    float close = (1 - smoothstep(0.004, 0.012, pixel)) * chop;
    if (close > 0.01) {
        float2 tiny = 0;
        [unroll] for (uint i = 0; i < 2; i++) {
            float size = i == 0 ? 0.034 : 0.016;
            float2 q = rest / size + float2(2.6, 1.9) * water.time * (i == 0 ? 1 : -1.3);
            tiny += (1 - smoothstep(0.25, 1, sqrt(pixel * along) / size)) * (float2(valueNoise(q, 4096, 105 + 2 * i), valueNoise(q, 4096, 106 + 2 * i)) - 0.5);
        }
        slope += 0.2 * close * tiny;
        spread *= 1 - 0.5 * close;
    }
    slope += rise * sea.grid.w;
    float far = smoothstep(1.5, 8, level_along) * thin;
    if (far > 0) slope += to * (far * FAR_GROUPS * rough * groups(to, away, pixel, level_along));
    // On a steep front, what floats on it is laid down its face.
    float2 skin = from + m.ba * (1.3 * s.height);
    // Water that breaks is all lumps, under its foam and just after it.
    float air = live.lively != 0 && share > 0 ? live_way.SampleLevel(sky_sampler, liveUv(live, from), 0).b : 0;
    float churn = lerp(smoothstep(0, 0.35, s.foam), smoothstep(0, 0.6, air), share) * thin * sea.grid.w;
    if (churn > 0) {
        float facing = pixel / max(dot(normalize(float3(-slope.x, 1, -slope.y)), v), 0.05);
        float2 c = skin;
        [unroll] for (uint i = 0; i < 3; i++) {
            float size = i == 0 ? 0.22 : i == 1 ? 0.08 : 0.03;
            float kept = 1 - smoothstep(0.5, 2, facing / size);
            float2 lump = float2(valueNoise(c / size, 4096, 93 + 2 * i), valueNoise(c / size, 4096, 94 + 2 * i)) - 0.5;
            slope += (i == 0 ? 0.8 : 1.1) * churn * kept * lump;
            spread.xy += 0.05 * churn * (1 - kept);
        }
    }
    // Bubbles hang in the water under foam and for a hand's width about it.
    if (live.lively != 0 && share > 0) {
        float2 wide = float2(0.14, 0.06) / LIVE_WINDOW;
        float over = 0;
        [unroll] for (uint i = 0; i < 4; i++) over += 0.25 * live_foam.SampleLevel(sky_sampler, liveUv(live, skin) + (i < 2 ? wide : wide.yx * float2(1, -1)) * ((i & 1) != 0 ? 1.0 : -1.0), 0).r;
        air = max(air, 0.7 * over);
    }
    // A sheet as thin as the film shows the sand's grain as that does.
    spread.xy = max(spread.xy, lerp(0.0025, 4e-5, smoothstep(0.01, 0.08, under))) + 0.045 * churn; // or a whole lump mirrors the sun at once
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
    reflected *= kept / max(mirror, 1e-6);
    n = normalize(n);
    float3 middle = reflect(-v, n);
    middle = normalize(float3(middle.x, max(middle.y, 0.02), middle.z));
    // The clouds once, for the middle of them all: five times over they cost more than the waves.
    reflected *= skyDiffuse(middle, false) / max(skyClear(middle), 1e-6);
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
        glint *= lerp(flashes(v, density * FACET_SPREAD * pixel * along / FACET_AREA), 1, close) * clears(l.y, rough);
    }

    float path;
    float3 through = refracted(view, scene, depth, p, n, v, d, under, bed, behind, path);
    float3 ray = refract(-v, n, 1 / IOR);
    float3 body = lit(p, ray, path, sun, around, s.height, share, share * air);
    // What lies on the bottom is lit through the water, in the net of light that the waves above it make.
    float sunk = path * saturate(-ray.y);
    through *= transmittance(water, 1.2 * sunk);
    float net = (1 - smoothstep(0.01, 0.04, pixel)) * smoothstep(0, 0.06, sunk) * exp(-2 * sunk) * thin;
    if (net > 0.01) {
        float3 low_sun = sun * saturate(l.y);
        through *= lerp(1, gathered(p.xz + ray.xz * path, sunk), net * dot(low_sun, 1) / max(dot(low_sun + around, 1), 1e-6));
    }

    // Foam rides the breakers, and rings whatever stands in the sea.
    float ground = shore_map.SampleLevel(sky_sampler, mapUv(sea, bed.xz), 0).g + sea.map.z;
    float ring = (1 - smoothstep(0.01, 0.07, under)) * smoothstep(0.1, 0.25, bed.y - ground);
    Foam foam = { 0, 0, 1 };
    if (share < 1) foam = foamOn(skin, drift, water.time, foamAmount(s.foam, ring, -1), pixel / sqrt(max(dot(n, v), 0.05)));
    if (share > 0) {
        Foam laid = foamLaid(skin, under, to, pixel, along);
        foam.cover = lerp(foam.cover, laid.cover, share);
        foam.lean = lerp(foam.lean, laid.lean, share);
        foam.thick = lerp(1, laid.thick, share);
    }
    float3 white = foamLight(foam, n, l, sun, around);
    Lip lip = { float2(0), 0, float3(0, 1, 0), 0, 0, 0, 0 };
    if (share > 0) {
        lip = lipAt(live, live_shape, live_way, sky_sampler, from, -m.ba, m.g, spacing);
        // The hollow is new water, drawn out from under the foam.
        foam.cover *= 1 - saturate(6 * lip.much) * smoothstep(LIP_EDGE + 0.02, LIP_EDGE + 0.12, lip.along);
        // Its edge comes apart into foam.
        if (lip.much > 0) foam.cover = max(foam.cover, lip.much * foamAt(from / float2(0.6), 0.75 * smoothstep(0.22, 0, abs(lip.along - LIP_EDGE)), pixel).cover);
    }

    float4 before = airTo(p, uv);
    float3 clear = fresnel * reflected + glint + (1 - fresnel) * body;
    // Its back is the sea's until it thins.
    float sheet = lip.much * smoothstep(0.4 * LIP_EDGE, 0.95 * LIP_EDGE, lip.along);
    if (sheet > 0) clear = lerp(clear, lipLight(lip, p, v, slope - rise, sun, around), sheet);
    float3 surface = lerp(clear, white, foam.cover);
    float3 colour = seenThrough(before, surface) + (1 - lip.much) * (1 - foam.cover) * (1 - fresnel) * transmittance(water, path) * exp(-0.5 * air * path) * ((through - before.rgb) * SOAKED);
    // Ripples run about 8 mm a frame. Where that is under a pixel the last frames still hold, and smooth crests thinner than one.
    return float4(colour, 1 + water.responsive * lerp(0.45, 1, smoothstep(0.4, 1.5, 0.008 / pixel)));
}

/// `c`, the scene's light at `q`, just over the still sea: a film of the last waves lies on the sand and mirrors the sky,
/// and past its edge the sand stays damp.
float4 wetted(float2 at, float4 c, float3 q) {
    float h = q.y - sea.map.z;
    float2 uv = mapUv(sea, q.xz);
    float top = max(1.4 * sea.tile.z, 4 * sea.shore.w) + 0.05;
    if (h > top || h < -0.3 || any(uv < 0) || any(uv > 1)) return c;
    float ground = shore_map.SampleLevel(sky_sampler, uv, 0).g;
    float2 edge = runUp(sea.shore, q.xz, h);
    float damp = dampAt(sea.tile.z, q.xz, h);
    float left = exp(-edge.y / LIVE_DRAIN);
    float white = foamAmount(0, 0, edge.x - h);
    float share = liveShare(live, q.xz);
    if (share > 0) {
        float2 at_live = liveUv(live, q.xz);
        // Its edge is ragged, not the cells' steps.
        float2 off = 2.4 * (noises(q.xz / 0.6).xy - 0.5) + 0.8 * (noises(q.xz / 0.13).zw - 0.5);
        float4 flow = 0;
        [unroll] for (int i = 0; i < 4; i++) flow += 0.25 * live_flow.SampleLevel(sky_sampler, at_live + (off + float2(i & 1, i >> 1) * 1.6 - 0.8) / float(live.side), 0);
        left = lerp(left, flow.b, share);
        damp = max(damp, share * flow.a);
    }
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
    float line = ground / (0.075 * steep) + 7 * valueNoise(bent, 4096, 101) + 2 * valueNoise(q.xz / 0.17, 4096, 102);
    float2 crest = float2(line, dot(q.xz, float2(0.8, 0.6)) / 0.6);
    float ripple = valueNoise(crest, 4096, 103) - 0.5;
    float hollow = 0.6 * valueNoise(bent * 0.55 + 31, 4096, 104) + 0.4 * lerp(0.5, valueNoise(crest + float2(0.5, 0), 4096, 103), ripples);
    // It thins for some seconds, so its edge draws back down the beach after the water and leaves dark sand behind.
    float film = smoothstep(0.42, 0.72, left + 0.3 * (hollow - 0.5)) * (1 - dry) * (1 - smoothstep(0.05, 0.12, abs(h - ground)));
    if (film > 0.01) {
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
            float2 from = q.xz + fall / steep * FILM_RUNS * FILM_LASTS * (turn - 0.5) + 7.3 * float(i);
            runs += shown * (float4(noises(from / 0.022).xy, noises(from / 0.008).zw) - 0.5);
            evens += shown * shown;
        }
        runs *= shaped * rsqrt(evens);
        float2 lumps = float2(1 - smoothstep(0.006, 0.016, covers), 1 - smoothstep(0.002, 0.006, covers)) * sea.grid.w;
        fall += fall / steep * (shaped * ripples * ripple) + 15 * seen * rim;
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
        float alpha = sqrt(sunk * sunk + 2 * hidden);
        float3 glint = distributionGGX(saturate(dot(mid, up)), alpha) * visibilitySmithGGX(max(cosine, 1e-3), facing, alpha) * fresnelSchlick(saturate(dot(v, mid)), float3(0.02)) * sun * film;
        // A thin line of foam at the water's edge, and what the water left lying.
        float pixel = length(view.eye.xyz - q) / view.proj_px;
        Foam foam = { 0, 0, 1 };
        if (share < 1) foam = foamAt(q.xz, white, pixel / sqrt(max(v.y, 0.05)));
        if (share > 0) {
            Foam laid = foamLaid(q.xz, 0, normalize(v.xz + 1e-6), pixel, pixel / max(v.y, 0.05));
            foam.cover = lerp(foam.cover, laid.cover, share);
            foam.lean = lerp(foam.lean, laid.lean, share);
            foam.thick = lerp(1, laid.thick, share);
        }
        float3 surface = lerp(fresnel * reflected + glint, foamLight(foam, up, l, sky.sun_illuminance.rgb * sunlit, light), foam.cover);
        float4 before = airTo(q);
        bg = seenThrough(before, surface) + (1 - fresnel) * (1 - foam.cover) * (bg - before.rgb);
    }
    // Moving water is on it: as the sea's surface writes.
    return float4(bg, 1 + water.responsive * film);
}

struct Out {
    float4 colour : SV_Target;
    float depth : SV_Depth;
};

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
    if (d > o.depth) {
        // Where it is as thin as the film the last wave left, it is that film.
        float3 ground = worldAt(view, position.xy, o.depth);
        float under = o.depth > 0 ? worldAt(view, position.xy, d).y - ground.y : 1;
        float4 water_here = surface(position.xy, d, o.colour.rgb, o.depth);
        if (under < 0.015) water_here = lerp(wetted(position.xy, o.colour, ground), water_here, smoothstep(0.001, 0.015, under));
        o.colour = water_here;
        o.depth = d;
    } else if (o.depth > 0) {
        o.colour = wetted(position.xy, o.colour, worldAt(view, position.xy, o.depth));
    }
    return o;
}
