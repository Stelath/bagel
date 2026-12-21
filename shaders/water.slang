// The stream's water (src/render/water.zig): a ribbon drawn after the opaque scene is shaded, over a copy of the
// scene (shaders/watercopy.slang) in the same pass, reading the scene's colour and depth. It writes no depth and gives
// way to nearer geometry. On the water: a normal from a tiling slope map moved along the stream by two-phase flow
// (Vlachos 2010, "Water Flow in Portal 2"); reflection marched in screen space against the depth where Fresnel makes
// it count, the sky elsewhere and on a miss (McGuire and Mara 2014, "Efficient GPU Screen-Space Ray Tracing");
// refraction to the bed's depth, absorbed and lit by in-scattering over the true path (Sousa 2005, GPU Gems 2,
// "Generic Refraction Simulation"); a shore that thins to a wet bed; the sun's glint, shadowed. In front of it, what
// stands just over the level near the water is darkened as wet and given a sheen of the sky (Lagarde 2013, "Water
// drop 2a: dynamic rain and its effects").
import shared;
import sky;
import shadow;
import lighting;
import watermedium;

ConstantBuffer<View> view;
ConstantBuffer<Water> water;
StructuredBuffer<float4> vertices; // two a vertex: xyz its place and w metres to the ribbon's edge; xy the flow along x and z in m/s
Texture2D<float4> scene; // this frame's, linear light, before the water
Texture2D<float> depth; // this frame's, reversed
Texture2D<float4> ripples; // rg the slope map's slopes along x and z (0.5 flat), b a smooth noise for the flow's phase
SamplerState ripple_sampler; // trilinear, repeating, anisotropic

Texture2D<float4> horizons;
Texture2D<float4> canopy_colour;

/// The screen-space march: steps at squared spacing, then bisection steps, over at most REACH metres.
static const uint STEPS = 16;
static const uint REFINE = 5;
static const float REACH = 60;
/// Of the march's thickness test: metres behind a surface a metre away for a step to be refined, and for it to hit.
static const float LOOSE = 0.06;
static const float TIGHT = 0.01;
/// Parts a step behind the scene is split into.
static const uint SPLIT = 3;
/// Reflection is traced only where Fresnel exceeds this; the sky stands in elsewhere.
static const float TRACE_FRESNEL = 0.05;
static const float IOR = 1.33;
/// Over this last depth, in metres, the water thins to a wet bed and its ripples flatten.
static const float SHORE = 0.06;
/// What stands from WET_UNDER under to WET_OVER over the level within WET_REACH metres of the water behind it is
/// wet: its light darkened to SOAKED (a soaked porous surface, Lagarde 2013) and SHEEN of the sky's reflection off a
/// level film added. The band fades out over the ribbon's last EDGE_FADE metres (`water.margin`).
static const float WET_UNDER = 0.05;
static const float WET_OVER = 0.25;
static const float WET_REACH = 3;
static const float SOAKED = 0.6;
static const float SHEEN = 0.5;
static const float EDGE_FADE = 0.4;
/// The glint's GGX alpha: roughness 0.07, a lobe about as wide as the sun's disc.
static const float GLINT_ALPHA = 0.0049;
/// The slope map's two scales, metres a repeat, and their strengths; the flow's period in seconds.
static const float2 TILES = float2(2.6, 0.75);
static const float2 AMPLITUDES = float2(0.65, 0.45);
static const float PERIOD = 1.6;
/// The slope map's shortest wave, metres: the finer scale's 18 waves a repeat (src/render/water.zig).
static const float SHORTEST = 0.75 / 18;

struct VsOut {
    float4 position : SV_Position;
    float3 world : WORLD;
    float2 flow : FLOW;
    float edge : EDGE;
    float source : SOURCE;
};

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID) {
    float4 a = vertices[2 * vid];
    VsOut o;
    o.world = a.xyz;
    o.edge = a.w;
    o.flow = vertices[2 * vid + 1].xy;
    o.source = vertices[2 * vid + 1].z;
    o.position = projectRelative(view, a.xyz - view.eye.xyz);
    return o;
}

