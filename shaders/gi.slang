// TRIAL (milestone 10): indirect irradiance per gi texel (one per `gi.factor` squared scene pixels), before the
// resolve. Screen part: a visibility bitmask over two slices (Therrien et al. 2023), its bounce from last frame's
// history. Voxel part: cones marched through shaders/gibuild.slang's clipmap and against the terrain's heights, ending
// in the sky. Output: rgb irradiance (front plus back for foliage), a the distance from the eye.
import shared;
import heightfield;
import lighting;
import sky;
import air;
import shadow;

ConstantBuffer<View> view;
Texture2D<float> depth;
Texture2D<uint> ids;
Texture2D<float4> history;
StructuredBuffer<Pair> draws;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Material> materials;
StructuredBuffer<float4> grid;
ConstantBuffer<Terrain> terrain;
Texture2D<uint> heights;

static const uint SLICES = 2;
static const uint STEPS = 6;
static const float CONE_TAN = 0.6;

float hash(uint2 p, uint salt) {
    uint h = p.x * 0x8da6b343u ^ p.y * 0xd8163841u ^ salt * 0xcb1ab31fu;
    h ^= h >> 16;
    h *= 0x7feb352du;
    h ^= h >> 15;
    h *= 0x846ca68bu;
    h ^= h >> 16;
    return float(h >> 8) / 16777216.0;
}

float3 worldAt(int2 p, float d) {
    float2 ndc = float2((p.x + 0.5) / view.size.x * 2 - 1, 1 - (p.y + 0.5) / view.size.y * 2);
    return view.eye.xyz + (view.ray_z.xyz + ndc.x * view.ray_x.xyz + ndc.y * view.ray_y.xyz) * (view.near / d);
}

/// The sky's radiance along `dir`, without the sun's disc.
float3 skyAlong(float3 dir) {
    float l = length(dir.xz);
    float c = l > 1e-6 ? dot(dir.xz / l, sunAzimuth(sky.sun_direction.xyz)) : 1;
    float2 uv = skyViewUv(sky.ground_radius, sky.camera_radius, dir.y, c);
    float4 t = sky_tables.SampleLevel(sky_sampler, float2(uv.x, uv.y * SKY_VIEW_SIZE.y / SKY_SIZE.y), 0);
    return t.rgb * sky.top_illuminance + t.a * sky.ground_albedo.rgb / PI * skyIrradiance(float3(0, 1, 0));
}

/// Radiance arriving at `p` along unit `dir` from `t0` on: the clipmap's scattered light and extinction, the ground,
/// then the sky. `kept` is what was not blocked.
float3 cone(float3 p, float3 dir, float t0, out float kept) {
    float3 radiance = 0;
    float T = 1;
    float t = t0;
    for (uint step = 0; step < 20 && T > 0.03; step++) {
        float r = max(t * CONE_TAN, 0.5);
        uint L = uint(clamp(ceil(log2(r)), 0.0, float(GI_LEVELS - 1)));
        float3 q = p + dir * t;
        while (L < GI_LEVELS) {
            float4 l = gi.level[L];
            float3 c = (q - l.xyz) / l.w;
            if (all(c >= 0) && all(c < float3(GI_DIM_X, GI_DIM_Y, GI_DIM_Z))) break;
            L++;
        }
        if (L == GI_LEVELS) break;
        float cell = gi.level[L].w;
        float4 l = gi.level[L];
        uint3 ci = uint3((q - l.xyz) / l.w);
        float4 g = grid[L * GI_CELLS + (ci.z * GI_DIM_Y + ci.y) * GI_DIM_X + ci.x];
        float ds = max(cell, r);
        float a = 1 - exp(-g.a * ds);
        radiance += T * a * g.rgb;
        T *= 1 - a;
        t += ds;
    }
    kept = T;
    // Below the horizon with nothing hit: the ground beyond the clipmap, as the sky table gives it.
    return radiance + T * skyAlong(dir);
}

/// A frame around unit `n`.
void basis(float3 n, out float3 t, out float3 b) {
    t = normalize(cross(abs(n.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0), n));
    b = cross(n, t);
}

/// Irradiance on the side `n` faces from cosine-weighted cones, from `t0` metres out.
float3 voxelIrradiance(float3 p, float3 n, float t0, uint2 px, uint salt, out float kept) {
    float3 t, b;
    basis(n, t, b);
    // Fixed per pixel, moved along the R2 sequence each frame, so frames are stratified in time.
    float2 r = frac(float2(hash(px, salt), hash(px, salt + 1)) + float(gi.frame) * float2(0.7548777, 0.5698403));
    float3 sum = 0;
    kept = 0;
    for (uint k = 0; k < gi.cones; k++) {
        float u = (k + r.x) / gi.cones;
        float phi = 2 * PI * frac(k * 0.618034 + r.y);
        float rad = sqrt(u);
        float3 d = normalize(t * rad * cos(phi) + b * rad * sin(phi) + n * sqrt(max(1 - u, 0)));
        float k1;
        sum += cone(p + n * 0.5, d, t0, k1);
        kept += k1;
    }
    kept /= gi.cones;
    return PI * sum / gi.cones;
}

