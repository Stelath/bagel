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
};

/// Where along the face the lip's edge is.
static const float LIP_EDGE = 0.45;
/// The face is felt out in this many places, this many metres apart.
static const int LIP_REACH = 8;
static const float LIP_STRIDE = 0.15;
/// A crest throws again after this many throws' time; between them it tumbles.
static const float LIP_AGAIN = 2.4;

/// The face `t` of the way from the crest, metres ahead of it and up, of a wave `high` that thrown for `phase` of its
/// throw, with its foot `wide` metres ahead.
float2 lipCurve(float t, float phase, float high, float wide) {
    float2 edge = high * float2(1.4 * phase, -0.8 * phase * phase);
    if (t < LIP_EDGE) {
        float a = t / LIP_EDGE;
        return float2(edge.x * a, edge.y * a * a);
    }
    float b = (t - LIP_EDGE) / (1 - LIP_EDGE);
    float2 under = float2(0.45 * edge.x, 0.3 * edge.y - 0.08 * high);
    float2 hollow = float2(lerp(0.25 * wide, -0.2 * high, phase), -0.85 * high);
    float2 foot = float2(wide, -high);
    float c = 1 - b;
    return c * c * c * edge + 3 * c * c * b * under + 3 * c * b * b * hollow + b * b * b * foot;
}

/// The lip over the water of `xz`; `landward` is the way the waves run there, `ground` the bed's
/// height over the still sea, `spacing` the grid's there: past 0.2 m it is too coarse to bend. `shape` and `way` are shaders/liveshape.slang's.
Lip lipAt(Live live, Texture2D<float4> shape, Texture2D<float4> way, SamplerState linear, float2 xz, float2 landward, float ground, float spacing) {
    Lip o = { float2(0), 0, float3(0, 1, 0), 0, 0, 0, 0 };
    if (live.lively == 0 || spacing >= 0.2) return o;
    // The crest is here or behind.
    float curl = 0;
    [unroll] for (int j = 0; j < 4; j++) curl = max(curl, way.SampleLevel(linear, liveUv(live, xz - landward * (0.25 * float(j))), 0).a);
    if (curl <= 0.02) return o;
    float height[2 * LIP_REACH + 1];
    float top = -1e3;
    [unroll] for (int i = 0; i <= 2 * LIP_REACH; i++) {
        height[i] = shape.SampleLevel(linear, liveUv(live, xz + landward * (LIP_STRIDE * float(i - LIP_REACH))), 0).r;
        if (i <= LIP_REACH) top = max(top, height[i]);
    }
    float low = 1e3;
    [unroll] for (int i = LIP_REACH; i <= 2 * LIP_REACH; i++) low = min(low, height[i]);
    float high = top - low;
    if (high < 0.06) return o;
    // Weighed, not picked: the crest does not jump from place to place along the wave.
    float2 crest = 0;
    [unroll] for (int i = 0; i <= LIP_REACH; i++) {
        float w = exp((height[i] - top) / (0.03 * high));
        crest += float2(w * float(LIP_REACH - i), w);
    }
    float from = crest.x / crest.y * LIP_STRIDE;
    // A slope from crest to foot holds half of its width times its height.
    float wide = 0;
    [unroll] for (int i = 0; i <= 2 * LIP_REACH; i++) wide += saturate((height[i] - low) / high) * saturate(from / LIP_STRIDE + float(i - LIP_REACH) + 0.5);
    wide = max(2 * wide * LIP_STRIDE, 0.12);
    float t = from / wide;
    if (t <= 0 || t >= 1) return o;
    float2 at = xz - landward * from;
    curl = way.SampleLevel(linear, liveUv(live, at - landward * 0.12), 0).a;
    float broken = smoothstep(0.02, 0.6, curl);
    // Each stretch in its own time, so that the throw runs along the crest.
    curl = fmod(live.shore.x / LIVE_THROW + 2 * LIP_AGAIN * valueNoise(at / 16, 4096, 113), LIP_AGAIN);
    // The edge is ragged.
    curl += 0.25 * (valueNoise(at / 0.7, 4096, 111) - 0.5) + 0.1 * (valueNoise(at / 0.25, 4096, 112) - 0.5);
    float phase = saturate(curl);
    float2 p = lipCurve(t, phase, high, wide);
    float2 d = lipCurve(min(t + 0.02, 1), phase, high, wide) - lipCurve(max(t - 0.02, 0), phase, high, wide);
    // Neither a low wave nor a gentle slope throws, nor a sheet that runs up the sand.
    o.much = (1 - smoothstep(0.15, 0.2, spacing)) * broken * smoothstep(0, 0.4, curl) * (1 - smoothstep(1, 1.5, curl)) * smoothstep(0.08, 0.18, high) * smoothstep(0.1, 0.2, high / wide) * smoothstep(0.06, 0.18, low - ground)
        * (1 - smoothstep(0.85, 1, t));
    o.moved = o.much * (p.x - from) * landward;
    o.raised = o.much * (top + p.y - height[LIP_REACH]);
    o.normal = normalize(float3(-d.y * landward.x, d.x, -d.y * landward.y) + float3(0, 1e-5, 0));
    o.along = t;
    o.high = high;
    o.hollow = o.much * phase * smoothstep(LIP_EDGE, LIP_EDGE + 0.12, t) * (1 - smoothstep(0.75, 1, t));
    return o;
}
