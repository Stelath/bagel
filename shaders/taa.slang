// Temporal anti-aliasing and upsampling (Karis 2014, "High-Quality Temporal Supersampling"): one full-screen pass
// at the surface's size, after everything that draws the scene and before the tone pass, which reads what it writes.
// Each pixel takes the scene's sample nearest its centre (the scene may be smaller than the surface, and every frame
// is drawn with its projection moved within a pixel, src/render/taa.zig), finds where its surface was last frame from
// depth and the two cameras, reads the history there with a five-tap Catmull-Rom filter (Jimenez 2016, "Filmic
// SMAA"), clips it to the range of the sample's 3x3 neighbourhood in YCoCg, narrowed to its variance while the camera
// moves (Salvi 2016, "An Excursion in Temporal Supersampling"), and blends. Light is compressed by x / (1 + x) of its
// exposed luminance throughout, so the blend weights every sample by its inverse luminance (Karis 2014) and a lone
// glint does not flicker. Built again with WIND, which adds to the motion from depth how the wind moved the nearest
// surface since last frame, recomputed from its id (`windMotion`).
import shared;

/// Mirrored by `shared.Taa` in src/render/shared.zig.
struct Taa {
    float4x4 reproject; // an output pixel's (ndc x, ndc y, reversed depth, 1) to last frame's clip position, times the depth
    float2 jitter; // where each scene sample is drawn from its pixel's centre, in scene pixels, y down
    float2 scene_size;
    float2 size; // the surface's, which the history has
    float near;
    float exposure; // `Environment.exposureScale()` times `light_unit`, as the tone pass's
    float blend; // the current frame's weight, times exp(-sharpness d^2) for the sample's distance d from the pixel's centre in output pixels
    float accumulate; // but at least this: 1 / (frames since the cut), so a still camera's first frames weigh the same
    float sharpness;
    uint valid; // 0 for no history, 2 for history from the same view, 1 for another
    // Read by the variant with WIND:
    float4x4 from_screen; // an output pixel's (ndc x, ndc y, reversed depth, 1) to its world position, times the depth
    float4x4 last_view_proj; // last frame's, unjittered
    Wind wind; // this frame's and last frame's
    Wind last_wind;
};

ConstantBuffer<Taa> taa;
/// At least this of the current frame where the wind moves the surface.
static const float SWAY_BLEND = 0.25;
Texture2D<float4> scene; // this frame, linear scene-referred light
Texture2D<float> depth; // this frame's, reversed
Texture2D<float4> history; // last frame's output: rgb linear light, a its reversed depth
SamplerState history_sampler; // linear, clamped to the edges
#ifdef WIND
Texture2D<uint> ids; // the visibility pass's, at the scene's size
StructuredBuffer<Pair> draws;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Instance> instances;
StructuredBuffer<Material> materials;

/// How far the surface of the visibility pass's pixel `p`, at `ndc` and reversed depth `d`, was moved by the wind
/// last frame from where it is now, in last frame's clip space times the depth. The point's rest is found by one step
/// back along this frame's offset, which leaves it off by the branches' and leaves' few centimetres.
float4 windMotion(int2 p, float2 ndc, float d, out bool is_grass) {
    uint id = ids.Load(int3(p, 0));
    is_grass = (id == GRASS_ID);
    if (id >= VOXEL_BASE) return 0;
    Pair pair = draws[id >> 7];
    Instance inst = instances[pair.instance];
    if (windStrength(taa.wind, inst.position) <= 0 && windStrength(taa.last_wind, inst.position) <= 0) return 0;
    float4 r = materials[materialIndex(clusters[pair.cluster & CLUSTER_MASK])].wind;
    if (!any(r > 0)) return 0;
    float4 q = mul(taa.from_screen, float4(ndc, d, 1));
    float3 m = rotate(float4(-inst.rotation.xyz, inst.rotation.w), q.xyz / q.w - inst.position);
    WindAt a = windAt(taa.wind, inst.position);
    m -= rotate(float4(-inst.rotation.xyz, inst.rotation.w), windOffset(taa.wind, a, r, m));
    float3 moved = windOffset(taa.last_wind, windAt(taa.last_wind, inst.position), r, m) - windOffset(taa.wind, a, r, m);
    return mul(taa.last_view_proj, float4(moved * q.w, 0));
}
#endif

