// TRIAL (milestone 11): screen-space contact shadows for the terrain and grass pixels. From each such pixel a ray
// towards the sun, `shadow_len` metres in `shadow_steps` steps started at a per-pixel, per-frame offset, is tested
// against the depth buffer: occluded where the scene is nearer than the ray by less than a thickness. Full-screen,
// after the visibility passes, into an rgba8 target the terrain and grass shading read.
import shared;

struct GrassParams {
    float4 colour;
    float4 far_colour;
    float4 sun;
    float tile;
    float density;
    float near;
    float radius;
    float fade;
    float height;
    float width;
    float lod1;
    float lod2;
    uint rule;
    uint layer;
    uint capacity;
    uint tiles;
    float shadow_len;
    uint shadow_steps;
    uint batch; // blades per drawn instance
};

ConstantBuffer<View> view;
ConstantBuffer<GrassParams> grass;
Texture2D<float> depth;
Texture2D<uint> ids;

/// Metres a surface may stand in front of the ray and still hide it: about a blade's depth seen side on.
static const float THICKNESS = 0.25;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    int2 px = int2(position.xy);
    uint id = ids.Load(int3(px, 0));
    float z = depth.Load(int3(px, 0));
    if ((id != TERRAIN_ID && id != GRASS_ID) || z <= 0) return 1;
    float2 ndc = float2(position.x / view.size.x * 2 - 1, 1 - position.y / view.size.y * 2);
    float3 q = view.ray_z.xyz + ndc.x * view.ray_x.xyz + ndc.y * view.ray_y.xyz;
    float dist = view.near / z;
    float3 world = view.eye.xyz + q * dist;
    // Short rays far away would test nothing a pixel can show.
    if (dist > 60) return 1;
    float3 l = grass.sun.xyz;
    float jitter = frac(52.9829189 * frac(dot(position.xy, float2(0.06711056, 0.00583715))) + 0.618034 * float(view.frame & 63));
    // A little off the surface, so it does not hide itself.
    float3 start = world + l * 0.02 + q * (-0.01 * dist / length(q));
    float occluded = 0;
    for (uint k = 0; k < grass.shadow_steps; k++) {
        float3 p = start + l * (grass.shadow_len * (float(k) + jitter) / float(grass.shadow_steps));
        float4 c = mul(view.view_proj, float4(p, 1));
        if (c.w <= view.near) break;
        float2 uv = c.xy / c.w * float2(0.5, -0.5) + 0.5;
        if (any(uv < 0) || any(uv >= 1)) break;
        float scene = depth.Load(int3(int2(uv * view.size), 0));
        if (scene <= 0) continue;
        float scene_w = view.near / scene;
        float gap = c.w - scene_w;
        if (gap > 0.005 * c.w && gap < THICKNESS) {
            occluded = 1;
            break;
        }
    }
    return float4(1 - occluded, 0, 0, 1);
}
