// Vlachos 2010, "Water Flow in Portal 2"; McGuire and Mara 2014, "Efficient GPU Screen-Space Ray Tracing"; Sousa 2005, GPU
// Gems 2, "Generic Refraction Simulation"; Lagarde 2013, "Water drop 2a: dynamic rain and its effects".
import shared;
import sky;
import shadow;
import lighting;
import shading;
import watermedium;
import waterlight;
import seawaves;
import live;

ConstantBuffer<View> view;
ConstantBuffer<Water> water;
StructuredBuffer<float4> vertices;
Texture2D<float4> scene;
Texture2D<float> depth;
Texture2D<float4> ripples;
SamplerState ripple_sampler;

Texture2D<float4> horizons;
Texture2D<float4> canopy_colour;
ConstantBuffer<Live> live;
Texture2D<float4> live_shape;
Texture2D<float4> live_flow;

static const float TRACE_FRESNEL = 0.05;
static const float SHORE = 0.06;
static const float WET_UNDER = 0.05;
static const float WET_OVER = 0.25;
static const float WET_REACH = 3;
static const float SHEEN = 0.5;
static const float EDGE_FADE = 0.4;
static const float GLINT_ALPHA = 0.0049;
static const float2 TILES = float2(2.6, 0.75);
static const float2 AMPLITUDES = float2(0.65, 0.45);
static const float PERIOD = 1.6;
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

/// Vlachos 2010.
float3 rippleNormal(float3 p, float2 flow, float2 dx, float2 dy) {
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

[shader("fragment")]
float4 fs_main(VsOut input) : SV_Target {
    // Before any branch, as WGSL wants derivatives.
    float2 dx = ddx(input.world.xz);
    float2 dy = ddy(input.world.xz);
    if (input.world.y < live.map.z) discard;
    int2 px = int2(input.position.xy);
    float scene_d = depth.Load(int3(px, 0));
    float3 p = input.world;
    float3 bg = scene.Load(int3(px, 0)).rgb;
    float source = smoothstep(0, 0.55, input.source);
    float3 eye = view.eye.xyz;
    if (scene_d > input.position.z) {
        float3 q = worldAt(view, input.position.xy, scene_d);
        float h = q.y - p.y;
        float wet = source * (1 - smoothstep(0, WET_OVER, h)) * step(-WET_UNDER, h) * (1 - saturate(length(q.xz - p.xz) / WET_REACH)) * saturate(input.edge / EDGE_FADE);
        if (wet <= 0) discard;
        float3 vq = normalize(eye - q);
        float3 sheen = fresnelSchlick(saturate(vq.y), float3(0.02)) * skyDiffuse(reflect(-vq, float3(0, 1, 0)), false) * skyKept(q);
        return float4(lerp(bg, soaked(bg, q), wet) + SHEEN * wet * sheen, 1);
    }
    float3 v = normalize(eye - p);
    float3 bed = worldAt(view, input.position.xy, scene_d);
    float under = max(p.y - bed.y, 0);
    float shore = smoothstep(0, SHORE, under);
    float2 flow = input.flow;
    float2 rise = 0;
    float white = 0;
    float share = liveShare(live, p.xz);
    if (share > 0) {
        float2 at_live = liveUv(live, p.xz);
        float4 shape = live_shape.SampleLevel(sky_sampler, at_live, 0);
        flow = lerp(flow, live_flow.SampleLevel(sky_sampler, at_live, 0).rg, share);
        rise = share * shape.gb;
        white = share * shape.a;
    }
    float3 n = rippleNormal(p, flow, dx, dy);
    n = normalize(lerp(float3(0, 1, 0), normalize(float3(n.x / n.y - rise.x, 1, n.z / n.y - rise.y)), shore));
    float n_dot_v = max(dot(n, v), 1e-3);
    float fresnel = fresnelSchlick(n_dot_v, float3(0.02)).x;

    float path;
    float3 through = refracted(view, scene, depth, p, n, v, input.position.z, under, bed, bg, path);
    float4 p_clip = mul(sky.view_proj, float4(p, 1));
    float2 p_uv = float2(p_clip.x / p_clip.w * 0.5 + 0.5, 0.5 - p_clip.y / p_clip.w * 0.5);
    uint cascade;
    float3 sun = sky.sun_illuminance.rgb * sunVisibilityUv(p, float3(0, 1, 0), p_uv, cascade);
    float3 sky_up = skyIrradiance(float3(0, 1, 0));
    float3 gi_p = gi.on != 0 ? giAtUv(p, p_uv) : sky_up;
    float3 light = sun + 2 * gi_p;

    float3 r = reflect(-v, n);
    r = normalize(float3(r.x, max(r.y, 0.02), r.z));
    float kept = gi.on != 0 ? giKept(gi_p, sky_up) : 1;
    float3 reflected = skyDiffuse(r, false) * kept;
    if (gi.on != 0) reflected = lerp(reflected, gi_p / PI, (1 - kept) * (1 - smoothstep(0.0, 0.45, r.y)));
    if (fresnel > TRACE_FRESNEL) {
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
        if (trace(view, scene, depth, p, r, gradientNoise(input.position.xy + 5.588238 * float(shadow.frame & 63)), hit, fade)) reflected = lerp(reflected, hit, fade);
    }
    float3 l = sky.sun_direction.xyz;
    float n_dot_l = dot(n, l);
    float3 glint = 0;
    if (n_dot_l > 0) {
        float3 h = normalize(v + l);
        glint = distributionGGX(saturate(dot(n, h)), GLINT_ALPHA) * visibilitySmithGGX(n_dot_v, n_dot_l, GLINT_ALPHA) * fresnelSchlick(saturate(dot(v, h)), float3(0.02)) * sun * n_dot_l;
    }
    float4 air = airTo(p, p_uv);
    Foam foam = foamOn(p.xz, flow, water.time, white, max(length(dx), length(dy)));
    float3 surface = lerp(fresnel * reflected + glint + (1 - fresnel) * inScattered(water, path, light), foamLight(foam, n, l, sun, gi_p), foam.cover);
    float3 colour = seenThrough(air, surface) + (1 - foam.cover) * (1 - fresnel) * transmittance(water, path) * ((through - air.rgb) * SOAKED);
    colour = lerp((bg - air.rgb) * SOAKED + air.rgb, colour, shore);
    float resolved = saturate(2 - 2 * max(length(dx), length(dy)) / SHORTEST);
    return float4(lerp(bg, colour, source), 1 + water.responsive * shore * resolved * source);
}
