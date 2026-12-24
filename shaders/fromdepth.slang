// Where what a pixel shows stands and how it faces, from the depth buffer alone. No globals of its own.
import shared;

/// The distance where nothing stands, which f16 holds.
static const float NO_SURFACE = 65000;

/// From the eye to what pixel `p` shows at depth `d`.
float3 relativeAt(View view, int2 p, float d) {
    float2 ndc = float2((p.x + 0.5) / view.size.x * 2 - 1, 1 - (p.y + 0.5) / view.size.y * 2);
    return (view.ray_z.xyz + ndc.x * view.ray_x.xyz + ndc.y * view.ray_y.xyz) * (view.near / d);
}

/// What `sight` tells of a point: nothing, as it lies outside the picture or well behind something; in plain sight; hidden
/// by a surface that stands less than 0.3 m before it.
static const uint UNKNOWN = 0;
static const uint CLEAR = 1;
static const uint HIDDEN = 2;

/// Of the point `local` from the eye, and the pixel `at` it falls on.
uint sight(Texture2D<float> depth, View view, float3 local, out int2 at) {
    float4 clip = projectRelative(view, local);
    at = int2((clip.xy / clip.w * float2(0.5, -0.5) + 0.5) * view.size);
    if (clip.w <= 0 || any(at < 0) || any(at >= int2(view.size))) return UNKNOWN;
    float over = clip.w - view.near / max(depth.Load(int3(at, 0)), 1e-7);
    return over <= 0.003 * clip.w + 0.003 ? CLEAR : (over < 0.3 ? HIDDEN : UNKNOWN);
}

/// Whether the depth buffer stands before a ray from the surface at `local`, facing `n`, along `way`, and at which pixel: by
/// less than `thickness`, and out of the pixel's own plane. STEPS steps from `jitter` of one, short ones first.
bool marched(Texture2D<float> depth, View view, float3 local, float3 n, float3 way, float thickness, float jitter, out int2 at) {
    static const uint STEPS = 8;
    float pixel = length(local) / view.proj_px;
    float3 start = projectRelative(view, local + n * (0.3 * pixel)).xyw;
    float3 along = projectRelative(view, local + n * (0.3 * pixel) + way).xyw - start;
    at = 0;
    for (uint k = 0; k < STEPS; k++) {
        float t = (float(k) + jitter) / float(STEPS);
        float3 c = start + along * (t * t);
        at = int2((c.xy / c.z * float2(0.5, -0.5) + 0.5) * view.size);
        if (c.z <= view.near || any(at < 0) || any(at >= int2(view.size))) return false;
        float there = depth.Load(int3(at, 0));
        float over = c.z - view.near / max(there, 1e-7);
        if (over > 0 && over < thickness && dot(relativeAt(view, at, there) - local, n) > 0.5 * pixel) return true;
    }
    return false;
}

// Treat the sky and screen edges as distant neighbours.
float3 neighbour(Texture2D<float> depth, View view, int2 px) {
    float d = depth.Load(int3(clamp(px, int2(0), int2(view.size) - 1), 0));
    return relativeAt(view, px, max(d, view.near / NO_SURFACE));
}

/// The unit normal, towards the eye, of what pixel `px` shows at `local` from the eye, across the nearer neighbour on each axis.
float3 surfaceNormal(Texture2D<float> depth, View view, int2 px, float3 local) {
    float3 l = neighbour(depth, view, px - int2(1, 0));
    float3 r = neighbour(depth, view, px + int2(1, 0));
    float3 u = neighbour(depth, view, px - int2(0, 1));
    float3 w = neighbour(depth, view, px + int2(0, 1));
    float3 dr = r - local;
    float3 dl = local - l;
    float3 dw = w - local;
    float3 du = local - u;
    float3 dx = dot(dr, dr) < dot(dl, dl) ? dr : dl;
    float3 dy = dot(dw, dw) < dot(du, du) ? dw : du;
    float3 n = normalize(cross(dy, dx));
    if (!(dot(n, n) > 0.5)) n = normalize(-local); // both neighbours on an axis the sky's
    if (dot(n, -local) < 0) n = -n;
    return n;
}

/// The same for flat things with sharp edges, across the neighbour on each axis that lies on the pixel's own plane: along one
/// depth is linear on screen, whatever the slant, where the nearer neighbour may lie past an edge.
float3 planeNormal(Texture2D<float> depth, View view, int2 px, float3 local) {
    float d = depth.Load(int3(px, 0));
    float3 ways[2];
    [unroll] for (int k = 0; k < 2; k++) {
        int2 o = int2(1 - k, k);
        int2 most = int2(view.size) - 1;
        float2 near = float2(depth.Load(int3(max(px - o, int2(0)), 0)), depth.Load(int3(min(px + o, most), 0)));
        float2 far = float2(depth.Load(int3(max(px - 2 * o, int2(0)), 0)), depth.Load(int3(min(px + 2 * o, most), 0)));
        float2 bend = abs(far - 2 * near + d);
        bool before = bend.x < bend.y;
        float3 there = relativeAt(view, before ? px - o : px + o, max(before ? near.x : near.y, view.near / NO_SURFACE));
        ways[k] = before ? local - there : there - local;
    }
    float3 n = normalize(cross(ways[1], ways[0]));
    if (!(dot(n, n) > 0.5)) n = normalize(-local);
    return dot(n, -local) < 0 ? -n : n;
}
