// Karis 2014, "High-Quality Temporal Supersampling"; Jimenez 2016, "Filmic SMAA"; Salvi 2016, "An Excursion in Temporal
// Supersampling"; the wider filter is held to four texels as in AMD's FSR 2.
import shared;

struct Taa {
    float4x4 reproject;
    float2 jitter;
    float2 scene_size;
    float2 size;
    float near;
    float exposure;
    float blend;
    float accumulate;
    float sharpness;
    uint valid;
    float4x4 from_screen;
    float4x4 last_view_proj;
    Wind wind;
    Wind last_wind;
    uint4 motion_count;
    float4 water;
    float4 went;
    float4 ball_turn;
    float4 ball;
};

ConstantBuffer<Taa> taa;

static float3 came_from;

float3 wayTo(float2 ndc) {
    float wide = wideOf(taa.last_view_proj);
    float3 across = mul(taa.from_screen, float4(ndc, 0, 0)).xyz, ahead = mul(taa.from_screen, float4(0, 0, 0, 1)).xyz;
    return lensRay(wide, ahead / taa.near, (ahead + across) / taa.near) * taa.near;
}

float4 came(float2 ndc, float d) {
    float r = taa.ball.x;
    if (d <= 0 && r != 0) {
        came_from = normalize(wayTo(ndc));
        float up = r * came_from.y;
        float over = (r - taa.ball.y) * (r + taa.ball.y);
        float root = up * up - over;
        float t = root > 0 ? (over > 0 ? -up - sqrt(root) : sqrt(root) - up) : -up;
        if (t > 0 && r * r - up * up < taa.ball.z * taa.ball.z) {
            float3 p = float3(0, r, 0) + t * came_from;
            float3 q = taa.ball_turn.xyz;
            came_from = t * came_from + 2 * cross(q, cross(q, p) + taa.ball_turn.w * p) + float3(0, taa.ball.w, 0);
        }
    } else {
        if (wideOf(taa.last_view_proj) == 0) return mul(taa.reproject, float4(ndc, d, 1));
        came_from = wayTo(ndc) + taa.went.xyz * d;
    }
    return throughLens(taa.last_view_proj, mul(taa.last_view_proj, float4(came_from, 0)), came_from);
}

float4 besides(float3 shift) {
    float4 clip = mul(taa.last_view_proj, float4(shift, 0));
    if (wideOf(taa.last_view_proj) == 0) return clip;
    float3 to = came_from + shift;
    return throughLens(taa.last_view_proj, mul(taa.last_view_proj, float4(to, 0)), to) - throughLens(taa.last_view_proj, mul(taa.last_view_proj, float4(came_from, 0)), came_from);
}
/// The steady gain a has a^2 / (1 - a) = 0.05 (Kalman 1960).
static const float SWAY_BLEND = 0.2;
static const float SWAY_FULL = 0.2;
static const float SLOW = 0.6;
Texture2D<float4> scene;
Texture2D<float> depth;
#if !defined(MOTION) && !defined(SWAY)
Texture2D<float4> history;
SamplerState history_sampler;
#endif
#ifdef SWAY
Texture2D<uint> ids;
#ifdef FAR
StructuredBuffer<Instance> instances;
StructuredBuffer<uint> far_list;
StructuredBuffer<uint4> voxels;
#else
StructuredBuffer<Pair> draws;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Instance> instances;
StructuredBuffer<Material> materials;
StructuredBuffer<uint4> blades;
StructuredBuffer<Vertex> wind_vertices;
StructuredBuffer<uint> wind_indices;
StructuredBuffer<Motion> objects;
#endif
#elif defined(WIND)
Texture2D<float4> sway;

float4 swayOf(int2 p) {
    return taa.motion_count.x > 0 || taa.wind.field.y > 0 || taa.last_wind.field.y > 0 ? sway.Load(int3(p, 0)) : 0;
}

