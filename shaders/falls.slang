// Falling water (src/render/falls.zig), drawn over the shaded scene without a depth target: it reads the scene's depth
// to stop at what stands before it and to fade into what it meets. Nothing is simulated. A drop keeps to one of its strand's
// paths (src/world/falling.zig), which was traced against the rock and says where it is at any time and how fine it is.
// Round that, what leaves the lip together shares a smooth noise of the moment it left and so falls as threads and ropes,
// and a drop's own hash takes over as its thread breaks. Three draws, each a list of triangles:
//   sheets: water running over whatever surface lies in a box, found from the depth: wet, sky-reflecting film and foam;
//   haze: a strand's finest spray along its fall and the mist at its foot, added to the scene. It also writes the alpha
//     over 1 by which the anti-aliasing takes more of this frame (shaders/taa.slang), so moving drops do not smear;
//   drops: one triangle each, no smaller than a pixel but thinned to the share of it they would cover.
import shared;
import sky;
import shadow;
import lighting;

/// Mirrored by `falls.Uniform` in src/render/falls.zig.
struct Falls {
    float time; // seconds, wrapped
    uint strands;
    uint _pad0, _pad1;
};

ConstantBuffer<View> view;
ConstantBuffer<Falls> falls;
StructuredBuffer<float4> data; // strands of 4, from SHEETS sheets of 4, from BLOCKS one per block of drops, from PATHS paths
Texture2D<float> depth; // this frame's, reversed

/// Mirrored in src/render/falls.zig.
static const uint SHEETS = 4 * 64;
static const uint BLOCKS = SHEETS + 4 * 64;
static const uint BLOCK = 256;
static const uint PATHS = BLOCKS + 768;
static const uint PER_STRAND = 32;
static const uint STEPS = 8;
static const uint PATH = 1 + 3 * STEPS;
static const float GRAVITY = 9.81;
/// The terminal speed of water still in lumps, as in src/world/falling.zig.
static const float LUMP = 13;
/// Seconds a drop lives on after it lands, as splash.
static const float SPLASH = 0.45;

/// Seconds the camera's shutter is open: how far a drop is drawn out.
static const float SHUTTER = 1.0 / 800;
/// The most of this frame the anti-aliasing takes, inside a strand.
static const float RESPONSIVE = 0.75;
static const uint SECTIONS = 12;
/// About how fast the ribbon's drops fall, m/s.
static const float TERMINAL_HAZE = 7;

struct Strand {
    float2 velocity;
    float width;
    float spread;
    float mist;
    float threads;
    float seed; // its number, of which its paths follow
    float drops;
    float kept; // drops drawn, fewer far off
    float grown; // and each so much larger
};

Strand strandOf(uint i) {
    float4 a = data[4 * i], b = data[4 * i + 1], c = data[4 * i + 2];
    Strand s;
    s.velocity = a.xy;
    s.width = a.z;
    s.spread = a.w;
    s.mist = b.x;
    s.threads = b.y;
    s.seed = b.z;
    s.drops = b.w;
    s.kept = c.x;
    s.grown = c.y;
    return s;
}

/// `falling.Path`'s head; its steps follow.
struct Path {
    uint at;
    float life;
    float terminal;
    uint thread;
    float strike;
};

Path pathOf(Strand s, uint i) {
    Path p;
    p.at = PATHS + PATH * (uint(s.seed) * PER_STRAND + i % PER_STRAND);
    float4 head = data[p.at];
    p.life = head.x;
    p.terminal = head.y;
    p.thread = asuint(head.z);
    p.strike = head.w;
    return p;
}

static const uint STRUCK = 2;
static const uint ROCK = 3;

/// Where a path is at one moment, and how fast.
struct Along {
    float3 at;
    float3 velocity;
    float3 drift; // on rock, the way its face looks
    uint kind;
    float slip; // metres that 1 m/s given as this step began has come to
    float torn; // when its thread broke
    float burst; // the speed this step began at
};

