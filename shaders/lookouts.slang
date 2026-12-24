// Light found from what is in sight (src/render/lookouts.zig), with light indoors: the faces of the cells about the eye
// (shaders/rooms.slang) know a wall's light, not a door frame's or a sleeve's. A lookout stands on what one pixel of each
// tile of the picture shows, and rays from it look all ways through the cells, as many as there are cells in a square of
// LOOK_SIDE. Each way keeps its light from frame to frame and shares it with the lookouts about it on the same surface,
// and what is left goes into nine numbers a colour (Ramamoorthi and Hanrahan 2001), from which every pixel nearby takes
// the light for its own facing. After "Radiance Caching for Real-Time Global Illumination" (Wright et al. 2021, the
// probes on screen) and GI-1.0 (Boissé et al. 2023).
// cs_place stands them, cs_look casts the rays, cs_share spreads and folds what they found, fs_show lays what the shading
// reads beside the gathered light. Each binds its own.
import shared;
import cones;
import sky;
import rooms;
import fromdepth;

/// Where a lookout stands: 32 bytes.
struct Place {
    float3 at;
    float far; // from the eye; 0 where nothing is in sight
    float2 facing; // its unit normal, folded (`packUnit`)
    uint before; // the lookout it takes over from in the frame before, plus one; 0 for none
    uint count; // frames of light it has
};

/// Frames a way's light is averaged over at most.
static const uint LOOK_FRAMES = 24;
/// Metres from the eye past which the cells and cones do.
static const float LOOK_FAR = 16;
/// Metres within which the light that comes in is about the same.
static const float LOOK_HAND = 0.15;
/// Frames of light, summed over the lookouts that share theirs, below which what the cells know is the better guess.
static const float LOOK_ENOUGH = 32;

uint lookSlot(uint frame) {
    return (frame & 1) * LOOK_MAX;
}

/// The direction of a point of the unit square, areas kept (Clarberg 2008).
float3 wayAt(float2 u) {
    float2 q = 2 * u - 1;
    float s = 1 - (abs(q.x) + abs(q.y));
    float r = 1 - abs(s);
    float phi = r == 0 ? 0 : ((abs(q.y) - abs(q.x)) / r + 1) * PI / 4;
    float c = r * sqrt(max(2 - r * r, 0));
    return float3((q.x < 0 ? -1 : 1) * cos(phi) * c, (q.y < 0 ? -1 : 1) * sin(phi) * c, (s < 0 ? -1 : 1) * (1 - r * r));
}

/// The R2 sequence (Roberts 2018), its terms taken in turn.
float2 r2(uint i) {
    return frac(float(i & 0xffff) * float2(0.7548777, 0.5698403));
}

#if defined(PLACE)
ConstantBuffer<Gi> params;
ConstantBuffer<View> view;
Texture2D<float> depth;
Texture2D<uint> ids;
RWStructuredBuffer<Place> places; // this frame's and the last one's, by turns
StructuredBuffer<Pair> draws;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Material> materials;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_place(uint3 id : SV_DispatchThreadID) {
    uint2 grid = lookGrid(params);
    if (id.x >= grid.x * grid.y) return;
    uint2 tile = uint2(id.x % grid.x, id.x / grid.x);
    float side = lookTile(params);
    Place o = {};
    // Of four pixels the nearest: a rail or a frame has no lookouts beside it to help, what lies behind has plenty.
    int2 px = 0;
    float d = 0;
    float2 salt = float2(hash(tile, 41), hash(tile, 42));
    for (uint k = 0; k < 4; k++) {
        int2 p = min(int2((float2(tile) + frac(r2(4 * params.frame + k) + salt)) * side), int2(view.size) - 1);
        float z = depth.Load(int3(p, 0));
        if (z > d) {
            d = z;
            px = p;
        }
    }
    uint what = ids.Load(int3(px, 0));
    // Leaves and grass, near or far, are too small to stand on.
    bool leaf = what >= VOXEL_BASE && what != TERRAIN_ID;
    if (what < VOXEL_BASE && d > 0) leaf = isLeaf(materials[materialIndex(clusters[draws[what >> 7].cluster & CLUSTER_MASK])]);
    if (d > 0 && !leaf) {
        float3 local = relativeAt(view, px, d);
        float3 n = surfaceNormal(depth, view, px, local);
        if (length(local) > LOOK_FAR) {
            places[lookSlot(params.frame) + id.x] = o;
            return;
        }
        o.at = view.eye.xyz + local;
        o.far = length(local);
        o.facing = packUnit(n);
        o.count = 1;
        float4 clip = mul(params.last_view_proj, float4(o.at - params.last_eye.xyz, 1));
        if (params.history != 0 && clip.w > 0) {
            float2 at = (clip.xy / clip.w * float2(0.5, -0.5) + 0.5) * params.scene / side - 0.5;
            float best = 0;
            for (uint k = 0; k < 4; k++) {
                int2 c = int2(floor(at)) + int2(k & 1, k >> 1);
                if (any(c < 0) || any(c >= int2(grid))) continue;
                uint i = uint(c.y) * grid.x + uint(c.x);
                Place was = places[lookSlot(params.frame + 1) + i];
                if (was.far == 0) continue;
                float off = abs(dot(was.at - o.at, n)) / (0.02 + 0.004 * o.far);
                float2 near = 1.5 - abs(float2(c) - at);
                float w = near.x * near.y * saturate(1.5 - off) * smoothstep(0.7, 0.95, dot(unpackUnit(was.facing), n));
                // On a strip of trim there was seldom one. What comes in a hand away is much the same whichever way that faced.
                bool same = w > 0.01;
                if (!same) w = 0.01 * saturate(1 - length(was.at - o.at) / LOOK_HAND);
                if (w <= best) continue;
                best = w;
                o.before = i + 1;
                o.count = min(was.count + 1, same ? LOOK_FRAMES : LOOK_FRAMES / 3);
            }
        }
    }
    places[lookSlot(params.frame) + id.x] = o;
}
#elif defined(LOOK)
ConstantBuffer<Gi> params;
ConstantBuffer<View> view;
Texture2D<float> depth;
Texture2D<float4> last_lit; // the last picture
ConstantBuffer<Rooms> rooms;
StructuredBuffer<uint> room_cells;
StructuredBuffer<uint4> room_faces;
StructuredBuffer<float4> grid;
StructuredBuffer<Place> places;
RWStructuredBuffer<uint2> ways; // each way's light, and metres to what sends it, 0 for a way not looked

