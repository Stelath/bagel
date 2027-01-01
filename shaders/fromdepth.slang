import shared;

static const float NO_SURFACE = 65000;

float3 relativeAt(View view, int2 p, float d) {
    float2 ndc = float2((p.x + 0.5) / view.size.x * 2 - 1, 1 - (p.y + 0.5) / view.size.y * 2);
    return viewWay(view, ndc) * (view.near / d);
}

static const uint UNKNOWN = 0;
static const uint CLEAR = 1;
static const uint HIDDEN = 2;

uint sight(Texture2D<float> depth, View view, float3 local, out int2 at) {
    float4 clip = projectRelative(view, local);
    at = int2((clip.xy / clip.w * float2(0.5, -0.5) + 0.5) * view.size);
    if (clip.w <= 0 || any(at < 0) || any(at >= int2(view.size))) return UNKNOWN;
    float over = clip.w - view.near / max(depth.Load(int3(at, 0)), 1e-7);
    return over <= 0.003 * clip.w + 0.003 ? CLEAR : (over < 0.3 ? HIDDEN : UNKNOWN);
}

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

float3 neighbour(Texture2D<float> depth, View view, int2 px) {
    float d = depth.Load(int3(clamp(px, int2(0), int2(view.size) - 1), 0));
    return relativeAt(view, px, max(d, view.near / NO_SURFACE));
}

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
    if (!(dot(n, n) > 0.5)) n = normalize(-local);
    if (dot(n, -local) < 0) n = -n;
    return n;
}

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

static const float FOLD_REACH = 0.3;
static const float FOLD_WIDEST = 0.12;
static const uint FOLD_STEPS = 5;
static const float FOLD_THICKNESS = 0.06;
static const float FOLD_FAR = 16;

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
                if (len > reach || dot(d, n) < 0.02 * len + 0.0005 * dist) continue;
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
