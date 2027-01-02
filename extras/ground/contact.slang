import shared;

ConstantBuffer<View> view;
ConstantBuffer<Grass> grass;
Texture2D<float> depth;
Texture2D<uint> ids;

static const float LENGTH = 0.5;
static const uint STEPS = 8;
static const float THICKNESS = 0.25;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    int2 px = min(int2(position.xy) * 2, int2(view.size) - 1);
    uint id = ids.Load(int3(px, 0));
    float z = depth.Load(int3(px, 0));
    if ((id != TERRAIN_ID && !isGrass(id)) || z <= 0) return 1;
    float2 pixel = float2(px) + 0.5;
    float3 q = viewRay(view, pixel);
    float3 forward = normalize(view.ray_z.xyz);
    bool wide = wideOf(view.view_proj) != 0;
    float dist = wide ? length(viewWay(view, pixel / view.size * float2(2, -2) + float2(-1, 1))) * view.near / z : view.near / z / dot(q, forward);
    if (dist > grass.radius) return 1;
    float3 l = grass.sun.xyz;
    float jitter = hash01(uint2(px), 16);
    float3 start = view.eye.xyz + q * (dist * 0.99) + l * 0.02;
    float4 c_start = mul(view.view_proj, float4(start, 1));
    float4 c_step = mul(view.view_proj, float4(l * (LENGTH / float(STEPS)), 0));
    float4 c = c_start + c_step * jitter;
    for (uint k = 0; k < STEPS; k++) {
        if (wide) c = projected(view.view_proj, view.eye.xyz, start + l * (LENGTH / float(STEPS) * (jitter + float(k))));
        if (c.w <= view.near) break;
        float2 uv = c.xy / c.w * float2(0.5, -0.5) + 0.5;
        if (any(uv < 0) || any(uv >= 1)) break;
        float scene = depth.Load(int3(int2(uv * view.size), 0));
        if (scene > 0) {
            float gap = c.w - view.near / scene;
            if (gap > 0.005 * c.w && gap < THICKNESS) return grassBlend(grass, dist);
        }
        c += c_step;
    }
    return 1;
}