Along alongAt(Path p, float t) {
    uint k = p.at + 1;
    [loop] for (uint i = 1; i < STEPS; i++) {
        if (data[p.at + 1 + 3 * i].w > t) break;
        k = p.at + 1 + 3 * i;
    }
    float4 a = data[k], b = data[k + 1], c = data[k + 2];
    float dt = t - a.w;
    Along o;
    o.drift = c.xyz;
    o.kind = asuint(c.w);
    o.torn = data[p.at + 4].w;
    o.burst = length(b.xyz);
    if (b.w > 0) {
        float left = exp(-b.w * dt);
        o.slip = (1 - left) / b.w;
        o.at = a.xyz + c.xyz * dt + (b.xyz - c.xyz) * o.slip;
        o.velocity = c.xyz + (b.xyz - c.xyz) * left;
    } else {
        o.slip = dt;
        o.at = a.xyz + b.xyz * dt;
        o.velocity = b.xyz;
    }
    return o;
}

uint scramble(uint v) {
    uint s = v * 747796405u + 2891336453u;
    uint w = ((s >> ((s >> 28) + 4)) ^ s) * 277803737u;
    return (w >> 22) ^ w;
}

float next(inout uint state) {
    state = scramble(state);
    return float(state >> 8) / 16777216.0;
}

/// Smooth noise of `x`, -1 to 1.
float wander(float x, uint salt) {
    float i = floor(x);
    float f = x - i;
    float a = float(scramble(uint(int(i)) + salt * 7919u) >> 8) / 8388608.0 - 1;
    float b = float(scramble(uint(int(i) + 1) + salt * 7919u) >> 8) / 8388608.0 - 1;
    return lerp(a, b, f * f * (3 - 2 * f));
}

/// Across a strand, level, as seen from in front of it.
float3 acrossOf(Strand s) {
    float l = length(s.velocity);
    return l > 1e-3 ? float3(-s.velocity.y, 0, s.velocity.x) / l : float3(1, 0, 0);
}

/// The sun's share that reaches `p`: one lookup, as there are many drops and each covers a pixel or two.
float sunAt(float3 p) {
    uint cascade;
    float3 to = p - view.eye.xyz;
    float d = length(to);
    float lit = 1 - shadowedAir(to / d, d, 1, 1);
    if (shadow.terrain != 0) {
        float2 uv = (p.xz - shadow.ground.xy) / (shadow.ground.z * shadow.ground.w);
        lit = min(lit, shadow_maps.SampleCmpLevelZero(shadow_compare, float3(uv, float(CASCADES)), (p.y + shadow.ground_depth.z - shadow.ground_depth.x) * shadow.ground_depth.y));
    }
#ifdef WEATHER
    lit *= cloudShadow(p);
#endif
    return lit;
}

/// The light a white lump of water at `p` sends to the eye: the sun's, by a lobe each way (it glows with the sun behind
/// it), and the sky's from the open side `out_dir`, the rest of the sphere being the rock.
float3 waterLight(float3 p, float3 out_dir, float sun) {
    float3 v = normalize(view.eye.xyz - p);
    float c = dot(v, -sky.sun_direction.xyz);
    float g = 0.72;
    float forward = (1 - g * g) / (4 * PI * pow(1 + g * g - 2 * g * c, 1.5));
    float phase = 0.10 + 0.10 * (1 - c) + 0.8 * forward;
    float3 open = skyIrradiance(normalize(out_dir + float3(0, 0.6, 0)));
    float3 ambient = lerp(giAt(p), open, 0.55);
    return sky.sun_illuminance.rgb * sun * phase + ambient * (0.8 / PI);
}

/// The sun through a lone clear drop at `p`: against a white card's, 4 with the sun behind it, a hundredth of one from the
/// side, and a little back towards the sun. A fit to rays traced through a sphere of water.
float3 clearLight(float3 p, float sun) {
    float turned = acos(clamp(dot(normalize(view.eye.xyz - p), -sky.sun_direction.xyz), -1, 1)) * (180 / PI);
    float seen = 4 * exp(-pow(turned / 28, 1.5)) + 0.1 * smoothstep(130, 142, turned);
    // What is behind it shows through, which the drop's own alpha leaves.
    return sky.sun_illuminance.rgb * (sun * seen / PI);
}

float metresTo(float d) {
    return view.near / max(d, 1e-7);
}

/// Metres in front of the eye, along its axis.
float ahead(float3 p) {
    return dot(p - view.eye.xyz, normalize(view.ray_z.xyz));
}

