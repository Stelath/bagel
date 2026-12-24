// How much of the light about it reaches each pixel past what stands within a hand's breadth or two, as in a gap, a fold or
// under a chair's foot, for light indoors (src/render/shadow.zig, `Settings.folds`): the light found from cells and
// lookouts (shaders/lookouts.slang) knows nothing that small. From the depth buffer, as the last share of the light, laid on
// after everything that is kept from frame to frame, so that it can neither lag nor boil: every pixel looks along one line
// through it, a square of four by four shares sixteen lines, always the same ones, and the average of the square, on the
// pixel's own surface, is the answer (Jimenez et al. 2016, "Practical Real-Time Strategies for Accurate Indirect
// Occlusion"). Along a line a thing hides the light only as far as it is thick (Therrien et al. 2023, "Screen Space Indirect
// Lighting with Visibility Bitmask").
import shared;
import fromdepth;

ConstantBuffer<View> view;
Texture2D<float> depth; // reversed
ConstantBuffer<Gi> params;

/// Metres it looks.
static const float REACH = 0.3;
/// Of the picture's height, how far it looks at most.
static const float WIDEST = 0.12;
static const uint STEPS = 5;
/// Metres things are thick.
static const float THICKNESS = 0.06;
/// Metres from the eye at which it has faded out.
static const float FAR = 16;

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

[shader("fragment")]
float4 fs_main(float4 position : SV_Position) : SV_Target {
    int2 px = int2(position.xy);
    float z = depth.Load(int3(px, 0));
    if (z <= 0) return 1;
    float3 p = relativeAt(view, px, z);
    float dist = length(p);
    if (dist > FAR) return 1;
    float3 n = surfaceNormal(depth, view, px, p);
    float3 v = -p / dist;
    float radius = min(view.proj_px * REACH / dist, WIDEST * view.size.y);
    float reach = radius * dist / view.proj_px;
    // One of sixteen lines and one of sixteen starts, by its place in the square; with more lines the rest evenly between.
    uint2 q = uint2(px) & 3;
    uint way = reversebits((q.x ^ q.y) << 2 | q.y) >> 28;
    float gone = 0;
    uint lines = max(params.lines, 1); // the last frame's, and none before the first
    for (uint l = 0; l < lines; l++) {
        float start = (float((way * 5 + 7 * l) & 15) + 0.5) / 16;
        float angle = ((float(way) + 0.5) / 16 + l) / lines * PI;
        float2 axis = float2(cos(angle), sin(angle));
        // The plane through the eye and the line on screen, the normal's share in it, and across that.
        float3 across = normalize(cross(v, axis.x / view.size.x * view.ray_x.xyz - axis.y / view.size.y * view.ray_y.xyz));
        float3 up = n - dot(n, across) * across;
        float share = length(up);
        if (share < 0.05) continue;
        up /= share;
        float3 side = cross(across, up);
        uint hidden = 0;
        for (uint k = 0; k < STEPS; k++) {
            float t = (float(k) + start) / STEPS;
            float2 far = axis * (1.5 + (radius - 1.5) * t * t);
            for (int on = -1; on <= 1; on += 2) {
                int2 at = px + int2(round(on * far));
                if (any(at < 0) || any(at >= int2(view.size))) continue;
                float there = depth.Load(int3(at, 0));
                if (there <= 0) continue;
                float3 d = relativeAt(view, at, there) - p;
                float len = length(d);
                // Not the pixel's own plane, which the depth's rounding would raise.
                if (len > reach || dot(d, n) < 0.02 * len + 0.0005 * dist) continue;
                // Where its front and its back lie in the half circle about `up`, from 0 to 1 so that equal steps let in equal
                // light. A back under the horizon went down on the thing's own half: by its place alone a crease of a millimetre
                // could reach over the pixel and hide the whole sky.
                float3 back = normalize(d - THICKNESS * v);
                float a = 0.5 + 0.5 * dot(d, side) / len;
                float b = dot(back, up) > 0 ? 0.5 + 0.5 * dot(back, side) : float(on > 0);
                int first = int(round(32 * min(a, b)));
                int last = int(round(32 * max(a, b)));
                if (last <= first) continue;
                uint mask = (last - first >= 32 ? 0xffffffffu : (1u << (last - first)) - 1) << first;
                gone += float(countbits(mask & ~hidden)) * (1 - smoothstep(0.4, 1, len / reach));
                hidden |= mask;
            }
        }
    }
    return lerp(1 - gone / (32 * lines), 1, smoothstep(0.6 * FAR, FAR, dist));
}