float4 swayedTo(float4 last, float4 swayed) {
    if (last.w <= 0) return last;
    float w = last.w * (1 + swayed.z);
    return float4((last.xy / last.w + swayed.xy * 2 / taa.size) * w, last.z, w);
}
#endif
#ifdef WIND
Texture2D<float4> live_flow;

float4 fellFrom(int2 p, float d) {
    return besides(-live_flow.Load(int3(p / 2, 0)).yzw * d);
}

#endif

#ifdef SWAY
bool crawls(float4 r, float h, float d) {
    float speed = windSpeed(max(taa.wind.field.y, taa.last_wind.field.y), r, max(h, 0));
    float seconds = frac(taa.wind.drift.z - taa.last_wind.drift.z + 1) * 64;
    float focal = length(taa.last_view_proj[1].xyz) * taa.size.y * 0.5;
    return speed * seconds * focal * d < SLOW * taa.near;
}

#ifdef FAR
float4 windMotion(int2 p, float2 ndc, float d, out bool is_grass) {
    is_grass = false;
    uint id = ids.Load(int3(p, 0));
    if (d <= 0 || id < VOXEL_BASE || id == NO_ID || id == TERRAIN_ID || id == CANOPY_ID || isGrass(id)) discard;
    Splat s = splatOf(far_list, voxels, id - VOXEL_BASE);
    Instance inst = instances[s.instance];
    uint at = voxels[taa.motion_count.z + s.record / 4][s.record % 4];
    if (crawls(float4(s.level.wind.xzw, 0), voxelCentre(s.level, inst, at).y - inst.position.y, d)) discard;
    return besides((voxelIn(taa.last_wind, instances, s.instance, s.level, inst, at) - voxelIn(taa.wind, instances, s.instance, s.level, inst, at)) * d);
}
#else
float4 windMotion(int2 p, float2 ndc, float d, out bool is_grass) {
    uint id = ids.Load(int3(p, 0));
    is_grass = isGrass(id);
    if (d <= 0) return 0;
    float4 q = mul(taa.from_screen, float4(ndc, 0, 1));
    if (wideOf(taa.last_view_proj) != 0) q.xyz = wayTo(ndc);
    float3 eye = mul(taa.from_screen,float4(0,0,1,0)).xyz;
    if (taa.motion_count.x > 0) {
        float marker = scene.Load(int3(p,0)).a;
        if (marker <= 0) {
            is_grass = false;
            if (marker == 0) return 0;
            uint index = findMotion(objects, taa.motion_count.x, 0x80000000u | uint(-marker-1));
            if (index == taa.motion_count.x) return 0;
            Motion obj = objects[index];
            float3 rel = q.xyz/d - (obj.current.position-eye);
            float4 rot = obj.current.rotation;
            float3 model = rotate(float4(-rot.xyz,rot.w),rel)/obj.current.scale;
            float3 delta = (obj.previous.position-obj.current.position) + rotate(obj.previous.rotation,model)*obj.previous.scale - rel;
            return besides(delta*d);
        }
    }
    if (is_grass) {
        uint4 blade = blades[id & 0xfffff];
        float angle = bladeAngle(blade.w);
        float2 rest = float2(cos(angle), sin(angle)) * bladeBend(blade);
        float2 now = taa.wind.field.xz * (float(blade.w >> 24) / 255 * GRASS_SWAY);
        float2 old = taa.last_wind.field.xz * (float(grassSway(taa.last_wind, blade)) / 255 * GRASS_SWAY);
        float weight = float((id >> 20) & 63) / 63 * bladeHeight(blade.w);
        float3 offset = (bladeTip(rest, old) - bladeTip(rest, now)) * weight;
        return besides(offset * d);
    }
    if (id >= VOXEL_BASE) return 0;
    Pair pair = draws[id >> 7];
    Instance inst = instances[pair.instance];
    uint index = findMotion(objects, taa.motion_count.x, pair.instance);
    bool movedInstance = index != taa.motion_count.x;
    Instance previous = inst;
    if (movedInstance) previous = objects[index].previous;
    if (!movedInstance && taa.wind.field.y <= 0 && taa.last_wind.field.y <= 0) return 0;
    float4 r = materials[materialIndex(clusters[pair.cluster & CLUSTER_MASK])].wind;
    if (!movedInstance && !any(r > 0)) return 0;
    float3 at = q.xyz / max(d, 1e-12) - (inst.position - eye);
    if (!movedInstance && crawls(r, at.y, d)) return 0;
    WindAt now = windStood(taa.wind, instances, pair.instance, r.x);
    WindAt old = windStood(taa.last_wind, instances, pair.instance, r.x);
    if (movedInstance) old = windAt(taa.last_wind, previous.position, r.x);
    Cluster cl = clusters[pair.cluster & CLUSTER_MASK];
    Feet feet = feetOf(cl, wind_vertices[wind_indices[cl.index_offset + (id & 127) * 3]].joints);
    WindJoint turns = windJoint(taa.wind, instances, now, r, inst.rotation, inst.scale, feet);
    float3 rest = at;
    for (int k = 0; k < 2; k++) rest = at - windOffsetAt(taa.wind, now, r, turns, rest);
    float3 was = rest;
    if (movedInstance) was = rotate(previous.rotation, rotate(float4(-inst.rotation.xyz, inst.rotation.w), rest)) * (previous.scale / inst.scale);
    if (movedInstance && objects[index].key.y != 0) {
        uint first = clusters[pair.cluster & CLUSTER_MASK].index_offset + (id & 127) * 3;
        float3 back = 0;
        for (int k = 0; k < 3; k++) back += wayBack(wind_vertices[wind_indices[first + k]]) / 3;
        was += rotate(previous.rotation, back) * previous.scale;
    }
    float3 moved = (previous.position - inst.position) + (was - rest)
                 + windOffsetAt(taa.last_wind, old, r, windJoint(taa.last_wind, instances, old, r, previous.rotation, previous.scale, feet), was)
                 - windOffsetAt(taa.wind, now, r, turns, rest);
    return besides(moved * d);
}
#endif
#endif

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