struct DropOut {
    float4 position : SV_Position;
    float2 uv : UV; // 1 at the drop's edge
    nointerpolation float4 colour : COLOUR; // a how much of a pixel it covers
    nointerpolation float2 size : SIZE; // half its width in pixels, metres ahead of the eye
};

[shader("vertex")]
DropOut vs_drop(uint vid : SV_VertexID) {
    DropOut o;
    o.position = float4(0, 0, -1, 1);
    o.uv = 0;
    o.colour = 0;
    o.size = 1;
    uint i = vid / 3;
    float2 block = data[BLOCKS + i / BLOCK].xy;
    Strand s = strandOf(uint(block.x));
    float n = block.y + float(i % BLOCK);
    // The last ones kept shrink away as the eye moves off, so none pops.
    float fade = saturate((s.kept - n) / float(BLOCK));
    if (fade <= 0) return o;
    uint h = scramble(uint(n) + uint(s.seed) * 65537u);
    Path path = pathOf(s, uint(n));
    float life = path.life + SPLASH;
    float turn = falls.time / life + next(h);
    h ^= scramble(uint(floor(turn)));
    float t = frac(turn) * life;
    float left = falls.time - t; // when it left the lip
    uint salt = uint(s.seed) * 64u + path.thread * 8u;

    // The flow comes in pulses, which fall with the water.
    float pulse = 0.5 + 0.5 * wander(left * 4.3, salt) + 0.35 * wander(left * 13, salt + 1);
    if (next(h) > 0.35 + pulse) return o;

    float air = min(t, path.life);
    Along way = alongAt(path, air);
    float fine = 1 - path.terminal / LUMP;
    float loose = smoothstep(0, way.torn, air);
    float since = max(air - way.torn * 0.5, 0);
    float3 across = acrossOf(s);
    float3 outward = float3(s.velocity.x, 0, s.velocity.y) / max(length(s.velocity), 1e-3);
    // The drop's own way: a rough bell, most of them keeping near their thread.
    float2 own = float2(next(h) + next(h) - 1, next(h) + next(h) - 1);
    float far = next(h);
    own *= lerp(0.3, 1.7, far * far);
    float2 shared_way = float2(wander(left * 2.1, salt + 2), wander(left * 1.7, salt + 3));
    float slip = (1 - exp(-0.5 * air)) / 0.5;
    // What is thrown sideways the air soon stops, the finer the sooner; from then on it wanders with the air.
    float rate = GRAVITY / path.terminal;
    float thrown = s.spread * 1.3 * (1 - exp(-rate * since)) / rate;
    float stirred = lerp(0.05, 0.32, fine) * since;
    float2 eddy = float2(wander(left * 1.3 + 31, salt + 4), wander(left * 1.1 + 57, salt + 5)) * fine;
    // It leaves the lip gathered and opens as it falls.
    float open = lerp(0.4, 1, smoothstep(0, 0.4, air));
    float2 aside = float2(s.width * 0.18 * open + s.spread * 0.5 * slip, s.width * 0.12 + s.spread * 0.4 * slip) * shared_way
                 + own * loose * float2(1.15, 0.7) * (s.width * 0.25 + thrown + stirred) + eddy * stirred;
    float3 off = across * aside.x + outward * aside.y;
    if (way.kind == ROCK) off += way.drift * (0.02 - dot(off, way.drift)); // it keeps to the face
    float3 p = way.at + off;
    float3 vel = way.velocity + across * (s.spread * own.x * loose);
    if (way.kind == STRUCK) {
        // It bursts where it struck.
        float3 kick = float3(next(h) + next(h) - 1, next(h) + next(h) - 0.7, next(h) + next(h) - 1) * way.burst * 0.8;
        p += kick * way.slip;
        vel += kick * exp(-rate * way.slip);
    }

    // Few large lumps and many small drops.
    float u = next(h);
    float r = lerp(0.0035, 0.0095, u * u * u) * lerp(1, 0.45, fine) * s.grown * sqrt(fade);
    // Near the lip the lengths of a thread, drawn out as the water gains speed.
    float thin = 1 - loose;
    float half_length = r + 0.5 * SHUTTER * length(vel) + thin * 0.10;
    r = lerp(r, 0.004 * s.grown, thin);
    if (t > path.life) {
        if (next(h) > 0.4) return o;
        float after = t - path.life;
        float a = 2 * PI * next(h);
        float3 up = float3(cos(a) * 1.1, 1.2 + 1.6 * next(h), sin(a) * 1.1) * (0.5 + 0.5 * u);
        float foot = way.at.y;
        p += up * after;
        p.y -= 0.5 * GRAVITY * after * after;
        if (p.y < foot - 0.1) return o;
        vel = up - float3(0, GRAVITY * after, 0);
        r *= 0.6;
        half_length = r + 0.5 * SHUTTER * length(vel);
    }

    float z = ahead(p);
    if (z < view.near * 2) return o;
    float pixel = z / view.proj_px;
    float r_drawn = max(r, 0.55 * pixel);
    float l_drawn = max(half_length, 0.55 * pixel);
    float cover = (r / r_drawn) * (half_length / l_drawn) * lerp(1, 0.3, thin) * smoothstep(0, 0.15, t) * (way.kind == ROCK ? 0.6 : 1);
    float r_px = r_drawn / pixel;
    float4 clip = projectRelative(view, p - view.eye.xyz);
    int2 at = int2(float2(clip.x / clip.w * 0.5 + 0.5, 0.5 - clip.y / clip.w * 0.5) * view.size);
    if (any(at < 0) || any(at >= int2(view.size))) {
        if (r_px < 4) return o;
    } else if (r_px < 4 && metresTo(depth.Load(int3(at, 0))) < z - 0.05) return o;

    float3 to_eye = normalize(view.eye.xyz - p);
    float3 axis = vel - to_eye * dot(vel, to_eye);
    axis = length(axis) > 1e-3 ? normalize(axis) : normalize(cross(to_eye, float3(1, 0, 0)));
    float3 side = cross(axis, to_eye);
    // The triangle round the circle of radius 1, and half a pixel more for the soft edge.
    static const float2 corners[3] = { float2(0, 2), float2(-1.7320508, -1), float2(1.7320508, -1) };
    float2 margin = 1 + 0.5 / float2(r_px, l_drawn / pixel);
    float2 corner = corners[vid % 3] * max(margin.x, margin.y);
    o.uv = corner;
    o.position = projectRelative(view, p + side * (corner.x * r_drawn) + axis * (corner.y * l_drawn) - view.eye.xyz);
    float glint = 0.12 + 2.0 * pow(next(h), 3);
    // The first corner's colour is the triangle's.
    if (vid % 3 == 0) {
        float sun = sunAt(p);
        // Lumps are white with air; the finest drops, once alone, are clear.
        float lone = loose * smoothstep(0.55, 0.85, fine);
        float3 light = lerp(waterLight(p, outward, sun) * glint, clearLight(p, sun), lone);
        o.colour = float4(applyHaze(light, p), saturate(cover));
    }
    o.size = float2(r_px, z);
    return o;
}

