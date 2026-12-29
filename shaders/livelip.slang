// The lip a breaking wave throws over its front (src/render/live.zig). The live water has one height at a place, so its
// fronts can stand up but not hang over. Where shaders/livestep.slang says a crest is throwing (`LiveCell.curl`), the face
// from the crest to its foot is drawn as a curve instead: out over the front as a jet falls, and back under it round the
// hollow to the foot (after Thuerey et al. 2007, "Real-time Breaking Waves for Shallow Water Simulations", who hang a sheet
// of particles there). shaders/seagrid.slang bends its grid by this, and shaders/sea.slang lights it. No globals.
import shared;
import live;

struct Lip {
    float2 moved; // metres along x and z that the water of a place is moved
    float raised; // and up
    float3 normal; // of the curve there
    float much; // 1 where all of the shape is the curve's, 0 for no lip
    float along; // from the crest, 0, past the lip's edge, LIP_EDGE, and round the hollow to the foot, 1
    float high; // metres from foot to crest
    float hollow; // how deep under the lip it lies, 0 to 1
    float age; // throws since its crest began to throw: it lands at 1
    float air; // beaten into it, 0 to 1
    float whole; // how much of the crest to both sides breaks as well: 1, and half that where the stretch that breaks ends
};

/// Where along the face the lip's edge is.
static const float LIP_EDGE = 0.45;
/// The face is felt out in this many places, this many metres apart; where the sea throws white water a higher swell, which
/// breaks with a longer face, is felt out this much of its height apart.
static const int LIP_REACH = 8;
static const float LIP_STRIDE = 0.15;
static const float LIP_LONG = 0.65;
/// A dip this many metres deep on the way begins to be another wave's trough.
static const float LIP_DIP = 0.025;
/// A crest throws again after this many throws' time; between them it tumbles.
static const float LIP_AGAIN = 3;
/// The throw runs along the crest: this many throws' time apart at most, over this many metres. Steeper, and one stretch
/// hangs over beside another that has landed, with a kink between them.
static const float LIP_APART = 4;
static const float LIP_ALONG = 26;

/// How far the crest at `at` is in throwing its lip, in throws: it lands at 1. Where the sea throws white water a crest throws once,
/// by its own age, `curl` throws since it began to break; elsewhere it throws again and again.
float lipPhase<let LONG : bool>(Live live, float2 at, float curl) {
    return LONG ? curl : fmod(live.shore.x / LIVE_THROW + LIP_APART * valueNoise(at / LIP_ALONG, 4096, 113), LIP_AGAIN);
}

/// How far a crest that threw once, `curl` throws ago, has gone over into a roll that tumbles before it, 0 to 1.
float rolledOver(float curl) { return smoothstep(0.8, 1.3, curl); }

/// The share of a breaking wave's own water that has turned white at `lip`, which `streaks` and `lumps`, 0 to 1, leave uneven. The sheet tears
/// into streaks as it falls, from its edge back. Where it lands the white begins, and climbs from there through the whole face to the crest,
/// less far toward the ends of the stretch that breaks: those would else be cut off straight.
float whitened(Lip lip, float streaks, float lumps) {
    if (lip.high <= 0) return 0;
    float up = lip.along < LIP_EDGE ? lip.along / LIP_EDGE : 0;
    float torn = lip.much * smoothstep(0.1, 0.9, lip.age) * lerp(0.4, 1, up) * float(up > 0);
    float climbs = min(0.8 * (lip.age - 0.8), 1.5) + 1.4 * (lumps - 0.5) - (1 - lip.along) - 1.8 * (1 - smoothstep(0.4, 1, lip.whole));
    return max(smoothstep(0, 0.35, torn - 0.75 * streaks), smoothstep(-0.1, 0.25, climbs) * smoothstep(0.05, 0.3, lip.air)) * (1 - smoothstep(0.92, 1, lip.along));
}

