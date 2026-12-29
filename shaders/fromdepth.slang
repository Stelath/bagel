// Where what a pixel shows stands and how it faces, from the depth buffer alone. No globals of its own.
import shared;

/// The distance where nothing stands, which f16 holds.
static const float NO_SURFACE = 65000;

/// From the eye to what pixel `p` shows at depth `d`.
float3 relativeAt(View view, int2 p, float d) {
    float2 ndc = float2((p.x + 0.5) / view.size.x * 2 - 1, 1 - (p.y + 0.5) / view.size.y * 2);
    return viewWay(view, ndc) * (view.near / d);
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
    bool wide = wideOf(view.view_proj) != 0;
    at = 0;
    for (uint k = 0; k < STEPS; k++) {
        float t = (float(k) + jitter) / float(STEPS);
        float3 c = wide ? projectRelative(view, local + n * (0.3 * pixel) + way * (t * t)).xyw : start + along * (t * t);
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

/// Metres `openAbout` looks.
static const float FOLD_REACH = 0.3;
/// Of the picture's height, how far it looks at most.
static const float FOLD_WIDEST = 0.12;
static const uint FOLD_STEPS = 5;
/// Metres things are thick.
static const float FOLD_THICKNESS = 0.06;
/// Metres from the eye at which it has faded out.
static const float FOLD_FAR = 16;

/// The share of the light about it that what stands close by leaves pixel `px`, which shows `p` from the eye facing `n`, along
/// `lines` lines through it (shaders/folds.slang); which ones, `place` in a square of four by four says, others each `turn`.
float openAbout(Texture2D<float> depth, View view, int2 px, float3 p, float3 n, uint lines, uint2 place, uint turn) {
    float dist = length(p);
    if (dist > FOLD_FAR) return 1;
    float3 v = -p / dist;
    float radius = min(view.proj_px * FOLD_REACH / dist, FOLD_WIDEST * view.size.y);
    float reach = radius * dist / view.proj_px;
    uint2 q = place & 3;
    uint way = reversebits((q.x ^ q.y) << 2 | q.y) >> 28;
    float2 on = frac(float(turn & 1023) * float2(0.6180340, 0.7548777));
    float gone = 0;
    for (uint l = 0; l < lines; l++) {
        float start = frac((float((way * 5 + 7 * l) & 15) + 0.5) / 16 + on.y);
        float angle = (frac((float(way) + 0.5) / 16 + on.x) + l) / lines * PI;
        float2 axis = float2(cos(angle), sin(angle));
        // The plane through the eye and the line on screen, the normal's share in it, and across that.
        float3 across = normalize(cross(v, axis.x / view.size.x * view.ray_x.xyz - axis.y / view.size.y * view.ray_y.xyz));
        float3 up = n - dot(n, across) * across;
        float share = length(up);
        if (share < 0.05) continue;
        up /= share;
        float3 side = cross(across, up);
        uint hidden = 0;
        for (uint k = 0; k < FOLD_STEPS; k++) {
            float t = (float(k) + start) / FOLD_STEPS;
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
                float3 back = normalize(d - FOLD_THICKNESS * v);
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
    return lerp(1 - gone / (32 * lines), 1, smoothstep(0.6 * FOLD_FAR, FOLD_FAR, dist));
}