[shader("fragment")]
float4 fs_drop(DropOut input) : SV_Target {
    float d = length(input.uv);
    float a = saturate((1 - d) * input.size.x + 0.5) * input.colour.a;
    float behind = metresTo(depth.Load(int3(int2(input.position.xy), 0))) - input.size.y;
    a *= saturate(behind / 0.06 + 0.5);
    if (a <= 0.002) discard;
    // A drop seen close is clear in the middle and bright round its rim and where it faces the light.
    float near = smoothstep(3, 9, input.size.x);
    float rim = 0.25 + 1.1 * d * d * d + 1.6 * smoothstep(0.35, 0.1, length(input.uv - float2(0.25, -0.35)));
    return float4(input.colour.rgb * lerp(1, rim, near), a * lerp(1, lerp(0.35, 1, d * d), near));
}

struct HazeOut {
    float4 position : SV_Position;
    float2 uv : UV; // across, -1 to 1; seconds since the lip, or for mist up, -1 to 1
    float3 colour : COLOUR;
    nointerpolation float4 what : WHAT; // x 0 spray, 1 mist; y strand; z its amount; w metres
    float z : AHEAD;
};

static const uint2 QUAD[6] = { uint2(0, 0), uint2(1, 0), uint2(1, 1), uint2(0, 0), uint2(1, 1), uint2(0, 1) };

