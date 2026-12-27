// Glass (src/render/glass.zig): drawn over the finished scene, a group of pieces that do not cover each other at a time,
// each group reading the picture with the ones behind it in. A piece shows what is behind it, bent and tinted, and what
// is before it mirrored: the scene where it is on screen, else the sky; and the sun's highlight. It casts no shadow.
import shared;
import sky;
import shadow;
import lighting;
import shading;
import waterlight;

struct Piece {
    float4 place; // xyz its position, w its scale
    float4 rotation;
    float4 colour; // rgb the share of light that gets through face on, w roughness
    float4 body; // x metres light goes through it, y its index of refraction, z 1 for a round solid
};

ConstantBuffer<View> view;
ConstantBuffer<Piece> piece;
Texture2D<float4> scene;
Texture2D<float> depth;

struct VsIn {
    float3 position : POSITION;
    float3 normal : NORMAL;
};

struct VsOut {
    float4 position : SV_Position;
    float3 world : POSITION;
    float3 normal : NORMAL;
};

[shader("vertex")]
VsOut vs_main(VsIn v) {
    VsOut o;
    o.world = piece.place.xyz + rotate(piece.rotation, v.position) * piece.place.w;
    o.position = projected(view.view_proj, view.eye.xyz, o.world);
    o.normal = rotate(piece.rotation, v.normal);
    return o;
}

static const uint BLUR = 12;

/// The picture round `at`, a pixel, over `radius` pixels, but for what stands nearer than `surface`.
float3 behind(float2 at, float radius, float surface, float angle) {
    if (radius < 0.75) return scene.SampleLevel(sky_sampler, at / view.size, 0).rgb;
    float3 sum = 0;
    float count = 0;
    for (uint i = 0; i < BLUR; i++) {
        float turn = angle + i * 2.399963;
        float2 p = clamp(at + radius * sqrt((i + 0.5) / BLUR) * float2(cos(turn), sin(turn)), 0.5, view.size - 0.5);
        if (depth.Load(int3(int2(p), 0)) > surface) continue;
        sum += scene.SampleLevel(sky_sampler, p / view.size, 0).rgb;
        count++;
    }
    return count > 0 ? sum / count : scene.SampleLevel(sky_sampler, at / view.size, 0).rgb;
}

[shader("fragment")]
float4 fs_main(VsOut input) : SV_Target {
    float2 pixel = input.position.xy;
    float surface = input.position.z;
    if (depth.Load(int3(int2(pixel), 0)) > surface) discard;
    float3 p = input.world;
    float3 v = normalize(view.eye.xyz - p);
    float3 n = normalize(input.normal);
    if (dot(n, v) < 0) n = normalize(n - 1.02 * dot(n, v) * v); // a smooth normal past the outline
    float nv = max(dot(n, v), 1e-3);
    float roughness = max(piece.colour.w, MIN_ROUGHNESS);
    float ior = piece.body.y;
    float f0 = (ior - 1) * (ior - 1) / ((ior + 1) * (ior + 1));
    float jitter = gradientNoise(pixel + 5.588238 * float(view.frame & 63));

    float3 bent = refract(-v, n, 1 / ior);
    float inside = max(-dot(bent, n), 0.2);
    bool round = piece.body.z > 0;
    // The way through a pane and through a ball.
    float through_length = round ? piece.body.x * inside : piece.body.x / inside;
    float3 leaves = p + bent * through_length;
    float2 at = toPixel(view, projected(view.view_proj, view.eye.xyz, leaves));
    if (any(at < 0) || any(at >= view.size) || depth.Load(int3(int2(at), 0)) > surface) at = pixel;
    // Rough glass spreads light by an angle: the wider the farther behind it things are.
    float far = view.near / max(depth.Load(int3(int2(at), 0)), 1e-6);
    float gap = 1 - saturate(view.near / surface / far);
    float3 through = behind(at, 0.35 * roughness * roughness * gap * view.proj_px * (piece.colour.w > 0 ? 1 : 0), surface, 2 * PI * jitter);
    if (round) {
        // Out of a pane light goes on as it came; out of a ball it is turned again by as much as on its way in.
        float3 out_way = 2 * dot(bent, -v) * bent + v;
        float3 met;
        float known;
        trace(view, scene, depth, leaves, out_way, jitter, met, known);
        through = lerp(skyBehind(out_way) * skyKept(p), met, known); // indoors there is no sky to see
    }
    through *= pow(max(piece.colour.rgb, 1e-3), through_length / max(piece.body.x, 1e-6));

    float3 r = reflect(-v, n);
    float3 mirrored;
    float fade;
    trace(view, scene, depth, p + n * 0.002, r, jitter, mirrored, fade);
    float3 sky_there = skyBehind(r);
    float3 open = min(sky_there, 40 * skyIrradiance(float3(0, 1, 0))) * skyKept(p); // the sun's own highlight is below
    mirrored = lerp(open, mirrored, fade * saturate(1 - 2 * roughness));
    // Both faces of a pane mirror: 2F / (1 + F).
    float f = f0 + (1 - f0) * pow(1 - nv, 5);
    f = 2 * f / (1 + f);

    float3 l = sky.sun_direction.xyz;
    float nl = dot(n, l);
    float3 shine = 0;
    if (nl > 0) {
        uint cascade;
        float seen = sunVisibility(p, n, cascade);
        float3 h = normalize(v + l);
        float alpha = roughness * roughness;
        shine = distributionGGX(saturate(dot(n, h)), alpha) * visibilitySmithGGX(nv, nl, alpha) * fresnelSchlick(saturate(dot(v, h)), f0) * nl * seen * sky.sun_illuminance.rgb;
    }
    // What is behind has the air before it in it already.
    float4 air = airTo(p);
    return float4(through * (1 - f) + seenThrough(float4(air.rgb * f, air.a), f * mirrored + shine), 1);
}
