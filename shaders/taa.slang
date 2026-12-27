// Temporal anti-aliasing and upsampling (Karis 2014, "High-Quality Temporal Supersampling"): one full-screen pass
// at the surface's size, after everything that draws the scene and before the tone pass, which reads what it writes.
// Each pixel takes the scene's sample nearest its centre (the scene may be smaller than the surface, and every frame
// is drawn with its projection moved within a pixel, src/render/taa.zig), finds where its surface was last frame from
// depth and the two cameras, reads the history there with a five-tap Catmull-Rom filter (Jimenez 2016, "Filmic
// SMAA"), clips it to the range of the sample's 3x3 neighbourhood in YCoCg, narrowed to its variance while the camera
// moves (Salvi 2016, "An Excursion in Temporal Supersampling"), and blends. Light is compressed by x / (1 + x) of its
// exposed luminance throughout, so the blend weights every sample by its inverse luminance (Karis 2014) and a lone
// glint does not flicker.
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
    float4x4 from_screen; // (ndc x, ndc y, reversed depth, 1) to the world position times the depth
    float4x4 last_view_proj;
    Wind wind; // now
    Wind last_wind; // last frame
};

ConstantBuffer<Taa> taa;
Texture2D<float4> scene; // this frame, linear scene-referred light
Texture2D<float> depth; // this frame's, reversed
Texture2D<float4> history; // last frame's output: rgb linear light, a its reversed depth
SamplerState history_sampler; // linear, clamped to the edges
Texture2D<uint> ids; // the visibility pass's
StructuredBuffer<Pair> draws;
StructuredBuffer<Instance> instances;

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

float3 ycocg(float3 c) {
    return float3(dot(c, float3(0.25, 0.5, 0.25)), dot(c, float3(0.5, 0, -0.5)), dot(c, float3(-0.25, 0.5, -0.25)));
}

float3 rgb(float3 c) {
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
    float2 t0 = (t1 - 1) / taa.size;
    float2 t12 = (t1 + w2 / w12) / taa.size;
    float2 t3 = (t1 + 2) / taa.size;
    float4 c = history.SampleLevel(history_sampler, float2(t12.x, t0.y), 0) * (w12.x * w0.y)
             + history.SampleLevel(history_sampler, float2(t0.x, t12.y), 0) * (w0.x * w12.y)
             + history.SampleLevel(history_sampler, t12, 0) * (w12.x * w12.y)
             + history.SampleLevel(history_sampler, float2(t3.x, t12.y), 0) * (w3.x * w12.y)
             + history.SampleLevel(history_sampler, float2(t12.x, t3.y), 0) * (w12.x * w3.y);
    return c.rgb / (w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y);
}

/// `h` moved towards the box's centre until it is inside it.
float3 clipToBox(float3 h, float3 low, float3 high) {
    float3 mean = (low + high) / 2;
    float3 extent = (high - low) / 2;
    float3 v = h - mean;
    float3 units = abs(v) / max(extent, 1e-6);
    float most = max(units.x, max(units.y, units.z));
    return most > 1 ? mean + v / most : h;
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
    float3 m1 = 0;
    float3 m2 = 0;
    float3 low = 1e9;
    float3 high = -1e9;
    float3 current = 0;
    float own = 0;
    float nearest = 0;
    int2 near_texel = i;
    // The water (shaders/water.slang) writes an alpha over 1 where it moves: at least that much of this frame, so its
    // ripples do not smear (Unreal's responsive flag).
    float responsive = saturate(scene.Load(int3(i, 0)).a - 1);
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            int3 p = int3(clamp(i + int2(x, y), int2(0, 0), last_texel), 0);
            float3 c = ycocg(compress(scene.Load(p).rgb));
            float d = depth.Load(p);
            if (d > nearest) near_texel = p.xy;
            m1 += c;
            m2 += c * c;
            low = min(low, c);
            high = max(high, c);
            if (x == 0 && y == 0) {
                current = c;
                own = d;
            }
            // The nearest surface around, so the edges of near things follow them (Karis 2014).
            nearest = max(nearest, d);
        }
    }
    float3 mean = m1 / 9;
    float3 sigma = sqrt(max(m2 / 9 - mean * mean, 0));
    float3 result = current;
    // Reproject the nearest sample, correcting for leaf deformation below.
    float4 last = mul(taa.reproject, float4(uv.x * 2 - 1, 1 - uv.y * 2, nearest, 1));
    float leafMotion = 0;
    if (nearest > 0 && (taa.wind.field.y > 0 || taa.last_wind.field.y > 0)) {
        // where the wind had the nearest surface last frame, recomputed from its id: its instance, and its point
        // without wind found from where it is now by one step back.
        uint id = ids.Load(int3(near_texel, 0));
        if (id == GRASS_ID) {
            // A distant blade travels a fraction of a pixel. Keep more
            // of its history than the fluttering blades next to the eye.
            float distance = taa.near / nearest;
            responsive = max(responsive, lerp(0.45, 0.13, smoothstep(5, 32, distance)));
        }
        if (id < VOXEL_BASE && (id >> 27) == (ALPHA_TESTED_LIST | TWO_SIDED_LIST)) {
            Instance inst = instances[draws[id >> 7].instance];
            float4 q = mul(taa.from_screen, float4(uv.x * 2 - 1, 1 - uv.y * 2, nearest, 1));
            float3 world = q.xyz / q.w;
            float4 qc = float4(-inst.rotation.xyz, inst.rotation.w);
            float3 local = rotate(qc, (world - inst.position) / inst.scale);
            float3 now = windOffset(taa.wind, inst, local, true);
            float3 rest = local - rotate(qc, now) / inst.scale;
            float3 moved = windOffset(taa.last_wind, inst, rest, true) - windOffset(taa.wind, inst, rest, true);
            float4 delta = mul(taa.last_view_proj, float4(moved * q.w, 0));
            if (last.w > 0 && last.w + delta.w > 0) {
                float2 shift = (last.xy + delta.xy) / (last.w + delta.w) - last.xy / last.w;
                leafMotion = length(shift * taa.size * 0.5);
            }
            last += delta;
        }
    }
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
    float sigmas = lerp(STILL_SIGMAS, CLIP_SIGMAS, speed);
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
            float3 h = clipToBox(ycocg(compress(catmullRom(last_px))), low, high);
            result = lerp(h, current, max(max(taa.blend, responsive) * exp(-taa.sharpness * dot(offset, offset)), taa.accumulate));
        }
    }
    return float4(expand(rgb(result)), own);
}
