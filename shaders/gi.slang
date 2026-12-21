// The indirect light's gather (src/render/gi.zig), after the visibility passes and before the resolve: per gathered
// texel, one scene pixel in `factor` squared, cosine-distributed cones through the clipmap (shaders/cones.slang)
// about the normal the depth gives, both sides for foliage, blended into the texel's history. fs_copy keeps the
// result as the next frame's history. fs_copy uses the first binding below, fs_gather all, as WebGPU's automatic
// layouts need.
import shared;
import cones;
import sky;

Texture2D<float4> history; // fs_gather's, the last frame's gathered light; fs_copy's, this frame's
ConstantBuffer<View> view;
ConstantBuffer<Gi> params;
Texture2D<float> depth;
Texture2D<uint> ids;
StructuredBuffer<Pair> draws;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Material> materials;
StructuredBuffer<float4> grid;
// Gather runs before the resolve overwrites this scene target. Its radiance
// is linear, before water, exposure and tone mapping.
Texture2D<float4> last_lit;

struct Cells : IGrid {
    float4 cell(uint index) {
        return grid[index];
    }
};

/// Of a new frame's light, the share blended into the history: about 16 frames'.
static const float HISTORY_BLEND = 1.0 / 16;
/// The distance a texel with no surface records, which f16 holds.
static const float NO_SURFACE = 65000;

float3 worldAt(int2 p, float d) {
    float2 ndc = float2((p.x + 0.5) / view.size.x * 2 - 1, 1 - (p.y + 0.5) / view.size.y * 2);
    return view.eye.xyz + (view.ray_z.xyz + ndc.x * view.ray_x.xyz + ndc.y * view.ray_y.xyz) * (view.near / d);
}

// Treat the sky and screen edges as distant neighbours.
float3 neighbour(int2 px) {
    float d = depth.Load(int3(clamp(px, int2(0), int2(view.size)-1), 0));
    return worldAt(px, max(d, view.near / NO_SURFACE));
}

// Visibility sectors in a view-aligned slice, following Therrien et al.
// (2023). A thin leaf covers only a short interval behind its front face.
// Count a sector once, at the closest hit in the outward screen walk.
float3 nearbyLight(int2 px, float3 p, float3 n, bool twoSides, float3 farLight) {
    float3 eye = view.eye.xyz - p;
    float distance = length(eye);
    float radius = min(112.0, view.proj_px * 1.15 / max(distance, 0.01));
    if (radius < 3) return farLight;
    float3 v = eye / distance;
    float phase = frac(hash(uint2(px), 23) + float(params.frame) * 0.618034);
    float3 change = 0;
    float weightSum = 0;
    const int directions = 4;
    [loop] for (int slice = 0; slice < directions; ++slice) {
        float angle = (float(slice) + phase) * (2 * PI / directions);
        float2 axis = float2(cos(angle), sin(angle));
        uint seen = 0;
        [loop] for (int k = 0; k < 5; ++k) {
            float t = float(k) / 4;
            int2 hit = px + int2(round(axis * (1.4 + (radius - 1.4) * t * t)));
            if (any(hit < 0) || any(hit >= int2(view.size))) break;
            float z = depth.Load(int3(hit,0));
            if (z <= 0) continue;
            float3 q = worldAt(hit,z);
            float3 delta = q - p;
            float len = length(delta);
            if (len < 0.012 || len >= 1.15) continue;
            float nv = dot(n, delta) / len;
            float cosine = saturate((twoSides ? abs(nv) : nv) - 0.055);
            if (cosine <= 0) continue;
            float along = dot(delta,v);
            float span = sqrt(max(0, dot(delta,delta) - along * along));
            uint id = ids.Load(int3(hit,0));
            bool thin = id == GRASS_ID || (id < VOXEL_BASE && ((id >> 27) & TWO_SIDED_LIST) != 0);
            float thickness = thin ? 0.035 : 0.20;
            // Uniform bins in cos(theta) give equal solid angles.
            float front = along / len;
            float behind = along - thickness;
            float back = behind * rsqrt(max(1e-8, span * span + behind * behind));
            uint a = uint(clamp(round(16 * (1 + back)), 0, 32));
            uint b = uint(clamp(round(16 * (1 + front)), 0, 32));
            if (a >= b) continue;
            uint mask = (0xffffffffu << a) & (0xffffffffu >> (32u - b));
            uint fresh = mask & ~seen;
            if (fresh == 0) continue;
            seen |= mask;
            float weight = float(countbits(fresh)) * cosine * (1 - smoothstep(0.32,1.15,len));
            float4 clip = mul(params.last_view_proj, float4(q,1));
            if (clip.w <= 0) continue;
            float2 uv = (clip.xy / clip.w) * float2(0.5,-0.5) + 0.5;
            if (any(uv < 0) || any(uv >= 1)) continue;
            int2 last = int2(uv * params.scene);
            float prevDist = history.Load(int3(last / int(params.factor),0)).a;
            float expected = length(q - params.last_eye.xyz);
            // Only replace directions with a matching surface in history.
            // Disocclusions and unresolved edges retain the voxel estimate.
            float tolerance = 0.025 + 0.018 * expected;
            float confidence = 1 - smoothstep(tolerance, 2 * tolerance, abs(prevDist - expected));
            if (confidence <= 0) continue;
            float3 incoming = last_lit.Load(int3(last,0)).rgb;
            float3 estimate = farLight / (twoSides ? 2 * PI : PI);
            float3 reflected = clamp(incoming, 0, 2.5 * estimate);
            weight *= confidence * (thin ? 0.42 : 1);
            weightSum += weight;
            change += (reflected - estimate) * weight;
        }
    }
    float solidAngle = 4 * PI / (32 * directions);
    float covered = weightSum * solidAngle / (twoSides ? 2 * PI : PI);
    float fade = 1 - smoothstep(9, 32, distance);
    return farLight + change * (solidAngle * fade * 0.65 / max(1.0, covered));
}

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

