// Sea foam stands 1 to 3.5 cm high (Reul and Chapron 2003).
import shared;

static const float NOISE_SIDE = 256;

float4 noises(Texture2D<float4> speckle, SamplerState repeating, float2 p) {
    float2 i = floor(p);
    float2 f = p - i;
    return speckle.SampleLevel(repeating, (i + f * f * (3 - 2 * f) + 0.5) / NOISE_SIDE, 0);
}

float hides(float layers) {
    return 1 - exp(-0.6 * layers);
}

static const float BLANKET = 0.028;
static const float STANDS = 0.45;
static const float BUBBLE = 0.0026;
static const float4 HOLLOWS = float4(0.31, 0.15, 0.079, 0.041);
static const float2x2 TURNED[4] = { float2x2(0.921, -0.389, 0.389, 0.921), float2x2(-0.129, -0.992, 0.992, -0.129), float2x2(-0.971, -0.239, 0.239, -0.971), float2x2(-0.401, 0.916, -0.916, -0.401) };
static const float4 CHANCE = float4(0.68, 1.13, 1.5, 1.13);
static const float4 RIDGES = float4(0.68, 1.13, 1.05, 0);
static const float4 VARIES = float4(0.03, 0.08, 0.14, 0.11);
static const float4 TEARS = float4(0, 0.35, 1, 1.3);

struct Froth {
    float2 rest[3];
    float3 shows;
    float2x2 drawn[3];
    float amount;
    float behind;
    float2 inward;
    float piled;
    float left;
    float sunk;
    float size;
    float2 bent[3];
    float wide;
    float heaves;
};

float frothOf(float layers) {
    layers = clamp(layers, 1e-3, 2.2);
    return 0.298 * log(layers) + 0.664 * layers - 1.719;
}

static const float DRIFT = 0.6;
static const float PATCH = 0.15;

static const float4 EDDIES = float4(0.34, 0.15, 0.065, 0.028);
float bulged(Texture2D<float4> speckle, SamplerState repeating, Froth f, float2 off, uint sizes = 4) {
    static const float HIGH[4] = { 1, 0.6, 0.4, 0.22 };
    static const float APART[4] = { 2.3, 5.1, 0.7, 9.2 };
    if (f.heaves <= 0) return 0;
    float4 seen = 1 - smoothstep(0.15, 0.5, f.size / EDDIES);
    float o = 0;
    [unroll] for (uint b = 0; b < 2; b++) if (f.shows[b] > 0.01) {
        [unroll] for (uint k = 0; k < sizes; k++) if (seen[k] > 0) {
            float a = 2 * noises(speckle, repeating, (f.rest[b] + off) / EDDIES[k] + APART[k])[k] - 1;
            o += f.shows[b] * seen[k] * HIGH[k] * sqrt(a * a + 0.012);
        }
    }
    return f.heaves * o;
}

float4 shown(float size) {
    return 1 - smoothstep(0.1, 0.35, size / HOLLOWS);
}

float bubbles(Texture2D<float4> speckle, float2 p, float size, int salt, float spread) {
    p /= size;
    int2 at = int2(floor(p));
    float2 nearest = 9;
    float lot = 0;
    [unroll] for (int c = 0; c < 9; c++) {
        int2 cell = at + int2(c % 3, c / 3) - 1;
        float4 chance = speckle.Load(int3((cell + salt * int2(3, 1)) & 255, 0));
        float away = length(p - float2(cell) - chance.xy) - spread * chance.z * chance.z * chance.z;
        if (away < nearest.x) {
            nearest = float2(away, nearest.x);
            lot = chance.w;
        } else nearest.y = min(nearest.y, away);
    }
    return smoothstep(0, 0.24, min(0.5 * (nearest.y - nearest.x), 0.52 - nearest.x)) * lerp(0.55, 1, lot);
}

float clumps(Texture2D<float4> speckle, float2 p, float share, float2 along) {
    p /= 0.04;
    int2 at = int2(floor(p));
    float o = 0;
    [unroll] for (int c = 0; c < 9; c++) {
        int2 cell = at + int2(c % 3, c / 3) - 1;
        float4 chance = speckle.Load(int3((cell + int2(93, 31)) & 255, 0));
        if (chance.z > share) continue;
        float2 off = p - float2(cell) - chance.xy;
        off -= 0.4 * dot(off, along) * along;
        o = max(o, 1 - smoothstep(0.6, 1, length(off) / (0.1 + 0.16 * chance.w * chance.w)));
    }
    return o;
}