struct Kept : IRooms {
    uint word(uint i) {
        return room_cells[i];
    }
    uint4 face(uint i) {
        return room_faces[i];
    }
};

struct Cells : IGrid {
    float4 cell(uint index) {
        return grid[index];
    }
};

/// Metres along a way that the cells are too coarse for: what the picture shows to stand there is met first.
static const float NEAR_STEPS[3] = { 0.025, 0.06, 0.12 };

/// Half-width over distance of a way past the cells.
static const float WAY_TANGENT = 0.2;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_look(uint3 id : SV_DispatchThreadID) {
    uint2 size = lookGrid(params);
    uint own = id.x / LOOK_WAYS;
    uint way = id.x % LOOK_WAYS;
    if (own >= size.x * size.y) return;
    Place p = places[lookSlot(params.frame) + own];
    uint at = lookSlot(params.frame) * LOOK_WAYS + id.x;
    if (p.far == 0) {
        ways[at] = 0;
        return;
    }
    uint2 old = p.before == 0 ? 0 : ways[(lookSlot(params.frame + 1) + p.before - 1) * LOOK_WAYS + way];
    float2 turn = frac(r2(params.frame) + float2(hash(uint2(own, 7), 43), hash(uint2(own, 7), 44)));
    float3 d = wayAt((float2(way % LOOK_SIDE, way / LOOK_SIDE) + turn) / LOOK_SIDE);
    float3 n = unpackUnit(p.facing);
    if (dot(n, d) <= 0.02 || (old.y != 0 && ((way ^ (way / LOOK_SIDE) ^ params.frame) & 1) != 0)) {
        // Behind the surface, or another half's turn; what it saw before still stands.
        ways[at] = old;
        return;
    }
    RoomRay ray = { float3(0), 1, 0 };
    bool clear = true;
    for (uint i = 0; i < 3 && ray.kept > 0; i++) {
        int2 shown;
        uint is = sight(depth, view, p.at + NEAR_STEPS[i] * d - view.eye.xyz, shown);
        clear = clear && is == CLEAR;
        if (is != HIDDEN) continue;
        ray.kept = 0;
        ray.t = NEAR_STEPS[i];
        float3 q = view.eye.xyz + relativeAt(view, shown, depth.Load(int3(shown, 0)));
        float4 clip = mul(params.last_view_proj, float4(q - params.last_eye.xyz, 1));
        float2 uv = clip.xy / clip.w * float2(0.5, -0.5) + 0.5;
        if (params.history != 0 && clip.w > 0 && all(uv > 0) && all(uv < 1)) ray.light = last_lit.Load(int3(int2(uv * params.scene), 0)).rgb;
    }
    // Out of the cell the surface itself lies in, and of those that what stands beside it fills but the picture sees past:
    // towards the eye, since that way is open for certain. Along the normal it could come out behind a door.
    float3 back = (view.eye.xyz - p.at) / p.far;
    float3 from = p.at + min(0.6 * ROOM_SIDES[0] / max(dot(n, back), 0.25), 0.5 * p.far) * back + (clear ? NEAR_STEPS[2] : 0) * d;
    Kept kept;
    if (ray.kept > 0) ray = traceRoom(kept, rooms, 0, from, d, true, sunLight(params));
    float3 light = ray.light;
    float t = ray.t;
    if (ray.kept > 0.01) {
        Cells cells;
        Cone cone = march(cells, params, from + d * ray.t, d, WAY_TANGENT, 0.5, 0);
        light += ray.kept * (cone.light + cone.kept * openRadiance(params, d));
        t += 50 * ray.kept;
    }
    if (f16tof32(old.y >> 16) > 0) {
        // Half of them look each frame.
        float share = min(2.0 / float(p.count), 1);
        light = lerp(float3(f16tof32(old.x), f16tof32(old.x >> 16), f16tof32(old.y)), light, share);
        t = lerp(f16tof32(old.y >> 16), t, share);
    }
    ways[at] = uint2(f32tof16(light.r) | f32tof16(light.g) << 16, f32tof16(light.b) | f32tof16(clamp(t, 0.05, 1000)) << 16);
}
#elif defined(SHOW)
ConstantBuffer<Gi> params;
StructuredBuffer<float4> looks;

