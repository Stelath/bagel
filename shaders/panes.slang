// Panes of glass (src/render/panes.zig), drawn over the shaded scene from the farthest to the nearest. What a pane mirrors
// and what lights the dirt on it change little across it, so rays for both leave the corners of a coarse grid and the
// picture blends between them; the sun on the dirt is looked up where it is drawn. What they mirror that is also in the
// picture is taken from the last one, in a pass of its own before the scene is shaded (vs_mirror, fs_mirror).
import shared;
import sky;
import shadow;
import lighting;
import shading;
import drops;
#ifdef ROOMS
import rooms;
#endif

/// Mirrored by `panes.Row` in src/render/panes.zig.
struct Pane {
    float4 corner; // w sheets of glass
    float4 across; // w the most its dirt covers
    float4 up;
    float4 map; // where the corner lies on the dirt map, and how far across and up reach
};

ConstantBuffer<View> view;
StructuredBuffer<Pane> panes;
#ifdef MIRROR
Texture2D<float4> last_lit; // the last picture
Texture2D<float> depth;
#else
Texture2D<float4> dirt; // its colour, and in alpha its cover
Texture2D<float4> seen; // fs_mirror's
#endif
#ifdef ROOMS
ConstantBuffer<Rooms> rooms;
StructuredBuffer<uint> room_cells;
StructuredBuffer<uint4> room_faces;

struct Kept : IRooms {
    uint word(uint i) {
        return room_cells[i];
    }
    uint4 face(uint i) {
        return room_faces[i];
    }
};
#endif

/// Towards the eye.
float3 facing(Pane p) {
    float3 n = normalize(cross(p.across.xyz, p.up.xyz));
    return dot(view.eye.xyz - p.corner.xyz, n) < 0 ? -n : n;
}

#ifdef MIRROR
struct MirrorOut {
    float4 position : SV_Position;
    float3 world : WORLD;
    nointerpolation uint pane : PANE;
};

[shader("vertex")]
MirrorOut vs_mirror(uint vid : SV_VertexID) {
    static const float2 corners[6] = { float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 0), float2(1, 1), float2(0, 1) };
    MirrorOut o;
    o.pane = vid / 6;
    Pane p = panes[o.pane];
    o.world = p.corner.xyz + corners[vid % 6].x * p.across.xyz + corners[vid % 6].y * p.up.xyz;
    o.position = projectRelative(view, o.world - view.eye.xyz);
    return o;
}

static const uint MIRROR_STEPS = 28;
/// How far a mirrored ray looks, and its first step, in metres.
static const float MIRROR_FAR = 60;
static const float MIRROR_NEAR = 0.15;

/// How far `at`, from the eye, lies behind what the picture shows there, in metres along the view, and where that is on
/// screen; far in front outside of it.
float behindShown(float3 at, out float2 uv) {
    float4 clip = projectRelative(view, at);
    uv = clip.xy / clip.w * float2(0.5, -0.5) + 0.5;
    if (clip.w <= 0 || any(uv <= 0) || any(uv >= 1)) return -1e9;
    return clip.w - view.near / max(depth.Load(int3(int2(uv * view.size), 0)), 1e-7);
}

/// What a pane mirrors, where the picture shows it: a ray stepped through the depth buffer in growing steps, then halved
/// to where it goes in. In alpha how far to trust it.
[shader("fragment")]
float4 fs_mirror(MirrorOut input) : SV_Target {
    float2 px = input.position.xy * 2;
    // The pane itself hidden.
    if (view.near / input.position.z > view.near / max(depth.Load(int3(int2(px), 0)), 1e-7) + 0.02) discard;
    if (gi.history == 0) return 0;
    Pane p = panes[input.pane];
    float3 local = input.world - view.eye.xyz;
    float3 d = reflect(normalize(local), facing(p));
    float jitter = frac(52.9829189 * frac(dot(floor(input.position.xy) + 5.588238 * float(gi.frame & 63), float2(0.06711056, 0.00583715))));
    float grow = pow(MIRROR_FAR / MIRROR_NEAR, 1.0 / MIRROR_STEPS);
    float last = 0.02;
    float t = MIRROR_NEAR * lerp(1, grow, jitter);
    float2 uv;
    for (uint i = 0; i < MIRROR_STEPS; i++) {
        float over = behindShown(local + d * t, uv);
        // Behind it by less than the step went: it was there.
        if (over > 0 && over < 1.5 * (t - last) + 0.1) {
            float lo = last;
            float hi = t;
            for (uint k = 0; k < 5; k++) {
                float mid = 0.5 * (lo + hi);
                if (behindShown(local + d * mid, uv) > 0) hi = mid;
                else lo = mid;
            }
            over = behindShown(local + d * hi, uv);
            if (over > 0.06 * hi + 0.05) break;
            float4 clip = mul(gi.last_view_proj, float4(input.world + d * hi - gi.last_eye.xyz, 1));
            float2 was = clip.xy / clip.w * float2(0.5, -0.5) + 0.5;
            if (clip.w <= 0 || any(was <= 0) || any(was >= 1)) break;
            float2 rim = min(min(was, 1 - was), min(uv, 1 - uv));
            return float4(last_lit.Load(int3(int2(was * gi.scene), 0)).rgb, smoothstep(0, 0.04, min(rim.x, rim.y)));
        }
        last = t;
        t *= grow;
    }
    return 0;
}
#else
/// Mirrored in src/render/panes.zig.
static const uint GRID = 8;
/// Of light at right angles to one face of the glass (Schlick 1994).
static const float F0 = 0.042;
/// Of what dirt scatters, the share that goes on through.
static const float THROUGH = 0.65;
/// Rays for the light on each side.
static const uint RAYS = 8;

