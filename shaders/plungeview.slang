// A plunging wave (src/render/plunge.zig) over the shaded sea: each sightline marched to its surface, on through its water to the
// other side, and off it into the tube again. Its colour is the way light goes through it, from the sun and the sky in at the
// back of the wave to the eye; its ripples lie on the water itself, which the flow draws out into streaks.
import shared;
import sky;
import shadow;
import lighting;
import shading;
import watermedium;
import waterlight;
import seawaves;
import froth;
import crest;
import heap;
import plunge;

ConstantBuffer<View> view;
ConstantBuffer<Water> wave_water;
ConstantBuffer<Sea> sea;
Texture3D<float2> gap; // units to the surface, less than 0 in the water, and along it from there to the lip's edge
Texture3D<float> label; // the mark of the water there
SamplerState linearClamp;
Texture2D<float4> speckle;
SamplerState repeating;
Texture2D<float> depth; // of the scene before any water, reversed
ConstantBuffer<Water> open_water; // the sea's about it
#ifdef GLOW
[format("rgba16f")] WTexture3D<float4> glow; // what the water by the inside of the tube glows with towards it, a 1 where there is any
#else
Texture3D<float4> glow;
#endif
#ifdef WET
[format("rgba16f")] WTexture3D<float4> wet_about; // metres of water from there: x towards the sun as it comes through level water, y straight up, z towards the sun itself
#else
Texture3D<float4> wet_about;
#endif

/// The water that is seen: the wave's, and where that ends the sea's.
static Water water = {};

/// It is the wave that stirs its water up: at `q` in it, towards where the sea takes over (`takesOver`), that is as clear as the sea's.
Water waterAt(float3 q) {
    float stirred = smoothstep(12, 60, q.z) * smoothstep(2 * PI - 0.3, 2 * PI - 3, q.x);
    Water w = wave_water;
    w.absorption = lerp(open_water.absorption, wave_water.absorption, stirred);
    w.scattering = lerp(open_water.scattering, wave_water.scattering, stirred);
    return w;
}

/// Metres from the lip's edge that the sheet it has thrown is torn at most.
static const float TORN = 0.35;
/// And metres before where it is torn over which it thins out to nothing.
static const float THINS = 0.16;

/// How ragged the sheet's edge is `along` metres of the crest, 0 to 1: it leaves in whole stretches or in shreds.
float ragged(float along) { return lerp(0.4, 1, smoothstep(0.32, 0.6, noises(speckle, repeating, float2(along / 1.1, 8.5)).z)); }

/// How much of a sheet's edge has gone at `at`, metres along the crest and away from it, and `off` metres from its face, 0 to 1: broad bays, and a
/// fine fringe on them.
float gone(float2 at, float off) {
    float bays = noises(speckle, repeating, float2(at.x / 0.9, 0.5 + at.y / 1.3)).x + 0.4 * noises(speckle, repeating, float2(at.x / 0.31, 3.5 + at.y / 0.45)).y;
    // Longer away from the edge than along it: fingers, and few islands.
    at.y *= 0.6;
    // Each grain lies another way through the sheet, or a cut would show the same teeth drawn out from face to face.
    float fringe = 0.4 * noises(speckle, repeating, (at + off * float2(1.1, 0.5)) / 0.05 + 31.7).y + 0.9 * noises(speckle, repeating, (at + off * float2(-0.7, 0.9)) / 0.019 + 11.3).z + 0.7 * noises(speckle, repeating, (at + off * float2(0.4, -1.2)) / 0.008 + 73.1).w;
    // The fringe is as long however deep the bays are.
    return saturate(0.12 + 0.65 * smoothstep(0.35, 1.05, bays) + lerp(0.25, 0.8, ragged(at.x)) * 0.28 / TORN * (fringe - 1));
}

/// Metres to the threads and drops that are left where the sheet has gone, at `at` as in `gone` and `off` metres from where its face was.
float shreds(float2 at, float off) {
    float to = 1;
    float many = 0.5 * ragged(at.x) * smoothstep(0.45, 0.7, noises(speckle, repeating, at / 0.16 + 17.9).x);
    [unroll] for (uint i = 0; i < 2; i++) {
        float2 size = (i == 0 ? 0.018 : 0.008) * float2(1, 1.8);
        int2 cell = int2(floor(at / size));
        float4 luck = speckle.Load(int3((cell + int(i) * int2(59, 83)) & (int(NOISE_SIDE) - 1), 0));
        if (luck.w > many) continue;
        float2 by = (frac(at / size) - 0.3 - 0.4 * luck.xy) * size;
        by.x += 0.8 * (luck.z - 0.5) * by.y;
        to = min(to, length(float3(by * float2(1, lerp(0.2, 0.9, luck.x)), off)) - size.x * lerp(0.06, 0.24, luck.z * luck.z));
    }
    return to;
}

/// Metres from `p` to the surface of the wave before it tears, less than 0 in the water, and along it from there to the lip's edge.
float2 wholeAt(float3 p) {
    float3 q = inWave(sea.plunge, p);
    // Past the texture there is air above, and water all the way down.
    return sea.plunge.at.w * (gap.SampleLevel(linearClamp, sliceOf(q), 0) + float2(max(q.y - TOP, 0) - max(LOW - q.y, 0), 0));
}

/// Metres from the lip's edge that it is torn at most at `age`.
float tornBy(Plunge w, float age) {
    // Once it is down there is no edge, and what lies next to it is the level water.
    return TORN * smoothstep(57, 82, age) * (1 - smoothstep(-3, 0, age - w.way.w));
}

/// Metres to the surface from `p`, less than 0 in the water.
float gapAt(float3 p) {
    Plunge w = sea.plunge;
    float age = inWave(w, p).z;
    float2 whole = wholeAt(p);
    float d = whole.x;
    float wide = tornBy(w, age);
    if (wide <= 0 || d > 0.1 || whole.y > wide + THINS) return d;
    float2 at = float2(dot(p.xz, crestWay(w)), whole.y);
    float left = whole.y - wide * gone(at, d);
    float thin = saturate(1 - left / THINS);
    float torn = d + smoothstep(57, 70, age) * (0.045 * thin * thin + clamp(-0.35 * left, 0, 0.06));
    return left < 0.05 ? min(torn, shreds(at, d)) : torn;
}