void strewn(Texture2D<float4> speckle, SamplerState repeating, inout Froth f) {
    f.wide = 0;
    [unroll] for (uint i = 0; i < 3; i++) {
        f.bent[i] = 0;
        if (f.shows[i] <= 0.01) continue;
        float4 a = noises(speckle, repeating, f.rest[i] / 2.3) - 0.5;
        float4 b = noises(speckle, repeating, f.rest[i] / 0.9 + 7) - 0.5;
        f.bent[i] = 0.22 * b.xy;
        float2 q = f.rest[i] + 0.5 * a.xy + 0.3 * b.xy;
        f.wide += f.shows[i] * (1.2 * a.z + 0.8 * b.z - 2.5 * (bubbles(speckle, mul(TURNED[0], q), 2.1, 17, 0.55) - 0.355) - 1.3 * (bubbles(speckle, mul(TURNED[1], q), 0.8, 41, 0.55) - 0.355));
    }
    f.wide *= rsqrt(max(dot(f.shows, f.shows), 1e-3));
    f.wide -= log(1 + exp(3 * (f.amount + f.wide + 0.2))) / 3;
}

float2 uneven(Texture2D<float4> speckle, SamplerState repeating, float2 p, float2x2 drawn, float4 seen) {
    if (seen.x <= 0) return 0;
    float2 o = 0;
    float2 at = p / DRIFT;
    float2 patch = floor(at);
    float2 over = smoothstep(0.4, 0.6, at - patch);
    float all = 0;
    [unroll] for (uint c = 0; c < 4; c++) {
        float2 corner = float2(c & 1, c >> 1);
        float share = lerp(1 - over.x, over.x, corner.x) * lerp(1 - over.y, over.y, corner.y);
        if (share < 0.02) continue;
        float2 q = mul((at - patch - corner) * DRIFT, drawn) + 1.73 * (patch + corner);
        float2 sum = 0;
        [unroll] for (uint i = 0; i < 4; i++) {
            if (seen[i] <= 0) break;
            float4 a = noises(speckle, repeating, mul(TURNED[i], q) / HOLLOWS[i]) - 0.5;
            sum += seen[i] * (CHANCE[i] * a.x + RIDGES[i] * (0.415 - sqrt(4 * a.y * a.y + 0.03))) * float2(1, TEARS[i]);
            if (i == 0) sum.y += 1.8 * seen.y * a.z;
            q += 0.33 * HOLLOWS[i] * a.zw;
        }
        o += share * sum;
        all += share * share;
    }
    return o * rsqrt(all);
}

float2 thickness(Texture2D<float4> speckle, SamplerState repeating, Froth f, float2 off, uint sizes = 4) {
    float4 seen = shown(f.size);
    float4 told = seen * float4(1, 1, sizes > 2 ? 1 : 0, sizes > 3 ? 1 : 0);
    float2 lumps = 0;
    float2 lobes = 0;
    float holes = 0;
    bool front = f.behind + dot(f.inward, off) < 1;
    [unroll] for (uint i = 0; i < 3; i++) {
        if (f.shows[i] <= 0.01) continue;
        float2 at = f.rest[i] + off;
        lumps += f.shows[i] * uneven(speckle, repeating, at + f.bent[i], f.drawn[i], told);
        if (!front) continue;
        if (f.left > 0) holes += f.shows[i] * (bubbles(speckle, mul(TURNED[2], at + f.bent[i]), 0.19, 23, 0.55) - 0.355);
    }
    if (front) {
        float2 at = f.rest[2] + off;
        float2 round = 2 * float2(noises(speckle, repeating, at / 0.47 + 4).x, noises(speckle, repeating, at / 0.19).y) - 1;
        lobes = float2(dot(float2(0.055, 0.016), sqrt(round * round + 0.06) - 0.46), noises(speckle, repeating, at / 0.27 + 1).z);
    }
    lumps *= rsqrt(max(dot(f.shows, f.shows), 1e-3));
    float much = f.amount + f.wide + 0.4 * lumps.x + 2.5 * min(lumps.y + 0.6, 0) + 0.158 * seen.z;
    float t = BLANKET * (0.78 / (1 + exp(-2.5 * (much - 0.37))) * smoothstep(-1.88, -0.48, much) + 0.22 * smoothstep(-1.48, -0.23, much));
    if (!front) return float2(t, much);
    float behind = f.behind + dot(f.inward, off) + lobes.x;
    float drained = much - 1.8 * holes;
    float lies = smoothstep(-1.5, -1.05, drained);
    float raft = 0.004 * f.left * lies * (1 - f.sunk);
    if (f.left * f.sunk > 0 && behind < 0.06) {
        float share = 0.5 * smoothstep(-3, -1.2, f.amount + f.wide);
        raft = max(raft, 0.006 * f.left * f.sunk * lerp(clumps(speckle, f.rest[2] + off, share, f.inward), 0.05, smoothstep(0.012, 0.03, f.size)));
    }
    if (behind <= 0) return float2(raft, lerp(-5, drained, lies * (1 - f.sunk)));
    float up = saturate(behind / 0.05);
    float bolster = f.piled * sqrt(up * (2 - up)) * exp(-max(behind - 0.05, 0) / 0.05) * (0.55 + 0.9 * lobes.y);
    return float2(lerp(raft, t, smoothstep(0, 0.06, behind)) + bolster * saturate(1.2 - t / BLANKET), much);
}

