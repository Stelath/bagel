// TRIAL (milestone 13, throwaway): the stream's water surface. Drawn after the opaque scene is shaded, into a copy of
// the scene target, reading the scene's colour and depth: a flow-mapped ripple normal (Vlachos 2010), reflection
// traced in screen space against the depth, falling back to the sky; refraction offset by the normal, absorbed with
// the path through the water (Beer-Lambert); a shore fade by depth; the sun's glint, shadowed; and a wet band on what
// stands just above the water inside the ribbon's footprint.
import shared;
import air;
import sky;
import shadow;
import lighting;

struct Water {
    float4 absorption; // per metre
    float4 scattering; // per metre
    float time;
    float strength;
    uint steps;
    uint flags;
    float near;
    float max_ray;
    float responsive;
    float _pad;
};

ConstantBuffer<View> view;
ConstantBuffer<Water> water;
StructuredBuffer<float4> verts;
Texture2D<float4> scene;
Texture2D<float> depth;
Texture2D<float4> ripples;
SamplerState ripple_sampler;

struct VsOut {
    float4 position : SV_Position;
    float3 world : WORLD;
    float4 flow : FLOW; // flow x and z in m/s, across (-1 to 1 at the half width), speed
    float edge : EDGE; // metres to the ribbon's edge
};

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID) {
    float4 a = verts[2 * vid];
    float4 b = verts[2 * vid + 1];
    VsOut o;
    o.world = a.xyz;
    o.flow = float4(a.w, b.x, b.y, b.z);
    o.edge = b.w;
    o.position = mul(view.view_proj, float4(a.xyz, 1));
    return o;
}

float3 worldAt(float2 pixel, float d) {
    float2 ndc = float2(pixel.x / view.size.x * 2 - 1, 1 - pixel.y / view.size.y * 2);
    float3 ray = view.ray_z.xyz + ndc.x * view.ray_x.xyz + ndc.y * view.ray_y.xyz;
    return view.eye.xyz + ray * (water.near / max(d, 1e-12));
}

float2 toPixel(float4 clip) {
    float2 ndc = clip.xy / clip.w;
    return float2((ndc.x * 0.5 + 0.5) * view.size.x, (0.5 - ndc.y * 0.5) * view.size.y);
}

/// skyRadiance without the sun's disc, which the glint carries.
float3 skyNoSun(float3 direction) {
    float l = length(direction.xz);
    float c = l > 1e-6 ? dot(direction.xz / l, sunAzimuth(sky.sun_direction.xyz)) : 1;
    float2 uv = skyViewUv(sky.ground_radius, sky.camera_radius, direction.y, c);
    float4 t = sky_tables.SampleLevel(sky_sampler, float2(uv.x, uv.y * SKY_VIEW_SIZE.y / SKY_SIZE.y), 0);
    return t.rgb * sky.top_illuminance + t.a * sky.ground_albedo.rgb / PI * skyIrradiance(float3(0, 1, 0));
}

/// The bed's light darkened as wet, its haze kept.
float3 haze0b(float3 c, float3 p) {
    float3 h = applyHaze(float3(0), p);
    return (c - h) * 0.6 + h;
}

float2 slopeAt(float2 uv) {
    return ripples.Sample(ripple_sampler, uv).rg * 2 - 1;
}

/// Two phases of the ripple map advected by the flow and blended by a triangle weight (Vlachos 2010), at two scales.
float3 rippleNormal(float3 p, float2 flow, float speed) {
    float noise = ripples.SampleLevel(ripple_sampler, p.xz * 0.017, 0).b;
    const float period = 1.6;
    float t0 = frac(water.time / period + noise);
    float t1 = frac(t0 + 0.5);
    float w0 = 1 - abs(2 * t0 - 1);
    float2 s = 0;
    [unroll] for (uint k = 0; k < 2; k++) {
        float tile = k == 0 ? 2.6 : 0.75;
        float amp = k == 0 ? 0.65 : 0.45;
        float2 uv = p.xz / tile + (k == 0 ? float2(0, 0) : float2(0.37, 0.71));
        float2 f = flow / tile * period * (k == 0 ? 1.0 : 1.3);
        s += amp * (slopeAt(uv - f * t0) * w0 + slopeAt(uv + 0.5 - f * t1) * (1 - w0));
    }
    s *= water.strength * (0.10 + 0.22 * speed);
    return normalize(float3(-s.x, 1, -s.y));
}