/// Which water is at `p`: x the metres along the still sea to where it once lay, y its mark in the wave.
float2 marked(float3 p) {
    float3 q = inWave(sea.plunge, p);
    float mark = label.SampleLevel(linearClamp, cellOf(q), 0);
    return float2(stillAt(sea.plunge, mark, q.z), mark);
}

/// Metres along the surface from `p` to the lip's edge.
float hemAt(float3 p) { return wholeAt(p).y; }

/// Which way it is out of the water at `p`, told by `reach` metres to each side.
float3 steepest(float3 p, float reach, bool whole) {
    float3 g;
    [unroll] for (uint i = 0; i < 3; i++) {
        float3 e = reach * float3(i == 0 ? 1 : 0, i == 1 ? 1 : 0, i == 2 ? 1 : 0);
        g[i] = whole ? wholeAt(p + e).x - wholeAt(p - e).x : gapAt(p + e) - gapAt(p - e);
    }
    // In the middle of the thinnest sheet there is none.
    return dot(g, g) > 1e-12 ? normalize(g) : float3(0, 1, 0);
}

/// The way out of the water at `p` on its surface, in the world, evened out over `reach` metres: told from the air before it, as a sheet
/// may be thinner than that.
float3 facing(float3 p, float reach, bool whole = false) { return steepest(p + reach * steepest(p, 0.004, whole), reach, whole); }

/// Metres along `ray` from `p` to the surface, looking from the air (`side` 1) or from the water (-1), or `far` if none is met.
/// The slices know nothing of their neighbours, so what they say is shortened.
float reach(float3 p, float3 ray, float from, float far, float side, uint steps) {
    float s = from;
    float before = from;
    [loop] for (uint i = 0; i < steps && s < far; i++) {
        float d = side * gapAt(p + s * ray);
        if (d < 0.001) {
            // Between the last two.
            float low = before;
            [unroll] for (uint k = 0; k < 5; k++) {
                float mid = 0.5 * (low + s);
                if (side * gapAt(p + mid * ray) < 0.001) s = mid; else low = mid;
            }
            return s;
        }
        before = s;
        s += max(0.65 * d, 0.004 + 0.002 * s);
    }
    return far;
}

/// The way towards the sun in water that is level.
float3 sunwardIn() { return -refract(-sky.sun_direction.xyz, float3(0, 1, 0), 1 / IOR); }

/// Metres along those ways that are looked at.
static const float3 LOOKED = float3(6, 4, 12);
#ifdef WET
/// How much of `metres` along `way` from `p` lies in the water, looked at closer the nearer it is.
float under(float3 p, float3 way, float metres) {
    float sum = 0;
    float from = 0;
    [unroll] for (uint k = 0; k < 6; k++) {
        float to = metres * float(1u << k) / 32;
        float d = wholeAt(p + 0.5 * (from + to) * way).x;
        sum += (to - from) * saturate(0.5 - d / (to - from));
        from = to;
    }
    return sum;
}

/// Once a frame, before all else.
[shader("compute")]
[numthreads(256, 1, 1)]
void cs_wet(uint3 id : SV_DispatchThreadID) {
    uint3 c;
    float3 p = fromWave(sea.plunge, glowAt(id.x, c));
    wet_about.Store(c, float4(under(p, sunwardIn(), LOOKED.x), under(p, float3(0, 1, 0), LOOKED.y), under(p, sky.sun_direction.xyz, LOOKED.z), 0));
}
#else
/// How much water lies from `p` along `way`, that of `wet_about` in its place `which`. Under the table it is water all the way up to it.
float under(float3 p, float3 way, uint which) {
    float deep = max(sea.plunge.at.y + LOW * sea.plunge.at.w - p.y, 0) / max(way.y, 0.05);
    return min(deep + wet_about.SampleLevel(linearClamp, cellOf(inWave(sea.plunge, p + deep * way)), 0)[which], LOOKED[which]);
}
#endif

/// The slope of the ripples at `m`, a place in still water in metres: of the wind, all ways, that the flow has since drawn out.
/// Those smaller than `pixel` metres are left out, and the `first` largest sizes.
float2 rippled(float2 m, float pixel, uint first = 0) {
    static const float SIZE[4] = { 0.5, 0.15, 0.045, 0.014 };
    static const float HIGH[4] = { 0.018, 0.01, 0.0042, 0.0012 };
    float2 sum = 0;
    [unroll] for (uint i = 0; i < 4; i++) {
        float kept = 1 - smoothstep(0.25, 1, pixel / SIZE[i]);
        if (kept <= 0 || i < first) continue;
        // Each size turned against the last, so that their cells do not lie on one another. Worked out here: a sampler's own
        // steps between two texels are coarse enough to be seen in what the water mirrors.
        float2x2 turn = float2x2(cos(0.9 * float(i)), -sin(0.9 * float(i)), sin(0.9 * float(i)), cos(0.9 * float(i)));
        float2 q = mul(turn, m) / SIZE[i] + 17.3 * float(i);
        int2 c = int2(floor(q));
        float2 f = q - floor(q);
        float2 u = f * f * f * (f * (f * 6 - 15) + 10);
        float2 du = 30 * f * f * (f * (f - 2) + 1);
        int2 side = int(NOISE_SIDE) - 1;
        float4 v = float4(speckle.Load(int3(c & side, 0))[i], speckle.Load(int3((c + int2(1, 0)) & side, 0))[i], speckle.Load(int3((c + int2(0, 1)) & side, 0))[i], speckle.Load(int3((c + 1) & side, 0))[i]);
        sum += kept * HIGH[i] / SIZE[i] * mul(du * float2(lerp(v.y - v.x, v.w - v.z, u.y), lerp(v.z - v.x, v.w - v.y, u.x)), turn);
    }
    return sum;
}