/// The corners of a box's faces, turned so that culling back faces keeps the far ones, which the eye inside it sees too.
float3 boxCorner(uint vid) {
    uint2 q = QUAD[vid % 6];
    uint face = vid / 6;
    float side = float(face & 1) * 2 - 1;
    float2 c = float2(q) * 2 - 1;
    c.x *= side;
    uint k = face / 2;
    return k == 0 ? float3(side, -c.x, c.y) : k == 1 ? float3(c.y, side, -c.x) : float3(-c.x, c.y, side);
}

struct Sheet {
    float3 from;
    float half_width;
    float3 along; // unit
    float reach;
    float3 outward; // unit, square to `along`
    float flow;
    float3 across;
    float seed;
};

Sheet sheetOf(uint i) {
    float4 a = data[SHEETS + 4 * i], b = data[SHEETS + 4 * i + 1], c = data[SHEETS + 4 * i + 2];
    Sheet s;
    s.from = a.xyz;
    s.half_width = a.w;
    s.along = b.xyz;
    s.reach = b.w;
    s.outward = c.xyz;
    s.flow = c.w;
    s.across = cross(s.outward, s.along);
    s.seed = data[SHEETS + 4 * i + 3].x;
    return s;
}

/// Metres off its line a sheet looks for a surface.
static const float SHEET_DEPTH = 1.6;

float3 sheetCorner(Sheet s, uint vid) {
    float3 c = boxCorner(vid);
    return s.from + s.along * (s.reach * (0.5 + 0.5 * c.x)) + s.across * (s.half_width * c.y) + s.outward * (SHEET_DEPTH * c.z);
}

[shader("vertex")]
HazeOut vs_haze(uint vid : SV_VertexID) {
    HazeOut o;
    uint per = 6 * SECTIONS + 6;
    uint i = vid / per;
    Strand s = strandOf(i);
    uint v = vid % per;
    uint2 q = QUAD[v % 6];
    float3 outward = float3(s.velocity.x, 0, s.velocity.y) / max(length(s.velocity), 1e-3);
    // One of the middling drops' paths, as far as it falls free.
    Path path = pathOf(s, 1);
    float3 p;
    float x = float(q.x) * 2 - 1;
    if (v < 6 * SECTIONS) {
        float t = path.strike * float(v / 6 + q.y) / float(SECTIONS);
        float slip = (1 - exp(-0.5 * t)) / 0.5;
        float3 mid = alongAt(path, t).at;
        float3 to_eye = normalize(view.eye.xyz - mid);
        float w = s.width * 0.75 + s.spread * slip * 1.4 + 0.15 * t + 0.04;
        p = mid + normalize(cross(float3(0, 1, 0), to_eye)) * (w * x);
        o.uv = float2(x, t);
        o.what = float4(0, float(i), min(s.drops * 1.2e-6 / max(w, 0.05), 0.1), w);
        o.colour = waterLight(mid, outward, sunAt(mid));
    } else {
        float slip = (1 - exp(-0.5 * path.strike)) / 0.5;
        float size = 0.5 + 0.9 * s.spread * slip + 0.5 * s.width;
        float3 mid = alongAt(path, path.strike).at + float3(0, 0.45 * size, 0);
        float3 to_eye = normalize(view.eye.xyz - mid);
        float y = float(q.y) * 2 - 1;
        p = mid + (normalize(cross(float3(0, 1, 0), to_eye)) * x * 1.5 + float3(0, y, 0)) * size;
        o.uv = float2(x, y);
        o.what = float4(1, float(i), s.mist * saturate(path.strike - 0.4), size);
        o.colour = waterLight(p, outward, sunAt(p));
    }
    o.z = ahead(p);
    o.position = projectRelative(view, p - view.eye.xyz);
    // The haze between lies over the scene already: only its dimming is the spray's.
    o.colour = max(applyHaze(o.colour, p) - applyHaze(0, p), 0);
    return o;
}

