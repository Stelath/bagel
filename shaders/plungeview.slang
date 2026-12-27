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
Texture3D<float> gap; // units to the surface, less than 0 in the water
Texture3D<float> label; // the mark of the water there
Texture3D<float> hem; // units along the surface from there to the lip's edge
SamplerState linearClamp;
Texture2D<float4> speckle;
SamplerState repeating;
Texture2D<float> depth; // of the scene before any water, reversed

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position { return fullScreen(vid); }

/// Metres from the lip's edge that the sheet it has thrown is torn at most.
static const float TORN = 0.42;

/// How much of a sheet's edge has gone at `at`, metres along the crest and away from it, 0 to 1: lobes, and fingers on them.
float gone(float2 at) {
    float n = 0.52 * noises(speckle, repeating, at / float2(0.47, 0.6)).x;
    at += 0.09 * (noises(speckle, repeating, at / 0.21 + 91.3).zw - 0.5);
    n += 0.2 * noises(speckle, repeating, at / float2(0.16, 0.22) + 31.7).y;
    n += 0.17 * noises(speckle, repeating, at / float2(0.047, 0.08) + 11.3).z;
    n += 0.11 * noises(speckle, repeating, at / float2(0.018, 0.03) + 73.1).w;
    // Deep in one place, hardly at all in the next.
    return smoothstep(0.22, 0.8, n) * lerp(0.35, 1.3, noises(speckle, repeating, float2(at.x / 1.1, 0.5) + 5.7).x);
}

/// Metres that the froth lies heaped where the lip has come down.
static const float HEAP = 0.24;

/// Metres to the surface from `p`, less than 0 in the water.
float gapAt(float3 p) {
    Plunge w = sea.plunge;
    float3 q = inWave(w, p);
    // Past the texture there is air above, and water all the way down.
    float d = w.at.w * (gap.SampleLevel(linearClamp, sliceOf(q), 0) + max(q.y - TOP, 0) - max(LOW - q.y, 0));
    float2 to = w.at.w * (q.xy - float2(TOUCH + 0.02, 0.03));
    float since = q.z - w.way.w;
    if (since > -2 && dot(to, to) < 0.5) {
        float2 at = float2(dot(p.xz, crestWay(w)), to.x);
        float lumps = noises(speckle, repeating, at / 0.55).x + 0.5 * noises(speckle, repeating, at / 0.19 + 7).y + 0.25 * noises(speckle, repeating, at / 0.07 + 3).z;
        float heap = 0.8 * (length(to * float2(0.8, 1)) - HEAP * (1 - exp(-(since + 2) / 9)) * (0.25 + 0.85 * lumps));
        float both = max(0.06 - abs(d - heap), 0) / 0.06;
        d = min(d, heap) - 0.015 * both * both;
    }
    float wide = TORN * smoothstep(57, 82, q.z) * (1 - smoothstep(0, 5, q.z - w.way.w));
    if (d > 0.1 || wide <= 0) return d;
    float in_from = hem.SampleLevel(linearClamp, cellOf(q), 0) * w.at.w;
    if (in_from > wide) return d;
    // Less than how far it is to where the sheet has gone, as that falls off more steeply than one to one; and its edge is round.
    float cut = clamp(0.35 * (wide * gone(float2(dot(p.xz, crestWay(w)), in_from)) - in_from), -0.1, 0.05);
    float k = 0.012;
    float both = max(k - abs(d - cut), 0) / k;
    return max(d, cut) + 0.25 * k * both * both;
}

/// Which water is at `p`: metres along the still sea to where it once lay.
float marked(float3 p) { return label.SampleLevel(linearClamp, cellOf(inWave(sea.plunge, p)), 0) * sea.plunge.at.w; }

/// Metres along the surface from `p` to the lip's edge.
float hemAt(float3 p) { return hem.SampleLevel(linearClamp, cellOf(inWave(sea.plunge, p)), 0) * sea.plunge.at.w; }