/// The slope of the crinkles of a sheet that falls through the air, at `m`, metres: single short crests, `wide` metres across and some five times as long,
/// one to a cell, that lie more across the first of `m` than along it, a few of them strong. Those too fine for `pixel` metres are left out.
float2 strokes(float2 m, float wide, float pixel) {
    float kept = 1 - smoothstep(0.25, 1, 1.2 * pixel / wide);
    if (kept <= 0) return 0;
    float cell = 5 * wide;
    float2 q = m / cell + 1000 * wide;
    int2 c = int2(floor(q));
    float2 sum = 0;
    [unroll] for (int i = -1; i <= 1; i++) [unroll] for (int j = -1; j <= 1; j++) {
        int2 at = c + int2(i, j);
        float4 luck = speckle.Load(int3(at & (int(NOISE_SIDE) - 1), 0));
        float4 more = speckle.Load(int3((at + int2(71, 29)) & (int(NOISE_SIDE) - 1), 0));
        float2 off = q - float2(at) - luck.xy;
        float turn = 0.7 * (2 * luck.z - 1);
        float2 way = float2(cos(turn), sin(turn));
        float2 lies = float2(dot(off, way), dot(off, float2(-way.y, way.x)));
        lies.x += 0.5 * (2 * more.x - 1) * lies.y * lies.y;
        // Steep on the one side and gentle on the other, thinning out towards its ends.
        float ends = saturate(1 - lies.y * lies.y / lerp(0.3, 0.9, more.z));
        float x = lies.x * 5 / max(ends, 0.2) / (0.6 + 0.8 * more.y);
        sum += luck.w * luck.w * ends * ends * -2 * x * exp(-x * x * (x > 0 ? 3 : 1)) * way * (more.w < 0.5 ? -1 : 1);
    }
    return kept * sum;
}

/// Likewise of the wrinkles that the wind has made since, on water of which a metre was once `drawn` metres long: the more it has been drawn out
/// the finer the pattern that is taken there, so that they are always as long as they are wide and yet lie still on the water.
float2 freshly(float2 m, float drawn, float pixel) {
    float finer = max(log2(1 / max(drawn, 1e-3)), 0);
    float2 sum = 0;
    [unroll] for (uint i = 0; i < 2; i++) {
        float level = floor(finer) + float(i);
        float share = i == 0 ? 1 - frac(finer) : frac(finer);
        float2 times = float2(exp2(level), 1);
        if (share > 0.01) sum += share * times * rippled(times * m + 5.3 + 3.1 * level, pixel, 1);
    }
    return sum;
}

/// Likewise of those that run along the crest on its wall, single and short.
float2 raked(float2 m, float drawn, float pixel) {
    float finer = max(log2(1 / max(drawn, 1e-3)), 0);
    float2 sum = 0;
    [unroll] for (uint i = 0; i < 2; i++) {
        float level = floor(finer) + float(i);
        float share = i == 0 ? 1 - frac(finer) : frac(finer);
        float2 times = float2(exp2(level), 1);
        if (share > 0.01) sum += share * times * (strokes(times * m + 7.7 * level, 0.03, pixel) + strokes(times * m + 3.1 + 7.7 * level, 0.013, pixel));
    }
    return sum;
}

/// The share of the light that single bubbles in the water by its face send back at `m`, where a metre in still water along x and along y has
/// come to be `lies` metres on the face: some strewn everywhere, most in clouds.
float specks(float2 m, float2x2 lies, float pixel) {
    float sum = 0;
    [unroll] for (uint i = 0; i < 3; i++) {
        float size = 0.022 * exp2(0.9 * float(i));
        float2 at = m / size + 37.7 * float(i);
        int2 cell = int2(floor(at));
        float4 chance = speckle.Load(int3((cell + int(i) * int2(71, 29)) & (int(NOISE_SIDE) - 1), 0));
        // The froth of a board or a drop that fell: patches in a few trails, and next to none between them.
        float many = 0.06 + 0.6 * smoothstep(0.6, 0.76, noises(speckle, repeating, m / float2(0.5, 1.1) + 9.1).x) * smoothstep(0.4, 0.6, noises(speckle, repeating, m / 2.3 + 3.3).z);
        if (chance.z > many) continue;
        float radius = size * lerp(0.03, 0.15, chance.w * chance.w * chance.w);
        // Clusters rather than balls: their edge is as ragged as they are small.
        float2 off = mul((frac(at) - 0.2 - 0.6 * chance.xy) * size, lies);
        float away = length(off) * (0.75 + 0.5 * noises(speckle, repeating, off / (1.6 * radius) + 100 * chance.xy).x);
        // Smaller than a pixel it is as much fainter.
        float seen = max(radius, 0.7 * pixel);
        sum += radius * radius / (seen * seen) * smoothstep(1.25, 0.6, away / seen) * lerp(0.4, 1, chance.x)
            // Bubbles stand round its rim, and the middle is thin.
            * lerp(1, lerp(0.45, 1, smoothstep(0.3, 0.9, away / seen)), smoothstep(1, 3, radius / pixel));
    }
    return saturate(sum);
}

/// What a metre of the lip's water throws out of the way of light, where it is fullest of air.
static const float BUBBLES = 45;
/// Metres from its faces that air gets into it.
static const float DEEP = 0.3;
/// How many times steeper than the wind's its ripples are.
static const float BEATEN = 6;

struct Face {
    float3 n; // the way out of the water, with its ripples
    float3 still; // and without
    float torn; // 0 to 1, how full of air the water there is
    float under; // 0 to 1, where it goes under at the lip's foot
    float film; // and how much of a clear film it is, all in wrinkles
    float old; // how much foam lies there from the wave before, as `Froth.amount`
    float beaten_air; // how much of the light it throws back is from air that the lip beat into it, 0 to 1
    float lean; // how far its ripples turn it to the light, about 0
    float in_from; // metres from the lip's edge
    float2 mark; // which water it is
    float across; // units along the wave, as `inWave` has them
    float age; // and how old the wave is there
    float2x2 lies; // metres on the face, along it and along the crest, that a metre of still water along x, and along y, has come to
};

