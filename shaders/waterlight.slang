// What every water shares, the streams' (shaders/water.slang) and the sea's (shaders/sea.slang):
// the scene behind and around it read from the screen. The scene's colour and depth are the caller's; no globals here.
import shared;
import sky;
import shadow;
import lighting;
import shading;

/// The screen-space march: steps at squared spacing, then bisection steps, over at most REACH metres.
static const uint STEPS = 16;
static const uint REFINE = 5;
static const float REACH = 60;
/// Of the march's thickness test: metres behind a surface a metre away for a step to be refined, and for it to hit.
static const float LOOSE = 0.06;
static const float TIGHT = 0.01;
/// Parts a step behind the scene is split into.
static const uint SPLIT = 3;
static const float IOR = 1.33;
/// What is left of the light of a soaked porous surface (Lagarde 2013).
static const float SOAKED = 0.6;
static const float WET_SAND = 0.34;

/// The world position of the scene's pixel at `pixel` with reversed depth `d`.
float3 worldAt(ConstantBuffer<View> view, float2 pixel, float d) {
    float2 ndc = float2(pixel.x / view.size.x * 2 - 1, 1 - pixel.y / view.size.y * 2);
    return view.eye.xyz + viewWay(view, ndc) * (view.near / max(d, 1e-12));
}

float2 toPixel(ConstantBuffer<View> view, float4 clip) {
    float2 ndc = clip.xy / clip.w;
    return float2((ndc.x * 0.5 + 0.5) * view.size.x, (0.5 - ndc.y * 0.5) * view.size.y);
}

/// The share of the open sky that reaches `p`, as the indirect light found it: the sky reflected there is hidden as
/// much, as `shade` scales the sky's specular.
float skyKept(float3 p) {
    return gi.on != 0 ? giKept(giAt(p), skyIrradiance(float3(0, 1, 0))) : 1;
}

/// `c`, the light of a surface at `p` as the camera sees it through the air, as dark as it is soaked.
float3 soaked(float3 c, float3 p) {
    float3 air = airTo(p).rgb;
    return (c - air) * SOAKED + air;
}

/// The same of ground that is `damp`, 0 to 1: sand full of water is a third as light as dry (Nolet 2014).
float3 soaked(float3 c, float3 p, float damp) {
    float3 air = airTo(p).rgb;
    return (c - air) * lerp(1, WET_SAND, damp) + air;
}

/// Whether the point at clip position `c` is behind the scene there, by less than `thickness` metres a metre away
/// (at least 0.4 m). Reversed depth is near / w, so behind where the scene's depth is greater.
bool behindWithin(ConstantBuffer<View> view, Texture2D<float> depth, float4 c, float thickness) {
    float d = depth.Load(int3(int2(toPixel(view, c)), 0));
    float behind = c.w - view.near / d;
    return behind > 0 && behind < max(0.4, thickness * view.near / d);
}

/// A march from `p` along unit `r` against the depth, with steps at squared spacing along the ray from a start moved
/// by `jitter` of a step, refined by bisection. Squared along the ray, not on screen: perspective then spaces them
/// about evenly on screen far off, where a grazing ray meets what it reflects. True on a hit, with the scene's light
/// there and how much it counts: less towards the screen's edges and the march's end.
bool trace(ConstantBuffer<View> view, Texture2D<float4> scene, Texture2D<float> depth, float3 p, float3 r, float jitter, out float3 colour, out float fade) {
    colour = 0;
    fade = 0;
    // Projection is linear before the perspective divide, including in the refinement steps.
    float4 start = mul(view.view_proj, float4(p, 1));
    float4 direction = mul(view.view_proj, float4(r, 0));
    // A wide lens bends it.
    bool wide = wideOf(view.view_proj) != 0;
    float last = 0;
    for (uint i = 1; i <= STEPS; i++) {
        float u = (float(i) - jitter) / float(STEPS);
        float s = u * u * REACH;
        float4 c = (wide ? projected(view.view_proj, view.eye.xyz, p + r * s) : start + direction * s);
        if (c.w < view.near) return false;
        float2 at = toPixel(view, c);
        if (any(at < 0) || any(at >= view.size)) return false;
        // A step lands metres past what it meets at grazing angles. Behind the scene, the step is split: the first
        // part ending within a loose thickness of a surface is refined to where the ray went behind, and hits if
        // within a tight one there. None: the ray passed behind an edge, and goes on.
        if (depth.Load(int3(int2(at), 0)) > view.near / c.w) {
            float prev = last;
            [unroll] for (uint q = 1; q <= SPLIT; q++) {
                float m = lerp(last, s, float(q) / SPLIT);
                if (!behindWithin(view, depth, (wide ? projected(view.view_proj, view.eye.xyz, p + r * m) : start + direction * m), LOOSE)) {
                    prev = m;
                    continue;
                }
                float lo = prev;
                float hi = m;
                [unroll] for (uint j = 0; j < REFINE; j++) {
                    float mid = 0.5 * (lo + hi);
                    if (behindWithin(view, depth, (wide ? projected(view.view_proj, view.eye.xyz, p + r * mid) : start + direction * mid), LOOSE)) hi = mid; else lo = mid;
                }
                float4 ch = (wide ? projected(view.view_proj, view.eye.xyz, p + r * hi) : start + direction * hi);
                if (behindWithin(view, depth, ch, TIGHT)) {
                    at = toPixel(view, ch);
                    colour = scene.SampleLevel(sky_sampler, at / view.size, 0).rgb;
                    float edge = min(min(at.x, view.size.x - at.x), min(at.y, view.size.y - at.y)) / (0.05 * view.size.y);
                    fade = smoothstep(0, 1, edge) * saturate((1 - u) / 0.15);
                    return true;
                }
                break;
            }
        }
        last = s;
    }
    return false;
}

/// The light behind the water at `p`, whose surface has normal `n` and lies at depth `surface`, seen from along `v`: the
/// bed where the bent ray reaches the bed's depth, `under` metres down, unless something there stands in front of the
/// water, then `bg`, the bed straight behind at `bed`. `path` is the metres of water the light crossed.
float3 refracted(ConstantBuffer<View> view, Texture2D<float4> scene, Texture2D<float> depth, float3 p, float3 n, float3 v, float surface, float under, float3 bed, float3 bg, out float path) {
    path = length(bed - p);
    float3 bent = refract(-v, n, 1 / IOR);
    float2 bp = toPixel(view, projected(view.view_proj, view.eye.xyz, p + bent * (under / max(-bent.y, 0.05))));
    if (any(bp < 0) || any(bp >= view.size)) return bg;
    float d = depth.Load(int3(int2(bp), 0));
    if (d > surface) return bg;
    path = length(worldAt(view, bp, d) - p);
    return scene.SampleLevel(sky_sampler, bp / view.size, 0).rgb;
}

/// Of light that turns by an angle with cosine `c` in the water, the share a steradian: silt and plankton throw it on ahead
/// (Henyey and Greenstein 1941), so a wave with the sun behind it glows. Over the share `Water.scattering` counts, light that
/// turns far enough to matter: about as much as an even spread for the angles that calm water is seen at.
static const float AHEAD = 0.8;
float thrown(float c) {
    return (1 + AHEAD) / (4 * PI) * pow(1 + AHEAD * AHEAD - 2 * AHEAD * c, -1.5);
}