/// The face `t` of the way from the crest, metres ahead of it and up, of a wave `high` that thrown for `phase` of its
/// throw, with its foot `wide` metres ahead. It begins as the slope it was and only goes forward, or a
/// stretch that starts to throw would draw back from the one beside it.
float2 lipCurve(float t, float phase, float high, float wide) {
    float2 slope = float2(wide, -high);
    float thrown = smoothstep(0, 0.4, phase);
    float2 edge = lerp(LIP_EDGE * slope, float2(max(LIP_EDGE * min(wide, 2.5 * high), 1.4 * high * phase), -0.8 * high * phase * phase), thrown);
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

/// The lip over the water of `xz`; `landward` is the way the waves run there, `ground` the bed's
/// height over the still sea, `spacing` the grid's there: past 0.2 m it is too coarse to bend. `shape` and `way` are shaders/liveshape.slang's.
/// `LONG` where the sea throws white water: the lip is longer, and a crest throws no more once it is a roll.
Lip lipAt<let LONG : bool>(Live live, Texture2D<float4> shape, Texture2D<float4> way, SamplerState linear, float2 xz, float2 landward, float ground, float spacing) {
    float stride = LONG ? max(LIP_STRIDE, LIP_LONG * live.shore.z) : LIP_STRIDE;
    Lip o = { float2(0), 0, float3(0, 1, 0), 0, 0, 0, 0, 0, 0, 0 };
    if (live.lively == 0 || spacing >= 0.2) return o;
    // The crest is here or behind, as far as is felt out below; look less far, and a lip is cut off where this misses it.
    float curl = 0;
    [unroll] for (int j = 0; j < 5; j++) curl = max(curl, way.SampleLevel(linear, liveUv(live, xz - landward * ((LONG ? 2.2 * stride : 0.33) * float(j))), 0).a);
    if (curl <= 0.02) return o;
    // The crest of its own face is the first one behind: where one wave runs over another, the higher one beyond is not.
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
    // Weighed, not picked: the crest does not jump from place to place along the wave.
    float2 crest = 0;
    [unroll] for (int i = 0; i <= LIP_REACH; i++) {
        float w = own[i] * exp((height[i] - top) / 0.012);
        crest += float2(w * float(LIP_REACH - i), w);
    }
    crest.x /= crest.y;
    // Its foot is where the steep part before it ends, though the ground of the next wave falls on from there. A slope from
    // crest to foot holds half of its width times its height.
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
    float2 beaten = way.SampleLevel(linear, liveUv(live, at - landward * 0.12), 0).ba;
    curl = beaten.y;
    float broken = smoothstep(0.02, 0.6, curl);
    // It falls the way its face looks. Where two crests run together that is along the wave, and nothing is thrown.
    float2 fall = -shape.SampleLevel(linear, liveUv(live, at + landward * (0.5 * wide)), 0).gb;
    broken *= smoothstep(0.7, 0.9, dot(fall, landward) / max(length(fall), 1e-4));
    curl = lipPhase<LONG>(live, at, curl);
    // The edge grows ragged as it goes; the throw itself starts evenly.
    float ragged = 0.3 * (valueNoise(at / 0.7, 4096, 111) - 0.5) + 0.12 * (valueNoise(at / 0.25, 4096, 112) - 0.5);
    // Surface tension keeps a low one whole: torn, its face would stand in ribs.
    if (LONG) ragged *= smoothstep(0.25, 0.6, high);
    float phase = saturate(curl + ragged * smoothstep(0.3, 0.9, curl));
    float2 p = lipCurve(t, phase, high, wide);
    float2 d = lipCurve(min(t + 0.02, 1), phase, high, wide) - lipCurve(max(t - 0.02, 0), phase, high, wide);
    // Neither a low wave nor a gentle slope throws, nor a sheet that runs up the sand.
    o.much = (1 - smoothstep(0.15, 0.2, spacing)) * broken * smoothstep(0, 0.4, curl) * (1 - smoothstep(1, 2, curl)) * smoothstep(0.08, 0.18, high) * smoothstep(0.22, 0.4, high / wide) * smoothstep(0.06, 0.18, low - ground)
        * (1 - smoothstep(0.85, 1, t));
    o.moved = o.much * (p.x - from) * landward;
    o.raised = o.much * (top + p.y - height[LIP_REACH]);
    o.normal = normalize(float3(-d.y * landward.x, d.x, -d.y * landward.y) + float3(0, 1e-5, 0));
    o.along = t;
    o.high = high;
    o.age = curl;
    o.air = beaten.x;
    if (LONG) [unroll] for (int i = 0; i < 4; i++) o.whole += 0.25 * smoothstep(0.05, 0.35, way.SampleLevel(linear, liveUv(live, at - landward * 0.12 + (i < 2 ? 0.8 : 2) * (i % 2 == 0 ? high : -high) * float2(-landward.y, landward.x)), 0).b);
    o.hollow = o.much * phase * smoothstep(LIP_EDGE, LIP_EDGE + 0.12, t) * (1 - smoothstep(0.75, 1, t));
    return o;
}