#ifdef SWAY
[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    int2 p = int2(position.xy);
    float2 ndc = (position.xy + taa.jitter) / taa.scene_size * float2(2, -2) + float2(-1, 1);
    float d = depth.Load(int3(p, 0));
    float4 last = came(ndc, d);
    bool grass;
    float4 way = windMotion(p, ndc, d, grass);
    if (last.w <= 0) return float4(0, 0, 0, grass ? 1 : 0);
    float w = last.w + way.w;
    float2 shift = w > 0 ? (last.xy + way.xy) / w - last.xy / last.w : 0;
    return float4(shift * taa.size * 0.5, max(way.w / last.w, -1), grass ? 1 : 0);
}
#elif defined(MOTION)
[shader("fragment")]
float2 fs_main(float4 position : SV_Position) : SV_Target {
    if (taa.valid == 0 && taa.motion_count.y == 0) return 0;
    int2 p = int2(position.xy);
    float2 uv = (position.xy + taa.jitter) / taa.scene_size;
    float2 ndc = uv * float2(2,-2) + float2(-1,1);
    float d = depth.Load(int3(p,0));
    float4 last = came(ndc, d);
    if (d > 0) last = swayedTo(last, swayOf(p));
    if (taa.water.w < 0) last += fellFrom(p,d);
    if (last.w <= 1e-6) return 0;
    return clamp((last.xy / last.w - ndc) * float2(0.5,-0.5) * taa.scene_size, -taa.scene_size, taa.scene_size);
}
#else
static const float DEPTH_TOLERANCE = 0.1;
static const float STILL_SIGMAS = 4;
static const float CLIP_SIGMAS = 2;
static const float STILL_BLEND = 0.05;
/// As AMD's FSR 2 for thin ridges.
static const float SETTLED_BLEND = 0.02;
/// Yang and others 2009, "Amortized Supersampling".
static const float MOVING_BLEND = 0.12;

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