/// The surface at `p`, `pixel` metres of which are seen as one, and less exact where it is seen `through` the water.
Face faceAt(float3 p, float pixel, bool through = false) {
    Plunge w = sea.plunge;
    float3 crest = float3(crestWay(w).x, 0, crestWay(w).y);
    float3 q = inWave(w, p);
    float in_from = hemAt(p);
    float3 smooth_n;
    if (!through && q.z > 57 && pixel < 0.2 && abs(marked(p).y - THROWN_MARK) < 1.1) {
        // The sheet is hardly thicker than a cell of the texture, so what one slice says is a little off, and the next otherwise: the mean
        // along the crest, and a little of its own by its edge.
        float3 sum = facing(p, 0.03, true);
        float3 side = normalize(crest - dot(crest, sum) * sum);
        [unroll] for (int k = 1; k <= 3; k++) sum += facing(p + 0.09 * float(k) * side, 0.03, true) + facing(p - 0.09 * float(k) * side, 0.03, true);
        smooth_n = normalize(lerp(facing(p, 0.02), normalize(sum), 0.75));
    } else smooth_n = facing(p, max(0.03, pixel));
    // By the ends of the texture the way out may be along the crest.
    float3 round = cross(smooth_n, crest);
    float3 along = dot(round, round) > 1e-6 ? normalize(round) : float3(0, 1, 0);
    float3 across = cross(along, smooth_n);
    float e = max(0.07, pixel);
    Face o;
    o.still = smooth_n;
    float2 which = marked(p);
    float2 m = float2(which.x, dot(p.xz, crestWay(w)));
    o.in_from = in_from;
    // What went over with the lip has been beaten up on its way, the more the nearer its edge.
    o.torn = smoothstep(1.15, 0.6, abs(which.y - THROWN_MARK)) * smoothstep(55, 84, q.z);
    // The level water that it is about to come down on is not yet.
    o.torn *= 1 - smoothstep(0.3, 0.7, smooth_n.y) * smoothstep(0.1, 0.05, q.y) * smoothstep(3, -1, q.z - w.way.w);
    // Where it has come down there is no clear water.
    o.torn = max(o.torn, smoothstep(-1, 2, q.z - w.way.w) * smoothstep(0.1, 0.04, length(q.xy - float2(TOUCH, 0))));
    float4 streaks = noises(speckle, repeating, m * float2(0.9, 5)) * 0.6 + 0.4 * noises(speckle, repeating, m * float2(4, 17)).yzwx;
    float beaten = o.torn;
    // By its edge the sheet is so thin in places that the air has gone out of it: clear film, all in wrinkles.
    float left = in_from - tornBy(w, q.z) * gone(float2(m.y, in_from), 0);
    float film = beaten * max(smoothstep(0.42, 0.54, noises(speckle, repeating, float2(m.y, in_from) / float2(0.26, 0.24) + 2.2).x) * smoothstep(0.5, 0.15, left), smoothstep(0.16, 0.04, left)) * lerp(0.2, 1, ragged(m.y)) * (1 - smoothstep(-2, 1, q.z - w.way.w));
    float mottled = 0.3 * streaks.x + 0.7 * noises(speckle, repeating, float2(in_from, m.y) / float2(0.35, 0.55) + 4.4).x;
    o.film = film;
    o.torn *= lerp(0.85, 1, smoothstep(0.25, 0.75, mottled)) * (1 - 0.8 * film);
    float2 ahead = marked(p + e * along), behind = marked(p - e * along);
    // What the wave before it has left lies in laces, and further out in a blanket. A cell of the marks may lie between two waters and have
    // one of neither.
    float out_on = (min(which.y, min(ahead.y, behind.y)) - w.goes.z) * w.at.w;
    // It begins with none at all, however thick it lies further out.
    o.old = w.goes.z <= 0 ? -5 : -4.2 + (2 + 2 * noises(speckle, repeating, m / float2(2.2, 3)).x) * smoothstep(-0.6, 1.4, out_on) + 0.9 * smoothstep(2.5, 5, out_on);
    // It stays on the level water.
    o.old -= 4 * smoothstep(0.85, 0.6, smooth_n.y);
    // Once the lip has come down, what the tube still draws in goes under it and comes up clean.
    o.old -= 4 * smoothstep(-18, 2, q.z - w.way.w) * smoothstep(0.3, 0.2, q.x - TOUCH);
    // The marks of the water on both sides: how far it has been drawn out, and with it its ripples.
    float2 of_along = float2((ahead.x - behind.x) / (2 * e), dot(along, crest));
    float2 of_across = float2((marked(p + e * across).x - marked(p - e * across).x) / (2 * e), dot(across, crest));
    o.mark = m;
    o.across = q.x;
    o.age = q.z;
    float drawn = max(length(float2(of_along.x, of_across.x)), 0.1);
    float turns = of_along.x * of_across.y - of_along.y * of_across.x;
    turns = (turns < 0 ? -1 : 1) * max(abs(turns), 0.1);
    o.lies = float2x2(of_across.y, -of_along.y, -of_across.x, of_along.x) / turns;
    // Where it is pushed together at the lip's foot that foam goes under.
    o.under = smoothstep(2, 4, abs(of_along.x)) * smoothstep(-2, 1, q.z - w.way.w);
    o.old -= 4 * smoothstep(2.5, 5, abs(of_along.x));
    // Where the lip comes down it beats air into the water before it. That is in the water, so it has no edge, and it comes up and is gone
    // in a second or two.
    float to_foot = w.at.w * (TOUCH - q.x);
    float gone_by = q.z - w.way.w;
    o.beaten_air = (1 - exp(-2.5 * smoothstep(0.6, 0, to_foot + 0.7 * (noises(speckle, repeating, float2(m.y, to_foot) / 1.3 + 6.6).y - 0.5)))) * smoothstep(-2, 5, gone_by) * exp(-max(gone_by, 0) / 40) * smoothstep(0.5, 0.85, smooth_n.y);
    // The wind drives long ones along the crest, which the wall draws out into ribs from its foot to its lip; others lie all ways, the
    // steeper the more level the water.
    static const float2 COMB = float2(0.22, 1.1);
    float level = smoothstep(0.4, 0.85, smooth_n.y) * (1 - beaten);
    // The wind comes down in gusts: rough patches lie beside calm ones.
    float gusts = 0.65 * noises(speckle, repeating, m / float2(1.3, 2.1) + 6.1).x + 0.35 * noises(speckle, repeating, m / float2(0.4, 0.7) + 2.7).y;
    float gusty = lerp(1, lerp(0.55, 2.25, smoothstep(0.38, 0.62, gusts)), level);
    // On the wall most of it is short crests that lie along it, as the wave has steepened there.
    // Where it is young, the wall draws what lay there out into single ribs round the tube, in bunches with smooth water between them.
    float young = smoothstep(125, 85, q.z);
    float bunched = smoothstep(0.35, 0.7, noises(speckle, repeating, m / float2(3.1, 0.9) + 4.7).z);
    float2 round_it = float2(m.y, 0.5 * m.x);
    float2 ribs = strokes(round_it, 0.33, pixel) + strokes(round_it + 7.9, 0.18, pixel) + 0.7 * strokes(round_it + 3.7, 0.09, pixel);
    float2 slope = 1.2 * young * lerp(0.35, 1.4, bunched) * (1 - 0.6 * level) * (1 - beaten) * float2(0.5 * ribs.y, ribs.x) + 0.35 * (1 - 0.85 * young) * (1 - level) * (1 - beaten) * raked(m, drawn, pixel);
    // The finer ones it stretches flat.
    float calm = lerp(1 - 0.8 * young, 1, level);
    slope += lerp(0.6 * lerp(1, 0.2, smoothstep(66, 86, q.z)) * calm, 0.6, level) * COMB * rippled(COMB * m, pixel) + 0.2 * calm * rippled(m, pixel, 1) + gusty * lerp(1, 0.6, level) * (lerp(0.18 * calm, 1.3, level) * freshly(m, drawn, pixel) + 1.6 * level * rippled(3 * m, 3 * pixel, 2));
    float by_along = dot(slope, of_along);
    float by_across = dot(slope, of_across);
    // The water that went over has been pushed together: those have broken there, and it has others, of its fall, longer along the crest
    // as a sheet's are that is thrown with what waves it had.
    float flown = 0.25 * (q.z - 54);
    float2 blown = 0;
    float fresh = smoothstep(flown, 0.7 * flown, in_from) * smoothstep(1.15, 0.6, abs(which.y - THROWN_MARK)) * smoothstep(58, 74, q.z);
    if (fresh > 0) {
        // One place after the other the edge comes down, so that it hangs aslant; what the air makes there lies level. So much further from
        // the edge that is for each metre of the crest.
        float slant = 0.375 * sqrt(2 * FALLS_BY) * w.at.w * APART * w.way.z;
        float2 lain = float2(in_from + slant * m.y, m.y);
        lain += 0.02 * (noises(speckle, repeating, lain / float2(0.07, 0.1) + 5.9).xy - 0.5);
        // A few wide folds, and trains of waves that keep to clusters with smooth water between them.
        float crowded = lerp(0.2, 1.8, smoothstep(0.35, 0.65, 0.6 * noises(speckle, repeating, lain / 0.3 + 8.3).y + 0.4 * noises(speckle, repeating, lain / 0.11 + 3.1).z));
        // They crowd towards the lip's edge, where the sheet is thinnest.
        blown = 1.4 * crowded * lerp(1.3, 0.55, smoothstep(0.3, 1.1, in_from)) * (strokes(lain, 0.007, pixel) + strokes(lain + 31.7, 0.012, pixel) + strokes(lain + 11.3, 0.02, pixel)) + 0.56 * strokes(lain + 5.1, 0.05, pixel);
        float2 of_fall = BEATEN * rippled(1.6 * lain, max(pixel, 0.01)) + 4 * film * rippled(3.2 * lain, pixel, 1);
        blown.y += slant * blown.x;
        of_fall.y += slant * of_fall.x;
        // The air has crinkled that film all ways.
        of_fall += 4 * film * smoothstep(0.28, 0.1, left) * rippled(9 * float2(in_from, m.y), pixel, 1);
        by_along = lerp(by_along, dot(of_fall, float2((hemAt(p + e * along) - hemAt(p - e * along)) / (2 * e), dot(along, crest))), fresh);
        by_across = lerp(by_across, dot(of_fall, float2((hemAt(p + e * across) - hemAt(p - e * across)) / (2 * e), dot(across, crest))), fresh);
    }
    // Wrinkles that are pushed together break before they stand steeper than half, all but those of the thin film at the edge.
    float steepness = 2 * length(float2(by_along, by_across));
    float worn = lerp(1 / sqrt(1 + steepness * steepness), 1, max(level, film));
    by_along *= worn;
    by_across *= worn;
    if (fresh > 0) {
        by_along += fresh * dot(blown, float2((hemAt(p + e * along) - hemAt(p - e * along)) / (2 * e), dot(along, crest)));
        by_across += fresh * dot(blown, float2((hemAt(p + e * across) - hemAt(p - e * across)) / (2 * e), dot(across, crest)));
    }
    o.lean = by_along - by_across;
    o.lean /= 1 + abs(o.lean);
    o.n = normalize(smooth_n - by_along * along - by_across * across);
    return o;
}