/// The way out of the water at `p`, in the world. `reach` metres to each side tell it.
float3 facing(float3 p, float reach) {
    float3 g;
    [unroll] for (uint i = 0; i < 3; i++) {
        float3 e = reach * float3(i == 0 ? 1 : 0, i == 1 ? 1 : 0, i == 2 ? 1 : 0);
        g[i] = gapAt(p + e) - gapAt(p - e);
    }
    // In the middle of the thinnest sheet there is none.
    return dot(g, g) > 1e-12 ? normalize(g) : float3(0, 1, 0);
}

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
/// Those smaller than `pixel` metres are left out.
float2 rippled(float2 m, float pixel) {
    static const float SIZE[4] = { 0.5, 0.15, 0.045, 0.014 };
    static const float HIGH[4] = { 0.018, 0.01, 0.0042, 0.0012 };
    float2 sum = 0;
    [unroll] for (uint i = 0; i < 4; i++) {
        float kept = 1 - smoothstep(0.25, 1, pixel / SIZE[i]);
        if (kept <= 0) continue;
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

/// The share of the light that single bubbles in the water by its face send back at `m`, where a metre along the face and along the crest
/// was once `drawn` metres: some strewn everywhere, most in clouds.
float specks(float2 m, float2 drawn, float pixel) {
    float sum = 0;
    [unroll] for (uint i = 0; i < 3; i++) {
        float size = 0.022 * exp2(1.3 * float(i));
        float2 at = m / size + 37.7 * float(i);
        int2 cell = int2(floor(at));
        float4 chance = speckle.Load(int3((cell + int(i) * int2(71, 29)) & (int(NOISE_SIDE) - 1), 0));
        float many = 0.04 + 0.5 * smoothstep(0.58, 0.8, noises(speckle, repeating, m / float2(0.35, 0.5) + 9.1 * float(i)).x);
        if (chance.z > many) continue;
        float radius = size * lerp(0.03, 0.13, chance.w * chance.w * chance.w);
        float away = length((frac(at) - 0.2 - 0.6 * chance.xy) * size / max(drawn, 0.02));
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
    float foam; // the share of it under foam
    float lean; // how far its ripples turn it to the light, about 0
    float in_from; // metres from the lip's edge
    float2 mark; // which water it is
    float2 drawn; // metres of still water that a metre along the face and along the crest once was
};

/// The surface at `p`, `pixel` metres of which are seen as one.
Face faceAt(float3 p, float pixel) {
    Plunge w = sea.plunge;
    float3 crest = float3(crestWay(w).x, 0, crestWay(w).y);
    float3 q = inWave(w, p);
    float in_from = hemAt(p);
    float3 smooth_n = facing(p, max(q.z > 57 ? lerp(0.012, 0.03, smoothstep(0.7 * TORN, TORN, in_from)) : 0.03, pixel));
    float3 along = normalize(cross(smooth_n, crest));
    float3 across = cross(along, smooth_n);
    float e = max(0.07, pixel);
    Face o;
    o.still = smooth_n;
    float2 m = float2(marked(p), dot(p.xz, crestWay(w)));
    o.in_from = in_from;
    // What went over with the lip has been beaten up on its way, the more the nearer its edge.
    o.torn = smoothstep(1.15, 0.6, abs(m.x / w.at.w - THROWN_MARK)) * smoothstep(55, 84, q.z);
    float4 streaks = noises(speckle, repeating, m * float2(0.9, 5)) * 0.6 + 0.4 * noises(speckle, repeating, m * float2(4, 17)).yzwx;
    float beaten = o.torn;
    o.torn *= lerp(0.75, 1, smoothstep(0.25, 0.75, streaks.x)) * lerp(0.7, 1, smoothstep(0, 0.6, in_from));
    // Where the lip has come down it beats the water before it to foam, the wider the longer ago.
    float since = q.z - w.way.w;
    float reached = 0.09 + 0.26 * (1 - exp(-max(since, 0) / 15));
    o.foam = smoothstep(-2, 3, since) * (1 - smoothstep(0.3, 1, length(float2(q.x - TOUCH - 0.02, 1.6 * q.y)) / reached));
    // The marks of the water on both sides: how far it has been drawn out, and with it its ripples.
    float2 of_along = float2((marked(p + e * along) - marked(p - e * along)) / (2 * e), dot(along, crest));
    float2 of_across = float2((marked(p + e * across) - marked(p - e * across)) / (2 * e), dot(across, crest));
    o.mark = m;
    o.drawn = float2(length(float2(of_along.x, of_across.x)), 1);
    float2 slope = (rippled(m, pixel) + freshly(m, o.drawn.x, pixel)) * lerp(1, BEATEN, max(beaten, o.foam));
    float by_along = dot(slope, of_along);
    float by_across = dot(slope, of_across);
    // By the lip's edge the water has been pushed together: those have broken there, and it has others, of its fall.
    float fresh = smoothstep(1.4, 0.8, in_from) * smoothstep(57, 75, q.z);
    if (fresh > 0) {
        float2 of_fall = BEATEN * rippled(float2(in_from, m.y), pixel);
        by_along = lerp(by_along, dot(of_fall, float2((hemAt(p + e * along) - hemAt(p - e * along)) / (2 * e), dot(along, crest))), fresh);
        by_across = lerp(by_across, dot(of_fall, float2((hemAt(p + e * across) - hemAt(p - e * across)) / (2 * e), dot(across, crest))), fresh);
    }
    o.lean = by_along - by_across;
    o.lean /= 1 + abs(o.lean);
    o.n = normalize(smooth_n - by_along * along - by_across * across);
    return o;
}

/// The sky along `ray` as water shows it that is rough on scales too small to follow, and below the horizon the sea.
float3 blurred(float3 ray) {
    float3 up = skyIrradiance(float3(0, 1, 0));
    float3 above = lerp(skyClear(normalize(float3(ray.x, max(ray.y, 0.03), ray.z))), skyIrradiance(normalize(float3(ray.x, max(ray.y, 0) + 0.3, ray.z))) / PI, 0.7);
    float3 below = inScattered(water, 100, sky.sun_illuminance.rgb * saturate(sky.sun_direction.y) + up);
    return lerp(below, above, max(smoothstep(-0.2, 0.1, ray.y), fresnelSchlick(saturate(-ray.y), float3(0.02)).x));
}

/// The light that comes from the water of `face` at `p` along -`ray`, where `ray` has just gone in, and from what is behind it.
/// `pixel` metres are seen as one.
float3 within(float3 p, float3 ray, Face face, float pixel, uint steps, uint looks) {
    static const float FAR = 14;
    float path = reach(p, ray, 0.02, FAR, -1, steps);
    float3 lost = water.absorption.rgb + water.scattering.rgb;
    // Most of what the water scatters goes on nearly as before, so the light deep down has lost less than a straight ray.
    float3 dims = water.absorption.rgb + 0.35 * water.scattering.rgb;
    float mean = max(min(lost.r, min(lost.g, lost.b)), 1e-3);
    float most = 1 - exp(-mean * path);
    float3 sunward = -refract(-sky.sun_direction.xyz, float3(0, 1, 0), 1 / IOR);
    float3 sun = 0.96 * sky.sun_illuminance.rgb * thrown(dot(sunward, ray));
    // The wave itself hides a good half of the sky from its water.
    float3 around = 0.45 * skyIrradiance(float3(0, 1, 0)) * 2 / (4 * PI);
    float3 sum = 0;
    [loop] for (uint i = 0; i < looks; i++) {
        // As many metres apart as the light from there is worth.
        float s = -log(1 - (float(i) + 0.5) / float(looks) * most) / mean;
        float3 q = p + s * ray;
        sum += exp(mean * s - lost * s) * (sun * exp(-dims * under(q, sunward, 6)) + around * exp(-dims * 1.2 * under(q, float3(0, 1, 0), 4)));
    }
    // The ripples gather the light in the water under them, and spread it.
    float3 light = water.scattering.rgb * sum * most / (mean * float(looks)) * (1 + 0.6 * face.lean);
    if (path < FAR) {
        float3 out_at = p + path * ray;
        Face back = faceAt(out_at, max(pixel, 0.12));
        // Past the angle at which none gets out it sees more of the same water; near it a rough face lets some through.
        float c = saturate(dot(ray, back.n));
        float k = 1 - IOR * IOR * (1 - c * c);
        float3 on = normalize(IOR * ray + (sqrt(max(k, 0)) - IOR * c) * back.n);
        float kept = lerp(1, fresnelSchlick(saturate(dot(on, back.n)), float3(0.02)).x, smoothstep(-0.3, 0.45, k));
        float3 more = light / max(1 - exp(-lost * path), 0.1);
        // Bubbles throw light on that comes from anywhere behind, less of it by the lip's edge, and what the wall of the tube
        // glows with. It has gone to and fro in the water between them.
        float3 behind = skyIrradiance(normalize(back.n + float3(0, 0.7, 0))) + 0.5 * sky.sun_illuminance.rgb * saturate(dot(back.n, sky.sun_direction.xyz));
        float3 glow = PI * inScattered(water, 100, sky.sun_illuminance.rgb);
        float3 lit = lerp(0.45 * behind + 0.8 * glow, 1.4 * behind + 0.15 * glow, smoothstep(0, 1.1, face.in_from)) / PI * (1 + 0.32 * face.lean);
        light += exp(-lost * path) * lerp(lerp(blurred(on), more, kept), lit, 1 - exp(-BUBBLES * DEEP * back.torn));
        light = lerp(light, lit * exp(-water.absorption.rgb * (path + 0.45)), 1 - exp(-BUBBLES * min(path, DEEP) * face.torn));
    }
    return light;
}

/// Light that comes along -`ray` to `p` in the air of the tube: off its other side, or in through its mouth. What passes the lip
/// closely shows some of it, as the ripples too small to follow would.
float3 inTube(float3 p, float3 ray) {
    float s = 0.05;
    float at = s;
    float clear = 1;
    [loop] for (uint i = 0; i < 40 && s < 14; i++) {
        float d = gapAt(p + s * ray);
        // Its own face it leaves at a slant.
        float pass = saturate(d / (0.2 * s) + 0.15 / s - 0.15);
        if (pass < clear) {
            clear = pass;
            at = s;
        }
        if (d < 0.002) break;
        s += max(0.65 * d, 0.004 + 0.004 * s);
    }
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

/// The sun's light at `p` in the air by the wave, as much of it as comes through its water.
float3 sunAt(float3 p) {
    float3 l = sky.sun_direction.xyz;
    float s = reach(p, l, 0.05, 12, 1, 32);
    float wet = s < 12 ? reach(p + s * l, l, 0.02, 12, -1, 24) : 0;
    return sky.sun_illuminance.rgb * exp(-(water.absorption.rgb + 0.35 * water.scattering.rgb) * wet) * (s < 12 ? 0.6 : 1);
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
    float f = fresnelSchlick(saturate(-dot(n, ray)), float3(0.02)).x * (1 - 0.85 * face.torn * smoothstep(0, 0.5, face.in_from));
    // Of ripples too small to follow it shows the mean.
    float3 mirrored = reflect(ray, normalize(n + 0.8 * face.still));
    mirrored = normalize(mirrored + max(0.02 - dot(mirrored, face.still), 0) * face.still);
    float3 colour = (1 - f) * within(p, refract(ray, n, 1 / IOR), face, pixel, 48, 8) + f * inTube(p, mirrored);
    float bubbles = specks(face.mark, face.drawn, pixel) * (1 - face.torn) * (1 - f);
    if (bubbles > 0) colour = lerp(colour, 0.5 / PI * skyIrradiance(normalize(face.still + float3(0, 0.7, 0))) + 1.6 * inScattered(water, 100, sky.sun_illuminance.rgb), bubbles);
    if (face.foam > 0.01) {
        // In the ways of the surface it lies on, up out of the water.
        float3 crest = float3(crestWay(w).x, 0, crestWay(w).y);
        float3x3 own = float3x3(normalize(cross(face.still, cross(crest, face.still))), face.still, normalize(cross(crest, face.still)));
        Froth froth = { { float2(dot(p.xz, crestWay(w)), w.at.w * inWave(w, p).x), float2(0), float2(0) }, float3(1, 0, 0), { float2x2(1, 0, 0, 1), float2x2(1, 0, 0, 1), float2x2(1, 0, 0, 1) }, lerp(-1.3, 1.5, face.foam), 9, float2(0), 0, 0, pixel };
        // The tube is lit by what comes through its water.
        float3 around = 0.35 * skyIrradiance(normalize(face.still + float3(0, 1, 0))) + 0.5 * PI * inScattered(water, 100, sky.sun_illuminance.rgb);
        FrothSeen seen = seeFroth(speckle, repeating, froth, float2(0), float3(0, 1, 0), mul(own, -ray), pixel, mul(own, sky.sun_direction.xyz), sunAt(p + 0.05 * n), around);
        colour = lerp(colour, seen.light, seen.cover);
    }
    Out o;
    o.colour = float4(seenThrough(airTo(p), colour), 1 + 0.4 * water.responsive);
    o.depth = view.near * length(way) / max(s, 1e-6);
    return o;
}
