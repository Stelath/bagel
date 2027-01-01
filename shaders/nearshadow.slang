import shared;
import sky;
import fromdepth;

ConstantBuffer<View> view;
Texture2D<float> depth;
#ifdef FOLDS
Texture2D<float4> folds;
#endif

static const float LENGTH = 0.12;
static const float THICKNESS = 0.08;
#ifdef FOLDS
static const float REACH = 50;
#else
static const float REACH = 14;
#endif

int perTexel() {
    return int(ceil(max(view.size.x, view.size.y) / 2048));
}

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    static const float2 corners[6] = { float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 0), float2(1, 1), float2(0, 1) };
    float2 at = corners[vid] * ceil(view.size / float(perTexel())) / 1024;
    return float4(at.x - 1, 1 - at.y, 0, 1);
}

float seen(int2 px) {
    float d = depth.Load(int3(px, 0));
    if (d <= 0) return 1;
    float3 local = relativeAt(view, px, d);
    float dist = length(local);
    if (dist > REACH) return 1;
    float3 l = sky.sun_direction.xyz;
#ifdef FOLDS
    float3 n = planeNormal(depth, view, px, local);
    float grown = clamp(dist / 5, 1, 4);
#else
    float3 n = surfaceNormal(depth, view, px, local);
    const float grown = 1;
#endif
    if (dot(n, l) <= 0) return 1;
    int2 at;
    return marched(depth, view, local, n, l * (LENGTH * grown), THICKNESS * grown, hash01(uint2(px), 16 + view.frame), at) ? smoothstep(0.6 * REACH, REACH, dist) : 1;
}

#ifdef FOLDS
float open(int2 px) {
    float z = depth.Load(int3(px, 0));
    if (z <= 0) return 1;
    float2 slope;
    for (uint k = 0; k < 2; k++) {
        int2 o = int2(1 - k, k);
        float before = z - depth.Load(int3(max(px - o, 0), 0));
        float after = depth.Load(int3(min(px + o, int2(view.size) - 1), 0)) - z;
        slope[k] = abs(before) < abs(after) ? before : after;
    }
    float sum = 0;
    float total = 0;
    for (int y = -1; y <= 2; y++) for (int x = -1; x <= 2; x++) {
        int2 at = clamp(px + int2(x, y), int2(0), int2(view.size) - 1);
        float off = depth.Load(int3(at, 0)) - z - dot(slope, float2(at - px));
        float w = saturate(1.5 - abs(off) / (0.01 * z));
        sum += w * folds.Load(int3(at, 0)).r;
        total += w;
    }
    return sum / max(total, 1e-6);
}
#endif

[shader("fragment")]
float fs_main(float4 position : SV_Position) : SV_Depth {
    int2 px = min(int2(position.xy) * perTexel(), int2(view.size) - 1);
#ifdef FOLDS
    return (256 * round(255 * seen(px)) + round(255 * open(px))) / 65535;
#else
    return seen(px);
#endif
}