/// A screen-space trace from `p` along `r` against the depth: linear in screen space, steps squared so they are
/// finer near the start, then refined by bisection. True on a hit, with its colour and how much it counts.
bool trace(float3 p, float3 r, float jitter, out float3 colour, out float fade) {
    colour = 0;
    fade = 0;
    float4 c0 = mul(view.view_proj, float4(p, 1));
    float4 c1 = mul(view.view_proj, float4(p + r * water.max_ray, 1));
    if (c1.w < water.near) c1 = lerp(c0, c1, (c0.w - water.near) / (c0.w - c1.w) * 0.99);
    float2 s0 = toPixel(c0);
    float2 s1 = toPixel(c1);
    float k0 = 1 / c0.w;
    float k1 = 1 / c1.w;
    // Where the segment leaves the screen.
    float2 dir = s1 - s0;
    float tmax = 1;
    if (dir.x > 0) tmax = min(tmax, (view.size.x - 1 - s0.x) / dir.x);
    if (dir.x < 0) tmax = min(tmax, -s0.x / dir.x);
    if (dir.y > 0) tmax = min(tmax, (view.size.y - 1 - s0.y) / dir.y);
    if (dir.y < 0) tmax = min(tmax, -s0.y / dir.y);
    float last = 0;
    // About one step per 10 pixels of the segment on screen, up to `steps` (flag 256 always takes them all).
    uint n = (water.flags & 256) != 0 ? water.steps : clamp(uint(length(dir) * tmax / 10), 6u, water.steps);
    for (uint i = 1; i <= n; i++) {
        float u = (float(i) - jitter) / float(n);
        float t = u * u * tmax;
        float2 s = lerp(s0, s1, t);
        float k = lerp(k0, k1, t);
        float scene_d = depth.Load(int3(int2(s), 0));
        if (scene_d > water.near * k) {
            float zs = water.near / scene_d;
            float zr = 1 / k;
            if (zr - zs < max(0.4, 0.06 * zs)) {
                float lo = last;
                float hi = t;
                [unroll] for (uint j = 0; j < 5; j++) {
                    float m = 0.5 * (lo + hi);
                    float2 sm = lerp(s0, s1, m);
                    if (depth.Load(int3(int2(sm), 0)) > water.near * lerp(k0, k1, m)) hi = m; else lo = m;
                }
                float2 sh = lerp(s0, s1, hi);
                colour = scene.SampleLevel(sky_sampler, sh / view.size, 0).rgb;
                float edge = min(min(sh.x, view.size.x - sh.x), min(sh.y, view.size.y - sh.y)) / (0.05 * view.size.y);
                fade = saturate(edge) * saturate((1 - u) / 0.15 + 0.0);
                return true;
            }
        }
        last = t;
    }
    return false;
}

