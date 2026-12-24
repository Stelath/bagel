// Shadows of what stands within a hand's breadth, which the shadow maps' texels are too coarse for: the lip of a board,
// a blade of grass on the next, a leaf on a flagstone (src/render/shadow.zig, `Settings.contact`). From each pixel that
// faces the sun a ray of LENGTH metres goes towards it, STEPS steps from an offset per pixel, short ones first, and the sun
// is hidden where the depth buffer stands before the ray by less than THICKNESS and out of the pixel's own plane. A pass
// after the visibility passes, into the shadow maps' last layer, which shading reads by the pixel (`nearShadow` in
// shaders/shadow.slang). Built again with FOLDS, which lays beside it what shaders/folds.slang found, averaged.
import shared;
import sky;
import fromdepth;

ConstantBuffer<View> view;
Texture2D<float> depth; // reversed
#ifdef FOLDS
Texture2D<float4> folds;
#endif

static const float LENGTH = 0.12;
static const uint STEPS = 8;
static const float THICKNESS = 0.08;
/// Metres from the eye at which they have faded out. Indoors the sun would shine through the joint of a wall and a ceiling
/// past that, by as much as the shadow maps' bias there.
#ifdef FOLDS
static const float REACH = 50;
#else
static const float REACH = 14;
#endif

/// Pixels of the scene, along each side, to a texel of the layer.
int perTexel() {
    return int(ceil(max(view.size.x, view.size.y) / 2048));
}

/// Covers as much of the layer as the scene takes.
[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    static const float2 corners[6] = { float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 0), float2(1, 1), float2(0, 1) };
    float2 at = corners[vid] * ceil(view.size / float(perTexel())) / 1024;
    return float4(at.x - 1, 1 - at.y, 0, 1);
}

/// The share of the sun pixel `px` sees.
float seen(int2 px) {
    float d = depth.Load(int3(px, 0));
    if (d <= 0) return 1;
    float3 local = relativeAt(view, px, d);
    float dist = length(local);
    if (dist > REACH) return 1;
    float3 l = sky.sun_direction.xyz;
    float pixel = dist / view.proj_px;
#ifdef FOLDS
    float3 n = planeNormal(depth, view, px, local);
    float grown = clamp(dist / 5, 1, 4); // with the texels of the maps
#else
    float3 n = surfaceNormal(depth, view, px, local);
    const float grown = 1;
#endif
    // Light that comes through a leaf from behind was never in sight.
    if (dot(n, l) <= 0) return 1;
    float3 start = projectRelative(view, local + n * (0.3 * pixel)).xyw;
    float3 way = projectRelative(view, local + n * (0.3 * pixel) + l * (LENGTH * grown)).xyw - start;
    float jitter = hash01(uint2(px), 16 + view.frame);
    for (uint k = 0; k < STEPS; k++) {
        float t = (float(k) + jitter) / float(STEPS);
        float3 c = start + way * (t * t);
        int2 at = int2((c.xy / c.z * float2(0.5, -0.5) + 0.5) * view.size);
        if (c.z <= view.near || any(at < 0) || any(at >= int2(view.size))) break;
        float there = depth.Load(int3(at, 0));
        float over = c.z - view.near / max(there, 1e-7);
        if (over > 0 && over < THICKNESS * grown && dot(relativeAt(view, at, there) - local, n) > 0.5 * pixel) return smoothstep(0.6 * REACH, REACH, dist);
    }
    return 1;
}

#ifdef FOLDS
/// The average of the four by four about `px`, one of each line, that lie on the surface it shows: on one plane the
/// depth buffer's values are linear across the picture.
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
    // Both, eight bits each.
    return (256 * round(255 * seen(px)) + round(255 * open(px))) / 65535;
#else
    return seen(px);
#endif
}