/// Covers only the active `[0, params.size]` region of the fixed 1024x640 gather texture.
[shader("vertex")]
float4 vs_gather(uint vid : SV_VertexID) : SV_Position {
    float2 uv = float2((vid & 1) * 2, vid & 2) * (params.size * float2(1.0 / 1024.0, 1.0 / 640.0));
    return float4(uv.x * 2 - 1, 1 - uv.y * 2, 0, 1);
}

[shader("fragment")]
float4 fs_gather(float4 position : SV_Position) : SV_Target {
    int2 gp = int2(position.xy);
    if (any(gp >= int2(params.size))) discard;
    int2 px = min(gp * int(params.factor) + int(params.factor) / 2, int2(view.size) - 1);
    float d = depth.Load(int3(px, 0));
    if (d <= 0) return float4(openIrradiance(params, float3(0, 1, 0)) + openIrradiance(params, float3(0, -1, 0)), NO_SURFACE);
    float3 p = worldAt(px, d);
    // The normal from depth, across the nearer neighbour on each axis.
    float3 l = neighbour(px - int2(1, 0));
    float3 r = neighbour(px + int2(1, 0));
    float3 u = neighbour(px - int2(0, 1));
    float3 w = neighbour(px + int2(0, 1));
    float3 dr = r - p;
    float3 dl = p - l;
    float3 dw = w - p;
    float3 du = p - u;
    float3 dx = dot(dr, dr) < dot(dl, dl) ? dr : dl;
    float3 dy = dot(dw, dw) < dot(du, du) ? dw : du;
    float3 n = normalize(cross(dy, dx));
    if (!(dot(n, n) > 0.5)) n = normalize(view.eye.xyz - p); // both neighbours on an axis the sky's
    if (dot(n, view.eye.xyz - p) < 0) n = -n;
    uint id = ids.Load(int3(px, 0));
    // Grass takes the light of the ground it stands on: its blades are too thin for the depth's normal.
    if (id == GRASS_ID) n = float3(0, 1, 0);
    // Voxel splats are lit as foliage, both sides.
    bool foliage = id >= VOXEL_BASE && id != TERRAIN_ID && id != GRASS_ID;
    if (id < VOXEL_BASE) {
        Material m = materials[materialIndex(clusters[draws[id >> 7].cluster & CLUSTER_MASK])];
        foliage = m.two_sided != 0 && m.alpha_cutoff != 0;
    }
    Cells cells;
    float3 e = gather(cells, params, p, n, uint2(px), 11);
    if (foliage) e += gather(cells, params, p, -n, uint2(px), 13);
    float dist = length(p - view.eye.xyz);
    if (params.history != 0) {
        if (params.screen_bounce != 0 && dist < 32 && id != GRASS_ID && id != CANOPY_ID)
            e = nearbyLight(px, p, n, foliage, e);
        float4 c = mul(params.last_view_proj, float4(p, 1));
        float2 uv = float2(c.x / c.w * 0.5 + 0.5, 0.5 - c.y / c.w * 0.5);
        if (c.w > 0 && all(uv >= 0) && all(uv < 1)) {
            // Reproject onto the sample centres. A nearest lookup jumps by
            // a whole light texel when the camera pans across a boundary.
            float2 at = (uv * params.scene - 0.5 - float(params.factor / 2)) / float(params.factor);
            int2 base = int2(floor(at));
            float2 f = frac(at);
            float last = length(p - params.last_eye.xyz);
            float tolerance = (params.screen_bounce != 0 && !foliage ? 0.045 : 0.2) * last + 0.05;
            float3 sum = 0;
            float confidence = 0;
            [unroll] for (uint i=0; i<4; ++i) {
                int2 offset = int2(i & 1, i >> 1);
                float4 h = history.Load(int3(clamp(base + offset, int2(0), int2(params.size) - 1), 0));
                float weight = (offset.x == 0 ? 1-f.x : f.x) * (offset.y == 0 ? 1-f.y : f.y);
                weight *= 1 - smoothstep(0.5 * tolerance, tolerance, abs(h.a - last));
                sum += weight * h.rgb;
                confidence += weight;
            }
            if (confidence > 0.001)
                e = lerp(e, sum / confidence, (1 - HISTORY_BLEND) * smoothstep(0, 0.6, confidence));
        }
    }
    return float4(e, dist);
}

[shader("fragment")]
float4 fs_copy(float4 position : SV_Position) : SV_Target {
    return history.Load(int3(int2(position.xy), 0));
}
