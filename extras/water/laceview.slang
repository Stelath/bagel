import shared;
import live;
import froth;

static const float4 GRAIN = float4(0.17, 0.07, 0.027, 0.011);
struct LaceSeen {
    float2 at;
    float2 rest[3];
    float3 shows;
    float2x2 drawn[3];
    float adds;
    float heaves;
    float2 to;
    float pixel;
    float along;
};

struct Lace {
    Texture2D<float4> near;
    Texture2D<float4> middle;
    Texture2D<float4> far;
    Texture2D<float4> speckle;
    SamplerState repeating;

    float2 at(float2 p, float wide) {
        float side;
        near.GetDimensions(side, side);
        float level = 0.5 * log2(max(wide * side / LIVE_WINDOW, 1));
        float2 uv = p / LIVE_WINDOW;
        if (level <= 0) return near.SampleLevel(repeating, uv, 0).rg;
        float2 half_ = middle.SampleLevel(repeating, uv, 0).rg;
        return level < 1 ? lerp(near.SampleLevel(repeating, uv, 0).rg, half_, level) : lerp(half_, far.SampleLevel(repeating, uv, 0).rg, min(level - 1, 1));
    }
};

float bulged(Lace lace, LaceSeen f, float2 off, uint sizes = 4) {
    static const float HIGH[4] = { 1, 0.6, 0.4, 0.22 };
    static const float APART[4] = { 2.3, 5.1, 0.7, 9.2 };
    if (f.heaves <= 0) return 0;
    float4 seen = 1 - smoothstep(0.15, 0.5, sqrt(f.pixel * f.along) / EDDIES);
    float o = 0;
    [unroll] for (uint b = 0; b < 2; b++) if (f.shows[b] > 0.01) {
        [unroll] for (uint k = 0; k < sizes; k++) if (seen[k] > 0) {
            float a = 2 * noises(lace.speckle, lace.repeating, (f.rest[b] + off) / EDDIES[k] + APART[k])[k] - 1;
            o += f.shows[b] * seen[k] * HIGH[k] * sqrt(a * a + 0.012);
        }
    }
    return f.heaves * o;
}

float standing(float layers) {
    return 0.016 * (1 - exp(-layers / 3.5)) + 0.0014 * max(layers - 2, 0);
}

float4 grained(Lace lace, LaceSeen f, float2 off, float4 seen) {
    float4 o = 0;
    [unroll] for (uint i = 0; i < 3; i++) if (f.shows[i] > 0.01) {
        float2 q = f.rest[i] + off;
        [unroll] for (uint k = 0; k < 4; k++) if (seen[k] > 0) o[k] += f.shows[i] * (noises(lace.speckle, lace.repeating, q / GRAIN[k])[3 - k] - 0.5);
    }
    return seen * o * rsqrt(max(dot(f.shows, f.shows), 1e-3));
}

float pits(Texture2D<float4> speckle, float2 p, float size, int salt) {
    p /= size;
    int2 at = int2(floor(p));
    float nearest = 1;
    [unroll] for (int c = 0; c < 9; c++) {
        int2 cell = at + int2(c % 3, c / 3) - 1;
        float4 chance = speckle.Load(int3((cell + salt * int2(3, 1)) & 255, 0));
        nearest = min(nearest, length(p - float2(cell) - chance.xy) - 0.36 * chance.z * chance.z * chance.z);
    }
    return 1 - smoothstep(-0.02, 0.12, nearest);
}

