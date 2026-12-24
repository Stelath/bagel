// Shadows of what stands within a hand's breadth, which the shadow maps' texels are too coarse for: the lip of a board,
// a blade of grass on the next, a leaf on a flagstone (src/render/shadow.zig, `Settings.contact`). From each pixel that
// faces the sun a ray of LENGTH metres goes towards it, STEPS steps from an offset per pixel, short ones first, and the sun
// is hidden where the depth buffer stands before the ray by less than THICKNESS and out of the pixel's own plane. A pass
// after the visibility passes, into the shadow maps' last layer, which shading reads by the pixel (`nearShadow` in
// shaders/shadow.slang).
import shared;
import sky;
import fromdepth;

ConstantBuffer<View> view;
Texture2D<float> depth; // reversed

static const float LENGTH = 0.12;
static const uint STEPS = 8;
static const float THICKNESS = 0.08;
/// Metres from the eye at which they have faded out.
static const float REACH = 14;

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

[shader("fragment")]
float fs_main(float4 position : SV_Position) : SV_Depth {
    int2 px = min(int2(position.xy) * perTexel(), int2(view.size) - 1);
    float d = depth.Load(int3(px, 0));
    if (d <= 0) return 1;
    float3 local = relativeAt(view, px, d);
    float dist = length(local);
    if (dist > REACH) return 1;
    float3 l = sky.sun_direction.xyz;
    float3 n = surfaceNormal(depth, view, px, local);
    // Light that comes through a leaf from behind was never in sight.
    if (dot(n, l) <= 0) return 1;
    float pixel = dist / view.proj_px;
    float3 start = projectRelative(view, local + n * (0.3 * pixel)).xyw;
    float3 way = projectRelative(view, local + n * (0.3 * pixel) + l * LENGTH).xyw - start;
    float jitter = hash01(uint2(px), 16 + view.frame);
    for (uint k = 0; k < STEPS; k++) {
        float t = (float(k) + jitter) / float(STEPS);
        float3 c = start + way * (t * t);
        int2 at = int2((c.xy / c.z * float2(0.5, -0.5) + 0.5) * view.size);
        if (c.z <= view.near || any(at < 0) || any(at >= int2(view.size))) break;
        float there = depth.Load(int3(at, 0));
        float over = c.z - view.near / max(there, 1e-7);
        if (over > 0 && over < THICKNESS && dot(relativeAt(view, at, there) - local, n) > 0.5 * pixel) return smoothstep(0.6 * REACH, REACH, dist);
    }
    return 1;
}