/// The world position of the scene's pixel at `pixel` with reversed depth `d`.
float3 worldAt(float2 pixel, float d) {
    float2 ndc = float2(pixel.x / view.size.x * 2 - 1, 1 - pixel.y / view.size.y * 2);
    return view.eye.xyz + (view.ray_z.xyz + ndc.x * view.ray_x.xyz + ndc.y * view.ray_y.xyz) * (view.near / max(d, 1e-12));
}

float2 toPixel(float4 clip) {
    float2 ndc = clip.xy / clip.w;
    return float2((ndc.x * 0.5 + 0.5) * view.size.x, (0.5 - ndc.y * 0.5) * view.size.y);
}

/// The share of the open sky that reaches `p`, as the indirect light found it: the sky reflected there is hidden as
/// much, as `shade` scales the sky's specular.
float skyKept(float3 p) {
    return gi.on != 0 ? giKept(giAt(p), skyIrradiance(float3(0, 1, 0))) : 1;
}

/// `c`, the light of a surface at `p` as the camera sees it through the haze, as dark as it is soaked.
float3 soaked(float3 c, float3 p) {
    float3 haze = applyHaze(0, p);
    return (c - haze) * SOAKED + haze;
}

/// The water's normal at `p`, flowing at `flow` m/s; `dx` and `dy` are p.xz's screen derivatives. The slope map at
/// two scales, each read at two phases half a period apart, moved along the flow and blended so that each phase is
/// gone as it jumps back (Vlachos 2010). Faster water is rougher.
float3 rippleNormal(float3 p, float2 flow, float2 dx, float2 dy) {
    // Spread over the stream, so the phases do not pulse everywhere at once.
    float t0 = frac(water.time / PERIOD + ripples.SampleLevel(ripple_sampler, p.xz * 0.017, 0).b);
    float t1 = frac(t0 + 0.5);
    float w0 = 1 - abs(2 * t0 - 1);
    float2 s = 0;
    [unroll] for (uint k = 0; k < 2; k++) {
        float tile = TILES[k];
        float2 uv = p.xz / tile + (k == 0 ? float2(0, 0) : float2(0.37, 0.71));
        float2 moved = flow * PERIOD / tile * (k == 0 ? 1.0 : 1.3);
        float2 a = ripples.SampleGrad(ripple_sampler, uv - moved * t0, dx / tile, dy / tile).rg * 2 - 1;
        float2 b = ripples.SampleGrad(ripple_sampler, uv + 0.5 - moved * t1, dx / tile, dy / tile).rg * 2 - 1;
        s += AMPLITUDES[k] * (a * w0 + b * (1 - w0));
    }
    s *= water.ripples * (0.10 + 0.22 * length(flow));
    return normalize(float3(-s.x, 1, -s.y));
}

/// Whether the point at clip position `c` is behind the scene there, by less than `thickness` metres a metre away
/// (at least 0.4 m). Reversed depth is near / w, so behind where the scene's depth is greater.
bool behindWithin(float4 c, float thickness) {
    float d = depth.Load(int3(int2(toPixel(c)), 0));
    float behind = c.w - view.near / d;
    return behind > 0 && behind < max(0.4, thickness * view.near / d);
}