/// The sky along `ray` as water shows it that is rough on scales too small to follow, and below the horizon the sea.
float3 blurred(float3 ray, float rough = 0.35) {
    float3 up = skyIrradiance(float3(0, 1, 0));
    float3 above = lerp(skyDiffuse(normalize(float3(ray.x, max(ray.y, 0.03), ray.z)), false), skyIrradiance(normalize(float3(ray.x, max(ray.y, 0) + 0.3, ray.z))) / PI, rough);
    float3 below = 0.35 * inScattered(water, 100, sky.sun_illuminance.rgb * saturate(sky.sun_direction.y) + up);
    return lerp(below, above, max(smoothstep(-0.2, 0.1, ray.y), fresnelSchlick(saturate(-ray.y), float3(0.02)).x));
}

/// How much of the light that goes on at an angle of cosine `c` to its way each metre throws, after it has been thrown a few times:
/// `thrown` with half its lean, so that the way to the sun is no spot of its own. Read off a film of a tube with the sun behind it: whoever
/// looks down into its floor sees an eighth of what comes out of its wall towards the sun, with one lean all the way.
float evened(float c) { return 0.1 * exp(1.1 * c); }

/// The light that comes from the water of `face` at `p` along -`ray`, where `ray` has just gone in, and from what is behind it.
/// `pixel` metres are seen as one.
float3 within(float3 p, float3 ray, Face face, float pixel, uint steps, uint looks) {
    static const float FAR = 14;
    float path = reach(p, ray, 0.02, FAR, -1, steps);
    float3 lost = water.absorption.rgb + water.scattering.rgb;
    // Most of what the water scatters goes on nearly as before, so the light deep down has lost less than a straight ray.
    float3 dims = water.absorption.rgb + 0.1 * water.scattering.rgb;
    float mean = max(min(lost.r, min(lost.g, lost.b)), 1e-3);
    float most = 1 - exp(-mean * path);
    float3 sunward = sunwardIn();
    float3 sun = 0.96 * sky.sun_illuminance.rgb * evened(dot(sunward, ray));
    // Where it comes in at the face that is seen, it has gone through the air before, lower than in the water, and through the wave.
    sun *= exp(-dims * under(p + 0.05 * face.still, sky.sun_direction.xyz, 2) * smoothstep(0, 0.3, dot(face.still, sky.sun_direction.xyz)));
    // What the wall of the tube glows with comes in at that face too: a tenth of what the sun makes in open water, fitted to three frames of a film and tried on three more.
    float3 glows = 0.1 * inScattered(water, 100, sky.sun_illuminance.rgb);
    // The wave itself hides most of the sky from its water, and little of what falls in from above is thrown back up.
    float3 around = 0.24 * skyIrradiance(float3(0, 1, 0)) * 2 / (4 * PI) * exp(0.8 * ray.y);
    float3 sum = 0;
    [loop] for (uint i = 0; i < looks; i++) {
        // As many metres apart as the light from there is worth.
        float s = -log(1 - (float(i) + 0.5) / float(looks) * most) / mean;
        float3 q = p + s * ray;
        sum += exp(mean * s - lost * s) * (glows * exp(-dims * 1.2 * s) + sun * exp(-dims * under(q, sunward, 0)) + around * exp(-dims * 1.2 * under(q, float3(0, 1, 0), 1)));
    }
    // The ripples gather the light in the water under them, and spread it.
    float3 light = water.scattering.rgb * sum * most / (mean * float(looks)) * (1 + 0.8 * face.lean);
    if (path < FAR) {
        float3 out_at = p + path * ray;
        Face back = faceAt(out_at, max(pixel, lerp(0.12, 0.012, face.film)), true);
        // Waves too small to follow roughen the back too, so that what is behind is never seen clear, and never not at all.
        back.n = normalize(back.n + 3 * (1 - back.torn) * (1 - back.film) * back.still);
        // Past the angle at which none gets out it sees more of the same water; near it a rough face lets some through.
        float c = saturate(dot(ray, back.n));
        float k = 1 - IOR * IOR * (1 - c * c);
        float3 on = normalize(IOR * ray + (sqrt(max(k, 0)) - IOR * c) * back.n);
        // What lies behind it below the horizon is more water.
        float kept = lerp(1, lerp(0.6, 0, max(back.torn, back.film)) + 0.4 * fresnelSchlick(saturate(dot(on, back.n)), float3(0.02)).x, smoothstep(-0.6, 0.6, k) * smoothstep(-0.5, 0.3, on.y));
        // Bubbles throw light on that comes from anywhere behind, less of it by the lip's edge, and what the wall of the tube
        // glows with. It has gone to and fro in the water between them.
        float3 behind = skyIrradiance(normalize(back.n + float3(0, 0.7, 0))) + (dot(back.n, sky.sun_direction.xyz) > 0 ? 0.5 * dot(back.n, sky.sun_direction.xyz) * sunAt(out_at) : 0);
        float3 glow = PI * inScattered(water, 100, sky.sun_illuminance.rgb);
        // Steep wrinkles show little more than small ones: a real curtain is a tenth lighter and darker all over, a fifth at most.
        float steep = face.lean / max(1 - abs(face.lean), 0.05);
        float wrinkled = 0.3 * steep / sqrt(1 + 0.6 * steep * steep) * (steep < 0 ? 1.3 : 1);
        float3 lit = lerp(0.55 * behind + 0.6 * glow, 1.05 * behind + 0.25 * glow, smoothstep(0, 2, face.in_from));
        // Towards the wall it comes from, the sheet is thick and the sun stands on its back: it glows as the wall does.
        lit = lerp(lit, 0.9 * luminance(behind) + 0.7 * glow, smoothstep(3.85, 3.35, face.across));
        // Where the sheet is full of bubbles it is as white as the sky behind it, in clouds that its fall draws out.
        float2 lain = float2(face.in_from, face.mark.y);
        float cloudy = smoothstep(0.42, 0.72, 0.5 * noises(speckle, repeating, lain / float2(0.75, 0.4) + 1.7).x + 0.3 * noises(speckle, repeating, lain / float2(0.2, 0.11) + 5.1).y + 0.2 * noises(speckle, repeating, lain / float2(0.05, 0.03) + 9.4).z);
        lit = lerp(lit, 1.3 * luminance(behind) * float3(0.98, 1.02, 1.12), 0.9 * cloudy * smoothstep(80, 110, face.age) * smoothstep(0.1, 0.6, face.in_from) * face.torn);
        lit *= (1 + wrinkled) / PI;
        // In a sheet that is thinner than its bubbles are apart that way leads along it to them.
        float3 more = lerp(light / max(1 - exp(-lost * path), 0.1), lerp(lit, behind / PI * (1 + wrinkled), face.film), max(back.torn, back.film) * smoothstep(0.6, 0.2, path));
        light += exp(-lost * path) * lerp(lerp(blurred(on, lerp(0.7, 0.4, face.film)) + 0.1 * face.film * skyIrradiance(float3(0, 1, 0)), more, kept), lit, 1 - exp(-BUBBLES * min(path, DEEP) * back.torn));
        // Wrinkles in a clear film gather what comes through it in lines.
        light *= 1 + 1.6 * face.film * wrinkled;
        // Where the water behind them is deep, bubbles have but the light that goes about in it.
        light = lerp(light, lerp(lit * exp(-water.absorption.rgb * (path + 0.25)), light, smoothstep(0.4, 2.5, path)), 1 - exp(-BUBBLES * min(path, DEEP) * face.torn));
    }
    return light;
}

