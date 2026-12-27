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
import plunge;

ConstantBuffer<View> view;
ConstantBuffer<Water> water;
ConstantBuffer<Sea> sea;
Texture3D<float2> gap; // units to the surface, less than 0 in the water, and along it from there to the lip's edge
Texture3D<float> label; // the mark of the water there
SamplerState linearClamp;
Texture2D<float4> speckle;
SamplerState repeating;
Texture2D<float> depth; // of the scene before any water, reversed

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position { return fullScreen(vid); }

/// Metres from the lip's edge that the sheet it has thrown is torn at most.
static const float TORN = 0.2;
/// And metres before where it is torn over which it thins out to nothing.
static const float THINS = 0.16;

/// How much of a sheet's edge has gone at `at`, metres along the crest and away from it, 0 to 1: broad bays, and a fine fringe on them.
float gone(float2 at) {
    float bays = noises(speckle, repeating, float2(at.x / 0.9, 0.5)).x + 0.4 * noises(speckle, repeating, float2(at.x / 0.31, 3.5)).y;
    // Longer away from the edge than along it: fingers, and few islands.
    at.y *= 0.6;
    float fringe = 0.4 * noises(speckle, repeating, at / 0.05 + 31.7).y + 0.9 * noises(speckle, repeating, at / 0.019 + 11.3).z + 0.7 * noises(speckle, repeating, at / 0.008 + 73.1).w;
    return saturate(0.12 + 0.5 * smoothstep(0.35, 1.05, bays) + 0.7 * (fringe - 1));
}