/// How far a surface's depth last frame may be from what was there, as a share: depth changes across a pixel on
/// ground seen at a grazing angle, and the history's depth is 16-bit.
static const float DEPTH_TOLERANCE = 0.1;
/// The history is clipped to the neighbourhood's colours, at most its mean plus and minus this many standard
/// deviations: `STILL_SIGMAS` while the camera stands still, so its converged edges are not pulled towards the 3x3 mean
/// (which blurs), and `CLIP_SIGMAS` while it moves.
static const float STILL_SIGMAS = 4;
static const float CLIP_SIGMAS = 1;

float luminance(float3 c) {
    return dot(c, float3(0.2126, 0.7152, 0.0722));
}

float3 compress(float3 c) {
    c = max(c, 0) * taa.exposure;
    return c / (1 + luminance(c));
}

float3 expand(float3 c) {
    c = max(c, 0);
    return c / (max(1 - luminance(c), 1e-3) * taa.exposure);
}

hfloat3 ycocg(hfloat3 c) {
    return hfloat3(
        dot(c, hfloat3(hfloat(0.25), hfloat(0.5), hfloat(0.25))),
        dot(c, hfloat3(hfloat(0.5), hfloat(0), hfloat(-0.5))),
        dot(c, hfloat3(hfloat(-0.25), hfloat(0.5), hfloat(-0.25)))
    );
}

float3 rgb(hfloat3 c) {
    return float3(c.x + c.y - c.z, c.x + c.z, c.x - c.y - c.z);
}

/// The history at `px` (history pixels, texel centres at .5), Catmull-Rom filtered from five bilinear taps: the
/// sixteen texels' corner taps carry little weight and are dropped.
float3 catmullRom(float2 px) {
    float2 t1 = floor(px - 0.5) + 0.5;
    float2 f = px - t1;
    float2 w0 = f * (-0.5 + f * (1 - 0.5 * f));
    float2 w1 = 1 + f * f * (-2.5 + 1.5 * f);
    float2 w2 = f * (0.5 + f * (2 - 1.5 * f));
    float2 w3 = f * f * (-0.5 + 0.5 * f);
    float2 w12 = w1 + w2;
    float2 inv_size = 1.0 / taa.size;
    float2 t0 = (t1 - 1) * inv_size;
    float2 t12 = (t1 + w2 / w12) * inv_size;
    float2 t3 = (t1 + 2) * inv_size;
    float4 c = history.SampleLevel(history_sampler, float2(t12.x, t0.y), 0) * (w12.x * w0.y)
             + history.SampleLevel(history_sampler, float2(t0.x, t12.y), 0) * (w0.x * w12.y)
             + history.SampleLevel(history_sampler, t12, 0) * (w12.x * w12.y)
             + history.SampleLevel(history_sampler, float2(t3.x, t12.y), 0) * (w3.x * w12.y)
             + history.SampleLevel(history_sampler, float2(t12.x, t3.y), 0) * (w12.x * w3.y);
    return c.rgb / (w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y);
}

/// `h` moved towards the box's centre until it is inside it.
hfloat3 clipToBox(hfloat3 h, hfloat3 low, hfloat3 high) {
    hfloat3 mean = (low + high) * hfloat(0.5);
    hfloat3 extent = (high - low) * hfloat(0.5);
    hfloat3 v = h - mean;
    hfloat3 units = abs(v) / max(extent, hfloat(1e-4));
    hfloat most = max(units.x, max(units.y, units.z));
    return most > hfloat(1) ? mean + v / most : h;
}

float historyDepth(int2 p) {
    return history.Load(int3(clamp(p, int2(0, 0), int2(taa.size) - 1), 0)).a;
}

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    float2 uv = position.xy / taa.size;
    // Scene sample i is drawn at i + 0.5 + jitter.
    float2 at = uv * taa.scene_size - taa.jitter;
    int2 last_texel = int2(taa.scene_size) - 1;
    int2 i = clamp(int2(floor(at)), int2(0, 0), last_texel);
    float2 offset = (float2(i) + 0.5 - at) * taa.size / taa.scene_size;
    hfloat3 m1 = hfloat3(0);
    hfloat3 m2 = hfloat3(0);
    hfloat3 low = hfloat3(1000);
    hfloat3 high = hfloat3(-1000);
    hfloat3 current = hfloat3(0);
    float own = 0;
    float nearest = 0;
#ifdef WIND
    int2 nearest_at = i;