FrothSeen seeLace(Lace lace, LaceSeen f, float2 rise, float3 n, float3 v, float3 l, float3 sun, float3 around) {
    FrothSeen o = { 0, float3(0), 1, 1, 0, 0 };
    float pixel = f.pixel;
    float nearby = lace.at(f.at, 0.12).y + f.adds;
    if (nearby < 0.01) return o;
    float2 off = 0;
    float relief = 1 - smoothstep(0.01, 0.025, pixel);
    if (relief > 0 || f.heaves > 0) {
        static const uint STEPS = 12;
        float facing = v.y - dot(rise, v.xz);
        float2 to = v.xz / max(facing, 0.12);
        float high = (standing(10) * relief + 1.5 * f.heaves) * smoothstep(0, 0.15, facing);
        float over = high;
        float h = high;
        [loop] for (uint i = 1; i <= STEPS; i++) {
            float next = high * (1 - float(i) / STEPS);
            float gap = next - relief * standing(lace.at(f.at + to * next, pixel).y) - bulged(lace, f, to * next, 2);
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
    float2 p = f.at + off;
    static const uint ACROSS = 6;
    float layers = 0, hid = 0;
    float part = max(f.along / float(ACROSS), pixel);
    [loop] for (uint i = 0; i < ACROSS; i++) {
        float x = lace.at(p + f.to * (f.along * ((float(i) + 0.5) / float(ACROSS) - 0.5)), part).y;
        layers += x / float(ACROSS);
        hid += hides(x) / float(ACROSS);
    }
    layers = lerp(-log(max(1 - hid, 1e-4)) / 0.6, layers, 0.3) + f.adds;
    float2 sunward = normalize(l.xz + 1e-6);
    float climbs = max(l.y, 0.02) / max(length(l.xz), 1e-3);
    float here = standing(lace.at(p, max(pixel, 0.008)).y);
    float e = max(0.008, pixel);
    float2 slope = relief * (float2(standing(lace.at(p + float2(e, 0), e).y), standing(lace.at(p + float2(0, e), e).y))
        - float2(standing(lace.at(p - float2(e, 0), e).y), standing(lace.at(p - float2(0, e), e).y))) / (2 * e);
    float4 fine = (1 - smoothstep(0.2, 0.5, sqrt(pixel * f.along) / GRAIN)) * (1 - smoothstep(0.3, 0.9, length(slope)));
    float4 grain = 0;
    if (fine.x > 0) {
        static const float4 STANDS = float4(0.012, 0.01, 0.006, 0.0022);
        float small = max(0.003, 0.7 * pixel);
        grain = grained(lace, f, off, fine);
        slope += saturate(layers) * float2(dot(STANDS, grained(lace, f, off + float2(small, 0), fine) - grain), dot(STANDS, grained(lace, f, off + float2(0, small), fine) - grain)) / small;
    }
    float deeper = max(standing(lace.at(p, 0.035).y) - here, 0) / 0.012 + max(standing(lace.at(p, 0.12).y) - here, 0) / 0.03;
    float shade = 0;
    [unroll] for (uint i = 0; i < 4; i++) {
        static const float REACH[4] = { 0.012, 0.03, 0.07, 0.15 };
        shade = max(shade, saturate((standing(lace.at(p + REACH[i] * sunward, max(pixel, 0.3 * REACH[i])).y) - here - REACH[i] * climbs) / (0.002 + 0.1 * REACH[i])));
    }
    o.open = lerp(0.85, exp(-0.5 * deeper), relief);
    o.sun = lerp(0.8, 1 - 0.8 * shade, relief);
    if (f.heaves > 0) {
        float at = bulged(lace, f, off), large = bulged(lace, f, off, 3), wide = max(0.008, 0.6 * pixel);
        slope += (float2(bulged(lace, f, off + float2(wide, 0)), bulged(lace, f, off + float2(0, wide))) - at) / wide;
        float hidden = 0, sunk = 0;
        [unroll] for (uint i = 0; i < 4; i++) {
            float reach = 0.02 * float(1 << i);
            hidden = max(hidden, saturate((bulged(lace, f, off + reach * sunward, 3) - large - reach * climbs) / (0.004 + 0.12 * reach)));
        }
        [unroll] for (uint i = 0; i < 3; i++) {
            float2 way = float2(cos(2.094 * float(i) + 0.2), sin(2.094 * float(i) + 0.2));
            sunk += max(bulged(lace, f, off + 0.045 * way, 3) - large, 0) / (3 * 0.045);
        }
        o.sun *= 1 - 0.85 * hidden;
        o.open *= exp(-1.6 * sunk);
    }
    float holes = 0;
    if (fine.x > 0 && layers > 0) {
        float small = fine.z * (1 - smoothstep(0.006, 0.014, sqrt(pixel * f.along)));
        [unroll] for (uint i = 0; i < 3; i++) if (f.shows[i] > 0.01) {
            float2 q = f.rest[i] + off;
            if (small > 0) holes += f.shows[i] * max(pits(lace.speckle, mul(f.drawn[i], q), 0.045, 7), pits(lace.speckle, mul(mul(f.drawn[i], TURNED[0]), q), 0.021, 19));
        }
        float frays = dot(grain, float4(0.8, 0.9, 1, 0.7));
        layers *= max(0, 1 + 2.6 * frays / (1 + 0.25 * layers));
        layers *= lerp(1, smoothstep(0.1, 0.9, layers + 1.2 * frays), fine.x);
        holes *= small * exp(-0.06 * layers) * smoothstep(0.6, 1.6, layers);
        layers *= 1 - 0.9 * holes;
    }
    float film = 0.36;
    float single = (1 - smoothstep(0.0015, 0.0035, pixel)) * saturate(1.5 - length(slope));
    if (single > 0) {
        float all = 0;
        [unroll] for (uint i = 0; i < 3; i++) if (f.shows[i] > 0.01) all += f.shows[i] * bubbly(lace.speckle, lace.repeating, f.rest[i] + off, f.drawn[i]);
        film = lerp(film, all / max(dot(f.shows, 1), 1e-3), single);
    }
    layers *= max(1 - 1.8 * (film - 0.36) / (1 + 0.22 * layers), 0.05);
    o.cover = hides(layers);
    float3 up = normalize(n - float3(slope.x, 0, slope.y));
    float facing = saturate((dot(up, l) + 0.2) / 1.44);
    float dim = (1 - 0.16 * (film - 0.36)) * (1 - 0.35 * holes);
    float3 before = 0.5 * (sun * max(l.y, 0) + around);
    float3 level = sun * saturate(0.5 * (dot(n, l) + l.y)) + lerp(before, around, 0.5 + 0.5 * n.y);
    float3 lit = sun * facing * o.sun + lerp(before, around * o.open, 0.5 + 0.5 * up.y);
    o.light = 0.95 * dim / PI * (lerp(lit, level, 0.3) + 0.9 * 0.6 * (1 - o.open) * level);
    o.rims = smoothstep(0.1, 1, layers) * exp(-v.y / max(length(v.xz), 1e-3) / 0.3);
    float through = (1 - o.cover) / (1 - 0.3 * o.cover);
    o.sun = through * lerp(o.sun, 1, 0.6);
    o.open = through * lerp(o.open, 1, 0.6);
    return o;
}