/// Metres to the threads and drops that are left where the sheet has gone, at `at` as in `gone` and `off` metres from where its face was.
float shreds(float2 at, float off) {
    float to = 1;
    float many = 0.5 * smoothstep(0.45, 0.7, noises(speckle, repeating, at / 0.16 + 17.9).x);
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
    float left = whole.y - wide * gone(at);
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

/// How much of `metres` along `way` from `p` lies in the water, looked at closer the nearer it is.
float under(float3 p, float3 way, float metres) {
    float sum = 0;
    float from = 0;
    [unroll] for (uint k = 0; k < 6; k++) {
        float to = metres * float(1u << k) / 32;
        float d = gapAt(p + 0.5 * (from + to) * way);
        sum += (to - from) * saturate(0.5 - d / (to - from));
        from = to;
    }
    return sum;
}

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

/// Likewise of those that the wind has made since, on water of which a metre was once `drawn` metres long: the more it has been drawn out
/// the finer the pattern that is taken there, so that they are always as long as they are wide and yet lie still on the water.
float2 freshly(float2 m, float drawn, float pixel) {
    float finer = max(log2(1 / max(drawn, 1e-3)), 0);
    float2 sum = 0;
    [unroll] for (uint i = 0; i < 2; i++) {
        float level = floor(finer) + float(i);
        float share = i == 0 ? 1 - frac(finer) : frac(finer);
        float2 times = float2(exp2(level), 1);
        if (share > 0.01) sum += share * times * rippled(times * m + 5.3 + 3.1 * level, pixel);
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
        float many = 0.07 + 0.55 * smoothstep(0.58, 0.8, noises(speckle, repeating, m / float2(0.35, 0.5) + 9.1 * float(i)).x);
        if (chance.z > many) continue;
        float radius = size * lerp(0.03, 0.15, chance.w * chance.w * chance.w);
        // Clusters rather than balls: their edge is as ragged as they are small.
        float2 off = mul((frac(at) - 0.2 - 0.6 * chance.xy) * size, lies);
        float away = length(off) * (0.6 + 0.9 * noises(speckle, repeating, off / (0.6 * radius) + 100 * chance.xy).x);
        // Smaller than a pixel it is as much fainter.
        float seen = max(radius, 0.7 * pixel);
        sum += radius * radius / (seen * seen) * smoothstep(1.25, 0.6, away / seen) * lerp(0.4, 1, chance.x);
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
    float lean; // how far its ripples turn it to the light, about 0
    float in_from; // metres from the lip's edge
    float2 mark; // which water it is
    float2 lain; // and where that foam lies on it
    float2x2 lies; // metres on the face, along it and along the crest, that a metre of still water along x, and along y, has come to
};

/// The surface at `p`, `pixel` metres of which are seen as one.
Face faceAt(float3 p, float pixel) {
    Plunge w = sea.plunge;
    float3 crest = float3(crestWay(w).x, 0, crestWay(w).y);
    float3 q = inWave(w, p);
    float in_from = hemAt(p);
    float3 smooth_n;
    if (q.z > 57 && pixel < 0.2 && abs(marked(p).y - THROWN_MARK) < 1.1) {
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
    float left = in_from - tornBy(w, q.z) * gone(float2(m.y, in_from));
    float film = beaten * max(smoothstep(0.42, 0.54, noises(speckle, repeating, float2(m.y, in_from) / float2(0.26, 0.24) + 2.2).x) * smoothstep(0.5, 0.15, left), smoothstep(0.16, 0.04, left)) * (1 - smoothstep(-2, 1, q.z - w.way.w));
    float mottled = 0.3 * streaks.x + 0.7 * noises(speckle, repeating, float2(in_from, m.y) / float2(0.35, 0.55) + 4.4).x;
    o.film = film;
    o.torn *= lerp(0.85, 1, smoothstep(0.25, 0.75, mottled)) * (1 - 0.93 * film);
    float2 ahead = marked(p + e * along), behind = marked(p - e * along);
    // What the wave before it has left lies in laces, and further out in a blanket. A cell of the marks may lie between two waters and have
    // one of neither.
    float out_on = (min(which.y, min(ahead.y, behind.y)) - w.goes.z) * w.at.w;
    // It begins with none at all, however thick it lies further out.
    o.old = w.goes.z <= 0 ? -5 : -3.4 + (2 + 2 * noises(speckle, repeating, m / float2(2.2, 3)).x) * smoothstep(-0.6, 1.4, out_on) + 0.9 * smoothstep(2.5, 5, out_on);
    // It stays on the level water.
    o.old -= 4 * smoothstep(0.85, 0.6, smooth_n.y);
    // Once the lip has come down, what the tube still draws in goes under it and comes up clean.
    o.old -= 4 * smoothstep(-18, 2, q.z - w.way.w) * smoothstep(0.3, 0.2, q.x - TOUCH);
    // The marks of the water on both sides: how far it has been drawn out, and with it its ripples.
    float2 of_along = float2((ahead.x - behind.x) / (2 * e), dot(along, crest));
    float2 of_across = float2((marked(p + e * across).x - marked(p - e * across).x) / (2 * e), dot(across, crest));
    o.mark = m;
    float drawn = max(length(float2(of_along.x, of_across.x)), 0.1);
    float turns = of_along.x * of_across.y - of_along.y * of_across.x;
    turns = (turns < 0 ? -1 : 1) * max(abs(turns), 0.1);
    o.lies = float2x2(of_across.y, -of_along.y, -of_across.x, of_along.x) / turns;
    // Where it is pushed together at the lip's foot that foam goes under.
    o.under = smoothstep(2, 4, abs(of_along.x)) * smoothstep(-2, 1, q.z - w.way.w);
    o.old -= 4 * smoothstep(2.5, 5, abs(of_along.x));
    // What the lip throws forward where it comes down lies there in laces, each where it fell: the marks are pushed together there.
    float to_foot = w.at.w * (TOUCH - q.x);
    float splashed = lerp(-3.4, -1.8, smoothstep(0.9, 0.5, to_foot + 0.4 * noises(speckle, repeating, float2(m.y, to_foot) / 0.6 + 6.6).z) * smoothstep(-3, 1, q.z - w.way.w)) - 2 * smoothstep(0.85, 0.6, smooth_n.y);
    o.lain = m;
    if (splashed > o.old) {
        o.old = splashed;
        o.lain = 2.5 * float2(to_foot, m.y);
    }
    // The wind drives long ones along the crest, which the wall draws out into ribs from its foot to its lip; others lie all ways, the
    // steeper the more level the water.
    static const float2 COMB = float2(0.22, 1.1);
    float2 slope = 1.5 * COMB * rippled(COMB * m, pixel) + 0.5 * rippled(m, pixel) + lerp(0.45, 1.3, smoothstep(0.4, 0.85, smooth_n.y) * (1 - beaten)) * freshly(m, drawn, pixel);
    float by_along = dot(slope, of_along);
    float by_across = dot(slope, of_across);
    // The water that went over has been pushed together: those have broken there, and it has others, of its fall, longer along the crest
    // as a sheet's are that is thrown with what waves it had.
    float flown = 0.25 * (q.z - 54);
    float fresh = smoothstep(flown, 0.7 * flown, in_from) * smoothstep(1.15, 0.6, abs(which.y - THROWN_MARK)) * smoothstep(58, 74, q.z);
    if (fresh > 0) {
        static const float LONG = 1.7;
        // Bent this way and that, as the sheet is drawn out by its fall.
        float2 lain = float2(in_from, m.y / LONG) + 0.08 * noises(speckle, repeating, float2(in_from, m.y) / 0.3 + 5.9).xy;
        // A few wide folds, and fine wrinkles that keep to clusters with smooth water between them.
        float crowded = lerp(0.35, 1.3, smoothstep(0.42, 0.68, 0.6 * noises(speckle, repeating, lain / 0.55 + 8.3).y + 0.4 * noises(speckle, repeating, lain / 0.21 + 3.1).z));
        float2 of_fall = (BEATEN * (1.1 * rippled(1.6 * lain, pixel) + crowded * rippled(2 * lain, pixel, 1)) + 11 * film * rippled(3.2 * lain, pixel, 1)) / float2(1, LONG);
        // The air has crinkled that film all ways.
        of_fall += 6 * film * smoothstep(0.28, 0.1, left) * rippled(9 * float2(in_from, m.y), pixel, 1);
        by_along = lerp(by_along, dot(of_fall, float2((hemAt(p + e * along) - hemAt(p - e * along)) / (2 * e), dot(along, crest))), fresh);
        by_across = lerp(by_across, dot(of_fall, float2((hemAt(p + e * across) - hemAt(p - e * across)) / (2 * e), dot(across, crest))), fresh);
    }
    o.lean = by_along - by_across;
    o.lean /= 1 + abs(o.lean);
    o.n = normalize(smooth_n - by_along * along - by_across * across);
    return o;
}

/// The sky along `ray` as water shows it that is rough on scales too small to follow, and below the horizon the sea.
float3 blurred(float3 ray, float rough = 0.7) {
    float3 up = skyIrradiance(float3(0, 1, 0));
    float3 above = lerp(skyClear(normalize(float3(ray.x, max(ray.y, 0.03), ray.z))), skyIrradiance(normalize(float3(ray.x, max(ray.y, 0) + 0.3, ray.z))) / PI, rough);
    float3 below = 0.35 * inScattered(water, 100, sky.sun_illuminance.rgb * saturate(sky.sun_direction.y) + up);
    return lerp(below, above, max(smoothstep(-0.2, 0.1, ray.y), fresnelSchlick(saturate(-ray.y), float3(0.02)).x));
}

/// How much of the light that goes on at an angle of cosine `c` to its way each metre throws, after it has been thrown a few times:
/// `thrown` with half its lean, so that the way to the sun is no spot of its own.
float evened(float c) { return 0.05 * exp(1.2 * c) + 0.014; }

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
    float3 sunward = -refract(-sky.sun_direction.xyz, float3(0, 1, 0), 1 / IOR);
    float3 sun = 0.96 * sky.sun_illuminance.rgb * evened(dot(sunward, ray));
    // The wave itself hides a good half of the sky from its water. Little of what falls in from above is thrown back up: seen from there
    // water is dark that glows with the same light behind it.
    float3 around = 0.8 * skyIrradiance(float3(0, 1, 0)) * 2 / (4 * PI) * lerp(0.6, 1.5 * exp(ray.y), smoothstep(-0.7, 0, ray.y));
    float3 sum = 0;
    [loop] for (uint i = 0; i < looks; i++) {
        // As many metres apart as the light from there is worth.
        float s = -log(1 - (float(i) + 0.5) / float(looks) * most) / mean;
        float3 q = p + s * ray;
        sum += exp(mean * s - lost * s) * (sun * exp(-dims * under(q, sunward, 6)) + around * exp(-dims * 1.2 * under(q, float3(0, 1, 0), 4)));
    }
    // The ripples gather the light in the water under them, and spread it.
    float3 light = water.scattering.rgb * sum * most / (mean * float(looks)) * (1 + 0.8 * face.lean);
    if (path < FAR) {
        float3 out_at = p + path * ray;
        Face back = faceAt(out_at, max(pixel, lerp(0.12, 0.012, face.film)));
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
        float wrinkled = 0.3 * steep / sqrt(1 + 0.6 * steep * steep);
        float3 lit = lerp(0.55 * behind + 0.6 * glow, 1.4 * behind + 0.1 * glow, smoothstep(0, 2, face.in_from)) / PI * (1 + wrinkled);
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
    Face face = faceAt(on, max(0.05, 0.05 * at));
    if (dot(face.n, ray) > -0.05) face.n = normalize(face.n - (dot(face.n, ray) + 0.05) * ray);
    float f = fresnelSchlick(saturate(dot(face.n, -ray)), float3(0.02)).x;
    float3 there = (1 - f) * within(on, refract(ray, face.n, 1 / IOR), face, 0.1, 16, 3) + f * blurred(reflect(ray, face.n));
    return lerp(there, blurred(ray), smoothstep(0, 1, clear));
}

/// The sun's light at `p` in the air by the wave, as much of it as comes through its water, and through the haze of its spray.
float3 sunAt(float3 p) {
    // Not marched: rays that graze the wall take more steps than there are, and what is left over would be lit.
    float wet = under(p, sky.sun_direction.xyz, 12);
    return sky.sun_illuminance.rgb * exp(-(water.absorption.rgb + 0.35 * water.scattering.rgb) * wet) * lerp(0.45, 0.25, saturate(wet / 0.1));
}

/// Metres into the heap of froth that the lip throws up where it comes down, from `off` metres across and up from there, `since` ages after,
/// `along` metres of the crest; less than 0 in the air before it. A ridge, higher in some places and steeper towards the tube, of puffs that
/// have smaller ones on them.
float heaped(float2 off, float along, float since) {
    static const float HIGH = 0.62;
    if (since < -2) return -1;
    float up = off.y - risen(since);
    float d = HIGH * (1 - exp(-(since + 2) / 5.5)) * (0.55 + 0.55 * noises(speckle, repeating, float2(along, up) / 0.55).y) - length(off * float2(off.x < 0 ? 1.8 : 0.9, 1));
    // It begins as single lumps.
    d -= 0.07 * exp(-(since + 2) / 3);
    // No puff is as large.
    if (d < -0.2) return d + 0.15;
    // Turned, or the noise's tiles would lie in step along the crest.
    float3 at = float3(0.8 * along + 0.6 * off.x, up + 0.3 * along, 0.8 * off.x - 0.6 * along);
    d += 0.26 * (billow(at / 0.9) - 0.5) + 0.07 * (billow(at.zxy / 0.17 + 0.37) - 0.5);
    return abs(d) < 0.03 ? d + 0.03 * (billow(at.yzx / 0.06 + 0.71) - 0.5) : d;
}

/// That heap and the drops about it, between the eye and `far` metres along `ray`: rgb its light, a what it leaves of what is behind it. And
/// `met`, how far on it hides half of that, or else `far`.
float4 sprayed(float3 eye, float3 ray, float far, float pixel, float chance, out float met) {
    // Of a metre of it, how much light it stops: a sixteenth of it is drops of a millimetre (3/2 of that share over their radius).
    static const float THICK = 90;
    met = far;
    Plunge w = sea.plunge;
    float2 from = fromLanding(w, inWave(w, eye));
    float2 go = w.at.w * wayInWave(w, ray).xy;
    float over = 1 / max(dot(go, go), 1e-6);
    float b = dot(from, go) * over;
    float in_it = b * b - (dot(from, from) - SPRAYED * SPRAYED) * over;
    float start = max(-b - sqrt(max(in_it, 0)), 0);
    float end = min(-b + sqrt(max(in_it, 0)), far);
    if (in_it <= 0 || end <= start) return float4(0, 0, 0, 1);
    float3 open = 0.5 / PI * skyIrradiance(float3(0, 1, 0)) + 0.8 * inScattered(water, 100, sky.sun_illuminance.rgb);
    float3 light = 0;
    float left = 1;
    float at = start + 0.015 * chance;
    [loop] for (uint i = 0; i < 56 && left > 0.02 && at < end; i++) {
        float3 p = eye + at * ray;
        float3 q = inWave(w, p);
        float2 off = fromLanding(w, q);
        float along = dot(p.xz, crestWay(w));
        float since = q.z - w.way.w;
        float d = heaped(off, along, since);
        if (d <= 0) {
            at += clamp(-0.5 * d, 0.012, 0.08);
            continue;
        }
        static const float STEP = 0.014;
        // Dense below, with a clear edge against the floor; what is thrown up comes apart, and the curtain shows through.
        float full = smoothstep(0, lerp(0.02, 0.25, smoothstep(0.04, 0.25, off.y)), d) * exp(-max(off.y - 0.05, 0) / 0.1);
        // Light comes from above and through the curtain, and is lost on its way through the froth.
        float before = max(heaped(off + 0.08 * float2(0.33, 0.94), along, since), 0);
        float passes = exp(-THICK * full * STEP);
        light += left * (1 - passes) * open * lerp(float3(0.3, 0.5, 0.56), float3(1.05, 1.12, 1.12), exp(-8 * before)) * lerp(0.72, 1.04, billow(float3(along, off.y - risen(since), off.x) / 0.21));
        if (left > 0.5 && left * passes <= 0.5) met = at;
        left *= passes;
        at += STEP;
    }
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
            float2 at = (falls ? off : float2(off.x, off.y - risen(since))) / SIDE;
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
    Face face = faceAt(p, pixel);
    float3 n = face.n;
    if (dot(n, ray) > -0.02) n = normalize(n - (dot(n, ray) + 0.02) * ray);
    // Ripples too small to follow turn some of what is seen on edge back to the eye, so that it never mirrors all.
    float f = fresnelSchlick(max(-dot(n, ray), 0.1), float3(0.02)).x * (1 - 0.85 * face.torn);
    // Of ripples too small to follow it shows the mean.
    float3 mirrored = reflect(ray, normalize(n + lerp(2.4, 0.3, smoothstep(0.4, 0.85, face.still.y)) * face.still));
    mirrored = normalize(mirrored + max(0.02 - dot(mirrored, face.still), 0) * face.still);
    // The water throws most light on nearly the way it went, but many times over, which evens out where each ripple bends the sight to.
    float3 inward = normalize(n + 4 * (1 - face.torn) * (1 - face.film) * face.still);
    float3 colour = (1 - f) * within(p, refract(ray, inward, 1 / IOR), face, pixel, 48, 8) + f * inTube(p + 0.01 * face.still, mirrored);
    // Where it goes under its back faces every way, the brightest of the sky too. Foam lies there, and nothing is brighter than that.
    float3 foam = 0.36 / PI * skyIrradiance(float3(0, 1, 0)) + 0.85 * inScattered(water, 100, sky.sun_illuminance.rgb);
    static const float3 SEEN = float3(0.2126, 0.7152, 0.0722);
    colour *= lerp(1, min(1, dot(foam, SEEN) / max(dot(colour, SEEN), 1e-6)), face.under);
    float bubbles = specks(face.mark, face.lies, pixel) * smoothstep(0.5, 0, face.torn) * (1 - face.film) * (1 - f);
    if (bubbles > 0) colour = lerp(colour, 0.5 / PI * skyIrradiance(normalize(face.still + float3(0, 0.7, 0))) + 1.6 * inScattered(water, 100, sky.sun_illuminance.rgb), bubbles);
    if (face.old > -3.2) {
        // In the ways of the surface it lies on, up out of the water.
        float3 crest = float3(crestWay(w).x, 0, crestWay(w).y);
        float3x3 own = float3x3(normalize(cross(face.still, cross(crest, face.still))), face.still, normalize(cross(crest, face.still)));
        // It goes with the water it lies on.
        Froth froth = { { face.lain.yx, float2(0), float2(0) }, float3(1, 0, 0), { float2x2(1, 0, 0, 1), float2x2(1, 0, 0, 1), float2x2(1, 0, 0, 1) }, face.old, 9, float2(0), 0, 0, 0, pixel };
        // The tube is lit by what comes through its water.
        float3 around = 0.6 * skyIrradiance(normalize(face.still + float3(0, 1, 0))) + 0.8 * PI * inScattered(water, 100, sky.sun_illuminance.rgb);
        FrothSeen seen = seeFroth(speckle, repeating, froth, float2(0), float3(0, 1, 0), mul(own, -ray), pixel, mul(own, sky.sun_direction.xyz), sunAt(p + 0.05 * n), around);
        colour = lerp(colour, seen.light, seen.cover);
    }
    float met;
    float4 mist = sprayed(eye, ray, s, 1 / view.proj_px, frac(speckle.Load(int3(int2(position.xy) & (int(NOISE_SIDE) - 1), 0)).x + 0.618034 * float(view.frame & 63u)), met);
    colour = colour * mist.a + mist.rgb;
    Out o;
    o.colour = float4(seenThrough(airTo(p), colour), 1 + 0.5 * water.responsive);
    o.depth = view.near * length(way) / max(min(s, met), 1e-6);
    return o;
}