[shader("fragment")]
float4 fs_main(VsOut input) : SV_Target {
    int2 px = int2(input.position.xy);
    float scene_d = depth.Load(int3(px, 0));
    float water_d = input.position.z;
    float3 p = input.world;
    float level = p.y;
    float3 bg = scene.Load(int3(px, 0)).rgb;
    float3 eye = view.eye.xyz;
    if (scene_d > water_d * 1.00001) {
        // Something stands in front of the water: wet if it is just above it, close by.
        if ((water.flags & 2) != 0) discard;
        float3 q = worldAt(input.position.xy, scene_d);
        float h = q.y - level;
        float close = 1 - saturate(length(q.xz - p.xz) / 3);
        float wet = (1 - smoothstep(0.0, 0.25, h)) * step(-0.05, h) * close * saturate(input.edge / 0.4);
        if (wet <= 0) discard;
        float3 vq = normalize(eye - q);
        float f = 0.02 + 0.98 * pow(1 - saturate(vq.y), 5);
        float3 sheen = f * skyNoSun(reflect(-vq, float3(0, 1, 0)));
        return float4(lerp(bg, haze0b(bg, q), wet) + sheen * (0.5 * wet), 1);
    }
    float3 v = normalize(eye - p);
    float3 bed = worldAt(input.position.xy, scene_d);
    float vdepth = max(level - bed.y, 0);
    float shore = smoothstep(0.0, 0.06, vdepth);
    if ((water.flags & 16) != 0) return float4(1000, 0, 0, 1);
    float3 n = (water.flags & 8) != 0 ? float3(0, 1, 0) : rippleNormal(p, input.flow.xy, input.flow.w);
    n = normalize(lerp(float3(0, 1, 0), n, 0.3 + 0.7 * shore));
    float n_dot_v = max(dot(n, v), 1e-3);
    float fresnel = 0.02 + 0.98 * pow(1 - n_dot_v, 5);

    // Refraction: the bed where the bent ray meets the bed's height, unless that pixel shows something in front.
    float3 tdir = refract(-v, n, 1 / 1.33);
    float3 b = p + tdir * (vdepth / max(-tdir.y, 0.05));
    float2 bp = toPixel(mul(view.view_proj, float4(b, 1)));
    float3 refr = bg;
    float path = length(bed - p);
    if (all(bp >= 0) && all(bp < view.size)) {
        float rd = depth.Load(int3(int2(bp), 0));
        if (rd <= water_d) {
            refr = scene.SampleLevel(sky_sampler, bp / view.size, 0).rgb;
            path = length(worldAt(bp, rd) - p);
        }
    }
    if ((water.flags & 4) != 0) return float4(refr, 1);
    // A submerged surface is as dark as a soaked one (Lagarde 2013): the bed was shaded dry.
    refr = haze0b(refr, p) ;
    float3 sigma_t = water.absorption.rgb + water.scattering.rgb;
    float3 trans = exp(-sigma_t * path);
    uint cascade;
    float vis = sunVisibility(p, float3(0, 1, 0), cascade);
    float3 sun = sky.sun_illuminance.rgb * vis;
    float3 inscatter = water.scattering.rgb / sigma_t * (1 - trans) * (sun * saturate(sky.sun_direction.y) + skyIrradiance(float3(0, 1, 0))) / PI;

    float3 r = reflect(-v, n);
    r.y = max(r.y, 0.02);
    r = normalize(r);
    float3 refl = skyNoSun(r);
    // Where the reflection is faint, the sky stands in for the trace (flag 64 turns this off).
    if ((water.flags & 1) == 0 && (fresnel > 0.05 || (water.flags & 64) != 0)) {
        float3 hit;
        float fade;
        float jitter = gradientNoise(input.position.xy + 5.588238 * float(shadow.frame & 63));
        if (trace(p, r, jitter, hit, fade)) refl = lerp(refl, hit, fade);
    }
    float3 l = sky.sun_direction.xyz;
    float3 glint = 0;
    float n_dot_l = dot(n, l);
    if (n_dot_l > 0) {
        float3 hv = normalize(v + l);
        float alpha = 0.07 * 0.07;
        glint = distributionGGX(saturate(dot(n, hv)), alpha) * visibilitySmithGGX(n_dot_v, n_dot_l, alpha) * fresnelSchlick(saturate(dot(v, hv)), float3(0.02)) * sun * n_dot_l;
    }
    // The bed's colour already carries its haze; the haze is added once, for the surface's own light.
    float3 haze0 = applyHaze(float3(0), p);
    float3 colour = applyHaze(fresnel * refl + glint + (1 - fresnel) * inscatter, p) + (1 - fresnel) * trans * (refr - haze0);
    // At the shore the water thins to a wet bed, as dark as the wet band beyond it.
    colour = lerp(haze0b(bg, p), colour, shore);
    return float4(colour, 1 + water.responsive * shore);
}