float bubbly(Texture2D<float4> speckle, SamplerState repeating, float2 rest, float2x2 drawn) {
    float2 patch = floor((rest + 0.05 * noises(speckle, repeating, rest / 0.03).zw) / PATCH);
    float2 p = mul(rest - (patch + 0.5) * PATCH, drawn) + 0.37 * patch;
    float o = bubbles(speckle, p, 0.0052, 11, 0.55);
    float clusters = smoothstep(0.5, 0.72, noises(speckle, repeating, rest / 0.11).w);
    return clusters > 0 ? lerp(o, bubbles(speckle, mul(TURNED[1], p), 0.0078, 29, 0.4), clusters) : o;
}

struct FrothSeen {
    float cover;
    float3 light;
    float sun;
    float open;
    float up;
    float rims;
};

FrothSeen seeFroth(Texture2D<float4> speckle, SamplerState repeating, Froth f, float2 rise, float3 n, float3 v, float pixel, float3 l, float3 sun, float3 around) {
    FrothSeen o = { 0, float3(0), 1, 1, 0, 0 };
    strewn(speckle, repeating, f);
    if (f.amount + f.wide < -3 && f.piled <= 0) return o;
    float drains = lerp(2.4, 0.9, saturate(f.heaves / 0.05)) * smoothstep(0.05, 0.4, f.behind), veil = 0;
    if (drains > 0) [unroll] for (uint i = 0; i < 3; i++) if (f.shows[i] > 0.01) {
        float2 q = f.rest[i] + 1.4 * f.bent[i];
        float2 films = float2(bubbles(speckle, mul(TURNED[2], q), 0.52, 53, 0.55), bubbles(speckle, mul(TURNED[3], q), 0.21, 71, 0.5));
        veil += f.shows[i] * dot(lerp(films, 0.355, smoothstep(0.15, 0.5, f.size / float2(0.52, 0.21))), float2(1, 0.6));
    }
    float drained = exp(-drains * veil);
    float most = BLANKET * saturate(0.5 * (f.amount + f.wide) + 1.5) + 1.6 * (f.behind < 1 ? f.piled : 0);
    float2 off = 0;
    float relief = STANDS * (1 - smoothstep(0.004, 0.008, pixel));
    if (relief > 0 || f.heaves > 0) {
        static const uint STEPS = 10;
        float2 to = v.xz / max(v.y - dot(rise, v.xz), 0.12);
        float high = most * relief + 1.5 * f.heaves;
        float over = high;
        float h = high;
        [loop] for (uint i = 1; i <= STEPS; i++) {
            float next = high * (1 - float(i) / STEPS);
            float gap = next - (relief > 0 ? relief * thickness(speckle, repeating, f, to * next, 3).x : 0) - bulged(speckle, repeating, f, to * next, 2);
            if (gap <= 0) {
                h = lerp(h, next, saturate(over / max(over - gap, 1e-6)));
                break;
            }
            over = gap;
            h = next;
        }
        o.up = h;
        off = to * h;
    }
    float2 there = thickness(speckle, repeating, f, off);
    float t = there.x;
    float e = max(0.006, 0.7 * pixel);
    float2 slope = 0;
    float deeper = 0;
    float shade = 0;
    float near = 1 - smoothstep(0.006, 0.02, pixel);
    if (near > 0) {
        slope = STANDS * (float2(thickness(speckle, repeating, f, off + float2(e, 0)).x, thickness(speckle, repeating, f, off + float2(0, e)).x) - t) / e;
        [unroll] for (uint i = 0; i < 3; i++) {
            static const float REACH[3] = { 0.015, 0.027, 0.045 };
            float2 way = float2(cos(2.094 * float(i) + 0.6), sin(2.094 * float(i) + 0.6));
            deeper += STANDS * max(thickness(speckle, repeating, f, off + REACH[i] * way, 3).x - t, 0) / (3 * REACH[i]);
        }
        float climbs = max(l.y, 0.02) / max(length(l.xz), 1e-3);
        float2 sunward = normalize(l.xz + 1e-6);
        float last = 0;
        [unroll] for (uint i = 0; i < 3; i++) {
            float reach = i == 0 ? 0.012 : i == 1 ? 0.04 : 0.12;
            shade += (reach - last) * saturate((STANDS * (thickness(speckle, repeating, f, off + reach * sunward, i < 2 ? 3 : 2).x - t) - reach * climbs) / 0.012);
            last = reach;
        }
    }
    slope *= near;
    o.open = lerp(0.85, exp(-2 * deeper), near);
    o.sun = lerp(0.75, exp(-shade / 0.03), near);
    if (f.heaves > 0) {
        float here = bulged(speckle, repeating, f, off), large = bulged(speckle, repeating, f, off, 3), wide = max(0.008, 0.6 * pixel);
        slope += (float2(bulged(speckle, repeating, f, off + float2(wide, 0)), bulged(speckle, repeating, f, off + float2(0, wide))) - here) / wide;
        float2 sunward = normalize(l.xz + 1e-6);
        float climbs = max(l.y, 0.02) / max(length(l.xz), 1e-3), hidden = 0, sunk = 0;
        [unroll] for (uint i = 0; i < 4; i++) {
            float reach = 0.02 * float(1 << i);
            hidden = max(hidden, saturate((bulged(speckle, repeating, f, off + reach * sunward, 3) - large - reach * climbs) / (0.004 + 0.12 * reach)));
        }
        [unroll] for (uint i = 0; i < 3; i++) {
            float2 way = float2(cos(2.094 * float(i) + 0.2), sin(2.094 * float(i) + 0.2));
            sunk += max(bulged(speckle, repeating, f, off + 0.045 * way, 3) - large, 0) / (3 * 0.045);
        }
        o.sun *= 1 - 0.85 * hidden;
        o.open *= exp(-1.6 * sunk);
    }
    float layers = t / BUBBLE;
    layers *= drained;
    const float2 scales = float2(0.025, 0.011);
    float2 fine = smoothstep(0, 0.45, f.behind) * (1 - smoothstep(0.2, 0.5, f.size / scales));
    if (fine.x > 0 && layers > 0) {
        float2 grain = 0;
        [unroll] for (uint i = 0; i < 3; i++) if (f.shows[i] > 0.01) {
            float2 p = f.rest[i] + f.bent[i] + off;
            grain += f.shows[i] * (float2(noises(speckle, repeating, p / scales.x).w, noises(speckle, repeating, p / scales.y).z) - 0.5);
        }
        float gaps = dot(fine, grain) * rsqrt(max(dot(f.shows, f.shows), 1e-3));
        layers *= max(0, 1 + 2.1 * gaps / (1 + 0.18 * layers));
    }
    float film = 0.36;
    float single = (1 - smoothstep(0.0015, 0.0035, pixel)) * saturate(1.5 - length(slope));
    if (single > 0) {
        float bubbles = 0;
        [unroll] for (uint i = 0; i < 3; i++) if (f.shows[i] > 0.01) bubbles += f.shows[i] * bubbly(speckle, repeating, f.rest[i] + off, f.drawn[i]);
        film = lerp(film, bubbles / max(dot(f.shows, 1), 1e-3), single);
    }
    layers *= max(1 - 1.8 * (film - 0.36) / (1 + 0.22 * layers), 0.05);
    float gone = dot(1 - shown(f.size), VARIES) / dot(1, VARIES);
    o.cover = lerp(layers / (layers + 2.2), 0.76 / (1 + exp(-2.7 * (there.y + 0.9))) * 1.2 * drained / (drained + 0.2), gone);
    float3 up = normalize(n - float3(slope.x, 0, slope.y));
    float facing = saturate((dot(up, l) + 0.2) / 1.44);
    float dim = 1 - 0.16 * (film - 0.36);
    float3 before = 0.5 * (sun * max(l.y, 0) + around);
    float3 level = sun * saturate(0.5 * (dot(n, l) + l.y)) + lerp(before, around, 0.5 + 0.5 * n.y);
    float3 here = sun * facing * o.sun + lerp(before, around * o.open, 0.5 + 0.5 * up.y);
    o.light = 0.95 * dim / PI * (lerp(here, level, 0.4) + 0.9 * 0.6 * (1 - o.open) * level);
    o.rims = smoothstep(-1.5, -0.3, f.amount + f.wide) * exp(-v.y / max(length(v.xz), 1e-3) / 0.3);
    float through = (1 - o.cover) / (1 - 0.3 * o.cover);
    o.sun = through * lerp(o.sun, 1, 0.6);
    o.open = through * lerp(o.open, 1, 0.6);
    return o;
}