#ifndef GLOW
/// Light that comes along -`ray` to `p` in the air of the tube: off its other side, or in through its mouth. What passes the lip
/// closely shows some of it, as the ripples too small to follow would.
float3 inTube(float3 p, float3 ray) {
    float s = 0.02;
    float at = s;
    float clear = 1;
    float d = 0;
    // What a corner glows with that is narrower than the first step.
    float3 near = inScattered(water, 100, sky.sun_illuminance.rgb) + 0.3 / PI * skyIrradiance(float3(0, 1, 0));
    [loop] for (uint i = 0; i < 40 && s < 14; i++) {
        d = gapAt(p + s * ray);
        if (i == 0 && d < 0.002) return near;
        // Its own face it leaves at a slant.
        float pass = saturate(d / (0.4 * s) + 0.15 / s - 0.15);
        if (pass < clear) {
            clear = pass;
            at = s;
        }
        if (d < 0.002) break;
        s += max(0.65 * d, 0.008 + 0.07 * s);
    }
    // Still on its way along the face it left.
    if (s < 14 && d >= 0.002) return lerp(near, blurred(ray), smoothstep(0.2, 1.5, s));
    if (s >= 14 && clear >= 1) return blurred(ray);
    if (s < 14) {
        clear = 0;
        at = s;
    }
    float3 on = p + at * ray;
    float3 n = steepest(on, max(0.05, 0.05 * at), false);
    if (dot(n, ray) > -0.05) n = normalize(n - (dot(n, ray) + 0.05) * ray);
    float f = fresnelSchlick(saturate(dot(n, -ray)), float3(0.02)).x;
    // Looked up a little before the face, or the far side of a thin sheet would shine through.
    float4 glows = glow.SampleLevel(linearClamp, cellOf(inWave(sea.plunge, on - 0.08 * ray)), 0);
    float3 there = (1 - f) * (glows.a > 0.01 ? glows.rgb / glows.a : near) + f * blurred(reflect(ray, n));
    return lerp(there, blurred(ray), smoothstep(0, 1, clear));
}
#endif

