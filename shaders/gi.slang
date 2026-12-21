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
    float3 l = worldAt(px - int2(1, 0), depth.Load(int3(px - int2(1, 0), 0)));
    float3 r = worldAt(px + int2(1, 0), depth.Load(int3(px + int2(1, 0), 0)));
    float3 u = worldAt(px - int2(0, 1), depth.Load(int3(px - int2(0, 1), 0)));
    float3 w = worldAt(px + int2(0, 1), depth.Load(int3(px + int2(0, 1), 0)));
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
        float4 c = mul(params.last_view_proj, float4(p, 1));
        float2 uv = float2(c.x / c.w * 0.5 + 0.5, 0.5 - c.y / c.w * 0.5);
        int2 at = int2(floor(uv * params.scene / float(params.factor)));
        if (c.w > 0 && all(at >= 0) && all(at < int2(params.size))) {
            float4 h = history.Load(int3(at, 0));
            float last = length(p - params.last_eye.xyz);
            // A fifth of the distance: the jitter moves a leaf texel's depth by more than the 5% first tried, which
            // dropped its history so often that 2 cones stayed 10% from 64 at 3024x1964 (gitest.zig's (i4)).
            if (abs(h.a - last) < 0.2 * last + 0.05) e = lerp(h.rgb, e, HISTORY_BLEND);
        }
    }
    return float4(e, dist);
}

[shader("fragment")]
float4 fs_copy(float4 position : SV_Position) : SV_Target {
    return history.Load(int3(int2(position.xy), 0));
}
