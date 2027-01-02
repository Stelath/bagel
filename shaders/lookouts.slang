// After "Radiance Caching for Real-Time Global Illumination" (Wright et al. 2021), GI-1.0 (Boissé et al. 2023) and "Global
// Illumination Based on Surfels" (Halen et al. 2021).
import shared;
import cones;
import sky;
import rooms;
import fromdepth;

struct Place {
    float3 at;
    float far;
    float2 facing;
    uint before;
    uint count;
};

static const uint LOOK_FRAMES = 64;
static const uint LOOK_BUSY = 24;
static const float LOOK_FAR = 16;
static const float LOOK_ENOUGH = 32;

uint lookSlot(uint frame) {
    return (frame & 1) * LOOK_MAX;
}

/// The R2 sequence (Roberts 2018).
float2 r2(uint i) {
    return frac(float(i & 0xffff) * float2(0.7548777, 0.5698403));
}

#if defined(PLACE)
ConstantBuffer<Gi> params;
ConstantBuffer<View> view;
Texture2D<float> depth;
RWStructuredBuffer<Place> places;
RWStructuredBuffer<Atomic<uint>> claims;
Texture2D<uint> ids;
StructuredBuffer<Pair> draws;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Material> materials;

float offPlane(float3 at, float3 on, float3 n, float far) {
    return abs(dot(at - on, n)) / (0.02 + 0.004 * far);
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_keep(uint3 id : SV_DispatchThreadID) {
    uint2 grid = lookGrid(params);
    if (params.history == 0 || id.x >= LOOK_SLOTS * grid.x * grid.y) return;
    Place was = places[lookSlot(params.frame + 1) + id.x];
    float3 local = was.at - view.eye.xyz;
    int2 px;
    if (was.far == 0 || length(local) > LOOK_FAR || sight(depth, view, local, px) != CLEAR) return;
    float3 shown = relativeAt(view, px, depth.Load(int3(px, 0)));
    if (abs(dot(shown - local, unpackUnit(was.facing))) > 0.004 + 0.002 * length(local)) return;
    uint2 tile = uint2(px) / lookTile(params);
    claims[LOOK_SLOTS * (tile.y * grid.x + tile.x) + id.x % LOOK_SLOTS].max((was.count << 16 | id.x) + 1);
}

bool bent(int2 px, float3 local) {
    for (uint k = 0; k < 2; k++) {
        int2 o = k == 0 ? int2(1, 0) : int2(0, 1);
        float3 a = normalize(neighbour(depth, view, px + o) - local);
        float3 b = normalize(local - neighbour(depth, view, px - o));
        if (dot(a, b) < 0.985) return true;
    }
    return false;
}

bool choose(uint2 tile, bool second, Place other, out int2 px, out float3 local) {
    float side = lookTile(params);
    float2 salt = float2(hash(tile, 41), hash(tile, 42));
    float d = 0;
    px = 0;
    local = 0;
    for (uint k = 0; k < 4; k++) {
        int2 p = min(int2((float2(tile) + frac(r2(4 * params.frame + k) + salt)) * side), int2(view.size) - 1);
        float z = depth.Load(int3(p, 0));
        float3 at = relativeAt(view, p, z);
        if (z > 0 && bent(p, at)) z *= 0.7;
        if (z <= d) continue;
        if (second && offPlane(view.eye.xyz + at, other.at, unpackUnit(other.facing), other.far) < 1.5) continue;
        d = z;
        px = p;
        local = at;
    }
    if (d == 0 || length(local) > LOOK_FAR) return false;
    uint what = ids.Load(int3(px, 0));
    if (what >= VOXEL_BASE) return what == TERRAIN_ID;
    return !isLeaf(materials[materialIndex(clusters[draws[what >> 7].cluster & CLUSTER_MASK])]);
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_place(uint3 id : SV_DispatchThreadID) {
    uint2 grid = lookGrid(params);
    if (id.x >= grid.x * grid.y) return;
    uint2 tile = uint2(id.x % grid.x, id.x / grid.x);
    float side = lookTile(params);
    Place first = {};
    for (uint slot = 0; slot < LOOK_SLOTS; slot++) {
        Place o = {};
        uint own = LOOK_SLOTS * id.x + slot;
        uint kept = claims[own].exchange(0);
        if (kept != 0) {
            kept -= 1;
            o = places[lookSlot(params.frame + 1) + (kept & 0xffff)];
            o.far = length(o.at - view.eye.xyz);
            o.before = (kept & 0xffff) + 1;
            o.count = min(o.count + 1, LOOK_FRAMES);
            if (slot > 0 && first.far > 0 && offPlane(o.at, first.at, unpackUnit(first.facing), first.far) < 1) o.far = 0;
        }
        int2 px;
        float3 local;
        if (o.far == 0 && (slot == 0 || first.far > 0) && choose(tile, slot > 0, first, px, local)) {
            float3 n = surfaceNormal(depth, view, px, local);
            uint what = ids.Load(int3(px, 0));
            if (what < VOXEL_BASE && isHair(materials[materialIndex(clusters[draws[what >> 7].cluster & CLUSTER_MASK])])) n = -normalize(local);
            o.at = view.eye.xyz + local;
            o.far = length(local);
            o.facing = packUnit(n);
            o.before = 0;
            o.count = 1;
            float4 clip = projected(params.last_view_proj, 0, o.at - params.last_eye.xyz);
            if (params.history != 0 && clip.w > 0) {
                float2 at = (clip.xy / clip.w * float2(0.5, -0.5) + 0.5) * params.scene / side - 0.5;
                float best = 0;
                for (uint k = 0; k < 4 * LOOK_SLOTS; k++) {
                    int2 c = int2(floor(at)) + int2(k & 1, k >> 1 & 1);
                    if (any(c < 0) || any(c >= int2(grid))) continue;
                    uint i = LOOK_SLOTS * (uint(c.y) * grid.x + uint(c.x)) + (k >> 2);
                    Place was = places[lookSlot(params.frame + 1) + i];
                    if (was.far == 0) continue;
                    float2 near = 1.5 - abs(float2(c) - at);
                    float w = near.x * near.y * saturate(1.5 - offPlane(was.at, o.at, n, o.far)) * smoothstep(0.7, 0.95, dot(unpackUnit(was.facing), n));
                    bool same = w > 0.01;
                    if (!same) w = 0.01 * saturate(1 - length(was.at - o.at) / LOOK_HAND);
                    if (w <= best) continue;
                    best = w;
                    o.before = i + 1;
                    o.count = min(was.count + 1, same ? LOOK_BUSY : LOOK_BUSY / 3);
                }
            }
        }
        places[lookSlot(params.frame) + own] = o;
        if (slot == 0) first = o;
    }
}
#elif defined(LOOK)
ConstantBuffer<Gi> params;
ConstantBuffer<View> view;
Texture2D<float> depth;
Texture2D<float4> last_lit;
ConstantBuffer<Rooms> rooms;
StructuredBuffer<uint> room_cells;
StructuredBuffer<uint4> room_faces;
StructuredBuffer<float4> grid;
StructuredBuffer<Place> places;
RWStructuredBuffer<uint2> ways;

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

static const float NEAR_STEPS[3] = { 0.025, 0.06, 0.12 };

static const float WAY_TANGENT = 0.2;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_look(uint3 id : SV_DispatchThreadID) {
    uint2 size = lookGrid(params);
    uint own = id.x / LOOK_WAYS;
    uint way = id.x % LOOK_WAYS;
    if (own >= LOOK_SLOTS * size.x * size.y) return;
    Place p = places[lookSlot(params.frame) + own];
    uint at = lookSlot(params.frame) * LOOK_WAYS + id.x;
    if (p.far == 0) {
        ways[at] = 0;
        return;
    }
    uint2 old = p.before == 0 ? 0 : ways[(lookSlot(params.frame + 1) + p.before - 1) * LOOK_WAYS + way];
    uint2 salt = asuint(p.at.xz) ^ asuint(p.at.y);
    float2 turn = frac(r2(params.frame) + float2(hash(salt, 43), hash(salt, 44)));
    float3 d = wayAt((float2(way % LOOK_SIDE, way / LOOK_SIDE) + turn) / LOOK_SIDE);
    float3 n = unpackUnit(p.facing);
    if (dot(n, d) <= 0.02 || (old.y != 0 && (way + way / LOOK_SIDE + params.frame) % params.turns != 0)) {
        ways[at] = old;
        return;
    }
    Kept kept;
    RoomRay ray = { float3(0), 1, 0 };
    bool clear = true;
    for (uint i = 0; i < 3 && ray.kept > 0; i++) {
        int2 shown;
        uint is = sight(depth, view, p.at + NEAR_STEPS[i] * d - view.eye.xyz, shown);
        clear = clear && is == CLEAR;
        if (is != HIDDEN) continue;
        ray.kept = 0;
        ray.t = NEAR_STEPS[i];
        float3 seen = relativeAt(view, shown, depth.Load(int3(shown, 0)));
        float3 q = view.eye.xyz + seen;
        float3 front = planeNormal(depth, view, shown, seen);
        if (dot(front, d) > 0) {
            ray.light = roomLight(kept, rooms, q, -front, -d).rgb * (0.5 / PI);
            continue;
        }
        float4 clip = projected(params.last_view_proj, 0, q - params.last_eye.xyz);
        float2 uv = clip.xy / clip.w * float2(0.5, -0.5) + 0.5;
        if (params.history == 1 && clip.w > 0 && all(uv > 0) && all(uv < 1)) ray.light = last_lit.Load(int3(int2(uv * params.scene), 0)).rgb;
    }
    float3 back = (view.eye.xyz - p.at) / p.far;
    float3 from = p.at + min(0.6 * max(roomSide(rooms, p.at), ROOM_SIDES[0]) / max(dot(n, back), 0.25), 0.5 * p.far) * back + (clear ? NEAR_STEPS[2] : 0) * d;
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
        float share = min(float(params.turns) / float(min(p.count, rooms.most < ROOM_SAMPLES ? LOOK_BUSY : LOOK_FRAMES)), 1);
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
    float2 uv = (float2((vid & 1) * 2, vid & 2) * float2(2, 2 * LOOK_SLOTS) * float2(lookGrid(params)) + float2(GI_LOOKS)) / float2(GI_SIZE.x, 2 * GI_SIZE.y);
    return float4(uv.x * 2 - 1, 1 - uv.y * 2, 0, 1);
}

[shader("fragment")]
float4 fs_show(float4 position : SV_Position) : SV_Target {
    int2 at = int2(position.xy) - GI_LOOKS;
    int2 size = int2(lookGrid(params));
    if (any(at < 0) || any(at >= int2(2, 2 * LOOK_SLOTS) * size)) discard;
    int row = at.y >> 1;
    uint i = LOOK_WORDS * uint(LOOK_SLOTS * ((row % size.y) * size.x + (at.x >> 1)) + row / size.y);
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
RWStructuredBuffer<float4> looks;

struct Kept : IRooms {
    uint word(uint i) {
        return room_cells[i];
    }
    uint4 face(uint i) {
        return room_faces[i];
    }
};

static const uint ABOUT = 5;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_share(uint3 id : SV_DispatchThreadID) {
    int2 size = int2(lookGrid(params));
    if (id.x >= LOOK_SLOTS * uint(size.x * size.y)) return;
    uint slot = lookSlot(params.frame);
    Place p = places[slot + id.x];
    looks[LOOK_WORDS * id.x] = float4(p.at, p.far);
    if (p.far == 0) return;
    float3 n = unpackUnit(p.facing);
    looks[LOOK_WORDS * id.x + 1] = float4(n, 0);
    int2 tile = int2(id.x / LOOK_SLOTS % size.x, id.x / LOOK_SLOTS / size.x);
    uint others[LOOK_SLOTS * ABOUT * ABOUT];
    float weights[LOOK_SLOTS * ABOUT * ABOUT];
    float3 apart[LOOK_SLOTS * ABOUT * ABOUT];
    uint count = 0;
    float plain = 0;
    float frames = 0;
    float3 middle = 0;
    const uint about = params.on == 3 ? 1 : ABOUT;
    for (uint k = 0; k < LOOK_SLOTS * about * about; k++) {
        int2 c = tile + int2(k / LOOK_SLOTS % about, k / LOOK_SLOTS / about) - int(about / 2);
        if (any(c < 0) || any(c >= size)) continue;
        uint i = LOOK_SLOTS * uint(c.y * size.x + c.x) + k % LOOK_SLOTS;
        Place q = places[slot + i];
        if (q.far == 0) continue;
        float off = abs(dot(q.at - p.at, n)) / (0.02 + 0.004 * p.far);
        float w = i == id.x ? 1 : saturate(1.5 - off) * smoothstep(0.7, 0.95, dot(unpackUnit(q.facing), n));
        if (w <= 0) continue;
        plain += w / (about * about);
        frames += w * float(q.count);
        middle += w * (q.at - p.at);
        others[count] = (slot + i) * LOOK_WAYS;
        weights[count] = w * float(q.count);
        apart[count++] = q.at - p.at;
    }
    float3 axes[6] = { n, -n, 0, 0, 0, 0 };
    basis(n, axes[2], axes[4]);
    axes[3] = -axes[2];
    axes[5] = -axes[4];
    Sides sides = {};
    float whole[6] = {};
    float blind[6] = {};
    float bright[LOOK_WAYS];
    float all = 0;
    for (uint way = 0; way < LOOK_WAYS; way++) {
        float3 d = wayAt((float2(way % LOOK_SIDE, way / LOOK_SIDE) + 0.5) / LOOK_SIDE);
        float3 sum = 0;
        float total = 0;
        for (uint k = 0; k < count; k++) {
            uint2 v = ways[others[k] + way];
            float t = f16tof32(v.y >> 16);
            if (t == 0) continue;
            float3 to = apart[k] + d * t;
            float w = weights[k] * smoothstep(0.8, 0.98, dot(to, d) * rsqrt(max(dot(to, to), 1e-6)));
            sum += w * float3(f16tof32(v.x), f16tof32(v.x >> 16), f16tof32(v.y));
            total += w;
        }
        sum /= max(total, 1e-9);
        all += luminance(sum) * max(dot(d, n), 0);
        bright[way] = all;
        for (uint i = 0; i < 6; i++) {
            float c = max(dot(d, axes[i]), 0);
            whole[i] += c;
            if (total > 0) sides.on[i] += sum * c;
            else blind[i] += c;
        }
        float over = total > 0 ? smoothstep(0, 0.3, dot(d, n)) * 4 * PI / LOOK_WAYS : 0;
        for (uint i = 0; i < 2; i++) sides.slope[i] += sum * over * dot(d, axes[2 + 2 * i]);
    }
    uint guide[LOOK_WAYS / 4] = {};
    for (uint way = 0; way < LOOK_WAYS && all > 0; way++) guide[way >> 2] |= uint(255 * bright[way] / all + 0.5) << 8 * (way & 3);
    for (uint i = 0; i < LOOK_WAYS / 16; i++) looks[LOOK_WORDS * id.x + 10 + i] = asfloat(uint4(guide[4 * i], guide[4 * i + 1], guide[4 * i + 2], guide[4 * i + 3]));
    float3 e = PI * sides.on[0] / max(whole[0] - blind[0], 1e-3);
    float narrow = 1 - smoothstep(0.15, 0.35, plain);
    for (uint i = 1; i < 6; i++) sides.on[i] = PI * (sides.on[i] + blind[i] * lerp(0.5, 1, narrow) / PI * e) / max(whole[i], 1e-3);
    sides.on[0] = e;
    looks[LOOK_WORDS * id.x + 1].w = frames / (plain * about * about);
    Kept kept;
    float unsure = saturate(1 - frames / LOOK_ENOUGH);
    float4 near = roomLight(kept, rooms, p.at + middle / (plain * about * about), n, normalize(view.eye.xyz - p.at), ROOM_ANY);
    if (luminance(near.rgb) <= rooms.shut) near.w = 0;
    float guess = near.w * unsure;
    float off = abs(log2((luminance(e) + 1e-5) / (luminance(near.rgb) + 1e-5)));
    float3 steady = lerp(1, near.rgb / max(e, 0.1 * luminance(e) + 1e-6), near.w * smoothstep(0.35, 0.65, plain) * (1 - smoothstep(0.6, 1.2, off)));
    steady *= lerp(1, min(1.2 * near.rgb / max(e, 1e-6), 1), near.w * narrow);
    for (uint i = 0; i < 6; i++) looks[LOOK_WORDS * id.x + 2 + i] = float4(lerp(steady * sides.on[i], near.rgb, guess), 0);
    for (uint i = 0; i < 2; i++) looks[LOOK_WORDS * id.x + 8 + i] = float4((1 - guess) * steady * sides.slope[i], 0);
}
#endif