#endif
    float responsive = 0;
    [unroll] for (int y = -1; y <= 1; y++) {
        [unroll] for (int x = -1; x <= 1; x++) {
            int3 p = int3(clamp(i + int2(x, y), int2(0, 0), last_texel), 0);
            float4 sc = scene.Load(p);
            hfloat3 c = ycocg(hfloat3(compress(sc.rgb)));
            float d = depth.Load(p);
            m1 += c;
            m2 += c * c;
            low = min(low, c);
            high = max(high, c);
            if (x == 0 && y == 0) {
                current = c;
                own = d;
                // The water (shaders/water.slang) writes an alpha over 1 where it moves: at least that much of this frame, so its
                // ripples do not smear (Unreal's responsive flag).
                responsive = saturate(sc.a - 1);
            }
            // The nearest surface around, so the edges of near things follow them (Karis 2014).
#ifdef WIND
            if (d > nearest) nearest_at = p.xy;
#endif
            nearest = max(nearest, d);
        }
    }
    hfloat3 mean = m1 * hfloat(1.0 / 9.0);
    hfloat3 sigma = sqrt(max(m2 * hfloat(1.0 / 9.0) - mean * mean, hfloat3(0)));
    hfloat3 result = current;
    // shortcut: motion from depth and the cameras alone holds for a static world, and the wind's is recomputed from the
    // id; moving objects need a motion vector per pixel (the visibility pass can write one).
    float4 last = mul(taa.reproject, float4(uv.x * 2 - 1, 1 - uv.y * 2, nearest, 1));
    float leafMotion = 0;
#ifdef WIND
    bool is_grass = false;
    float4 swaying = windMotion(nearest_at, float2(uv.x * 2 - 1, 1 - uv.y * 2), nearest, is_grass);
    if (is_grass && nearest > 0) {
        // A distant blade travels a fraction of a pixel. Keep more of its history than fluttering blades near the eye.
        float distance = taa.near / nearest;
        responsive = max(responsive, lerp(0.45, 0.13, smoothstep(5, 32, distance)));
    }
    if (last.w > 0 && last.w + swaying.w > 0 && any(swaying != 0)) {
        float2 shift = (last.xy + swaying.xy) / (last.w + swaying.w) - last.xy / last.w;
        leafMotion = length(shift * taa.size * 0.5);
        responsive = max(responsive, SWAY_BLEND);
    }
    last += swaying;
#endif
    float2 last_uv = float2(last.x / last.w * 0.5 + 0.5, 0.5 - last.y / last.w * 0.5);
    // Reduce repeated resampling blur during a pan. Stay inside the
    // neighbourhood bounds and preserve still-camera accumulation.
    float motion = 0;
    if (taa.valid == 1 && last.w > 0) {
        motion = length((last_uv - uv) * taa.size);
        responsive = max(responsive, 0.23 * smoothstep(0.5, 3, motion));
    }
    // A stationary camera can still see fast-moving leaves over bright sky.
    float flutter = smoothstep(0.28, 1.8, leafMotion);
    responsive = max(responsive, 0.34 * flutter);
    // Preserve accumulated light through a slow pan. Tighten the
    // neighbourhood continuously as reprojection moves across pixels.
    float speed = max(flutter, smoothstep(0, 2.5, motion));
    hfloat sigmas = hfloat(lerp(STILL_SIGMAS, CLIP_SIGMAS, speed));
    low = max(low, mean - sigmas * sigma);
    high = min(high, mean + sigmas * sigma);
    if (taa.valid != 0 && last.w > 0 && all(last_uv >= 0) && all(last_uv <= 1)) {
        float2 last_px = last_uv * taa.size;
        int2 t = int2(floor(last_px - 0.5));
        float farthest = min(min(historyDepth(t), historyDepth(t + int2(1, 0))), min(historyDepth(t + int2(0, 1)), historyDepth(t + int2(1, 1))));
        // Reversed depth last frame, had this surface been there: near / its w then.
        float expected = taa.near * nearest / last.w;
        // Disoccluded where something nearer stood there last frame.
        if (farthest <= expected * (1 + DEPTH_TOLERANCE) + 1e-7) {
            hfloat3 h = clipToBox(ycocg(hfloat3(compress(catmullRom(last_px)))), low, high);
            result = lerp(h, current, hfloat(max(max(taa.blend, responsive) * exp(-taa.sharpness * dot(offset, offset)), taa.accumulate)));
        }
    }
    return float4(expand(rgb(result)), own);
}
