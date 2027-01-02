// After Thuerey et al. 2007, "Real-time Breaking Waves for Shallow Water Simulations".
import shared;
import live;

struct Lip {
    float2 moved;
    float raised;
    float3 normal;
    float much;
    float along;
    float high;
    float hollow;
    float age;
};

static const float LIP_EDGE = 0.45;
static const float LIP_OUT = 1.4;
static const float LIP_SLIDES = 1.6;
static const int LIP_REACH = 8;
static const float LIP_STRIDE = 0.15;
static const float LIP_LONG = 0.65;
static const float LIP_DIP = 0.025;
static const float LIP_AGAIN = 3;
static const float LIP_APART = 4;
static const float LIP_ALONG = 26;

float lipPhase<let LONG : bool>(Live live, float2 at, float curl) {
    return LONG ? curl : fmod(live.shore.x / LIVE_THROW + LIP_APART * valueNoise(at / LIP_ALONG, 4096, 113), LIP_AGAIN);
}

float rolledOver(float curl) { return smoothstep(0.8, 1.3, curl); }

float tornOff(Lip lip) {
    float up = lip.along < LIP_EDGE ? lip.along / LIP_EDGE : 0;
    return lip.much * smoothstep(0.1, 0.9, lip.age) * lerp(0.4, 1, up) * float(up > 0);
}

float whitened(float2 slid, float streaks, float lumps) {
    float since = slid.x + 0.7 * (lumps - 0.5);
    float much = slid.y * smoothstep(0, 0.4, since) * (1 - smoothstep(0.8, 2, since));
    return smoothstep(0, 0.7, 1.2 * much - 0.85 * lerp(streaks, lumps, smoothstep(0.5, 1, since)));
}

float2 lipCurve(float t, float phase, float high, float wide) {
    float2 slope = float2(wide, -high);
    float thrown = smoothstep(0, 0.4, phase);
    float2 edge = lerp(LIP_EDGE * slope, float2(max(LIP_EDGE * min(wide, 2.5 * high), LIP_OUT * high * phase), -0.8 * high * phase * phase), thrown);
    if (t < LIP_EDGE) {
        float a = t / LIP_EDGE;
        return float2(edge.x * a, edge.y * a * a);
    }
    float b = (t - LIP_EDGE) / (1 - LIP_EDGE);
    float2 under = lerp(lerp(LIP_EDGE, 1, 1.0 / 3) * slope, float2(0.45 * edge.x, 0.3 * edge.y - 0.08 * high), thrown);
    float2 hollow = lerp(lerp(LIP_EDGE, 1, 2.0 / 3) * slope, float2(lerp(0.25 * wide, -0.2 * high, phase), -0.85 * high), thrown);
    float c = 1 - b;
    return c * c * c * edge + 3 * c * c * b * under + 3 * c * b * b * hollow + b * b * b * slope;
}

Lip lipAt<let LONG : bool>(Live live, Texture2D<float4> shape, Texture2D<float4> way, SamplerState linear, float2 xz, float2 landward, float ground, float spacing) {
    float stride = LONG ? max(LIP_STRIDE, LIP_LONG * live.shore.z) : LIP_STRIDE;
    Lip o = { float2(0), 0, float3(0, 1, 0), 0, 0, 0, 0, 0 };
    if (live.lively == 0 || spacing >= 0.2) return o;
    float curl = 0;
    [unroll] for (int j = 0; j < 5; j++) curl = max(curl, way.SampleLevel(linear, liveUv(live, xz - landward * ((LONG ? 2.2 * stride : 0.33) * float(j))), 0).a);
    if (curl <= 0.02) return o;
    float height[2 * LIP_REACH + 1];
    float own[LIP_REACH + 1];
    float top = -1e3;
    float same = 1;
    [unroll] for (int i = 2 * LIP_REACH; i >= 0; i--) {
        height[i] = shape.SampleLevel(linear, liveUv(live, xz + landward * (stride * float(i - LIP_REACH))), 0).r;
        if (i > LIP_REACH) continue;
        same *= 1 - smoothstep(LIP_DIP, 3 * LIP_DIP, top - height[i]);
        own[i] = same;
        top = max(top, lerp(top, height[i], same));
    }
    float2 crest = 0;
    [unroll] for (int i = 0; i <= LIP_REACH; i++) {
        float w = own[i] * exp((height[i] - top) / 0.012);
        crest += float2(w * float(LIP_REACH - i), w);
    }
    crest.x /= crest.y;
    float low = top;
    float steep = 0;
    float2 sum = 0;
    same = 1;
    [unroll] for (int i = 1; i <= 2 * LIP_REACH; i++) {
        float past = saturate(crest.x + float(i - LIP_REACH) + 0.5);
        float drop = past * max(height[i - 1] - height[i], 0);
        steep = max(steep, drop);
        same *= 1 - past * smoothstep(0.2, 0.35, steep / stride) * (1 - smoothstep(0.12, 0.35, drop / max(steep, 1e-4)));
        low = min(low, lerp(low, height[i], same * past));
        sum += same * past * float2(height[i], 1);
    }
    float high = top - low;
    if (high < 0.06) return o;
    float from = crest.x * stride;
    float wide = max(2 * stride * (sum.x - low * sum.y) / high, 0.12);
    float t = from / wide;
    if (t <= 0 || t >= 1) return o;
    float2 at = xz - landward * from;
    curl = way.SampleLevel(linear, liveUv(live, at - landward * 0.12), 0).a;
    float broken = smoothstep(0.02, 0.6, curl);
    float2 fall = -shape.SampleLevel(linear, liveUv(live, at + landward * (0.5 * wide)), 0).gb;
    broken *= smoothstep(0.7, 0.9, dot(fall, landward) / max(length(fall), 1e-4));
    curl = lipPhase<LONG>(live, at, curl);
    float ragged = 0.3 * (valueNoise(at / 0.7, 4096, 111) - 0.5) + 0.12 * (valueNoise(at / 0.25, 4096, 112) - 0.5);
    if (LONG) ragged *= smoothstep(0.25, 0.6, high);
    float phase = saturate(curl + ragged * smoothstep(0.3, 0.9, curl));
    float2 p = lipCurve(t, phase, high, wide);
    float2 d = lipCurve(min(t + 0.02, 1), phase, high, wide) - lipCurve(max(t - 0.02, 0), phase, high, wide);
    o.much = (1 - smoothstep(0.15, 0.2, spacing)) * broken * smoothstep(0, 0.4, curl) * (1 - smoothstep(1, 2, curl)) * smoothstep(0.08, 0.18, high) * smoothstep(0.22, 0.4, high / wide) * smoothstep(0.06, 0.18, low - ground)
        * (1 - smoothstep(0.85, 1, t));
    o.moved = o.much * (p.x - from) * landward;
    o.raised = o.much * (top + p.y - height[LIP_REACH]);
    o.normal = normalize(float3(-d.y * landward.x, d.x, -d.y * landward.y) + float3(0, 1e-5, 0));
    o.along = t;
    o.high = high;
    o.age = curl;
    o.hollow = o.much * phase * smoothstep(LIP_EDGE, LIP_EDGE + 0.12, t) * (1 - smoothstep(0.75, 1, t));
    return o;
}
