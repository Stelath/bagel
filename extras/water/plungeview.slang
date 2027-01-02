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
Texture3D<float2> gap;
Texture3D<float> label;
SamplerState linearClamp;
Texture2D<float4> speckle;
SamplerState repeating;
Texture2D<float> depth;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position { return fullScreen(vid); }

static const float TORN = 0.2;
static const float THINS = 0.16;

float gone(float2 at) {
    float bays = noises(speckle, repeating, float2(at.x / 0.9, 0.5)).x + 0.4 * noises(speckle, repeating, float2(at.x / 0.31, 3.5)).y;
    at.y *= 0.45;
    float fringe = 0.6 * noises(speckle, repeating, at / 0.09 + 31.7).y + 0.9 * noises(speckle, repeating, at / 0.032 + 11.3).z + 0.5 * noises(speckle, repeating, at / 0.013 + 73.1).w;
    return saturate(0.12 + 0.6 * smoothstep(0.35, 1.05, bays) + 0.55 * (fringe - 1));
}

float2 wholeAt(float3 p) {
    float3 q = inWave(sea.plunge, p);
    return sea.plunge.at.w * (gap.SampleLevel(linearClamp, sliceOf(q), 0) + float2(max(q.y - TOP, 0) - max(LOW - q.y, 0), 0));
}

float tornBy(Plunge w, float age) {
    return TORN * smoothstep(57, 82, age) * (1 - smoothstep(-3, 0, age - w.way.w));
}

float gapAt(float3 p) {
    Plunge w = sea.plunge;
    float age = inWave(w, p).z;
    float2 whole = wholeAt(p);
    float d = whole.x;
    float wide = tornBy(w, age);
    if (wide <= 0 || d > 0.1 || whole.y > wide + THINS) return d;
    float left = whole.y - wide * gone(float2(dot(p.xz, crestWay(w)), whole.y));
    float thin = saturate(1 - left / THINS);
    return d + smoothstep(57, 70, age) * (0.045 * thin * thin + clamp(-0.35 * left, 0, 0.06));
}

float2 marked(float3 p) {
    float3 q = inWave(sea.plunge, p);
    float mark = label.SampleLevel(linearClamp, cellOf(q), 0);
    return float2(stillAt(sea.plunge, mark, q.z), mark);
}

float hemAt(float3 p) { return wholeAt(p).y; }

float3 steepest(float3 p, float reach, bool whole) {
    float3 g;
    [unroll] for (uint i = 0; i < 3; i++) {
        float3 e = reach * float3(i == 0 ? 1 : 0, i == 1 ? 1 : 0, i == 2 ? 1 : 0);
        g[i] = whole ? wholeAt(p + e).x - wholeAt(p - e).x : gapAt(p + e) - gapAt(p - e);
    }
    return dot(g, g) > 1e-12 ? normalize(g) : float3(0, 1, 0);
}

float3 facing(float3 p, float reach, bool whole = false) { return steepest(p + reach * steepest(p, 0.004, whole), reach, whole); }