[shader("fragment")]
float4 fs_haze(HazeOut input) : SV_Target {
    float behind = metresTo(depth.Load(int3(int2(input.position.xy), 0))) - input.z;
    float t = input.uv.y;
    uint salt = uint(input.what.y);
    if (input.what.x < 0.5) {
        float body = saturate(1 - input.uv.x * input.uv.x);
        float soft = saturate(behind / 0.25 + 0.5) * body;
        // Drawn in the frame of the falling water: the same moment at the lip is the same noise all the way down.
        float left = falls.time - t;
        float2 at = float2(input.uv.x * input.what.w * 9 + 40, left * 7);
        float streaks = valueNoise(at, 4096, 71 + salt) * 0.6 + valueNoise(at * float2(2.3, 2.9), 4096, 171 + salt) * 0.4;
        // How many drops too fine to draw a pixel holds is chance: many are smooth, few sparkle (Deliot and Belcour 2023).
        float grain = max(input.z / view.proj_px, 0.02);
        uint cell = scramble(uint(int(floor(input.uv.x * input.what.w / grain))) * 7919u + uint(int(floor(left * TERMINAL_HAZE / grain))));
        float held = 60 * input.what.z * body;
        float luck = next(cell) + next(cell) + next(cell) - 1.5; // a rough bell of spread 0.5
        streaks *= max(1 + 2 * luck / sqrt(max(held, 0.2)), 0);
        float thick = input.what.z * smoothstep(0.02, 0.25, t) * smoothstep(0.25, 0.8, streaks) * body * soft;
        return float4(input.colour * thick, 1 + RESPONSIVE * sqrt(soft));
    }
    float e = dot(input.uv, input.uv);
    // A bell of mist, its depth cut where the scene stands in it.
    float bell = exp(-2.5 * e) * smoothstep(1, 0.6, e) * smoothstep(-0.8, 0.5, behind / input.what.w);
    float2 drift = float2(falls.time * 0.23, -falls.time * 0.35);
    float cloud = valueNoise(input.uv * 2.1 + drift + 50, 4096, 91 + salt) * 0.6 + valueNoise(input.uv * 4.7 + drift * 1.7 + 50, 4096, 191 + salt) * 0.4;
    return float4(input.colour * (input.what.z * bell * (0.35 + 1.1 * cloud)), 1 + 0.25 * bell);
}

struct SheetOut {
    float4 position : SV_Position;
    nointerpolation uint sheet : SHEET;
};

[shader("vertex")]
SheetOut vs_sheet(uint vid : SV_VertexID) {
    SheetOut o;
    o.sheet = vid / 36;
    o.position = projectRelative(view, sheetCorner(sheetOf(o.sheet), vid % 36) - view.eye.xyz);
    return o;
}

/// The scene's point at `pixel`.
float3 sceneAt(int2 px, float2 pixel) {
    float3 ray = viewRay(view, pixel);
    return view.eye.xyz + ray * (metresTo(depth.Load(int3(px, 0))) / dot(ray, normalize(view.ray_z.xyz)));
}

/// Which way the scene's surface at `p` faces, by its neighbours' depths, the nearer of each pair so that edges keep theirs.
float3 facingAt(int2 px, float2 pixel, float3 p) {
    float3 du = 0, dv = 0;
    float best_u = 1e9, best_v = 1e9;
    [unroll] for (int k = -1; k <= 1; k += 2) {
        float3 a = (sceneAt(px + int2(k, 0), pixel + float2(k, 0)) - p) * k;
        float3 b = (sceneAt(px + int2(0, k), pixel + float2(0, k)) - p) * k;
        if (dot(a, a) < best_u) { best_u = dot(a, a); du = a; }
        if (dot(b, b) < best_v) { best_v = dot(b, b); dv = b; }
    }
    float3 n = normalize(cross(dv, du) + float3(0, 1e-9, 0));
    return dot(n, view.eye.xyz - p) < 0 ? -n : n;
}

/// How far inside the sheet's box `p` is, 0 to 1.
float insideOf(Sheet s, float3 p) {
    float3 q = p - s.from;
    float x = dot(q, s.across) / s.half_width;
    float y = dot(q, s.along) / s.reach;
    float o = dot(q, s.outward) / SHEET_DEPTH;
    return (1 - smoothstep(0.55, 1, abs(x))) * smoothstep(0, 0.12, y) * (1 - smoothstep(0.75, 1, y)) * (1 - smoothstep(0.6, 1, abs(o)));
}