float3 lanczos(float2 px) {
    float2 t1 = floor(px - 0.5) + 0.5;
    float2 f = clamp(px - t1, 0.001, 0.999);
    float2 s = sin(f * (PI / 3)), c = cos(f * (PI / 3));
    float2 less = 0.8660254 * c - 0.5 * s, more = 0.8660254 * c + 0.5 * s;
    float2 near0 = s / (f * f), near1 = less / ((1 - f) * (1 - f)), near = near0 + near1;
    float2 at = t1 + near1 / near, inv_size = 1.0 / taa.size;
    float2 far[4] = { t1 - 2, t1 - 1, t1 + 2, t1 + 3 };
    float2 w[4] = { less / ((2 + f) * (2 + f)), -more / ((1 + f) * (1 + f)), -more / ((2 - f) * (2 - f)), s / ((3 - f) * (3 - f)) };
    float4 sum = float4(history.SampleLevel(history_sampler, at * inv_size, 0).rgb, 1) * (near.x * near.y);
    [unroll] for (int i = 0; i < 4; i++) {
        sum += float4(history.SampleLevel(history_sampler, float2(far[i].x, at.y) * inv_size, 0).rgb, 1) * (w[i].x * near.y);
        sum += float4(history.SampleLevel(history_sampler, float2(at.x, far[i].y) * inv_size, 0).rgb, 1) * (near.x * w[i].y);
        int2 corner = 1 + int2(i & 1, i >> 1);
        float2 there = float2(far[corner.x].x, far[corner.y].y) * inv_size;
        sum += float4(history.SampleLevel(history_sampler, there, 0).rgb, 1) * (w[corner.x].x * w[corner.y].y);
    }
    return sum.rgb / sum.w;
}

hfloat3 clipToBox(hfloat3 h, hfloat3 low, hfloat3 high) {
    hfloat3 mean = (low + high) * hfloat(0.5);
    hfloat3 extent = (high - low) * hfloat(0.5);
    hfloat3 v = h - mean;
    hfloat3 units = abs(v) / max(extent, hfloat(1e-4));
    hfloat most = max(units.x, max(units.y, units.z));
    return most > hfloat(1) ? mean + v / most : h;
}

float packHistory(float depthValue, float age) {
    float code = depthValue > 0 ? clamp(1 + log2(depthValue) / 24, 0.001, 0.999) : 0;
    return exp2(round(age) - 6) * (1 + code);
}

