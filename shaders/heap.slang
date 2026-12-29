// The heap of froth that is thrown up where water comes down on water, as a volume, for any wave (shaders/crest.slang). The plunging wave's
// landing stands in it (shaders/plungeview.slang). Its puffs are the clouds' (`billow` in shaders/sky.slang).
import shared;
import sky;
import froth;
import crest;

/// How high such a heap comes to stand, in heights of the wave.
static const float HEAP = 0.182;
/// How much light a metre of the densest froth stops: an eightieth of it is water in drops of a millimetre, three halves of that share over
/// their radius.
static const float DENSEST = 18;

/// How much light a metre of the mist about it stops at `at`: drops too fine to see, that hang over the landing in clouds, the higher the longer
/// ago it was, and thin out upwards and to both sides.
float misty(float4 at, float high) {
    if (at.w < 0) return 0;
    float grown = 1 - exp(-at.w / 0.16);
    float up = at.y - 0.4 * high * thrownUp(at.w);
    float3 p = float3(0.8 * at.z + 0.6 * at.x, up + 0.3 * at.z, 0.8 * at.x - 0.6 * at.z);
    float clouds = smoothstep(0.2, 0.9, 0.65 * billow(p / (0.27 * high)) + 0.35 * billow(p.zxy / (0.08 * high) + 0.37));
    return 20 * grown * clouds * exp(-abs(at.x) / (high * lerp(0.03, 0.075, grown)) - max(at.y, 0) / (high * lerp(0.03, 0.11, grown)));
}

/// Metres into the heap at `at`, a place as `ICrest` tells it, of a wave `high` metres high; less than 0 in the air before it. A ridge,
/// higher in some places, of puffs that have smaller ones on them.
float heaped(Texture2D<float4> speckle, SamplerState repeating, float4 at, float high) {
    // It begins a little before it can be seen.
    float since = at.w + 0.104;
    if (since < 0) return -1;
    float whole = HEAP * high;
    float up = at.y - high * thrownUp(at.w);
    float d = whole * ((1 - exp(-since / 0.286)) * (0.55 + 0.55 * noises(speckle, repeating, float2(at.z, up) / (0.89 * whole)).y) - 0.11 * exp(-since / 0.156)) - length(at.xy * float2(at.x < 0 ? 1.8 : 0.9, 1));
    // No puff is as large.
    if (d < -0.32 * whole) return d + 0.24 * whole;
    // Turned, or the noise's tiles would lie in step along the crest.
    float3 p = float3(0.8 * at.z + 0.6 * at.x, up + 0.3 * at.z, 0.8 * at.x - 0.6 * at.z);
    d += whole * (0.42 * (billow(p / (1.45 * whole)) - 0.5) + 0.113 * (billow(p.zxy / (0.274 * whole) + 0.37) - 0.5));
    return abs(d) < 0.03 ? d + 0.03 * (billow(p.yzx / 0.06 + 0.71) - 0.5) : d;
}

/// What is seen of it between `start` and `end` metres along `ray` from `eye`: rgb its light, a what it leaves of what is behind it. `air` is
/// `crestAir`'s, `open` the light that leaves its lit side, `lightward` where that comes from, across and up, `chance` 0 to 1 by pixel.
/// `met` becomes how far on it hides half of what is behind it, or stays.
float4 seeHeap<C : ICrest>(C crest, Texture2D<float4> speckle, SamplerState repeating, float high, float air, float3 eye, float3 ray, float start, float end, float2 lightward, float3 open, float chance, inout float met) {
    float whole = HEAP * high;
    // The finest puffs are as large by any wave.
    float step = 0.0226 * whole;
    float3 light = 0;
    float left = 1;
    float at = start + step * chance;
    [loop] for (uint i = 0; i < 56 && left > 0.02 && at < end; i++) {
        float4 p = crest.from(eye + at * ray);
        float d = heaped(speckle, repeating, p, high);
        if (d <= 0) {
            float on = min(clamp(-0.5 * d, 0.03 * whole, 0.13 * whole), end - at + 1e-4);
            float stays = exp(-on * misty(crest.from(eye + (at + 0.5 * on) * ray), high));
            light += left * (1 - stays) * open;
            if (left > 0.5 && left * stays <= 0.5) met = at;
            left *= stays;
            at += on;
            continue;
        }
        // It thins out towards its edge, the more the higher: what is thrown up comes apart, and what is behind shows through.
        float full = smoothstep(0, whole * lerp(0.6, 1.4, smoothstep(0.065, 0.4, p.y / whole)), d) * exp(-max(p.y / whole - 0.08, 0) / 0.16);
        // Light is lost on its way in through the froth.
        float before = max(heaped(speckle, repeating, p + float4(0.13 * whole * lightward, 0, 0), high), 0) / whole;
        float passes = exp(-DENSEST * air * full * step);
        light += left * (1 - passes) * open * lerp(float3(0.3, 0.5, 0.56), float3(1.05, 1.12, 1.12), exp(-5 * before)) * lerp(0.72, 1.04, billow(float3(p.z, p.y - high * thrownUp(p.w), p.x) / (0.34 * whole)));
        if (left > 0.5 && left * passes <= 0.5) met = at;
        left *= passes;
        at += step;
    }
    return float4(light, left);
}