/// The light that comes to `p` along `-d`.
float3 arriving(float3 p, float3 d) {
#ifdef ROOMS
    Kept kept;
    RoomRay ray = traceRoom(kept, rooms, 0, p, d, true, sky.sun_illuminance.rgb);
    return ray.light + ray.kept * skyDiffuse(d, false);
#else
    return skyDiffuse(d, false);
#endif
}

float3 lightOn(float3 p, float3 n) {
#ifdef ROOMS
    float3 t = normalize(cross(abs(n.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0), n));
    float3 b = cross(n, t);
    float3 sum = 0;
    for (uint i = 0; i < RAYS; i++) {
        float2 u = float2((i + 0.5) / RAYS, frac(i * 0.61803399));
        float s, c;
        sincos(2 * PI * u.y, s, c);
        sum += arriving(p, sqrt(u.x) * (t * c + b * s) + sqrt(1 - u.x) * n);
    }
    return PI * sum / RAYS;
#else
    return skyIrradiance(n);
#endif
}

struct PaneOut {
    float4 position : SV_Position;
    float3 world : WORLD;
    float2 uv : UV;
    float3 mirrored : MIRRORED;
    float3 scattered : SCATTERED; // by dirt that covers all and is white, but for the sun
    nointerpolation uint pane : PANE;
};

[shader("vertex")]
PaneOut vs_main(uint vid : SV_VertexID) {
    static const uint2 corners[6] = { uint2(0, 0), uint2(1, 0), uint2(1, 1), uint2(0, 0), uint2(1, 1), uint2(0, 1) };
    uint cell = vid / 6 % (GRID * GRID);
    PaneOut o;
    o.pane = vid / (6 * GRID * GRID);
    Pane p = panes[o.pane];
    float2 at = float2(uint2(cell % GRID, cell / GRID) + corners[vid % 6]) / GRID;
    o.world = p.corner.xyz + at.x * p.across.xyz + at.y * p.up.xyz;
    o.uv = p.map.xy + at * p.map.zw;
    float3 n = facing(p);
#ifdef ROOMS
    float clear = 0.7 * ROOM_SIDES[0];
#else
    float clear = 0;
#endif
    // From inside the pane's edge, out of the frame about it.
    float3 from = p.corner.xyz + lerp(0.12, 0.88, at.x) * p.across.xyz + lerp(0.12, 0.88, at.y) * p.up.xyz;
    o.mirrored = arriving(from + clear * n, reflect(normalize(o.world - view.eye.xyz), n));
    o.scattered = p.across.w > 0 ? ((1 - THROUGH) * lightOn(from + clear * n, n) + THROUGH * lightOn(from - clear * n, -n)) / PI : 0;
    o.position = projectRelative(view, o.world - view.eye.xyz);
    return o;
}

/// The same with what is about it, as the pane is drawn in full.
float4 mirroredAt(float2 px) {
    float2 at = px * 0.5 - 0.5;
    float2 f = frac(at);
    int2 base = int2(floor(at));
    int2 most = int2(ceil(view.size * 0.5)) - 1;
    float4 sum = 0;
    for (int k = 0; k < 4; k++) {
        int2 o = int2(k & 1, k >> 1);
        float4 v = seen.Load(int3(clamp(base + o, int2(0), most), 0));
        sum += (o.x != 0 ? f.x : 1 - f.x) * (o.y != 0 ? f.y : 1 - f.y) * float4(v.rgb * v.a, v.a);
    }
    return sum;
}

[shader("fragment")]
float4 fs_main(PaneOut input) : SV_Target {
    Pane p = panes[input.pane];
    float3 n = facing(p);
    float3 v = normalize(view.eye.xyz - input.world);
    float slant = saturate(dot(n, v));
    float f = F0 + (1 - F0) * pow(1 - slant, 5);
    // Both faces of each sheet, with what goes to and fro between them.
    float faces = 2 * p.corner.w;
    float mirror = faces * f / (1 + (faces - 1) * f);
    float4 d = dirt.Sample(sky_sampler, input.uv);
    float cover = min(d.a * p.across.w / max(slant, 0.2), 0.7);
    float toward = dot(n, sky.sun_direction.xyz);
    float sun = cover > 0 ? sunAt(view.eye.xyz, input.world) : 0;
    float3 dust = d.rgb * (input.scattered + sky.sun_illuminance.rgb * sun * abs(toward) * (toward > 0 ? 1 - THROUGH : THROUGH) / PI);
    float a = 1 - (1 - mirror) * (1 - cover);
    float4 shown = mirroredAt(input.position.xy);
    float3 mirrored = shown.rgb + (1 - shown.a) * input.mirrored;
    return float4(seenThrough(airTo(input.world), (mirror * mirrored + (1 - mirror) * cover * dust) / a), a);
}
#endif