/// The screen part about `p` (normal `n`): the share of the cosine-weighted hemisphere nothing on screen blocks within
/// `gi.ss_radius`, and the light the blocking surfaces sent last frame.
float3 screenPart(float3 p, float3 n, int2 px, out float open) {
    float3 v = normalize(view.eye.xyz - p);
    float dist = length(view.eye.xyz - p);
    float radius_px = clamp(gi.ss_radius * view.proj_px / dist, 2.0, 96.0);
    float thickness = 0.3 + 0.01 * dist;
    float jitter = frac(hash(uint2(px), 3) + float(gi.frame) * 0.618034);
    float3 bounce = 0;
    open = 0;
    for (uint s = 0; s < SLICES; s++) {
        float phi = PI * (s + frac(hash(uint2(px), 4) + float(gi.frame) * 0.4142136)) / SLICES;
        float2 dir = float2(cos(phi), sin(phi));
        // The slice's plane: v and the world direction the screen direction points along.
        float3 side = normalize(view.ray_x.xyz * dir.x - view.ray_y.xyz * dir.y);
        float3 axis = normalize(cross(side, v));
        float3 np = n - axis * dot(n, axis);
        float npl = length(np);
        float3 ortho = normalize(cross(v, axis)); // in the plane, perpendicular to v
        float gamma = atan2(dot(np, ortho), dot(np, v)); // the normal's angle in the slice from v
        uint occluded = 0;
        for (int sgn = -1; sgn <= 1; sgn += 2) {
            for (uint j = 0; j < STEPS; j++) {
                float f = (j + jitter) / STEPS;
                float2 o = dir * float(sgn) * max(f * f * radius_px, 1.0 + j);
                int2 q = int2(float2(px) + o);
                if (any(q < 0) || any(q >= int2(view.size))) break;
                float d = depth.Load(int3(q, 0));
                if (d <= 0) continue;
                float3 sp = worldAt(q, d);
                float3 delta = sp - p;
                float len = length(delta);
                if (len < 1e-3 || len > gi.ss_radius * 2) continue;
                float3 back = delta - v * thickness;
                // Angles from v within the slice, signed towards `ortho`.
                float hf = atan2(dot(delta, ortho), dot(delta, v));
                float hb = atan2(dot(back, ortho), dot(back, v));
                // To the hemisphere about the normal, cosine-weighted: u = (sin(angle from n) + 1) / 2.
                float uf = (sin(clamp(hf - gamma, -PI / 2, PI / 2)) + 1) / 2;
                float ub = (sin(clamp(hb - gamma, -PI / 2, PI / 2)) + 1) / 2;
                float lo = min(uf, ub);
                float hi = max(uf, ub);
                uint first = uint(clamp(lo * 32, 0.0, 32.0));
                uint count = uint(clamp(ceil(hi * 32) - first, 0.0, 32.0 - first));
                uint mask = count == 0 ? 0u : (count >= 32 ? 0xffffffffu : ((1u << count) - 1u) << first);
                uint fresh = mask & ~occluded;
                occluded |= mask;
                if (fresh != 0 && gi.history_valid != 0) {
                    float4 c = mul(gi.last_view_proj, float4(sp, 1));
                    float2 uv = float2(c.x / c.w * 0.5 + 0.5, 0.5 - c.y / c.w * 0.5);
                    if (c.w > 0 && all(uv > 0) && all(uv < 1)) bounce += float(countbits(fresh)) / 32 * history.SampleLevel(sky_sampler, uv, 0).rgb;
                }
            }
        }
        open += 1 - float(countbits(occluded)) / 32;
    }
    open /= SLICES;
    return PI * bounce / SLICES;
}

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    int2 gp = int2(position.xy);
    int2 px = gp * int(gi.factor) + int(gi.factor) / 2;
    if (any(px >= int2(view.size))) return 0;
    float d = depth.Load(int3(px, 0));
    if (d <= 0) return float4(0, 0, 0, 1e9);
    float3 p = worldAt(px, d);
    // Normal from depth: the nearer of each pair of neighbours.
    float3 l = worldAt(px - int2(1, 0), depth.Load(int3(px - int2(1, 0), 0)));
    float3 r = worldAt(px + int2(1, 0), depth.Load(int3(px + int2(1, 0), 0)));
    float3 u = worldAt(px - int2(0, 1), depth.Load(int3(px - int2(0, 1), 0)));
    float3 w = worldAt(px + int2(0, 1), depth.Load(int3(px + int2(0, 1), 0)));
    float3 dx = length(r - p) < length(p - l) ? r - p : p - l;
    float3 dy = length(w - p) < length(p - u) ? w - p : p - u;
    float3 v = normalize(view.eye.xyz - p);
    float3 n = normalize(cross(dy, dx));
    if (dot(n, v) < 0) n = -n;
    uint id = ids.Load(int3(px, 0));
    bool foliage = id >= VOXEL_BASE && id != TERRAIN_ID;
    if (id < VOXEL_BASE) {
        Material m = materials[materialIndex(clusters[draws[id >> 7].cluster & CLUSTER_MASK])];
        foliage = m.two_sided != 0 && m.alpha_cutoff != 0;
    }
    float dist = length(view.eye.xyz - p);
    uint salt = 11;
    bool ss = (gi.mode & 1) != 0;
    bool vox = (gi.mode & 2) != 0;
    float open = 1;
    float3 e = 0;
    if (ss) e = screenPart(p, n, px, open);
    float t0 = ss ? gi.ss_radius : 1.0;
    float kept;
    float3 front = vox ? voxelIrradiance(p, n, t0, uint2(px), salt, kept) : skyIrradiance(n);
    e += open * front;
    if (foliage) e += vox ? voxelIrradiance(p, -n, 1.0, uint2(px), salt + 5, kept) : skyIrradiance(-n);
    return float4(e, dist);
}
