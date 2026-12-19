// Contact shadows in screen space, for the terrain's and the grass's pixels within the grass's radius, where the
// shadow cascades are too coarse for a blade's shadow on its neighbours and on the ground. From each such pixel a ray
// of LENGTH metres towards the sun, STEPS steps from an offset per pixel and per frame, is tested against the depth
// buffer: the sun is hidden where the scene is nearer than the ray by less than THICKNESS. A full-screen pass after
// the visibility passes, into the target terrain.slang and grass.slang read; src/render/grass.zig runs it only while
// grass is drawn.
import shared;

ConstantBuffer<View> view;
ConstantBuffer<Grass> grass;
Texture2D<float> depth; // reversed
Texture2D<uint> ids;

static const float LENGTH = 0.5;
static const uint STEPS = 8;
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
    float3 q = viewRay(view, position.xy);
    // The depth is along the view's axis, the ray's length per unit of it is 1 / dot(ray, forward).
    float3 forward = normalize(view.ray_z.xyz);
    float dist = view.near / z / dot(q, forward);
    if (dist > grass.radius) return 1;
    float3 l = grass.sun.xyz;
    float jitter = frac(52.9829189 * frac(dot(position.xy, float2(0.06711056, 0.00583715))) + 0.618034 * float(view.frame & 63));
    // A little off the surface and towards the eye, so it does not hide itself.
    float3 start = view.eye.xyz + q * (dist * 0.99) + l * 0.02;
    for (uint k = 0; k < STEPS; k++) {
        float3 p = start + l * (LENGTH * (float(k) + jitter) / float(STEPS));
        float4 c = mul(view.view_proj, float4(p, 1));
        if (c.w <= view.near) break;
        float2 uv = c.xy / c.w * float2(0.5, -0.5) + 0.5;
        if (any(uv < 0) || any(uv >= 1)) break;
        float scene = depth.Load(int3(int2(uv * view.size), 0));
        if (scene <= 0) continue;
        float gap = c.w - view.near / scene;
        // Fading out with the blades where grass ends, so the ground past it is not lighter than the grass before.
        if (gap > 0.005 * c.w && gap < THICKNESS) return grassBlend(grass, dist);
    }
    return 1;
}