float reach(float3 p, float3 ray, float from, float far, float side, uint steps) {
    float s = from;
    float before = from;
    [loop] for (uint i = 0; i < steps && s < far; i++) {
        float d = side * gapAt(p + s * ray);
        if (d < 0.001) {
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

float2 rippled(float2 m, float pixel, uint first = 0) {
    static const float SIZE[4] = { 0.5, 0.15, 0.045, 0.014 };
    static const float HIGH[4] = { 0.018, 0.01, 0.0042, 0.0012 };
    float2 sum = 0;
    [unroll] for (uint i = 0; i < 4; i++) {
        float kept = 1 - smoothstep(0.25, 1, pixel / SIZE[i]);
        if (kept <= 0 || i < first) continue;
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

float specks(float2 m, float2x2 lies, float pixel) {
    float sum = 0;
    [unroll] for (uint i = 0; i < 3; i++) {
        float size = 0.022 * exp2(1.3 * float(i));
        float2 at = m / size + 37.7 * float(i);
        int2 cell = int2(floor(at));
        float4 chance = speckle.Load(int3((cell + int(i) * int2(71, 29)) & (int(NOISE_SIDE) - 1), 0));
        float many = 0.07 + 0.55 * smoothstep(0.58, 0.8, noises(speckle, repeating, m / float2(0.35, 0.5) + 9.1 * float(i)).x);
        if (chance.z > many) continue;
        float radius = size * lerp(0.03, 0.15, chance.w * chance.w * chance.w);
        float2 off = mul((frac(at) - 0.2 - 0.6 * chance.xy) * size, lies);
        float away = length(off) * (0.6 + 0.9 * noises(speckle, repeating, off / (0.6 * radius) + 100 * chance.xy).x);
        float seen = max(radius, 0.7 * pixel);
        sum += radius * radius / (seen * seen) * smoothstep(1.25, 0.6, away / seen) * lerp(0.4, 1, chance.x);
    }
    return saturate(sum);
}

static const float BUBBLES = 45;
static const float DEEP = 0.3;
static const float BEATEN = 6;

struct Face {
    float3 n;
    float3 still;
    float torn;
    float under;
    float film;
    float old;
    float lean;
    float in_from;
    float2 mark;
    float2x2 lies;
};

Face faceAt(float3 p, float pixel) {
    Plunge w = sea.plunge;
    float3 crest = float3(crestWay(w).x, 0, crestWay(w).y);
    float3 q = inWave(w, p);
    float in_from = hemAt(p);
    float3 smooth_n;
    if (q.z > 57 && pixel < 0.2 && abs(marked(p).y - THROWN_MARK) < 1.1) {
        float3 sum = facing(p, 0.03, true);
        float3 side = normalize(crest - dot(crest, sum) * sum);
        [unroll] for (int k = 1; k <= 3; k++) sum += facing(p + 0.09 * float(k) * side, 0.03, true) + facing(p - 0.09 * float(k) * side, 0.03, true);
        smooth_n = normalize(lerp(facing(p, 0.02), normalize(sum), 0.75));
    } else smooth_n = facing(p, max(0.03, pixel));
    float3 round = cross(smooth_n, crest);
    float3 along = dot(round, round) > 1e-6 ? normalize(round) : float3(0, 1, 0);
    float3 across = cross(along, smooth_n);
    float e = max(0.07, pixel);
    Face o;
    o.still = smooth_n;
    float2 which = marked(p);
    float2 m = float2(which.x, dot(p.xz, crestWay(w)));
    o.in_from = in_from;
    o.torn = smoothstep(1.15, 0.6, abs(which.y - THROWN_MARK)) * smoothstep(55, 84, q.z);
    o.torn *= 1 - smoothstep(0.3, 0.7, smooth_n.y) * smoothstep(0.1, 0.05, q.y) * smoothstep(3, -1, q.z - w.way.w);
    o.torn = max(o.torn, smoothstep(-1, 2, q.z - w.way.w) * smoothstep(0.1, 0.04, length(q.xy - float2(TOUCH, 0))));
    float4 streaks = noises(speckle, repeating, m * float2(0.9, 5)) * 0.6 + 0.4 * noises(speckle, repeating, m * float2(4, 17)).yzwx;
    float beaten = o.torn;
    float left = in_from - tornBy(w, q.z) * gone(float2(m.y, in_from));
    float film = beaten * max(smoothstep(0.42, 0.54, noises(speckle, repeating, float2(m.y, in_from) / float2(0.26, 0.24) + 2.2).x) * smoothstep(0.5, 0.15, left), smoothstep(0.16, 0.04, left)) * (1 - smoothstep(-2, 1, q.z - w.way.w));
    float mottled = 0.3 * streaks.x + 0.7 * noises(speckle, repeating, float2(in_from, m.y) / float2(0.35, 0.55) + 4.4).x;
    o.film = film;
    o.torn *= lerp(0.85, 1, smoothstep(0.25, 0.75, mottled)) * (1 - 0.93 * film);
    float2 ahead = marked(p + e * along), behind = marked(p - e * along);
    float out_on = (min(which.y, min(ahead.y, behind.y)) - w.goes.z) * w.at.w;
    o.old = w.goes.z <= 0 ? -5 : -3.4 + (2 + 2 * noises(speckle, repeating, m / float2(2.2, 3)).x) * smoothstep(-0.6, 1.4, out_on) + 0.9 * smoothstep(2.5, 5, out_on);
    o.old -= 4 * smoothstep(0.85, 0.6, smooth_n.y);
    o.old -= 4 * smoothstep(-18, 2, q.z - w.way.w) * smoothstep(0.3, 0.2, q.x - TOUCH);
    float2 of_along = float2((ahead.x - behind.x) / (2 * e), dot(along, crest));
    float2 of_across = float2((marked(p + e * across).x - marked(p - e * across).x) / (2 * e), dot(across, crest));
    o.mark = m;
    float drawn = max(length(float2(of_along.x, of_across.x)), 0.1);
    float turns = of_along.x * of_across.y - of_along.y * of_across.x;
    turns = (turns < 0 ? -1 : 1) * max(abs(turns), 0.1);
    o.lies = float2x2(of_across.y, -of_along.y, -of_across.x, of_along.x) / turns;
    o.under = smoothstep(2, 4, abs(of_along.x)) * smoothstep(-2, 1, q.z - w.way.w);
    o.old -= 4 * smoothstep(2.5, 5, abs(of_along.x));
    static const float2 COMB = float2(0.22, 1.1);
    float2 slope = 1.5 * COMB * rippled(COMB * m, pixel) + 0.5 * rippled(m, pixel) + lerp(0.45, 1.3, smoothstep(0.4, 0.85, smooth_n.y) * (1 - beaten)) * freshly(m, drawn, pixel);
    float by_along = dot(slope, of_along);
    float by_across = dot(slope, of_across);
    float flown = 0.25 * (q.z - 54);
    float fresh = smoothstep(flown, 0.7 * flown, in_from) * smoothstep(1.15, 0.6, abs(which.y - THROWN_MARK)) * smoothstep(58, 74, q.z);
    if (fresh > 0) {
        static const float LONG = 1.7;
        float2 lain = float2(in_from, m.y / LONG) + 0.08 * noises(speckle, repeating, float2(in_from, m.y) / 0.3 + 5.9).xy;
        float crowded = lerp(0.35, 1.3, smoothstep(0.42, 0.68, 0.6 * noises(speckle, repeating, lain / 0.55 + 8.3).y + 0.4 * noises(speckle, repeating, lain / 0.21 + 3.1).z));
        float2 of_fall = (BEATEN * (1.1 * rippled(1.6 * lain, pixel) + crowded * rippled(2 * lain, pixel, 1)) + 11 * film * rippled(3.2 * lain, pixel, 1)) / float2(1, LONG);
        by_along = lerp(by_along, dot(of_fall, float2((hemAt(p + e * along) - hemAt(p - e * along)) / (2 * e), dot(along, crest))), fresh);
        by_across = lerp(by_across, dot(of_fall, float2((hemAt(p + e * across) - hemAt(p - e * across)) / (2 * e), dot(across, crest))), fresh);
    }
    o.lean = by_along - by_across;
    o.lean /= 1 + abs(o.lean);
    o.n = normalize(smooth_n - by_along * along - by_across * across);
    return o;
}

float3 blurred(float3 ray, float rough = 0.7) {
    float3 up = skyIrradiance(float3(0, 1, 0));
    float3 above = lerp(skyClear(normalize(float3(ray.x, max(ray.y, 0.03), ray.z))), skyIrradiance(normalize(float3(ray.x, max(ray.y, 0) + 0.3, ray.z))) / PI, rough);
    float3 below = 0.35 * inScattered(water, 100, sky.sun_illuminance.rgb * saturate(sky.sun_direction.y) + up);
    return lerp(below, above, max(smoothstep(-0.2, 0.1, ray.y), fresnelSchlick(saturate(-ray.y), float3(0.02)).x));
}

float evened(float c) { return 0.05 * exp(1.2 * c) + 0.014; }

float3 within(float3 p, float3 ray, Face face, float pixel, uint steps, uint looks) {
    static const float FAR = 14;
    float path = reach(p, ray, 0.02, FAR, -1, steps);
    float3 lost = water.absorption.rgb + water.scattering.rgb;
    float3 dims = water.absorption.rgb + 0.1 * water.scattering.rgb;
    float mean = max(min(lost.r, min(lost.g, lost.b)), 1e-3);
    float most = 1 - exp(-mean * path);
    float3 sunward = -refract(-sky.sun_direction.xyz, float3(0, 1, 0), 1 / IOR);
    float3 sun = 0.96 * sky.sun_illuminance.rgb * evened(dot(sunward, ray));
    float3 around = 0.8 * skyIrradiance(float3(0, 1, 0)) * 2 / (4 * PI) * lerp(0.6, 1.5 * exp(ray.y), smoothstep(-0.7, 0, ray.y));
    float3 sum = 0;
    [loop] for (uint i = 0; i < looks; i++) {
        float s = -log(1 - (float(i) + 0.5) / float(looks) * most) / mean;
        float3 q = p + s * ray;
        sum += exp(mean * s - lost * s) * (sun * exp(-dims * under(q, sunward, 6)) + around * exp(-dims * 1.2 * under(q, float3(0, 1, 0), 4)));
    }
    float3 light = water.scattering.rgb * sum * most / (mean * float(looks)) * (1 + 0.8 * face.lean);
    if (path < FAR) {
        float3 out_at = p + path * ray;
        Face back = faceAt(out_at, max(pixel, lerp(0.12, 0.012, face.film)));
        back.n = normalize(back.n + 3 * (1 - back.torn) * (1 - back.film) * back.still);
        float c = saturate(dot(ray, back.n));
        float k = 1 - IOR * IOR * (1 - c * c);
        float3 on = normalize(IOR * ray + (sqrt(max(k, 0)) - IOR * c) * back.n);
        float kept = lerp(1, lerp(0.6, 0, max(back.torn, back.film)) + 0.4 * fresnelSchlick(saturate(dot(on, back.n)), float3(0.02)).x, smoothstep(-0.6, 0.6, k) * smoothstep(-0.5, 0.3, on.y));
        float3 more = light / max(1 - exp(-lost * path), 0.1);
        float3 behind = skyIrradiance(normalize(back.n + float3(0, 0.7, 0))) + (dot(back.n, sky.sun_direction.xyz) > 0 ? 0.5 * dot(back.n, sky.sun_direction.xyz) * sunAt(out_at) : 0);
        float3 glow = PI * inScattered(water, 100, sky.sun_illuminance.rgb);
        float steep = face.lean / max(1 - abs(face.lean), 0.05);
        float wrinkled = 0.3 * steep / sqrt(1 + 0.6 * steep * steep);
        float3 lit = lerp(0.55 * behind + 0.6 * glow, 1.4 * behind + 0.1 * glow, smoothstep(0, 2, face.in_from)) / PI * (1 + wrinkled);
        light += exp(-lost * path) * lerp(lerp(blurred(on, lerp(0.7, 0.4, face.film)) + 0.1 * face.film * skyIrradiance(float3(0, 1, 0)), more, kept), lit, 1 - exp(-BUBBLES * min(path, DEEP) * back.torn));
        light *= 1 + 1.6 * face.film * wrinkled;
        light = lerp(light, lerp(lit * exp(-water.absorption.rgb * (path + 0.25)), light, smoothstep(0.4, 2.5, path)), 1 - exp(-BUBBLES * min(path, DEEP) * face.torn));
    }
    return light;
}

float3 inTube(float3 p, float3 ray) {
    float s = 0.02;
    float at = s;
    float clear = 1;
    float d = 0;
    float3 near = inScattered(water, 100, sky.sun_illuminance.rgb) + 0.3 / PI * skyIrradiance(float3(0, 1, 0));
    [loop] for (uint i = 0; i < 40 && s < 14; i++) {
        d = gapAt(p + s * ray);
        if (i == 0 && d < 0.002) return near;
        float pass = saturate(d / (0.4 * s) + 0.15 / s - 0.15);
        if (pass < clear) {
            clear = pass;
            at = s;
        }
        if (d < 0.002) break;
        s += max(0.65 * d, 0.008 + 0.07 * s);
    }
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

float3 sunAt(float3 p) {
    float wet = under(p, sky.sun_direction.xyz, 12);
    return sky.sun_illuminance.rgb * exp(-(water.absorption.rgb + 0.35 * water.scattering.rgb) * wet) * lerp(0.45, 0.25, saturate(wet / 0.1));
}

float risen(float since) {
    float t = clamp(since, 0, 20);
    return (0.1 - 0.0043 * t) * t;
}

float billows(float2 off, float along, float since) {
    float3 at = float3(along, off.x, off.y - risen(since));
    float n = 0;
    float share = 0.38;
    float size = 0.45;
    [unroll] for (uint i = 0; i < 4; i++) {
        float3 u = at / size + 5.7 * float(i);
        n += share / 3 * (noises(speckle, repeating, u.xy).x + noises(speckle, repeating, u.yz + 3.1).y + noises(speckle, repeating, u.zx + 7.9).z);
        share *= 0.72;
        size *= 0.42;
    }
    return smoothstep(0.25, 0.75, n);
}

float spray(float2 off, float since, float billow) {
    float high = 0.46 * (1 - exp(-(since + 3) / 4));
    return since < -3 ? 0 : smoothstep(0, 0.26, high * (0.5 + 0.95 * billow) - length(off * float2(0.9, 1)));
}

float4 sprayed(float3 eye, float3 ray, float far, float pixel, float chance) {
    static const float WIDE = 0.6;
    static const float THICK = 13;
    static const uint STEPS = 40;
    Plunge w = sea.plunge;
    float2 middle = float2(TOUCH - 0.03, 0.05);
    float2 from = w.at.w * (inWave(w, eye).xy - middle);
    float2 go = w.at.w * wayInWave(w, ray).xy;
    float over = 1 / max(dot(go, go), 1e-6);
    float b = dot(from, go) * over;
    float in_it = b * b - (dot(from, from) - WIDE * WIDE) * over;
    float start = max(-b - sqrt(max(in_it, 0)), 0);
    float end = min(-b + sqrt(max(in_it, 0)), far);
    if (in_it <= 0 || end <= start) return float4(0, 0, 0, 1);
    float step = min(end - start, 4) / float(STEPS);
    float3 open = 0.4 / PI * skyIrradiance(float3(0, 1, 0)) + 0.95 * inScattered(water, 100, sky.sun_illuminance.rgb);
    float3 light = 0;
    float left = 1;
    [loop] for (uint i = 0; i < STEPS && left > 0.02; i++) {
        float3 p = eye + (start + (float(i) + chance) * step) * ray;
        float3 q = inWave(w, p);
        float2 off = w.at.w * (q.xy - middle);
        float along = dot(p.xz, crestWay(w));
        float since = q.z - w.way.w;
        if (since < -3) continue;
        float billow = billows(off, along, since);
        float full = spray(off, since, billow) * lerp(0.4, 1, billow);
        if (full <= 0) continue;
        float lit = saturate(0.62 + 1.5 * (billow - billows(off + float2(-0.03, 0.045), along, since)) + 0.9 * off.y);
        float passes = exp(-THICK * full * step);
        light += left * (1 - passes) * open * lerp(0.4, 1.25, lit);
        left *= passes;
    }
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
            bool falls = since < -2;
            float2 off = falls ? float2(hemAt(p), gapAt(p)) : w.at.w * (q.xy - middle);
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
    float3 way = viewWay(view, float2(position.x / view.size.x * 2 - 1, 1 - position.y / view.size.y * 2));
    float3 ray = normalize(way);
    float3 eye = view.eye.xyz;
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
    float f = fresnelSchlick(max(-dot(n, ray), 0.1), float3(0.02)).x * (1 - 0.85 * face.torn);
    float3 mirrored = reflect(ray, normalize(n + lerp(2.4, 0.3, smoothstep(0.4, 0.85, face.still.y)) * face.still));
    mirrored = normalize(mirrored + max(0.02 - dot(mirrored, face.still), 0) * face.still);
    float3 inward = normalize(n + 4 * (1 - face.torn) * (1 - face.film) * face.still);
    float3 colour = (1 - f) * within(p, refract(ray, inward, 1 / IOR), face, pixel, 48, 8) + f * inTube(p + 0.01 * face.still, mirrored);
    float3 foam = 0.36 / PI * skyIrradiance(float3(0, 1, 0)) + 0.85 * inScattered(water, 100, sky.sun_illuminance.rgb);
    static const float3 SEEN = float3(0.2126, 0.7152, 0.0722);
    colour *= lerp(1, min(1, dot(foam, SEEN) / max(dot(colour, SEEN), 1e-6)), face.under);
    float bubbles = specks(face.mark, face.lies, pixel) * smoothstep(0.5, 0, face.torn) * (1 - f);
    if (bubbles > 0) colour = lerp(colour, 0.5 / PI * skyIrradiance(normalize(face.still + float3(0, 0.7, 0))) + 1.6 * inScattered(water, 100, sky.sun_illuminance.rgb), bubbles);
    if (face.old > -3.2) {
        float3 crest = float3(crestWay(w).x, 0, crestWay(w).y);
        float3x3 own = float3x3(normalize(cross(face.still, cross(crest, face.still))), face.still, normalize(cross(crest, face.still)));
        Froth froth = { { face.mark.yx, float2(0), float2(0) }, float3(1, 0, 0), { float2x2(1, 0, 0, 1), float2x2(1, 0, 0, 1), float2x2(1, 0, 0, 1) }, face.old, 9, float2(0), 0, 0, 0, pixel };
        float3 around = 0.8 * skyIrradiance(normalize(face.still + float3(0, 1, 0))) + 0.5 * PI * inScattered(water, 100, sky.sun_illuminance.rgb);
        FrothSeen seen = seeFroth(speckle, repeating, froth, float2(0), float3(0, 1, 0), mul(own, -ray), pixel, mul(own, sky.sun_direction.xyz), sunAt(p + 0.05 * n), around);
        colour = lerp(colour, seen.light, seen.cover);
    }
    float4 mist = sprayed(eye, ray, s, 1 / view.proj_px, frac(speckle.Load(int3(int2(position.xy) & (int(NOISE_SIDE) - 1), 0)).x + 0.618034 * float(view.frame & 63u)));
    colour = colour * mist.a + mist.rgb;
    Out o;
    o.colour = float4(seenThrough(airTo(p), colour), 1 + 0.5 * water.responsive);
    o.depth = view.near * length(way) / max(s, 1e-6);
    return o;
}
