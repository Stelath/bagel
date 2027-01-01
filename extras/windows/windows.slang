import shared;
import sky;
import shadow;
import lighting;
import shading;
import drops;
#ifdef ROOMS
import rooms;
#endif

struct Window {
    Glazing glazing;
    float4 map;
    float dirt;
    float _rest0;
    float _rest1;
    float _rest2;
};

ConstantBuffer<View> view;
StructuredBuffer<Window> windows;
Texture2D<float4> dirt;
Texture2D<float4> seen;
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

static const uint GRID = 8;
static const float THROUGH = 0.65;
static const uint RAYS = 8;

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

struct WindowOut {
    float4 position : SV_Position;
    float3 world : WORLD;
    float2 uv : UV;
    float3 mirrored : MIRRORED;
    float3 scattered : SCATTERED;
    nointerpolation uint window : WINDOW;
};

[shader("vertex")]
WindowOut vs_main(uint vid : SV_VertexID) {
    static const uint2 corners[6] = { uint2(0, 0), uint2(1, 0), uint2(1, 1), uint2(0, 0), uint2(1, 1), uint2(0, 1) };
    uint cell = vid / 6 % (GRID * GRID);
    WindowOut o;
    o.window = vid / (6 * GRID * GRID);
    Window w = windows[o.window];
    Glazing p = w.glazing;
    float2 at = float2(uint2(cell % GRID, cell / GRID) + corners[vid % 6]) / GRID;
    o.world = p.corner.xyz + at.x * p.across.xyz + at.y * p.up.xyz;
    o.uv = w.map.xy + at * w.map.zw;
    float3 n = facing(p, view.eye.xyz);
#ifdef ROOMS
    float clear = 0.7 * ROOM_SIDES[0];
#else
    float clear = 0;
#endif
    float3 from = p.corner.xyz + lerp(0.12, 0.88, at.x) * p.across.xyz + lerp(0.12, 0.88, at.y) * p.up.xyz;
    o.mirrored = arriving(from + clear * n, reflect(normalize(o.world - view.eye.xyz), n));
    o.scattered = w.dirt > 0 ? ((1 - THROUGH) * lightOn(from + clear * n, n) + THROUGH * lightOn(from - clear * n, -n)) / PI : 0;
    o.position = projectRelative(view, o.world - view.eye.xyz);
    return o;
}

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
float4 fs_main(WindowOut input) : SV_Target {
    Window w = windows[input.window];
    Glazing p = w.glazing;
    float3 n = facing(p, view.eye.xyz);
    float3 v = normalize(view.eye.xyz - input.world);
    float slant = saturate(dot(n, v));
    float mirror = paneMirrors(p.corner.w, slant);
    float4 d = dirt.Sample(sky_sampler, input.uv);
    float cover = min(d.a * w.dirt / max(slant, 0.2), 0.7);
    float toward = dot(n, sky.sun_direction.xyz);
    float sun = cover > 0 ? sunAt(view.eye.xyz, input.world) : 0;
    float3 dust = d.rgb * (input.scattered + sky.sun_illuminance.rgb * sun * abs(toward) * (toward > 0 ? 1 - THROUGH : THROUGH) / PI);
    float a = 1 - (1 - mirror) * (1 - cover) * screenPasses(p.up.w, slant);
    float4 shown = mirroredAt(input.position.xy);
    float3 mirrored = shown.rgb + (1 - shown.a) * input.mirrored;
    return float4(seenThrough(airTo(input.world), (mirror * mirrored + (1 - mirror) * cover * dust) / a), a);
}