/// The sun's light at `p` in the air by the wave, as much of it as comes through its water, and through the haze of its spray.
float3 sunAt(float3 p) {
    // Not marched: rays that graze the wall take more steps than there are, and what is left over would be lit.
    float through = under(p, sky.sun_direction.xyz, 2);
    return sky.sun_illuminance.rgb * exp(-(water.absorption.rgb + 0.35 * water.scattering.rgb) * through) * lerp(0.45, 0.25, saturate(through / 0.1));
}

/// Where the lip comes down it throws froth up.
struct Landing : ICrest {
    Plunge wave;
    float4 from(float3 p) {
        float3 q = inWave(wave, p);
        float2 off = fromLanding(wave, q);
        // It reaches further into the tube than up the curtain.
        if (off.x < 0) off.x *= 0.5;
        return float4(off, dot(p.xz, crestWay(wave)), AN_AGE * (q.z - wave.way.w));
    }
};

/// That heap and the drops about it, between the eye and `far` metres along `ray`: rgb its light, a what it leaves of what is behind it. And
/// `met`, how far on it hides half of that, or else `far`.
float4 sprayed(float3 eye, float3 ray, float far, float pixel, float chance, out float met) {
    met = far;
    Plunge w = sea.plunge;
    float reach = SPRAYED * w.at.w;
    float2 from = fromLanding(w, inWave(w, eye));
    float2 go = w.at.w * wayInWave(w, ray).xy;
    float over = 1 / max(dot(go, go), 1e-6);
    float b = dot(from, go) * over;
    float in_it = b * b - (dot(from, from) - reach * reach) * over;
    float start = max(-b - sqrt(max(in_it, 0)), 0);
    float end = min(-b + sqrt(max(in_it, 0)), far);
    if (in_it <= 0 || end <= start) return float4(0, 0, 0, 1);
    // It throws back the sky it lies under, and what comes through the curtain.
    float3 open = 0.9 / PI * skyIrradiance(float3(0, 1, 0)) + 0.4 * inScattered(water, 100, sky.sun_illuminance.rgb);
    float high = STANDS_HIGH * w.at.w;
    // It comes down as nothing holds it up.
    float air = crestAir(sqrt(2 * 9.81 * FALLS_BY * w.at.w), 1, 1, 0);
    Landing landing = { w };
    // Light comes from above and through the curtain.
    float4 heap = seeHeap(landing, speckle, repeating, high, air, eye, ray, start, end, float2(0.33, 0.94), open, chance, met);
    float3 light = heap.rgb;
    float left = heap.a;
    // Single drops fly further. Each lies in one of the planes across the crest that the sight goes through.
    static const float APART = 0.09;
    static const float SIDE = 0.045;
    float2 crest = crestWay(w);
    float per = dot(ray.xz, crest);
    if (abs(per) > 0.05) {
        float first = dot(eye.xz, crest) + start * per;
        float plane = per > 0 ? ceil(first / APART) : floor(first / APART);
        [loop] for (uint k = 0; k < 28; k++) {
            float s = ((plane + sign(per) * float(k)) * APART - dot(eye.xz, crest)) / per;
            if (s > end) break;
            float3 p = eye + s * ray;
            float3 q = inWave(w, p);
            float since = q.z - w.way.w;
            if (since < -24 || since > 26) continue;
            // Before it comes down they are about the lip's edge and go with it.
            bool falls = since < -2;
            float2 off = falls ? float2(hemAt(p), gapAt(p)) : fromLanding(w, q);
            if (falls && (off.x > 0.16 || off.y < 0 || off.y > 0.08)) continue;
            float2 at = (falls ? off : float2(off.x, off.y - high * thrownUp(AN_AGE * since))) / SIDE;
            int2 cell = int2(floor(at));
            float4 luck = speckle.Load(int3((cell + int(plane + sign(per) * float(k)) * int2(37, 91)) & (int(NOISE_SIDE) - 1), 0));
            float many = (falls ? 0.5 * smoothstep(-24, -8, since) * exp(-off.y / 0.03) : 0.8 * exp(-dot(off, off) / 0.15)) * smoothstep(0.4, 0.65, noises(speckle, repeating, float2(dot(p.xz, crest), since * 0.03) / 0.5).y);
            if (luck.w > many) continue;
            float radius = lerp(0.0012, 0.0055, luck.z * luck.z);
            float seen = max(radius, 0.7 * pixel * s);
            float cover = radius * radius / (seen * seen) * smoothstep(1.2, 0.6, length(frac(at) - 0.2 - 0.6 * luck.xy) * SIDE / seen);
            light = lerp(light, 1.25 * open, cover);
            left *= 1 - cover;
        }
    }
    return float4(light, left);
}