[shader("vertex")]
float4 vs_show(uint vid : SV_VertexID) : SV_Position {
    float2 uv = (float2((vid & 1) * 2, vid & 2) * 2 * float2(lookGrid(params)) + float2(GI_LOOKS)) / float2(GI_SIZE.x, 2 * GI_SIZE.y);
    return float4(uv.x * 2 - 1, 1 - uv.y * 2, 0, 1);
}

/// Of each lookout its normal, how bright its own side is and how far off it stands; then how bright its other sides are and
/// its slopes (`Sides`; `giTurned` in shaders/sky.slang reads them).
[shader("fragment")]
float4 fs_show(float4 position : SV_Position) : SV_Target {
    int2 at = int2(position.xy) - GI_LOOKS;
    int2 size = int2(lookGrid(params));
    if (any(at < 0) || any(at >= 2 * size)) discard;
    uint i = LOOK_WORDS * uint((at.y >> 1) * size.x + (at.x >> 1));
    float bright[8];
    for (uint k = 0; k < 8; k++) bright[k] = luminance(looks[i + 2 + k].rgb);
    switch (uint((at.y & 1) * 2 + (at.x & 1))) {
        case 0: return float4(packUnit(looks[i + 1].xyz), bright[0], looks[i].w);
        case 1: return float4(bright[2], bright[3], bright[4], bright[5]);
        case 2: return float4(bright[1], bright[6], bright[7], 0);
        default: return 0;
    }
}
#else
ConstantBuffer<Gi> params;
ConstantBuffer<Rooms> rooms;
StructuredBuffer<uint> room_cells;
StructuredBuffer<uint4> room_faces;
StructuredBuffer<Place> places;
StructuredBuffer<uint2> ways;
ConstantBuffer<View> view;
RWStructuredBuffer<float4> looks; // LOOK_WORDS to a lookout (see `lookLight` in shaders/gi.slang)

struct Kept : IRooms {
    uint word(uint i) {
        return room_cells[i];
    }
    uint4 face(uint i) {
        return room_faces[i];
    }
};