float2 unpackHistory(float alpha) {
    float power = floor(log2(max(alpha, 0.03125)));
    float code = alpha * exp2(-power) - 1;
    return float2(code > 0 ? exp2(24 * (code - 1)) : 0, power + 6);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    float2 uv = position.xy / taa.size;
    float2 at = uv * taa.scene_size - taa.jitter;
    int2 last_texel = int2(taa.scene_size) - 1;
    int2 i = clamp(int2(floor(at)), int2(0, 0), last_texel);
    float2 offset = (float2(i) + 0.5 - at) * taa.size / taa.scene_size;
    float apart = dot(offset, offset);
    hfloat3 m1 = hfloat3(0);
    hfloat3 m2 = hfloat3(0);
    hfloat3 low = hfloat3(1000);
    hfloat3 high = hfloat3(-1000);
    hfloat3 current = hfloat3(0);
    hfloat3 filtered = hfloat3(0);
    float own = 0;
    float nearest = 0, farthest_around = 1;
#ifdef WIND
    int2 nearest_at = i;
#endif
    float responsive = 0;
    float blurred = 0;
    float hairs = 0, lost = 0;
    [unroll] for (int y = -1; y <= 1; y++) {
        [unroll] for (int x = -1; x <= 1; x++) {
            int3 p = int3(clamp(i + int2(x, y), int2(0, 0), last_texel), 0);
            float4 sc = scene.Load(p);
            hfloat3 c = ycocg(hfloat3(compress(sc.rgb)));
            float d = depth.Load(p);
            float2 w = saturate(1 - abs(float2(i + int2(x,y)) + 0.5 - at));
            filtered += c * hfloat(w.x * w.y);
            m1 += c;
            m2 += c * c;
            low = min(low, c);
            high = max(high, c);
            if (sc.a > 0.5 && sc.a < 1) {
                hairs += 1.0 / 9;
                lost += saturate((0.95 - sc.a) / 0.4) / 9;
            }
            if (x == 0 && y == 0) {
                current = c;
                own = d;
                // Unreal's responsive flag.
                responsive = saturate(sc.a - 1);
                blurred = saturate(sc.a - 2);
                if (sc.a > 2) {
                    responsive = blurred;
                    apart *= 1 - blurred;
                } else {
                    blurred = saturate(2 * responsive);
                    apart = lerp(apart, 0.32, blurred);
                }
            }
            // Karis 2014.
#ifdef WIND
            if (d > nearest) nearest_at = p.xy;
#endif
            nearest = max(nearest, d);
            farthest_around = min(farthest_around, d);
        }
    }
    if (nearest < own * 1.05) nearest = own;
    hfloat3 mean = m1 * hfloat(1.0 / 9.0);
    hfloat3 sigma = sqrt(max(m2 * hfloat(1.0 / 9.0) - mean * mean, hfloat3(0)));
    hfloat3 result = taa.valid == 0 ? current : mean;
    float age = 1;
    float4 last = came(float2(uv.x * 2 - 1, 1 - uv.y * 2), nearest);
    float leafMotion = 0;
#ifdef WIND
    bool wet = responsive > 0;
    float4 swayed = swayOf(nearest_at);
    float4 stood = swayedTo(last, swayed);
    if (swayed.w > 0 && nearest > 0) {
        float distance = taa.near / nearest;
        responsive = max(responsive, lerp(0.18, 0.1, smoothstep(5, 32, distance)));
    }
    if (last.w > 0 && any(swayed.xyz != 0)) {
        leafMotion = length(swayed.xy);
        responsive = max(responsive, SWAY_BLEND * saturate(leafMotion / SWAY_FULL));
    }
    if (wet && taa.water.w > 0) {
        float3 at_water = mul(taa.from_screen, float4(uv.x * 2 - 1, 1 - uv.y * 2, own, 1)).xyz / own;
        float2 in_window = (at_water.xz - taa.water.xy) * taa.water.z;
        if (all(in_window > 0.04) && all(in_window < 0.96)) {
            float2 flow = live_flow.SampleLevel(history_sampler, in_window, 0).rg * taa.water.w;
            stood = last + besides(float3(-flow.x, 0, -flow.y) * own);
            leafMotion = length((stood.xy / stood.w - last.xy / last.w) * taa.size * 0.5);
        }
    }
    if (wet && taa.water.w < 0) {
        stood = last + fellFrom(i, own);
        leafMotion = length((stood.xy / stood.w - last.xy / last.w) * taa.size * 0.5);
    }
    last = stood;
#endif
    float2 last_uv = float2(last.x / last.w * 0.5 + 0.5, 0.5 - last.y / last.w * 0.5);
    float motion = 0, goes = 0;
    if (taa.valid == 1 && last.w > 0) {
        motion = length((last_uv - uv) * taa.size);
        goes = smoothstep(0, 0.25, motion);
        responsive = max(responsive, MOVING_BLEND * goes);
    }
    float flutter = smoothstep(0.28, 1.8, leafMotion);
    responsive = max(responsive, 0.34 * flutter);
    float speed = max(flutter, smoothstep(0, 2.5, motion));
    current = lerp(current, filtered, hfloat((taa.sharpness > 0 ? 0.72 : nearest > farthest_around * 1.05 ? 0.46 : 0) * smoothstep(0, 1.2, motion)));
    current = lerp(current, filtered, hfloat(blurred));
    float strands = smoothstep(0, 0.3, hairs) * max(lost / max(hairs, 0.1), smoothstep(0, 0.3, max(motion, leafMotion)));
    current = lerp(current, mean, hfloat(0.75 * strands));
    hfloat sigmas = hfloat(lerp(lerp(STILL_SIGMAS, CLIP_SIGMAS, speed), 2.5, strands));
    const bool moves = max(motion, leafMotion) > 0.05;
    low = moves ? mean - sigmas * sigma : max(low, mean - sigmas * sigma);
    high = moves ? mean + sigmas * sigma : min(high, mean + sigmas * sigma);
    const bool still = taa.valid > 1;
    if (taa.valid != 0 && last.w > 0 && all(last_uv >= 0) && all(last_uv <= 1)) {
        float2 last_px = last_uv * taa.size;
        int2 t = int2(floor(last_px - 0.5));
        float expected = taa.near * nearest / last.w;
        float2 f = frac(last_px - 0.5);
        float3 matched = 0;
        float confidence = 0, samples = 0;
        float farthest = 1;
        float known = 0;
        hfloat3 least = hfloat3(1000);
        hfloat3 most = hfloat3(-1000);
        [unroll] for (int k = 0; k < 4; ++k) {
            int2 o = int2(k & 1, k >> 1);
            float4 tap = history.Load(int3(clamp(t + o, int2(0), int2(taa.size) - 1), 0));
            float2 meta = unpackHistory(tap.a);
            farthest = min(farthest, meta.x);
            float w = (o.x == 0 ? 1-f.x : f.x) * (o.y == 0 ? 1-f.y : f.y);
            w *= 1 - smoothstep(0.04, 0.16, abs(meta.x - expected) / max(expected, 1e-7));
            confidence += w;
            samples += w * meta.y;
            matched += w * tap.rgb;
            hfloat3 c = ycocg(hfloat3(compress(tap.rgb)));
            known += float(c.x) / 4;
            least = min(least, c);
            most = max(most, c);
        }
        if ((still && leafMotion < 0.05) || strands > 0.5 || farthest <= expected * (1 + DEPTH_TOLERANCE) + 1e-7) {
            bool moved = motion > 0 || leafMotion > 0;
            float3 prev = lerp(moved ? lanczos(last_px) : catmullRom(last_px), matched/max(0.001,confidence),
                               0.22 * speed * smoothstep(0.12,0.6,confidence) * (1-confidence));
            hfloat3 raw = ycocg(hfloat3(compress(prev)));
            if (moved) raw = clamp(raw, least, most);
            hfloat3 uneven = (most - least) * hfloat(still ? (1 - 0.75 * speed) * smoothstep(1, 5, samples / max(confidence, 0.001)) : 0);
            hfloat3 h = clipToBox(raw, low - uneven, high + uneven);
            float change = smoothstep(1.1, 3.2, abs(float(raw.x-mean.x))/(0.04+2.5*float(sigma.x)));
            age = min(lerp(12, 1 / MOVING_BLEND, goes), 1 + samples / max(confidence,0.001) * (1 - 0.65*change));
            float local = max(speed,change) * smoothstep(0.55,0.98,confidence) * saturate(1 - 3*float(sigma.x));
            float weight = taa.blend;
            if (still) {
                float drift = abs(float(mean.x) - known) / (0.01 + 0.5 * float(sigma.x));
                float settled = clamp(1.0 / float(taa.valid + 3), SETTLED_BLEND, taa.blend);
                weight = lerp(lerp(settled, STILL_BLEND, smoothstep(1, 2, drift)), taa.blend, smoothstep(0, 0.5, leafMotion));
            }
            responsive = max(responsive, lerp(weight, max(weight, min(0.24, 1 / age)), local));
            float lighting = abs(float(h.x-current.x)) / (0.025 + 2.5*float(sigma.x));
            responsive = max(responsive, 0.26*smoothstep(1.0,2.5,lighting));
            responsive = lerp(responsive, min(responsive, 0.09), strands);
            result = lerp(h, current, hfloat(max(responsive * exp(-taa.sharpness * apart), taa.accumulate)));
            age = lerp(age, 1, flutter);
        }
    }
    return float4(expand(rgb(result)), packHistory(own,age));
}

#endif