/// How white the water runs at `p`, on a surface facing `n`.
float foamAt(Sheet s, float3 p, float3 n) {
    float3 q = p - s.from;
    float across = dot(q, s.across);
    float y = dot(q, s.along) / s.reach;
    float down = y * s.reach - falls.time * lerp(0.35, 3.2, saturate(-s.along.y * 1.4));
    uint salt = uint(s.seed);
    // Threads drawn out along the flow, laid on from in front and from the side so that a flank has its own.
    float2 facing = float2(abs(dot(n, s.outward)), abs(dot(n, s.across)));
    float side = smoothstep(0.35, 0.65, facing.y / max(facing.x + facing.y, 1e-3));
    // The finest give way to their mean where they are under a pixel wide.
    float fine = saturate(1.5 - 60 * ahead(p) / view.proj_px);
    float foam = 0;
    [unroll] for (uint k = 0; k < 2; k++) {
        float weight = k == 0 ? 1 - side : side;
        if (weight <= 0) continue;
        float c = (k == 0 ? across : dot(q, s.outward)) + 0.10 * valueNoise(float2(across * 2 + 60, down * 0.7), 65536, 301 + salt);
        foam += weight * (valueNoise(float2(c * 8 + 60, down * 0.8), 65536, 311 + salt) * 0.4
                        + valueNoise(float2(c * 25 + 90, down * 2.6), 65536, 321 + salt) * 0.35
                        + lerp(0.5, valueNoise(float2(c * 71 + 190, down * 8), 65536, 331 + salt), fine) * 0.25);
    }
    return smoothstep(1 - s.flow, 1.5 - s.flow, foam);
}

[shader("fragment")]
float4 fs_sheet(SheetOut input) : SV_Target {
    float2 pixel = input.position.xy;
    int2 px = int2(pixel);
    Sheet s = sheetOf(input.sheet);
    float3 p = sceneAt(px, pixel);
    float inside = insideOf(s, p);
    if (inside <= 0) discard;
    float3 n = facingAt(px, pixel, p);
    float foam = foamAt(s, p, n) * inside;
    float3 v = normalize(view.eye.xyz - p);
    // Water stands only where the sheet itself lies level; a veil's ledges are too small to mirror.
    float level = smoothstep(0.75, 0.95, n.y) * saturate(1 + 3 * s.along.y);
    float white = foam * lerp(1, 0.35, level);
    float2 slope = (float2(valueNoise(p.xz * 5 + falls.time * float2(0.9, 0.4) + 900, 65536, 341), valueNoise(p.xz * 5 - falls.time * float2(0.5, 0.8) + 900, 65536, 351)) - 0.5) * 0.22;
    float3 film_n = normalize(lerp(n, float3(slope.x, 1, slope.y), level));
    float3 r = reflect(-v, film_n);
    r.y = abs(r.y);
    float3 gathered = giAt(p);
    float kept = gi.on != 0 ? giKept(gathered, skyIrradiance(float3(0, 1, 0))) : 1;
    float fresnel = fresnelSchlick(saturate(dot(film_n, v)), float3(0.02)).x;
    // A wet face's edges would mirror sky that the rock and trees round it hide.
    float3 film = min(fresnel, lerp(0.08, 0.5, level)) * skyDiffuse(normalize(r), false) * kept;
    float3 light = waterLight(p, n, sunAt(p + n * 0.06));
    // Soaked ground and rock are darker (Lagarde 2013); standing water hides more of what is under it.
    float wet = inside * lerp(0.35, 0.6, level * smoothstep(0.35, 0.6, valueNoise(p.xz * 0.9 + 300, 4096, 361)));
    float a = wet + (1 - wet) * white * 0.85;
    float3 c = lerp(film / max(wet, 0.05) * inside, light, saturate(white * 0.85 / max(a, 1e-3)));
    return float4(applyHaze(c, p), a);
}

/// Adds no light, only the alpha by which the anti-aliasing takes more of this frame where a sheet's foam runs.
[shader("fragment")]
float4 fs_mark(SheetOut input) : SV_Target {
    Sheet s = sheetOf(input.sheet);
    return float4(0, 0, 0, 1 + 0.5 * s.flow * insideOf(s, sceneAt(int2(input.position.xy), input.position.xy)));
}