/// Lookouts it shares with, along each side of the square about it.
static const uint ABOUT = 5;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_share(uint3 id : SV_DispatchThreadID) {
    int2 size = int2(lookGrid(params));
    if (id.x >= uint(size.x * size.y)) return;
    uint slot = lookSlot(params.frame);
    Place p = places[slot + id.x];
    looks[LOOK_WORDS * id.x] = float4(p.at, p.far);
    if (p.far == 0) return;
    float3 n = unpackUnit(p.facing);
    looks[LOOK_WORDS * id.x + 1] = float4(n, 0);
    int2 tile = int2(id.x % size.x, id.x / size.x);
    uint others[ABOUT * ABOUT];
    float weights[ABOUT * ABOUT];
    float3 apart[ABOUT * ABOUT];
    uint count = 0;
    float plain = 0; // the share of the lookouts about it that stand on the same plane
    float frames = 0; // of light they have together
    for (uint k = 0; k < ABOUT * ABOUT; k++) {
        int2 c = tile + int2(k % ABOUT, k / ABOUT) - int(ABOUT / 2);
        if (any(c < 0) || any(c >= size)) continue;
        uint i = uint(c.y * size.x + c.x);
        Place q = places[slot + i];
        if (q.far == 0) continue;
        float off = abs(dot(q.at - p.at, n)) / (0.02 + 0.004 * p.far);
        float w = k == ABOUT * ABOUT / 2 ? 1 : saturate(1.5 - off) * smoothstep(0.7, 0.95, dot(unpackUnit(q.facing), n));
        if (w <= 0) continue;
        plain += w / (ABOUT * ABOUT);
        frames += w * float(q.count);
        others[count] = (slot + i) * LOOK_WAYS;
        weights[count] = w * float(q.count);
        apart[count++] = q.at - p.at;
    }
    float3 axes[6] = { n, -n, 0, 0, 0, 0 };
    basis(n, axes[2], axes[4]);
    axes[3] = -axes[2];
    axes[5] = -axes[4];
    Sides sides = {};
    float whole[6] = {}; // what each side has of ways, and of those none looked
    float blind[6] = {};
    for (uint way = 0; way < LOOK_WAYS; way++) {
        float3 d = wayAt((float2(way % LOOK_SIDE, way / LOOK_SIDE) + 0.5) / LOOK_SIDE);
        float3 sum = 0;
        float total = 0;
        for (uint k = 0; k < count; k++) {
            uint2 v = ways[others[k] + way];
            float t = f16tof32(v.y >> 16);
            if (t == 0) continue;
            // What the other sees that way must lie that way from here too.
            float3 to = apart[k] + d * t;
            float w = weights[k] * smoothstep(0.8, 0.98, dot(to, d) * rsqrt(max(dot(to, to), 1e-6)));
            sum += w * float3(f16tof32(v.x), f16tof32(v.x >> 16), f16tof32(v.y));
            total += w;
        }
        sum /= max(total, 1e-9);
        for (uint i = 0; i < 6; i++) {
            float c = max(dot(d, axes[i]), 0);
            whole[i] += c;
            if (total > 0) sides.on[i] += sum * c;
            else blind[i] += c;
        }
        // The next bump shades one from what only grazes them.
        float over = total > 0 ? smoothstep(0, 0.3, dot(d, n)) * 4 * PI / LOOK_WAYS : 0;
        for (uint i = 0; i < 2; i++) sides.slope[i] += sum * over * dot(d, axes[2 + 2 * i]);
    }
    float3 e = PI * sides.on[0] / max(whole[0] - blind[0], 1e-3);
    // Below the surface lies the surface: a dent in it sees about half of what arrives there sent back.
    for (uint i = 1; i < 6; i++) sides.on[i] = PI * (sides.on[i] + blind[i] * 0.5 / PI * e) / max(whole[i], 1e-3);
    sides.on[0] = e;
    looks[LOOK_WORDS * id.x + 1].w = frames / (plain * ABOUT * ABOUT);
    // The cells' light is the steadier: on a plain wall, where it is about the same, as bright as that. Where all is new in
    // sight the lookouts' few rays are only noise, and the cells have known the place for long.
    Kept kept;
    float unsure = saturate(1 - frames / LOOK_ENOUGH);
    float narrow = 1 - smoothstep(0.15, 0.35, plain);
    float4 near = roomLight(kept, rooms, p.at, n, normalize(view.eye.xyz - p.at), max(unsure, narrow) > 0 ? ROOM_ANY : ROOM_OWN);
    // Faces shut up inside a wall tell nothing of what stands before it.
    if (luminance(near.rgb) <= rooms.shut) near.w = 0;
    float guess = near.w * unsure;
    // The few ways a lookout has can put a small window half a stop off: only past that is it the cells that miss something.
    float off = abs(log2((luminance(e) + 1e-5) / (luminance(near.rgb) + 1e-5)));
    float3 steady = lerp(1, near.rgb / max(e, 0.1 * luminance(e) + 1e-6), near.w * smoothstep(0.35, 0.65, plain) * (1 - smoothstep(0.6, 1.2, off)));
    // On a strip narrower than what is between two lookouts, as beside a door, rays that set off a hand above it see over
    // whatever shades it: no brighter there than the cells know it.
    steady *= lerp(1, min(1.2 * near.rgb / max(e, 1e-6), 1), near.w * narrow);
    for (uint i = 0; i < 6; i++) looks[LOOK_WORDS * id.x + 2 + i] = float4(lerp(steady * sides.on[i], near.rgb, guess), 0);
    for (uint i = 0; i < 2; i++) looks[LOOK_WORDS * id.x + 8 + i] = float4((1 - guess) * steady * sides.slope[i], 0);
}
#endif