/// A march from `p` along unit `r` against the depth, with steps at squared spacing along the ray from a start moved
/// by `jitter` of a step, refined by bisection. Squared along the ray, not on screen: perspective then spaces them
/// about evenly on screen far off, where a grazing ray meets what it reflects. True on a hit, with the scene's light
/// there and how much it counts: less towards the screen's edges and the march's end.
bool trace(float3 p, float3 r, float jitter, out float3 colour, out float fade) {
    colour = 0;
    fade = 0;
    float last = 0;
    for (uint i = 1; i <= STEPS; i++) {
        float u = (float(i) - jitter) / float(STEPS);
        float s = u * u * REACH;
        float4 c = mul(view.view_proj, float4(p + r * s, 1));
        if (c.w < view.near) return false;
        float2 at = toPixel(c);
        if (any(at < 0) || any(at >= view.size)) return false;
        // A step lands metres past what it meets at grazing angles. Behind the scene, the step is split: the first
        // part ending within a loose thickness of a surface is refined to where the ray went behind, and hits if
        // within a tight one there. None: the ray passed behind an edge, and goes on.
        if (depth.Load(int3(int2(at), 0)) > view.near / c.w) {
            float prev = last;
            [unroll] for (uint q = 1; q <= SPLIT; q++) {
                float m = lerp(last, s, float(q) / SPLIT);
                if (!behindWithin(mul(view.view_proj, float4(p + r * m, 1)), LOOSE)) {
                    prev = m;
                    continue;
                }
                float lo = prev;
                float hi = m;
                [unroll] for (uint j = 0; j < REFINE; j++) {
                    float mid = 0.5 * (lo + hi);
                    if (behindWithin(mul(view.view_proj, float4(p + r * mid, 1)), LOOSE)) hi = mid; else lo = mid;
                }
                float4 ch = mul(view.view_proj, float4(p + r * hi, 1));
                if (behindWithin(ch, TIGHT)) {
                    at = toPixel(ch);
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

[shader("fragment")]
float4 fs_main(VsOut input) : SV_Target {
    // Before any branch, as WGSL wants derivatives.
    float2 dx = ddx(input.world.xz);
    float2 dy = ddy(input.world.xz);
    int2 px = int2(input.position.xy);
    float scene_d = depth.Load(int3(px, 0));
    float3 p = input.world;
    float3 bg = scene.Load(int3(px, 0)).rgb;
    float source = smoothstep(0, 0.55, input.source);
    float3 eye = view.eye.xyz;
    if (scene_d > input.position.z) {
        // Something nearer than the water: a bank, wet where it stands just over the level near the water behind it.
        float3 q = worldAt(input.position.xy, scene_d);
        float h = q.y - p.y;
        float wet = source * (1 - smoothstep(0, WET_OVER, h)) * step(-WET_UNDER, h) * (1 - saturate(length(q.xz - p.xz) / WET_REACH)) * saturate(input.edge / EDGE_FADE);
        if (wet <= 0) discard;
        float3 vq = normalize(eye - q);
        float3 sheen = fresnelSchlick(saturate(vq.y), float3(0.02)) * skyDiffuse(reflect(-vq, float3(0, 1, 0)), false) * skyKept(q);
        return float4(lerp(bg, soaked(bg, q), wet) + SHEEN * wet * sheen, 1);
    }
    float3 v = normalize(eye - p);
    float3 bed = worldAt(input.position.xy, scene_d);
    float under = max(p.y - bed.y, 0);
    float shore = smoothstep(0, SHORE, under);
    float3 n = normalize(lerp(float3(0, 1, 0), rippleNormal(p, input.flow, dx, dy), shore));
    float n_dot_v = max(dot(n, v), 1e-3);
    float fresnel = fresnelSchlick(n_dot_v, float3(0.02)).x;

    // Refraction: the bed where the bent ray reaches the bed's depth, unless something there stands in front of the
    // water, then the bed straight behind.
    float3 bent = refract(-v, n, 1 / IOR);
    float2 bp = toPixel(mul(view.view_proj, float4(p + bent * (under / max(-bent.y, 0.05)), 1)));
    float3 through = bg;
    float path = length(bed - p);
    if (all(bp >= 0) && all(bp < view.size)) {
        float d = depth.Load(int3(int2(bp), 0));
        if (d <= input.position.z) {
            through = scene.SampleLevel(sky_sampler, bp / view.size, 0).rgb;
            path = length(worldAt(bp, d) - p);
        }
    }
    float4 p_clip = mul(sky.view_proj, float4(p, 1));
    float2 p_uv = float2(p_clip.x / p_clip.w * 0.5 + 0.5, 0.5 - p_clip.y / p_clip.w * 0.5);
    uint cascade;
    float3 sun = sky.sun_illuminance.rgb * sunVisibilityUv(p, float3(0, 1, 0), p_uv, cascade);
    float3 sky_up = skyIrradiance(float3(0, 1, 0));
    float3 gi_p = gi.on != 0 ? giAtUv(p, p_uv) : sky_up;
    // The sky's light fills the water from above: the sphere's mean is twice the level's irradiance over four pi.
    float3 light = sun + 2 * gi_p;

    float3 r = reflect(-v, n);
    r = normalize(float3(r.x, max(r.y, 0.02), r.z));
    // In shade a missing ray near the horizon is more likely to see a
    // bank than the open sky. Use the local indirect light as a diffuse proxy.
    float kept = gi.on != 0 ? giKept(gi_p, sky_up) : 1;
    // Ripple-filtered fallback reflections use the single cloud layer.
    float3 reflected = skyDiffuse(r, false) * kept;
    if (gi.on != 0) reflected = lerp(reflected, gi_p / PI, (1 - kept) * (1 - smoothstep(0.0, 0.45, r.y)));
    if (fresnel > TRACE_FRESNEL) {
        // At a screen edge use the local bank horizon and relight the
        // reflected canopy. A screen-space hit replaces this estimate.
        if (gi.inverse_world > 0) {
            float2 uv = p.xz * gi.inverse_world + 0.5;
            float4 h = horizons.SampleLevel(sky_sampler,uv,0);
            float2 sect = float2(r.x<0?h.y:h.x,r.z<0?h.w:h.z);
            float horizon = dot(sect,r.xz*r.xz)/max(1e-4,dot(r.xz,r.xz));
            float coverage = smoothstep(0.02,0.28,horizon) * (1-smoothstep(horizon-0.16,horizon+0.16,r.y));
            float3 bank = canopy_colour.SampleLevel(sky_sampler,uv+r.xz*(14*gi.inverse_world),1).rgb;
            reflected = lerp(reflected,bank*(gi_p+0.27*sun)/PI,coverage);
        }
        float3 hit;
        float fade;
        if (trace(p, r, gradientNoise(input.position.xy + 5.588238 * float(shadow.frame & 63)), hit, fade)) reflected = lerp(reflected, hit, fade);
    }
    float3 l = sky.sun_direction.xyz;
    float n_dot_l = dot(n, l);
    float3 glint = 0;
    if (n_dot_l > 0) {
        float3 h = normalize(v + l);
        glint = distributionGGX(saturate(dot(n, h)), GLINT_ALPHA) * visibilitySmithGGX(n_dot_v, n_dot_l, GLINT_ALPHA) * fresnelSchlick(saturate(dot(v, h)), float3(0.02)) * sun * n_dot_l;
    }
    // The bed's light already crossed the haze; the water's own is added through it once.
    float3 haze0 = applyHazeUv(0, p, p_uv);
    float3 colour = applyHazeUv(fresnel * reflected + glint + (1 - fresnel) * inScattered(water, path, light), p, p_uv) + (1 - fresnel) * transmittance(water, path) * ((through - haze0) * SOAKED);
    colour = lerp((bg - haze0) * SOAKED + haze0, colour, shore);
    // Responsive only where the ripples are resolved: past two pixels a wave they alias, and the history is what
    // averages them.
    float resolved = saturate(2 - 2 * max(length(dx), length(dy)) / SHORTEST);
    return float4(lerp(bg, colour, source), 1 + water.responsive * shore * resolved * source);
}