#if !defined(GLOW) && !defined(WET)
[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position { return fullScreen(vid); }

struct Out {
    float4 colour : SV_Target;
    float depth : SV_Depth;
};

[shader("fragment")]
Out fs_main(float4 position : SV_Position) {
    Plunge w = sea.plunge;
    // As long as makes near over depth times it the place seen.
    float3 way = viewWay(view, float2(position.x / view.size.x * 2 - 1, 1 - position.y / view.size.y * 2));
    float3 ray = normalize(way);
    float3 eye = view.eye.xyz;
    // Where the sightline is in the wave at all.
    float3 q = inWave(w, eye);
    float3 dq = wayInWave(w, ray);
    float3 low = float3(0.05, LOW, 1);
    float3 high = float3(2 * PI - 0.05, 1.1, 400);
    float3 a = (low - q) / dq;
    float3 b = (high - q) / dq;
    float3 near = min(a, b);
    float3 far = max(a, b);
    float from = max(max(near.x, max(near.y, near.z)), view.near);
    float behind = view.near * length(way) / max(depth.Load(int3(int2(position.xy), 0)), 1e-9);
    float to = min(min(min(far.x, min(far.y, far.z)), behind), 400);
    if (from >= to) discard;
    float s = reach(eye, ray, from, to, 1, 200);
    if (s >= to) discard;
    float3 p = eye + s * ray;
    float pixel = s / view.proj_px;
    water = waterAt(inWave(w, p));
    Face face = faceAt(p, pixel);
    float3 n = face.n;
    if (dot(n, ray) > -0.02) n = normalize(n - (dot(n, ray) + 0.02) * ray);
    // The water throws most light on nearly the way it went, but many times over, which evens out where each ripple bends the sight to.
    float3 inward = normalize(n + 4 * (1 - face.torn) * (1 - face.film) * face.still);
    // Facets too small to follow mirror each its own way, by its Fresnel and by how much of it the eye sees: three of them over their slopes along
    // the view. They lean little: the ripples of the wind are drawn, down to a pixel, and would else count twice.
    float level = smoothstep(0.4, 0.85, face.still.y) * (1 - face.torn);
    float3 mean = normalize(n + 2.4 * (1 - level) * face.still);
    float3 off = normalize(ray - dot(ray, mean) * mean);
    float3 reflected = 0;
    float f = 0;
    float seen = 0;
    [loop] for (int k = -1; k <= 1; k++) {
        float3 facet = normalize(mean - 1.732 * 0.05 * float(k) * off);
        float c = max(-dot(facet, ray), 0.05);
        float3 on = reflect(ray, facet);
        on = normalize(on + max(0.02 - dot(on, face.still), 0) * face.still);
        float share = (k == 0 ? 4 : 1) * c;
        float mirrors = share * fresnelSchlick(c, float3(0.02)).x * (1 - 0.85 * face.torn);
        reflected += mirrors * inTube(p + 0.01 * face.still, on);
        f += mirrors;
        seen += share;
    }
    f /= seen;
    float3 colour = (1 - f) * within(p, refract(ray, inward, 1 / IOR), face, pixel, 48, 8) + reflected / seen;
    // Where it goes under its back faces every way, the brightest of the sky too. Foam lies there, and nothing is brighter than that.
    float3 foam = 0.36 / PI * skyIrradiance(float3(0, 1, 0)) + 0.85 * inScattered(water, 100, sky.sun_illuminance.rgb);
    static const float3 SEEN = float3(0.2126, 0.7152, 0.0722);
    colour *= lerp(1, min(1, dot(foam, SEEN) / max(dot(colour, SEEN), 1e-6)), face.under);
    float bubbles = specks(face.mark, face.lies, pixel) * smoothstep(0.5, 0, face.torn) * (1 - face.film) * (1 - f);
    if (bubbles > 0) colour = lerp(colour, 0.5 / PI * skyIrradiance(normalize(face.still + float3(0, 0.7, 0))) + 1.6 * inScattered(water, 100, sky.sun_illuminance.rgb), bubbles);
    float3 beaten = (0.5 / PI * skyIrradiance(float3(0, 1, 0)) + 0.8 * inScattered(water, 100, sky.sun_illuminance.rgb)) * exp(-0.6 * water.absorption.rgb);
    colour = lerp(colour, beaten, face.beaten_air * (1 - f));
    if (face.old > -3.2) {
        // In the ways of the surface it lies on, up out of the water.
        float3 crest = float3(crestWay(w).x, 0, crestWay(w).y);
        float3x3 own = float3x3(normalize(cross(face.still, cross(crest, face.still))), face.still, normalize(cross(crest, face.still)));
        // It goes with the water it lies on.
        Froth froth = { { face.mark.yx, float2(0), float2(0) }, float3(1, 0, 0), { float2x2(1, 0, 0, 1), float2x2(1, 0, 0, 1), float2x2(1, 0, 0, 1) }, face.old, 9, float2(0), 0, 0, 0, pixel };
        // Lit by what is over it: the sky, or the lip.
        float3 around = 0;
        [unroll] for (int k = -1; k <= 1; k++) around += PI / 3 * inTube(p + 0.03 * face.still, normalize(face.still + float3(0, 0.5, 0) + 0.9 * float(k) * own[2]));
        FrothSeen seen = seeFroth(speckle, repeating, froth, float2(0), float3(0, 1, 0), mul(own, -ray), pixel, mul(own, sky.sun_direction.xyz), sunAt(p + 0.05 * n), around);
        colour = lerp(colour, seen.light, seen.cover);
    }
    // The line at which the sheet goes under lies in water full of air, here wider and there less.
    float3 at = inWave(w, p);
    float2 to_line = fromLanding(w, at);
    float wide = lerp(0.15, 0.28, smoothstep(0.3, 0.7, noises(speckle, repeating, float2(dot(p.xz, crestWay(w)), to_line.x + to_line.y) / 0.55 + 2.3).x));
    colour = lerp(colour, beaten, exp(-dot(to_line, to_line) / (wide * wide)) * smoothstep(-1, 3, at.z - w.way.w));
    float met;
    float4 mist = sprayed(eye, ray, s, 1 / view.proj_px, frac(speckle.Load(int3(int2(position.xy) & (int(NOISE_SIDE) - 1), 0)).x + 0.618034 * float(view.frame & 63u)), met);
    colour = colour * mist.a + mist.rgb;
    Out o;
    o.colour = float4(seenThrough(airTo(p), colour), 1 + 0.5 * water.responsive);
    o.depth = view.near * length(way) / max(min(s, met), 1e-6);
    return o;
}
#endif
#ifdef GLOW
/// Once a frame, for what the inside of the tube mirrors of itself: light that leaves the face next to each cell of the air, straight out of it.
[shader("compute")]
[numthreads(256, 1, 1)]
void cs_glow(uint3 id : SV_DispatchThreadID) {
    uint3 c;
    float3 q = glowAt(id.x, c);
    float3 p = fromWave(sea.plunge, q);
    float4 lit = 0;
    float d = gapAt(p);
    if (d > 0 && d < 0.4) {
        water = waterAt(q);
        [unroll] for (uint k = 0; k < 2; k++) p -= gapAt(p) * steepest(p, 0.03, false);
        Face face = faceAt(p, 0.1);
        lit = float4(within(p, -face.n, face, 0.1, 24, 6), 1);
    }
    glow.Store(c, lit);
}
#endif
