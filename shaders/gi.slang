import shared;
import cones;
import sky;
import air;
import rooms;
import fromdepth;
#ifdef RAYS
import rays;
#endif

#ifdef OPEN
static const bool open_air = true;
#else
static const bool open_air = false;
#endif

#ifdef RAW
static const bool raw = true;
#else
static const bool raw = false;
#endif

Texture2D<float4> history;
ConstantBuffer<Gi> params;
Texture2D<float4> moments;
ConstantBuffer<View> view;
Texture2D<float> depth;
Texture2D<uint> ids;
StructuredBuffer<Pair> draws;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<Material> materials;
StructuredBuffer<float4> grid;
Texture2D<float4> last_lit;
Texture2D<float4> horizons;
StructuredBuffer<float4> probes;
struct Cells : IGrid {
    float4 cell(uint index) {
        return grid[index];
    }
};

bool sunken(float3 local) {
    return open_air && view.eye.y + local.y < params.cell.w;
}

#ifdef ROOMS
#define NORMAL planeNormal
#else
#define NORMAL surfaceNormal
#endif

bool ofSplat(uint id) {
    return id >= VOXEL_BASE && id != TERRAIN_ID && !isGrass(id);
}

#ifdef ROOMS
ConstantBuffer<Rooms> rooms;
StructuredBuffer<uint> room_cells;
StructuredBuffer<uint4> room_faces;
StructuredBuffer<float4> looks;

struct Kept : IRooms {
    uint word(uint i) {
        return room_cells[i];
    }
    uint4 face(uint i) {
        return room_faces[i];
    }
};
#endif

#ifdef RAYS
RaytracingAccelerationStructure ray_scene;
StructuredBuffer<uint> ray_indices;
StructuredBuffer<uint> ray_materials;
StructuredBuffer<uint2> ray_meshes;
StructuredBuffer<Vertex> vertices;
Texture2DArray<float4> colours0;
Texture2DArray<float4> colours1;
Texture2DArray<float4> colours2;
Texture2DArray<float4> colours3;
SamplerState colour_sampler;
StructuredBuffer<Instance> instances;
StructuredBuffer<uint> indices;
Texture2DArray<float4> bumps0;
Texture2DArray<float4> bumps1;
Texture2DArray<float4> bumps2;
Texture2DArray<float4> bumps3;
Texture2DArray<float4> roughs0;
Texture2DArray<float4> roughs1;
Texture2DArray<float4> roughs2;
Texture2DArray<float4> roughs3;

struct Traced : IRayWorld {
    RaytracingAccelerationStructure scene() { return ray_scene; }
    uint index(uint i) { return ray_indices[i]; }
    uint material(uint triangle) { return ray_materials[triangle]; }
    uint2 start(uint mesh) { return ray_meshes[mesh]; }
    Vertex vertex(uint i) { return vertices[i]; }
    Material materialOf(uint i) { return materials[i]; }

    float4 colour(Material m, float2 uv, float level) {
        if (m.base_color_texture == 0) return m.base_color_factor;
        float3 at = float3(uv, (m.base_color_texture - 1) >> 2);
        float4 texel;
        switch ((m.base_color_texture - 1) & 3) {
        case 0: texel = colours0.SampleLevel(colour_sampler, at, level); break;
        case 1: texel = colours1.SampleLevel(colour_sampler, at, level); break;
        case 2: texel = colours2.SampleLevel(colour_sampler, at, level); break;
        default: texel = colours3.SampleLevel(colour_sampler, at, level); break;
        }
        return texel * m.base_color_factor;
    }

    float texels(Material m) {
        if (m.base_color_texture == 0) return 1;
        uint3 size;
        switch ((m.base_color_texture - 1) & 3) {
        case 0: colours0.GetDimensions(size.x, size.y, size.z); break;
        case 1: colours1.GetDimensions(size.x, size.y, size.z); break;
        case 2: colours2.GetDimensions(size.x, size.y, size.z); break;
        default: colours3.GetDimensions(size.x, size.y, size.z); break;
        }
        return float(size.x);
    }

    float3 ground() { return sky.ground_albedo.rgb; }
};

static const float RAY_FAR = 200;

/// After "ReSTIR GI" (Ouyang et al. 2021).
struct Held {
    float3 at;
    uint facing;
    uint light;
    float weight;
    uint seen;
    uint from;
};

StructuredBuffer<Held> held;
RWStructuredBuffer<Held> holding;

static const uint HELD_MOST = raw ? 2 : 8;
static const float YOUNG = 8;
static const float EDGE_WORTH = 400;
static const float GUIDED = 0.6;
static const float FLUKE = 100;
static const float BLURRY = 0.05;
static const float SHARE_FLICKER = 16;
static const float SHARE_STOPS = 0.3;
static const float SMOOTH_REACH = 120;
static const uint SMOOTH_TAPS = open_air ? 16 : 32;
static const int BESIDE = 5;
static const float DOUBT = 6;
static const uint FOLD_LINES = 2;
static const float SKY_FAR = 10000;

uint heldAt(uint slot, int2 gp) {
    return (slot * GI_SIZE.y + gp.y) * GI_GLOSS + gp.x;
}

static const uint LIGHT_FRAMES = 32;

uint heldAge(Held h) {
    return h.seen >> 25;
}

uint heldCount(Held h) {
    return h.seen >> 16 & 255;
}

float chance(inout uint seed) {
    seed = seed * 747796405u + 2891336453u;
    uint v = ((seed >> ((seed >> 28) + 4)) ^ seed) * 277803737u;
    return float((v >> 22 ^ v) >> 8) / 16777216.0;
}

float takes(float3 n, bool leaf, float3 d) {
    return leaf ? abs(dot(n, d)) : max(dot(n, d), 0);
}

float handed(Held h, float3 p, float3 q) {
    float3 facing = unpackWay(h.facing);
    float3 a = p - h.at, b = q - h.at;
    float aa = dot(a, a), bb = dot(b, b);
    float change = max(dot(facing, a), 0) * bb * sqrt(bb) / max(max(dot(facing, b), 0) * aa * sqrt(aa), 1e-12);
    return change > 0.5 && change < 2 ? change : 0;
}

bool alike(Held h, float3 p, float3 n, float dist, bool leaf, float3 q) {
    return heldCount(h) != 0 && (h.seen >> 24 & 1) == uint(leaf) && abs(dot(q - p, n)) < 0.004 + 0.006 * dist && dot(unpackWay(h.from), n) > 0.9;
}

float3 rayStart(float3 p, float3 n, float dist, float3 d, out float past) {
    float3 back = (view.eye.xyz - p) / dist;
    float off = 0.002 + 0.0005 * dist;
    float facing = max(abs(dot(back, n)), 0.15);
    past = dot(n, d) < 0 ? min(2 * off / max(-dot(n, d), 0.05), 0.04) : 0;
    return p + off / facing * back;
}

float beyond(float3 from, float3 d) {
    Traced w;
    RayHit hit = nearest(w, from, d, 0, 0.04, 0);
    return hit.t < 0 ? 0 : hit.t + 0.0005;
}

float3 farLight(float3 from, float3 d, float tangent, float side) {
    Cells cells;
    Cone cone = march(cells, params, from, d, tangent, side, 0);
    return cone.light + cone.kept * openRadiance(params, d);
}

float3 sunward(float2 u) {
    float3 t, b;
    basis(sky.sun_direction.xyz, t, b);
    float s, c;
    sincos(2 * PI * u.y, s, c);
    return normalize(sky.sun_direction.xyz + SUN_RADIUS * sqrt(u.x) * (t * c + b * s));
}

bool sunReaches(float3 at, float3 n, float2 u) {
    if (open_air) for (uint k = 0; k < shadow.count; k++) {
        float4 c = shadow.cascade[k];
        float3 p = mul(shadow.proj[k], float4(at + 2 * c.x * n, 1)).xyz;
        if (all(abs(p.xy) < 1 - 4 * c.z)) return shadow_maps.SampleCmpLevelZero(shadow_compare, float3(p.xy * float2(0.5, -0.5) + 0.5, float(k)), p.z) > 0.5;
    }
    Traced w;
    return !blocked(w, at + 0.002 * n, sunward(u), 0, RAY_FAR);
}

float3 aboutLight(float3 at, float3 n, float2 u) {
    float3 t, b;
    basis(n, t, b);
    float s, c;
    sincos(2 * PI * u.x, s, c);
    return farLight(at, normalize(n + sqrt(1 - u.y * u.y) * (t * c + b * s) + u.y * n), 1, params.cell.x);
}

static bool for_gloss = false;
static const uint GOES_ON = 12;
static const float HEMMED = 1;
static const float SMOOTHED = 0.1;
static bool filtered = false;
static uint sun_rays = 1;

float3 lightAlong(float3 from, float past, float3 d, float spread, float3 u, out float3 at, out float3 facing) {
    float3 light = lightMet(from, past, d, spread, u, at, facing);
    Kept kept;
    return open_air ? light : light * paneLight(kept, from, d, length(at - from));
}

bool lampStands(float3 p) {
    for (uint i = 0; i < sky.lamp_count; i++) {
        float3 off = p - sky.lamps[i].at.xyz;
        float wide = 2 * sky.lamps[i].light.w;
        if (dot(off, off) < wide * wide) return true;
    }
    return false;
}

float3 lightMet(float3 from, float past, float3 d, float spread, float3 u, out float3 at, out float3 facing) {
    Traced w;
    Kept kept;
    RayHit hit = nearest(w, from, d, past, RAY_FAR, spread);
    if (hit.within && open_air) hit = nearest(w, from, d, hit.t + 0.001, RAY_FAR, spread);
    at = from + d * (hit.t < 0 ? SKY_FAR : hit.t);
    facing = hit.t < 0 ? -d : hit.n;
    if (hit.t < 0) return !open_air ? openRadiance(params, d) : farLight(from + RAY_FAR * d, d, 0.1, params.cell.x);
    if (hit.within) return 0;
    if (spread >= SMOOTHED && any(hit.sent > 0) && lampStands(at)) return 0;
    // `history == 1`, asked in this order: put that way it cost all the rays a quarter more on an RTX 5080.
    if (params.history != 0 && dot(hit.n, params.last_eye.xyz - at) > 0 && params.history < 2) {
        float4 clip = projected(params.last_view_proj, 0, at - params.last_eye.xyz);
        float2 uv = clip.xy / clip.w * float2(0.5, -0.5) + 0.5;
        if (clip.w > 0 && all(uv > 0) && all(uv < 1)) {
            int2 last = int2(uv * params.scene);
            float far = length(at - params.last_eye.xyz);
            if (abs(abs(history.Load(int3(last / int(for_gloss ? params.gloss_factor : params.factor), 0)).a) - far) < 0.01 + 0.005 * far) {
                float3 shown = last_lit.Load(int3(last, 0)).rgb;
                return open_air ? shown : shown / max(paneLight(kept, params.last_eye.xyz, (at - params.last_eye.xyz) / far, far), 0.1);
            }
        }
    }
    float seen;
    float3 matt = mattLight(hit, from, d, at, spread, spread < SMOOTHED && !filtered ? 0 : GOES_ON, u, seen);
    if (!for_gloss || hit.material == NO_MATERIAL || materials[hit.material].metallic_factor == 0) return matt;
    Material m = materials[hit.material];
    float4 mr = texelAt(m.metallic_roughness_texture, 1, roughs0, roughs1, roughs2, roughs3, colour_sampler, hit.uv, hit.wide);
    float metal = saturate(mr.b * m.metallic_factor), rough = saturate(mr.g * m.roughness_factor);
    if (metal < 0.05) return matt;
    float alpha = max(rough * rough, 0.002), broad = min(alpha + spread + 0.5 * hit.bend, 1);
    float3 l = sky.sun_direction.xyz, middle = normalize(l - d);
    float n_dot_l = saturate(dot(hit.round, l)), n_dot_v = max(-dot(hit.round, d), 1e-3);
    float3 mirrored = sunLight(params) * (seen * n_dot_l * distributionGGX(saturate(dot(hit.round, middle)), broad) * visibilitySmithGGX(n_dot_v, n_dot_l, broad));
    float3 t, b;
    basis(hit.round, t, b);
    float2 v = frac(u.zx * float2(61, 67) + 0.371);
    float s, c;
    sincos(2 * PI * v.y, s, c);
    float3 on = reflect(d, normalize(hit.round + broad * sqrt(v.x / (1.1 - v.x)) * (t * c + b * s)));
    on = normalize(on + max(0.02 - dot(on, hit.n), 0) * hit.n);
    float3 off = at + 0.002 * hit.n;
    RayHit next = nearest(w, off, on, 0, RAY_FAR, broad);
    if (next.t < 0) mirrored += open_air ? farLight(off + RAY_FAR * on, on, 0.1, params.cell.x) : openRadiance(params, on);
    else if (!next.within) mirrored += mattLight(next, off, on, off + on * next.t, broad, 0, frac(u.yzx * float3(83, 89, 97) + 0.113), seen);
    return lerp(matt, hit.sent + hit.albedo * mirrored, metal);
}

float3 mattLight(RayHit hit, float3 from, float3 d, float3 at, float spread, uint onward, float3 u, out float seen) {
    Kept kept;
    Traced w;
    float3 sun = sunLight(params);
    seen = 0;
    float3 got = 0, keep = 1, on = at;
    uint seed = asuint(u.x) ^ asuint(u.y) >> 3 ^ asuint(u.z) << 7;
    chance(seed);
    for (uint b = 0;; b++) {
        float faces = dot(hit.n, sky.sun_direction.xyz);
        float3 lit = faces > 0 ? faces : -faces * hit.through;
        if (any(lit * sun > 0)) {
            uint reach = 0;
            for (uint i = 0; i < sun_rays; i++) reach += sunReaches(on, faces > 0 ? hit.n : -hit.n, frac(u.yz + r2(i + b))) ? 1 : 0;
            float share = reach == 0 ? 0 : float(reach) / float(sun_rays) * (open_air ? 1 : paneLight(kept, on, sky.sun_direction.xyz, RAY_FAR));
            if (b == 0) seen = share;
            lit *= share;
        }
        got += keep * (hit.sent + hit.albedo * lit * sun / PI);
        keep *= hit.albedo;
        if (b == onward) break;
        if (!open_air && !hit.fine && hit.t > HEMMED) {
            float3 off = on + 0.002 * hit.n;
            float4 known = roomSide(rooms, off) == 0 ? float4(openIrradiance(params, hit.n), 1) : roomLightMet(kept, rooms, off, hit.n, float3(chance(seed), chance(seed), chance(seed)));
            if (known.w > 0) return got + keep * known.rgb / PI;
        }
        float goes = saturate(max(keep.r, max(keep.g, keep.b)));
        if (chance(seed) >= goes) return got;
        keep /= goes;
        float3 side = hit.n;
        if (any(hit.through > 0)) {
            bool other = chance(seed) < 0.5;
            keep *= 2 * (other ? hit.through : 1);
            if (other) side = -side;
        }
        float3 t, v;
        basis(side, t, v);
        float r = chance(seed), s, c;
        sincos(2 * PI * chance(seed), s, c);
        d = normalize(sqrt(r) * (t * c + v * s) + sqrt(1 - r) * side);
        from = on + 0.002 * side;
        hit = nearest(w, from, d, 0, RAY_FAR, spread);
        if (hit.within && open_air) hit = nearest(w, from, d, hit.t + 0.001, RAY_FAR, spread);
        if (!open_air) keep *= paneLight(kept, from, d, hit.t < 0 ? SKY_FAR : hit.t);
        if (hit.t < 0) return got + keep * (!open_air ? openRadiance(params, d) : farLight(from + RAY_FAR * d, d, 0.1, params.cell.x));
        if (hit.within) return got;
        on = from + d * hit.t;
        if (any(hit.sent > 0) && lampStands(on)) return got;
    }
    // The uniform is asked though it is always so in the open build: with what follows left out, NVIDIA's compiler makes these
    // rays a third slower.
    if (hit.fine || (open_air && params.cell.z != 0)) {
        bool other = hit.fine && u.x < 0.5;
        float3 about = aboutLight(on, other ? -hit.n : hit.n, u.yz);
        return got + keep * (hit.fine ? 2 * (other ? hit.through : 1) : 1) * about;
    }
    float3 off = on + 0.002 * hit.n;
    float3 back = normalize(view.eye.xyz - from);
    float3 turned = hit.n;
    if (hit.t < 2 * ROOM_SIDES[0]) {
        turned *= select(hit.n * back > 0, float3(1), float3(0));
        turned = dot(turned, turned) > 0.05 ? normalize(turned) : back;
    }
    float4 more = roomLightMet(kept, rooms, off, turned, u);
    for (uint i = 0; i < 4 && more.w == 0; i++) {
        u = frac(u.yzx * float3(73, 79, 83) + 0.137);
        float far = 2 * ROOM_SIDES[0] * u.x;
        more = roomLightMet(kept, rooms, far < hit.t ? on - far * d : from + (far - hit.t) * back, i == 0 ? turned : (hit.t < 2 * ROOM_SIDES[0] ? back : -d), frac(u * 41));
    }
    float3 e = more.rgb * more.w;
    if (roomSide(rooms, off) == 0) e = openIrradiance(params, hit.n);
    return got + keep * e / PI;
}

float3 faceOf(uint id, float3 local, float dist, float3 n) {
    Pair pair = draws[id >> 7];
    Cluster c = clusters[pair.cluster & CLUSTER_MASK];
    uint first = c.index_offset + 3 * (id & 127);
    Instance i = instances[pair.instance];
    float3 a = standing(c, vertices[indices[first]]).position;
    float3 across = cross(standing(c, vertices[indices[first + 1]]).position - a, standing(c, vertices[indices[first + 2]]).position - a);
    float square = dot(across, across);
    if (square == 0) return n;
    float3 plane = rotate(i.rotation, across * rsqrt(square));
    if (abs(dot(local - (i.position - view.eye.xyz) - rotate(i.rotation, a) * i.scale, plane)) > 0.002 + 0.002 * dist) return n;
    return dot(plane, local) > 0 ? -plane : plane;
}

bool ofHair(uint id) {
    return id < VOXEL_BASE && isHair(materials[materialIndex(clusters[draws[id >> 7].cluster & CLUSTER_MASK])]);
}

bool foldless(uint id, bool leaf) {
    return raw || (leaf && params.leaf_folds == 0) || isGrass(id) || ofHair(id);
}

bool looksFrom(int2 px, out float3 local, out float3 n, out bool leaf, out bool cloth) {
    float d = depth.Load(int3(px, 0));
    local = 0;
    n = 0;
    leaf = false;
    cloth = false;
    if (d <= 0) return false;
    local = relativeAt(view, px, d);
    if (sunken(local)) return false;
    uint id = ids.Load(int3(px, 0));
    n = isGrass(id) ? float3(0, 1, 0) : NORMAL(depth, view, px, local);
    leaf = ofSplat(id);
    if (id < VOXEL_BASE) {
        Material m = materials[materialIndex(clusters[draws[id >> 7].cluster & CLUSTER_MASK])];
        cloth = m.two_sided == 2;
        leaf = cloth || isLeaf(m);
        n = isHair(m) ? -normalize(local) : faceOf(id, local, length(local), n);
    }
    return true;
}

struct Guide {
    uint ways[LOOK_WAYS / 4];
    float share;
    float most;

    uint upTo(int way) { return way < 0 ? 0 : ways[way >> 2] >> 8 * (way & 3) & 255; }

    float3 pick(float3 u) {
        float at = u.x * 255;
        int low = 0, high = LOOK_WAYS - 1;
        while (low < high) {
            int middle = (low + high) / 2;
            if (float(upTo(middle)) > at) high = middle;
            else low = middle + 1;
        }
        return wayAt((float2(low % LOOK_SIDE, low / LOOK_SIDE) + u.yz) / LOOK_SIDE);
    }

    float chanceOf(float3 d) {
        int2 c = min(int2(wayOf(d) * LOOK_SIDE), int(LOOK_SIDE) - 1);
        int way = c.y * int(LOOK_SIDE) + c.x;
        return float(upTo(way) - upTo(way - 1)) / 255 * LOOK_WAYS / (4 * PI);
    }
};

Guide guideAt(int2 px, float3 p, float3 n, float dist, float2 u) {
    Guide g = {};
    g.most = 0;
    int2 size = int2(lookGrid(params));
    int2 tile = clamp(int2(floor((float2(px) + 0.5) / float(lookTile(params)) + u - 0.5)), int2(0), size - 1);
    for (uint slot = 0; slot < LOOK_SLOTS; slot++) {
        uint i = LOOK_WORDS * (LOOK_SLOTS * uint(tile.y * size.x + tile.x) + slot);
        float4 stands = looks[i];
        if (stands.w == 0) continue;
        for (uint k = 0; k < 6; k++) g.most = max(g.most, FLUKE * luminance(looks[i + 2 + k].rgb));
        if (dot(looks[i + 1].xyz, n) < 0.9 || abs(dot(stands.xyz - p, n)) > 0.02 + 0.01 * dist) continue;
        for (uint k = 0; k < LOOK_WAYS / 16; k++) {
            uint4 four = asuint(looks[i + 10 + k]);
            for (uint j = 0; j < 4; j++) g.ways[4 * k + j] = four[j];
        }
        if (g.upTo(LOOK_WAYS - 1) == 255) g.share = GUIDED;
        break;
    }
    if (g.most == 0) g.most = FLT_MAX;
    return g;
}

static const float SUN_REACH = open_air ? 14 : 50;

bool stirs(uint id) {
    return isGrass(id) || (id < VOXEL_BASE && any(materials[materialIndex(clusters[draws[id >> 7].cluster & CLUSTER_MASK])].wind.xyz > 0));
}

uint sunAt(int2 px, uint turn) {
    float d = depth.Load(int3(px, 0));
    if (d <= 0) return 63;
    float3 local = relativeAt(view, px, d);
    float dist = length(local);
    float u = hash01(uint2(px), 16 + 4 * params.frame + turn);
    if (dist > SUN_REACH * (0.8 + 0.2 * u) || sunken(local)) return 63;
    float3 l = sky.sun_direction.xyz;
    float3 n = NORMAL(depth, view, px, local);
    float3 way = sunward(frac(float2(hash(uint2(px), 43), hash(uint2(px), 44)) + r2(4 * params.frame + turn)));
    float past;
    float3 from = rayStart(view.eye.xyz + local, n, dist, way, past);
    Traced w;
    if (blocked(w, from, way, past, RAY_FAR, STILL)) return 0;
    Kept kept;
    float glass = open_air ? 1 : paneLight(kept, from, l, RAY_FAR);
    int2 at;
    if (dot(n, l) <= 0 || !marched(depth, view, local, n, 0.12 * l, 0.08, u, at)) return uint(62 * glass);
    if (!stirs(ids.Load(int3(at, 0)))) return uint(62 * glass);
    return uint(62 * glass * smoothstep(0.6 * SUN_REACH, SUN_REACH, dist));
}

int sunPart() {
    return int(ceil(max(view.size.x, view.size.y) / 4096));
}

[shader("vertex")]
float4 vs_sun(uint vid : SV_VertexID) : SV_Position {
    float2 at = float2(vid << 1 & 2, vid & 2) * ceil(view.size / float(2 * sunPart())) / 1024;
    return float4(at.x - 1, 1 - at.y, 0, 1);
}

[shader("fragment")]
float fs_sun(float4 position : SV_Position) : SV_Depth {
    float2 most = ceil(view.size / float(2 * sunPart()));
    if (any(position.xy > most)) discard;
    uint4 seen;
    int2 at[4];
    uint dark = 0, lit = 0, all = 0, sum = 0;
    for (uint k = 0; k < 4; k++) {
        at[k] = min((2 * int2(position.xy) + int2(k & 1, k >> 1)) * sunPart(), int2(view.size) - 1);
        seen[k] = sunAt(at[k], 0);
        dark += seen[k] == 0 ? 1 : 0;
        lit += seen[k] != 0 && seen[k] != 63 ? 1 : 0;
        sum += seen[k] != 63 ? seen[k] : 0;
    }
    bool edge = !open_air && dark != 0 && lit != 0 && depth.Load(int3(at[0], 0)) > view.near / 6;
    bool shared = edge && stirs(ids.Load(int3(at[0], 0)));
    for (uint k = 0; k < 4; k++) {
        if (edge && seen[k] != 63) seen[k] = shared ? sum / (dark + lit) : (seen[k] + sunAt(at[k], 1) + sunAt(at[k], 2) + sunAt(at[k], 3)) / 4;
        all |= min(seen[k], 63) << (6 * k);
    }
    return all / 16777216.0;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_rays(uint3 group : SV_GroupID, uint of : SV_GroupIndex) {
    uint across = (uint(params.size.x) + 7) / 8;
    int2 gp = int2(8 * uint2(group.x % across, group.x / across) + uint2(of & 7, of >> 3));
    if (any(gp >= int2(params.size))) return;
    uint slot = params.frame & 1;
    Held h = {};
    float3 local, n;
    bool leaf, cloth;
    int2 px = min(gp * int(params.factor) + params.at, int2(view.size) - 1);
    const bool hair = ofHair(ids.Load(int3(px, 0)));
    if (!looksFrom(px, local, n, leaf, cloth)) {
        holding[heldAt(slot, gp)] = h;
        return;
    }
    float3 p = view.eye.xyz + local;
    float dist = length(local);
    if (open_air && (dist > params.cell.z || ofSplat(ids.Load(int3(px, 0))))) {
        h.from = packWay(n);
        holding[heldAt(slot, gp)] = h;
        return;
    }
    float3 t, b;
    basis(n, t, b);
    uint seed = (uint(gp.x) * 1973u + uint(gp.y) * 9277u) ^ (params.frame * 26699u + 0x9e3779b9u);
    chance(seed);
    float2 turn = float2(hash(uint2(gp), 41), hash(uint2(gp), 42));
    Held o = {};
    float3 q = 0;
    float age = 0;
    float4 was = projected(params.last_view_proj, 0, p - params.last_eye.xyz);
    float2 uv = float2(was.x / was.w * 0.5 + 0.5, 0.5 - was.y / was.w * 0.5);
    if (params.history != 0 && was.w > 0 && all(uv >= 0) && all(uv < 1)) {
        float2 last = (uv * params.scene - 0.5 - float2(params.last_at)) / float(params.factor);
        int2 base = int2(floor(last));
        float2 f = last - float2(base);
        float all = 0;
        for (uint k = 0; k < 4; k++) {
            int2 there = base + int2(k & 1, k >> 1);
            if (any(there < 0) || any(there >= int2(params.size))) continue;
            Held one = held[heldAt(1 - slot, there)];
            float3 stood = params.last_eye.xyz + lastRay(there * int(params.factor) + params.last_at) * f16tof32(one.seen);
            if (!alike(one, p, n, dist, leaf, stood)) continue;
            float w = ((k & 1) != 0 ? f.x : 1 - f.x) * (k >> 1 != 0 ? f.y : 1 - f.y) + 0.01;
            all += w;
            age += w * float(heldAge(one));
            if (chance(seed) * all >= w) continue;
            o = one;
            q = stood;
        }
        age /= max(all, 0.01);
    }
    uint worth = 1;
    if (!open_air && !stirs(ids.Load(int3(px, 0))) && params.history != 0 && was.w > 0 && (any(uv < 0) || any(uv >= 1))) worth = uint(clamp(EDGE_WORTH / max(length(uv * params.scene - float2(px)), 1), 1, YOUNG));
    float sum = 0;
    float brings = 0;
    uint many = age < YOUNG ? params.cones * worth : 1;
    Guide guide = {};
    guide.most = FLT_MAX;
    if (!leaf) guide = guideAt(px, p, n, dist, float2(chance(seed), chance(seed)));
    for (uint i = 0; i < many; i++) {
        float2 u = frac(turn + r2(params.frame * params.cones + i));
        float s, c;
        sincos(2 * PI * u.y, s, c);
        float3 d = normalize(sqrt(u.x) * (t * c + b * s) + sqrt(1 - u.x) * n);
        if (leaf && chance(seed) < 0.5) d = -d;
        if (chance(seed) < guide.share) d = guide.pick(float3(chance(seed), chance(seed), chance(seed)));
        float takesIt = takes(n, leaf, d);
        if (takesIt <= 0.001) continue;
        float likely = lerp(takesIt / (leaf ? 2 * PI : PI), guide.share > 0 ? guide.chanceOf(d) : 0, guide.share);
        float3 at, facing;
        float past;
        float3 from = rayStart(p, n, dist, d, past);
        if (cloth && past > 0) past = beyond(from, d);
        if (hair) past = HAIR_DEEP;
        float3 light = lightAlong(from, past, d, 0.3, float3(chance(seed), chance(seed), chance(seed)), at, facing);
        float w = luminance(light) * takesIt / likely;
        if (w > guide.most) light *= guide.most / w;
        w = min(w, guide.most) / float(many);
        sum += w;
        if (chance(seed) * sum >= w) continue;
        h.at = at;
        h.facing = packWay(facing);
        h.light = packLight(light);
        brings = luminance(light) * takesIt;
    }
    h.seen = f32tof16(dist);
    float total = 1;
    if (heldCount(o) != 0) {
        uint count = min(heldCount(o), HELD_MOST);
        float now = luminance(unpackLight(o.light)) * takes(n, leaf, normalize(o.at - p));
        float change = handed(o, view.eye.xyz + local * (f16tof32(h.seen) / dist), q);
        float w = now * o.weight * change * float(count);
        sum += w;
        if (change > 0 || o.weight <= 0) total += float(count);
        if (chance(seed) * sum < w) {
            h.at = o.at;
            h.facing = o.facing;
            h.light = o.light;
            brings = now;
        }
    }
    h.weight = brings > 0 ? sum / (total * brings) : 0;
    h.seen |= uint(total) * worth << 16 | (leaf ? 1u << 24 : 0) | min(uint(age + 0.5) + worth, LIGHT_FRAMES) << 25;
    h.from = packWay(n);
    holding[heldAt(slot, gp)] = h;
}

StructuredBuffer<uint> ray_links;
StructuredBuffer<uint2> shares;
RWStructuredBuffer<uint2> sharing;
StructuredBuffer<Motion> movers;
StructuredBuffer<Glazing> glazing;
RWStructuredBuffer<float4> lit_air;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_air(uint3 id : SV_DispatchThreadID) {
    int3 world = params.probe_origin.xyz + int3(id.x % PROBE_DIM.x, id.x / PROBE_DIM.x % PROBE_DIM.y, id.x / (PROBE_DIM.x * PROBE_DIM.y));
    int j = probeIndex(world) + 2;
    int3 lap = (world - (world & (PROBE_DIM - 1))) / PROBE_DIM & 7;
    float place = float(64 * (lap.x + 8 * (lap.y + 8 * lap.z)));
    float age = lit_air[j].w - place;
    if (params.history == 0 || age < 1 || age > 63) age = 0;
    uint seed = uint(world.x) * 1973u ^ uint(world.y) * 9277u ^ uint(world.z) * 26699u ^ params.frame * 0x9e3779b9u;
    chance(seed);
    float2 turn = float2(hash(uint2(world.xz), uint(world.y) & 255), hash(uint2(world.xz), 256 + (uint(world.y) & 255)));
    uint many = age < 8 ? 4 : 1;
    for (uint side = 0; side < 2; side++) {
        float3 found = 0;
        for (uint i = 0; i < many; i++) {
            float2 u = frac(turn + r2(params.frame * many + i));
            float s, c;
            sincos(2 * PI * u.y, s, c);
            float3 d = float3(sqrt(u.x) * c, (side == 0 ? 1 : -1) * sqrt(1 - u.x), sqrt(u.x) * s);
            float3 at, facing;
            found += lightAlong((2 * float3(world) + 1) * params.cell.x, 0, d, 0.3, float3(chance(seed), chance(seed), chance(seed)), at, facing);
        }
        lit_air[j + side] = float4(lerp(lit_air[j + side].rgb, PI * found / float(many), 1 / (age + 1)), side == 0 ? place + min(age + 1, 63) : 0);
    }
}

static const uint PARTNERS = 3;

int2 partner(int2 gp, uint k) {
    const int sides[PARTNERS] = {254, 230, 210};
    const uint starts[PARTNERS] = {0, 254 * 254, 254 * 254 + 230 * 230};
    uint seed = params.frame * 3 + k;
    chance(seed);
    uint bits = uint(chance(seed) * 16777216);
    int2 sign = int2(bits >> 21 & 1, bits >> 22 & 1) * 2 - 1;
    bool swap = (bits >> 20 & 1) != 0;
    int2 at = gp + int2(bits & 1023, bits >> 10 & 1023);
    at = ((swap ? at.yx : at) * sign % sides[k] + sides[k]) % sides[k];
    uint link = ray_links[starts[k] + at.y * sides[k] + at.x];
    int2 to = int2(int(link << 16) >> 16, int(link) >> 16) * sign;
    return gp + (swap ? to.yx : to);
}

float3 heldFrom(Held h, int2 gp) {
    int2 px = min(gp * int(params.factor) + params.at, int2(view.size) - 1);
    return view.eye.xyz + viewRay(view, float2(px) + 0.5) * f16tof32(h.seen);
}

float between(Held h, float3 p, float3 n, bool leaf) {
    float3 to = h.at - p;
    float square = dot(to, to);
    float3 d = to / sqrt(square);
    return takes(n, leaf, d) * max(dot(unpackWay(h.facing), -d), 0) / max(square, 1e-8);
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_share(uint3 group : SV_GroupID, uint of : SV_GroupIndex) {
    uint across = (uint(params.size.x) + 7) / 8;
    int2 gp = int2(8 * uint2(group.x % across, group.x / across) + uint2(of & 7, of >> 3));
    if (any(gp >= int2(params.size))) return;
    uint slot = params.frame & 1;
    Held mine = held[heldAt(slot, gp)];
    float3 p = heldFrom(mine, gp);
    float3 n = unpackWay(mine.from);
    float dist = f16tof32(mine.seen);
    bool leaf = (mine.seen >> 24 & 1) != 0;
    float more[PARTNERS];
    const bool hair = ofHair(ids.Load(int3(min(gp * int(params.factor) + params.at, int2(view.size) - 1), 0)));
    Traced w;
    for (uint k = 0; k < PARTNERS; k++) {
        more[k] = -1;
        int2 there = partner(gp, k);
        if (any(there < 0) || any(there >= int2(params.size))) continue;
        Held o = held[heldAt(slot, there)];
        float3 q = heldFrom(o, there);
        if (!alike(o, p, n, dist, leaf, q) || !alike(mine, q, unpackWay(o.from), f16tof32(o.seen), leaf, p)) continue;
        more[k] = 0;
        float own = between(o, q, unpackWay(o.from), leaf);
        float here = between(o, p, n, leaf);
        if (o.weight <= 0 || own <= 0 || here <= 0) continue;
        float3 to = o.at - p;
        float far = length(to);
        float past;
        float3 from = rayStart(p, n, dist, to / far, past);
        if (hair) past = min(HAIR_DEEP, 0.5 * far);
        to = o.at - from;
        far = length(to);
        if (!blocked(w, from, to / far, past, min(far, RAY_FAR) - 0.006)) more[k] = min(here / own, 10000);
    }
    sharing[gp.y * GI_GLOSS + gp.x] = uint2(f32tof16(more[0]) | f32tof16(more[1]) << 16, f32tof16(more[2]));
}

float shareOf(int2 gp, uint k) {
    uint2 v = shares[gp.y * GI_GLOSS + gp.x];
    return f16tof32(k == 0 ? v.x : (k == 1 ? v.x >> 16 : v.y));
}

/// Pairwise weights, after "ReSTIR PT Enhanced" (Lin et al. 2026).
float3 heldLight(int2 gp, float3 p, float3 n, bool leaf) {
    uint slot = params.frame & 1;
    Held mine = held[heldAt(slot, gp)];
    float many = 0;
    for (uint k = 0; k < PARTNERS; k++) many += shareOf(gp, k) >= 0 ? 1 : 0;
    float share = float(heldCount(mine)) / max(many, 1);
    float own = many > 0 ? 0 : 1;
    float3 sum = 0;
    for (uint k = 0; k < PARTNERS; k++) {
        float more = shareOf(gp, k);
        if (more < 0) continue;
        int2 there = partner(gp, k);
        Held o = held[heldAt(slot, there)];
        float count = float(heldCount(o));
        own += share / (count * max(shareOf(there, k), 0) + share) / many;
        if (more == 0) continue;
        float takesThere = takes(unpackWay(o.from), leaf, normalize(o.at - heldFrom(o, there)));
        sum += count / (count + share * more) / many * more * o.weight * takesThere * unpackLight(o.light);
    }
    if (mine.weight > 0) sum += own * mine.weight * takes(n, leaf, normalize(mine.at - p)) * unpackLight(mine.light);
    return sum;
}
#endif

#ifdef ROOMS
Sides sidesOf(uint i) {
    Sides s;
    for (uint k = 0; k < 6; k++) s.on[k] = looks[i + 2 + k].rgb;
    for (uint k = 0; k < 2; k++) s.slope[k] = looks[i + 8 + k].rgb;
    return s;
}

static const int2 LOOK_ROUND[25] = {
    int2(-1, -1), int2(0, -1), int2(1, -1), int2(-1, 0), int2(0, 0), int2(1, 0), int2(-1, 1), int2(0, 1), int2(1, 1),
    int2(-2, -2), int2(-1, -2), int2(0, -2), int2(1, -2), int2(2, -2), int2(-2, -1), int2(2, -1), int2(-2, 0), int2(2, 0), int2(-2, 1), int2(2, 1), int2(-2, 2), int2(-1, 2), int2(0, 2), int2(1, 2), int2(2, 2),
};

float4 lookLight(int2 px, float3 p, float3 n, float dist, out float age) {
    int2 size = int2(lookGrid(params));
    float side = lookTile(params);
    int2 tile = px / int(side);
    float3 e = 0;
    float total = 0;
    float own = 0;
    age = 0;
    for (uint k = 0; k < 25 * LOOK_SLOTS && (k < 9 * LOOK_SLOTS || own < 0.02); k++) {
        bool wide = k >= 9 * LOOK_SLOTS;
        int2 c = tile + LOOK_ROUND[k / LOOK_SLOTS];
        if (any(c < 0) || any(c >= size)) continue;
        uint i = LOOK_WORDS * (LOOK_SLOTS * uint(c.y * size.x + c.x) + k % LOOK_SLOTS);
        float4 stands = looks[i];
        if (stands.w == 0) continue;
        float3 to = stands.xyz - p;
        float off = abs(dot(to, n)) / (0.02 + 0.004 * dist);
        float4 clip = projectRelative(view, stands.xyz - view.eye.xyz);
        float2 away = abs((clip.xy / clip.w * float2(0.5, -0.5) + 0.5) * view.size - float2(px) - 0.5) / side;
        float w = max(1 - away.x, 0) * max(1 - away.y, 0) + 0.02 * max(1.5 - away.x, 0) * max(1.5 - away.y, 0);
        if (wide) w = 0.3 * max(3 - away.x, 0) * max(3 - away.y, 0);
        if (w <= 0) continue;
        float4 faces = looks[i + 1];
        w *= saturate(1.5 - off) * smoothstep(0.7, 0.95, dot(faces.xyz, n));
        if (wide) w *= 1 - own / 0.02;
        else {
            own += w;
            w += 0.01 / (1 + dot(to, to) / (LOOK_HAND * LOOK_HAND));
        }
        e += w * sidesOn(sidesOf(i), sideAxes(faces.xyz), n);
        total += w;
        age += w * faces.w;
    }
    if (total <= 0) return 0;
    age /= total;
    return float4(e / total, smoothstep(0, 0.004, total));
}
#endif

float3 lastRay(int2 px) {
    float3 ahead = params.last_view_proj[3].xyz;
    float2 shift = float2(dot(params.last_view_proj[0].xyz, ahead), dot(params.last_view_proj[1].xyz, ahead));
    float3 x = params.last_view_proj[0].xyz - shift.x * ahead;
    float3 y = params.last_view_proj[1].xyz - shift.y * ahead;
    float2 ndc = (float2(px) + 0.5) / params.scene * float2(2, -2) + float2(-1, 1) - shift;
    return normalize(lensRay(wideOf(params.last_view_proj), ahead, ahead + ndc.x * x / dot(x, x) + ndc.y * y / dot(y, y)));
}

float3 volumeLight(float3 p, float3 n, bool foliage, float3 fallback) {
    float3 sampleAt = p + (foliage ? 0 : 0.28 * params.cell.x) * n;
    float3 pos = 0.5 * (sampleAt * params.cell.y - 1) - float3(params.probe_origin.xyz);
    float3 edge = min(pos, float3(PROBE_DIM - 1) - pos);
    float blend = smoothstep(0, 2.5, min(edge.x,min(edge.y,edge.z)));
    if (blend <= 0) return fallback;
    int3 base = int3(floor(pos));
    float3 f = frac(pos);
    float3 total = 0;
    float support = 0;
    int3 face = int3(n.x<0 ? 1 : 0,n.y<0 ? 3 : 2,n.z<0 ? 5 : 4);
    float3 cosine = n*n;
    [loop] for (int i=0; i<8; i++) {
        int3 o = int3(i&1,(i>>1)&1,i>>2);
        float3 offset = float3(o)-f;
        float3 weights = 1-abs(offset);
        float weight = weights.x*weights.y*weights.z;
        if (!foliage) weight *= smoothstep(-0.34,0.16,dot(n,offset));
        int mid = cellIndex(params,0,sampleAt+offset*params.cell.x);
        if (mid<0 || weight<0.0001) continue;
        int j = probeIndex(params.probe_origin.xyz+base+o);
        float4 light = probes[j+face.x]*cosine.x + probes[j+face.y]*cosine.y + probes[j+face.z]*cosine.z;
        weight *= light.a * exp(-grid[mid].a*length(offset)*params.cell.x);
        if (foliage) light.rgb += probes[j+(face.x^1)].rgb*cosine.x + probes[j+(face.y^1)].rgb*cosine.y + probes[j+(face.z^1)].rgb*cosine.z;
        total += weight * light.rgb;
        support += weight;
    }
    return lerp(fallback,total/max(0.001,support),blend*0.68*smoothstep(0.04,0.48,support));
}

float3 nearbyLight(int2 px, float3 p, float3 n, bool twoSides, float3 farLight, float reach) {
    float3 eye = view.eye.xyz - p;
    float distance = length(eye);
    float cell = params.cell.x;
    float radius = min(112.0, view.proj_px * reach / max(distance, 0.01 * cell));
    if (radius < 3) return farLight;
    float3 v = eye / distance;
    float phase = frac(hash(uint2(px), 23) + float(params.frame) * 0.618034);
    float3 change = 0;
    float weightSum = 0;
    const int directions = 4;
    [loop] for (int slice = 0; slice < directions; ++slice) {
        float angle = (float(slice) + phase) * (2 * PI / directions);
        float2 axis = float2(cos(angle), sin(angle));
        uint seen = 0;
        [loop] for (int k = 0; k < 5; ++k) {
            float t = float(k) / 4;
            int2 hit = px + int2(round(axis * (1.4 + (radius - 1.4) * t * t)));
            if (any(hit < 0) || any(hit >= int2(view.size))) break;
            float z = depth.Load(int3(hit,0));
            if (z <= 0) continue;
            float3 q = view.eye.xyz + relativeAt(view, hit,z);
            float3 delta = q - p;
            float len = length(delta);
            if (len < 0.012 * cell || len >= reach) continue;
            float nv = dot(n, delta) / len;
            float cosine = saturate((twoSides ? abs(nv) : nv) - 0.055);
            if (cosine <= 0) continue;
            float along = dot(delta,v);
            float span = sqrt(max(0, dot(delta,delta) - along * along));
            uint id = ids.Load(int3(hit,0));
            bool thin = isGrass(id) || (id < VOXEL_BASE && ((id >> 27) & TWO_SIDED_LIST) != 0);
            float thickness = (thin ? 0.035 : 0.20) * cell;
            float front = along / len;
            float behind = along - thickness;
            float back = behind * rsqrt(max(1e-8, span * span + behind * behind));
            uint a = uint(clamp(round(16 * (1 + back)), 0, 32));
            uint b = uint(clamp(round(16 * (1 + front)), 0, 32));
            if (a >= b) continue;
            uint mask = (0xffffffffu << a) & (0xffffffffu >> (32u - b));
            uint fresh = mask & ~seen;
            if (fresh == 0) continue;
            seen |= mask;
            float weight = float(countbits(fresh)) * cosine * (1 - smoothstep(0.28 * reach,reach,len));
            float4 clip = projected(params.last_view_proj, 0, q - params.last_eye.xyz);
            if (clip.w <= 0) continue;
            float2 uv = (clip.xy / clip.w) * float2(0.5,-0.5) + 0.5;
            if (any(uv < 0) || any(uv >= 1)) continue;
            int2 last = int2(uv * params.scene);
            float prevDist = abs(history.Load(int3(last / int(params.factor),0)).a);
            float expected = length(q - params.last_eye.xyz);
            float tolerance = 0.025 * cell + 0.018 * expected;
            float confidence = 1 - smoothstep(tolerance, 2 * tolerance, abs(prevDist - expected));
            if (confidence <= 0) continue;
            float3 incoming = last_lit.Load(int3(last,0)).rgb;
            float3 estimate = farLight / (twoSides ? 2 * PI : PI);
            float3 reflected = clamp(incoming, 0, 2.5 * estimate);
            weight *= confidence * (thin ? 0.42 : 1);
            weightSum += weight;
            change += (reflected - estimate) * weight;
        }
    }
    float solidAngle = 4 * PI / (32 * directions);
    float covered = weightSum * solidAngle / (twoSides ? 2 * PI : PI);
    float fade = 1 - smoothstep(9, 32, distance * params.cell.y);
    return max(farLight + change * (solidAngle * fade * 0.65 / max(1.0, covered)), 0.05 * farLight);
}

[shader("vertex")]
float4 vs_main(uint vid : SV_VertexID) : SV_Position {
    return fullScreen(vid);
}

#ifdef ROOMS
float2 glossSize() {
    return ceil(params.scene / float(params.gloss_factor));
}

[shader("vertex")]
float4 vs_gloss(uint vid : SV_VertexID) : SV_Position {
    float2 uv = float2((vid & 1) * 2, vid & 2) * (glossSize() / float2(GI_SIZE));
    return float4(uv.x * 2 - 1, 1 - uv.y * 2, 0, 1);
}
#endif

[shader("vertex")]
float4 vs_gather(uint vid : SV_VertexID) : SV_Position {
    float2 uv = float2((vid & 1) * 2, vid & 2) * (params.size / float2(GI_SIZE));
    return float4(uv.x * 2 - 1, 1 - uv.y * 2, 0, 1);
}

[shader("vertex")]
float4 vs_filter(uint vid : SV_VertexID) : SV_Position {
    float2 uv = float2((vid & 1) * 2, vid & 2) * params.size;
    return float4(2 * uv.x / GI_SIZE.x - 1, 1 - uv.y / GI_SIZE.y, 0, 1);
}

float2 foldOct(float2 p) {
    return (1-abs(p.yx))*float2(p.x<0?-1:1,p.y<0?-1:1);
}

float surfaceClass(uint id, bool foliage) {
    return isGrass(id) ? 1 : (id == TERRAIN_ID ? 2 : (foliage ? 3 : 4));
}

float3 decodeNormal(float2 e) {
    e.x -= 4 * round(e.x * 0.25);
    float3 n = float3(e, 1-abs(e.x)-abs(e.y));
    if (n.z<0) n.xy = foldOct(n.xy);
    return normalize(n);
}

float3 groundTransfer(float3 p, float3 n) {
    float2 uv=p.xz*params.inverse_world + 0.5;
    const float2 dirs[4]={float2(1,0),float2(-1,0),float2(0,1),float2(0,-1)};
    float4 obstruction=horizons.SampleLevel(sky_sampler,uv,0);
    float3 lit=0;
    float total=0;
    [unroll] for (int i=0;i<4;i++) {
        float2 dir=dirs[i];
        float blocked=obstruction[i];
        float3 axis=normalize(float3(dir.x,1.4,dir.y));
        float weight=saturate(dot(n,axis));
        lit+=weight*skyIrradiance(axis)*(1-0.88*blocked*blocked);
        total+=weight;
    }
    return lit/max(0.001,total);
}

[shader("fragment")]
float4 fs_gather(float4 position : SV_Position) : SV_Target {
    int2 gp = int2(position.xy);
    if (any(gp >= int2(params.size))) discard;
    int2 px = min(gp * int(params.factor) + params.at, int2(view.size) - 1);
    float d = depth.Load(int3(px, 0));
    if (d <= 0) return float4(openIrradiance(params, float3(0, 1, 0)) + openIrradiance(params, float3(0, -1, 0)), NO_SURFACE);
    float3 local = relativeAt(view, px, d);
    if (sunken(local)) return float4(openIrradiance(params, float3(0, 1, 0)), NO_SURFACE);
    float3 p = view.eye.xyz + local;
#ifdef RAYS
    float3 n = unpackWay(held[heldAt(params.frame & 1, gp)].from);
#else
    float3 n = NORMAL(depth, view, px,local);
#endif
    uint id = ids.Load(int3(px, 0));
    if (isGrass(id)) n = float3(0, 1, 0);
    bool foliage = ofSplat(id);
    if (isWood(id)) n = -normalize(local);
    bool cloth = false;
    if (id < VOXEL_BASE) {
        Material m = materials[materialIndex(clusters[draws[id >> 7].cluster & CLUSTER_MASK])];
        cloth = m.two_sided == 2;
        foliage = cloth || isLeaf(m);
    }
    float3 e = 0;
    float blend = HISTORY_BLEND;
#ifdef ROOMS
    Kept kept;
    float age = 0;
#ifdef RAYS
    float open = foldless(id, foliage) ? 1 : unfolded(px, local, planeNormal(depth, view, px, local), FOLD_LINES, uint2(gp));
    float4 near = float4(heldLight(gp, p, n, foliage), open_air ? (ofSplat(id) ? 0 : raysFind(params, length(local))) : 1);
    blend = lerp(blend, 1 / float(max(heldAge(held[heldAt(params.frame & 1, gp)]), 1)), near.w);
    const bool fine = false;
#else
    float4 near = (cloth || !foliage) && !isGrass(id) ? lookLight(px, p, n, length(local), age) : 0;
    if (near.w > 0) blend = max(blend, 1 / (age + 1));
    bool fine = isGrass(id) || (foliage && !cloth);
    if (near.w < 1 && !fine) {
        float4 of = roomLight(kept, rooms, p, n, -local / length(local));
        near = float4(lerp(of.rgb, near.rgb, near.w), max(of.w, near.w));
    }
    if (cloth) {
        float4 behind = 0;
        for (uint level = 0; level < ROOM_LEVELS && behind.w == 0; level++) for (int i = -3; i <= 3; i++) {
            float4 there = roomLight(kept, rooms, level, p + float3(0, 0.75 * float(i) * ROOM_SIDES[0], 0), -n, local / length(local), ROOM_BEHIND);
            behind += float4(there.rgb * there.w, there.w);
        }
        behind = behind.w > 0 ? float4(behind.rgb / behind.w, near.w) : 0;
        near = float4(near.rgb + behind.rgb, min(near.w, behind.w));
    }
#endif
    if (near.w < 1) {
#endif
    Cells cells;
    uint cones = params.cones;
#ifndef RAYS
    if (foliage && !isWood(id)) cones = max(cones, 4);
#endif
    e = gather(cells, params, cones, p, n, uint2(px), 11);
    if (foliage && !isWood(id)) e += gather(cells, params, cones, p, -n, uint2(px), 13);
    if (params.inverse_world>0 && (id==TERRAIN_ID || isGrass(id)))
        e=lerp(e,groundTransfer(p,n),lerp(0.22,0.56,smoothstep(28,180,length(local))));
    if (params.probe_origin.w == 1) e=volumeLight(p,n,foliage && !isWood(id),e);
    if (isWood(id)) e *= 2;
#ifdef ROOMS
    if (fine && !isGrass(id)) {
        float4 about = roomLightAbout(kept, rooms, p);
        float bright = luminance(about.rgb);
        float walled = about.w * (1 - smoothstep(0.3, 0.6, 2 * bright / max(luminance(e), 1e-6))) * (1 - smoothstep(0.5, 1, bright / (OUTSIDE * rooms.shut)));
        e = lerp(e, 2 * about.rgb / DEEP_LEAF, walled);
    }
    }
    e = lerp(e, near.rgb, near.w);
#endif
    float dist = length(local);
    float side = foliage ? -1.0 : 1.0;
    if (!raw && params.history != 0) {
#ifndef RAYS
        if (params.screen_bounce != 0 && params.history == 1 && dist < 32 * params.cell.x && !isGrass(id) && id != CANOPY_ID
#ifdef ROOMS
            && near.w <= 0.5
#endif
        )
            e = nearbyLight(px, p, n, foliage, e, 1.15 * params.cell.x);
#endif
        float4 c = projected(params.last_view_proj, 0, local + (view.eye.xyz - params.last_eye.xyz));
        float2 uv = float2(c.x / c.w * 0.5 + 0.5, 0.5 - c.y / c.w * 0.5);
        if (c.w > 0 && all(uv >= 0) && all(uv < 1)) {
            float2 at = (uv * params.scene - 0.5 - float2(params.last_at)) / float(params.factor);
            int2 base = int2(floor(at));
            float2 f = frac(at);
            float last = length(p - params.last_eye.xyz);
            float tolerance = (foliage ? 0.14 : 0.065) * last + 0.06 * params.cell.x;
            float3 sum = 0;
            float confidence = 0, left = 0;
            [unroll] for (uint i=0; i<4; ++i) {
                int2 offset = int2(i & 1, i >> 1);
                float4 h = history.Load(int3(clamp(base + offset, int2(0), int2(params.size) - 1), 0));
                float weight = (offset.x == 0 ? 1-f.x : f.x) * (offset.y == 0 ? 1-f.y : f.y);
                weight *= 1 - smoothstep(0.5 * tolerance, tolerance, abs(h.a * side - last));
#ifdef ROOMS
                if (!foliage) weight *= saturate(1.5 - abs(dot(lastRay(clamp(base + offset, int2(0), int2(params.size) - 1) * int(params.factor) + params.last_at) * h.a - (p - params.last_eye.xyz), n)) / (0.005 * last + 0.005));
#endif
                float4 stat=moments.Load(int3(clamp(base+offset,int2(0),int2(params.size)-1),0));
                float agreement=dot(n,decodeNormal(stat.zw));
                if (round(stat.z*0.25) != surfaceClass(id,foliage)) weight *= 0.12;
#ifdef RAYS
                const float least = foliage ? 0.18 : 0;
#else
                const float least = 0.18;
#endif
                weight *= lerp(least,1.0,smoothstep(0.12,0.88,foliage?abs(agreement):agreement));
                sum += weight * abs(h.rgb);
                left += weight * shareIn(h.rgb);
                confidence += weight;
            }
            if (confidence > 0.001) {
                float3 prev = sum/confidence;
                float change = abs(log2((1+luminance(e))/(1+luminance(prev))));
                float keep = (1-blend) * smoothstep(0,0.24,confidence);
                if (params.probe_origin.w == 1)
                    keep *= 1 - 0.43*smoothstep(0.72,2.4,change);
                e = lerp(e,prev,keep);
#ifdef RAYS
                open = lerp(open, left / confidence, keep);
#endif
            }
        }
    }
#ifdef RAYS
    if (!raw) e = withShare(e, open, hash01(uint2(gp), 65 + params.frame));
#endif
    return float4(e, dist * side);
}

[shader("fragment")]
float4 fs_stats(float4 position : SV_Position) : SV_Target {
    int2 i=int2(position.xy);
    if (any(i>=int2(params.size))) discard;
    int2 px=min(i*int(params.factor)+params.at,int2(view.size)-1);
    float d=depth.Load(int3(px,0));
    if(d<=0) return 0;
    float3 at=relativeAt(view, px,d);
    uint id=ids.Load(int3(px,0));
#ifdef RAYS
    float3 n = unpackWay(held[heldAt(params.frame & 1, i)].from);
#else
    float3 n=isGrass(id) ? float3(0,1,0) : NORMAL(depth, view, px,at);
#endif
    float4 light=history.Load(int3(i,0));
    float kind=surfaceClass(id, light.a<0);
    float y=log2(1+max(0,luminance(abs(light.rgb))));
    float2 m=float2(y,y*y);
    if(params.history!=0) {
        float4 last=projected(params.last_view_proj, 0, at + (view.eye.xyz - params.last_eye.xyz));
        if(last.w>0) {
            float2 uv=(last.xy/last.w)*float2(0.5,-0.5)+0.5;
            if(all(uv>=0) && all(uv<1)){
                int2 prev=min(int2(uv*params.scene)/int(params.factor),int2(params.size)-1);
                float4 old=moments.Load(int3(prev,0));
                float alignment=dot(decodeNormal(old.zw),n);
                float keep=smoothstep(0.4,0.95,alignment)*(1-smoothstep(0.4,1.5,abs(y-old.x)));
                if (round(old.z*0.25)==kind) m=lerp(m,old.xy,0.8*keep);
            }
        }
    }
#ifdef RAYS
    uint lit = heldAge(held[heldAt(params.frame & 1, i)]);
    if ((light.a > 0 || (open_air && lit > 0)) && lit < (open_air ? 1 : 2) * YOUNG) {
        float3 about = float3(y, y * y, 1);
        for (int k = 0; k < 25; k++) {
            int2 q = i + int2(k % 5, k / 5) - 2;
            if (k == 12 || any(q < 0) || any(q >= int2(params.size))) continue;
            float4 other = history.Load(int3(q, 0));
            if (other.a * light.a <= 0 || abs(other.a) >= 60000) continue;
            if (light.a < 0 ? abs(other.a - light.a) > 0.01 - 0.02 * light.a
                            : abs(dot(viewRay(view, float2(q * int(params.factor) + params.at) + 0.5) * other.a - at, n)) > 0.004 * light.a + 0.003) continue;
            float x = log2(1 + luminance(abs(other.rgb)));
            about += float3(x, x * x, 1);
        }
        about /= about.z;
        m.y = max(m.y, m.x * m.x + about.y - about.x * about.x);
    }
#endif
    float2 oct=n.xy/max(dot(abs(n),1),1e-5);
    if (n.z<0) oct=foldOct(oct);
    return float4(m,oct.x+4*kind,oct.y);
}

[shader("fragment")]
float4 fs_filter(float4 position : SV_Position) : SV_Target {
    int2 i=int2(position.xy);
    if(any(i>=int2(params.size))) discard;
    float4 center=history.Load(int3(i,0));
    if(params.screen_bounce==0 || center.a>=60000) return center;
    float4 stat=moments.Load(int3(i,0));
    float sigma=sqrt(max(0,stat.y-stat.x*stat.x));
    float3 n=decodeNormal(stat.zw);
    float3 sum=center.rgb;
    float total=1;
    float3 ray = lastRay(i * int(params.factor) + params.at);
    const int2 taps[4]={int2(1,0),int2(-1,0),int2(0,1),int2(0,-1)};
    int rings = params.probe_origin.w == 1 && sigma>0.055 ? 2 : 1;
    [loop] for(int k=0;k<4*rings;k++) {
        int2 q=clamp(i+taps[k%4]*(1+k/4),int2(0),int2(params.size)-1);
        float4 light=history.Load(int3(q,0));
        float4 other=moments.Load(int3(q,0));
        if (round(other.z*0.25)!=round(stat.z*0.25)) continue;
        float agreement=dot(n,decodeNormal(other.zw));
        float trust=smoothstep(0.45,0.95,center.a<0?abs(agreement):agreement);
        trust*=saturate(1-abs(light.a-center.a)/(0.06*abs(center.a)+0.08*params.cell.x));
        if (params.on >= 2 && center.a > 0) trust *= saturate(1.5 - abs(dot(ray * center.a - lastRay(q * int(params.factor) + params.at) * light.a, n)) / (0.004 * center.a + 0.004));
        trust*=saturate(1-abs(stat.x-other.x)/(0.16+2*sigma));
        float w=trust*lerp(0.04,0.38,smoothstep(0.012,0.20,sigma));
        if(k>=4) w*=0.48;
        sum+=light.rgb*w;
        total+=w;
    }
    return float4(sum/total,center.a);
}

#ifdef RAYS
struct Clean {
    int2 i;
    float4 center;
    float4 stat;
    float3 n;
    float3 p;
    float sigma;
    float alike;
    float3 sum;
    float3 left;
    float square;
    float total;

    float2 half_step() { return float2(params.at) + 0.5; }

    float on(int2 q, float far, float4 other) {
        if (far >= 60000 || round(other.z * 0.25) != round(stat.z * 0.25)) return 0;
        if (center.a < 0) return saturate(1.5 - abs(abs(far) + center.a) / (0.02 * abs(center.a) + 0.01));
        float w = smoothstep(0.85, 0.99, dot(n, decodeNormal(other.zw)));
        return w * saturate(1.5 - abs(dot(viewRay(view, float2(q * int(params.factor)) + half_step()) * abs(far) - p, n)) / (0.004 * abs(center.a) + 0.003));
    }

    [mutating]
    void add(float3 light, float w) {
        float open = shareIn(light);
        light = abs(light);
        sum += w * light;
        left += w * float3(open, open * open, open * luminance(light));
        square += w * dot(light, light);
        total += w;
    }

    float4 mean() {
        float3 m = sum / total;
        float shared = 0.4 * sigma * (1 + luminance(m));
        return float4(m, max(square / total - dot(m, m), 0.0225 * dot(m, m)) / max(total - 1, 1e-3) + shared * shared);
    }

    [mutating]
    void take(int2 o, float w) {
        int2 q = i + o;
        if (any(q < 0) || any(q >= int2(params.size))) return;
        float4 light = history.Load(int3(q, 0));
        float4 other = moments.Load(int3(q, 0));
        add(light.rgb, w * on(q, light.a, other) * exp(-abs(alike - other.x) / (SHARE_FLICKER * sigma + SHARE_STOPS)));
    }
};

Clean cleaning(int2 i) {
    Clean c = {};
    c.i = i;
    c.center = history.Load(int3(i, 0));
    if (c.center.a >= 60000) return c;
    c.stat = moments.Load(int3(i, 0));
    c.n = decodeNormal(c.stat.zw);
    c.p = viewRay(view, float2(i * int(params.factor)) + c.half_step()) * abs(c.center.a);
    float all = 0;
    for (int k = 0; k < 9; k++) {
        int2 q = clamp(i + int2(k % 3, k / 3) - 1, int2(0), int2(params.size) - 1);
        float4 m = moments.Load(int3(q, 0));
        float w = k == 4 ? 1 : c.on(q, history.Load(int3(q, 0)).a, m);
        c.sigma += w * sqrt(max(0, m.y - m.x * m.x));
        c.alike += w * m.x;
        all += w;
    }
    c.sigma /= all;
    c.alike /= all;
    c.add(c.center.rgb, max(exp(-abs(c.alike - c.stat.x) / (SHARE_FLICKER * c.sigma + SHARE_STOPS)), 1e-3));
    return c;
}

[shader("fragment")]
float4 fs_smooth(float4 position : SV_Position) : SV_Target {
    int2 i = int2(position.xy);
    if (any(i >= int2(params.size))) discard;
    Clean c = cleaning(i);
    if (c.total == 0) return c.center;
    Clean beside = c;
    if (c.center.a > 0) for (int k = 0; k < BESIDE * BESIDE; k++) if (k != BESIDE * BESIDE / 2) beside.take(int2(k % BESIDE, k / BESIDE) - BESIDE / 2, 1);
    float dist = abs(c.center.a);
    float4 here = projected(view.view_proj, view.eye.xyz, view.eye.xyz + c.p);
    float4 above = projected(view.view_proj, view.eye.xyz, view.eye.xyz + c.p + 0.01 * dist * c.n);
    float2 up = (above.xy / above.w - here.xy / here.w) * float2(view.size.x, -view.size.y);
    float flat = c.center.a < 0 ? 1 : clamp(abs(dot(c.p, c.n)) / dist, 0.02, 1);
    up = dot(up, up) > 1e-6 ? normalize(up) : float2(0, 1);
    float turn = 2 * PI * hash(uint2(i), 51 + (params.frame & 63));
    uint taps = open_air || c.center.a < 0 ? SMOOTH_TAPS : SMOOTH_TAPS * uint(clamp(ceil(c.sigma / 0.1), 1, 4));
    for (uint k = 0; k < taps; k++) {
        float r = sqrt((float(k) + 0.5) / float(taps)), s, a;
        sincos(turn + 2.3999632 * float(k), s, a);
        c.take(int2(round(SMOOTH_REACH / float(params.factor) * r * (a * float2(-up.y, up.x) + s * flat * up))), exp(-2 * r * r));
    }
    float3 light = c.sum / c.total;
    c.left /= c.total;
    float3 folded = withShare(light, foldShare(c.left, luminance(light)), hash01(uint2(i), 66 + params.frame));
    float share = shareIn(folded);
    folded /= 1 - share * (1 - c.left.x);
    if (c.center.a > 0) {
        float4 own = beside.mean();
        float clear = 1 / (1 - share * (1 - beside.left.x / beside.total));
        float3 by = clear * own.rgb - abs(folded);
        folded *= 1 + by * saturate(1 - DOUBT * clear * clear * own.w / max(dot(by, by), 1e-12)) / max(abs(folded), 1e-6);
    }
    float few = 1 - smoothstep(4, 9, c.total);
    if (few > 0) {
        bool leaf = open_air && c.center.a < 0;
        float2 about = 0;
        float4 kin = float4(abs(c.center.rgb), 1);
        for (int k = 0; k < (leaf ? 18 : 9); k++) {
            int2 q = i + (k < 9 ? 3 : 6) * (int2(k % 3, k / 3 % 3) - 1);
            if (k % 9 == 4 || any(q < 0) || any(q >= int2(params.size))) continue;
            float4 l = history.Load(int3(q, 0));
            if (abs(l.a) < 60000) about += float2(luminance(abs(l.rgb)), 1);
            if (leaf && l.a < 0 && abs(l.a - c.center.a) < -0.2 * c.center.a) kin += float4(abs(l.rgb), 1);
        }
        if (kin.w >= 4) folded = select(folded < 0, -1, 1) * lerp(abs(folded), kin.rgb / kin.w, few);
        else if (about.y > 0) folded *= lerp(1, min(1, 1.2 * about.x / (about.y * max(luminance(light), 1e-6))), few);
    }
    return float4(folded, c.center.a);
}

float unfolded(int2 px, float3 local, float3 n, uint lines, uint2 place) {
    uint2 start = uint2(4 * float2(hash(place, 51), hash(place, 52)));
    return max(openAbout(depth, view, px, local, n, lines, start, params.frame), 0.2);
}

[shader("fragment")]
float4 fs_finish(float4 position : SV_Position) : SV_Target {
    int2 px = int2(position.xy) * int(params.gloss_factor) + int(params.gloss_factor) / 2;
    if (any(px >= int2(params.scene))) discard;
    float2 at = (float2(px) - float2(params.at)) / float(params.factor);
    int2 base = int2(round(at));
    float3 local, n;
    bool leaf, cloth;
    if (!looksFrom(px, local, n, leaf, cloth)) return float4(abs(history.Load(int3(clamp(base, int2(0), int2(params.size) - 1), 0)).rgb), NO_SURFACE);
    float dist = length(local);
    uint id = ids.Load(int3(px, 0));
    float kind = surfaceClass(id, leaf);
    float open = foldless(id, leaf) ? 1 : unfolded(px, local, planeNormal(depth, view, px, local), FOLD_LINES, uint2(position.xy));
    float4 light[9];
    float weights[9];
    float4 near = 0;
    float3 faces[9];
    float turning[9];
    float4 round_mean = 0;
    float3 mean = 0;
    float2 like = 0;
    float all = 0;
    for (int k = 0; k < 9; k++) {
        weights[k] = 0;
        turning[k] = 0;
        int2 q = base + int2(k % 3, k / 3) - 1;
        if (any(q < 0) || any(q >= int2(params.size))) continue;
        light[k] = history.Load(int3(q, 0));
        light[k].rgb = abs(light[k].rgb) * (1 - shareIn(light[k].rgb) * (1 - open));
        float far = abs(light[k].a);
        if (far >= 60000) continue;
        float4 stat = moments.Load(int3(q, 0));
        float2 off = float2(q) - at;
        float w = exp(-dot(off, off) / 1.6);
        near += float4(w * light[k].rgb, w) / (1 + 400 * abs(far / dist - 1));
        if (round(stat.z * 0.25) != kind) continue;
        faces[k] = decodeNormal(stat.zw);
        float facing = dot(n, faces[k]);
        if (leaf) w *= lerp(0.2, 1, abs(facing)) * saturate(1.5 - abs(far - dist) / (0.04 * dist + 0.02));
        else {
            w *= saturate(1.5 - abs(dot(viewRay(view, float2(q * int(params.factor) + params.at) + 0.5) * far - local, n)) / (0.004 * dist + 0.003));
            turning[k] = w * smoothstep(0.3, 0.8, facing);
            round_mean += turning[k] * float4(light[k].rgb, 1);
            mean += turning[k] * faces[k];
            w *= smoothstep(0.85, 0.99, facing);
        }
        weights[k] = w;
        like += w * float2(stat.x, sqrt(max(0, stat.y - stat.x * stat.x)));
        all += w;
    }
    float side = leaf ? -1 : 1;
    round_mean.rgb /= max(round_mean.w, 1e-6);
    mean /= max(round_mean.w, 1e-6);
    float turns = round_mean.w > 0 ? smoothstep(0.002, 0.01, 1 - dot(mean, mean)) : 0;
    if (turns > 0) {
        float3 way = n - mean, slope = 0;
        float square = dot(way, way), spread = 0;
        float3 least = 1e9, most = 0;
        for (int k = 0; k < 9; k++) {
            if (turning[k] == 0) continue;
            float along = dot(faces[k] - mean, way);
            slope += turning[k] * along * light[k].rgb;
            spread += turning[k] * along * along;
            least = min(least, light[k].rgb);
            most = max(most, light[k].rgb);
        }
        round_mean.rgb = clamp(round_mean.rgb + square * slope / (spread + 0.002 * round_mean.w * square + 1e-9), least, most);
    }
    float found = smoothstep(0.5, 2.5, all);
    if (found < 1) {
        near.rgb /= max(near.w, 1e-6);
        float age;
        float4 told = leaf || isGrass(id) ? 0 : lookLight(px, view.eye.xyz + local, n, dist, age);
        near.rgb = lerp(near.rgb, told.rgb * open, open_air ? 0 : told.w);
        if (found == 0) return float4(near.rgb, side * dist);
    }
    like /= all;
    float3 sum = 0;
    float total = 0;
    for (int k = 0; k < 9; k++) {
        if (weights[k] == 0) continue;
        float w = weights[k] * max(exp(-abs(like.x - log2(1 + luminance(light[k].rgb))) / (SHARE_FLICKER * like.y + SHARE_STOPS)), 1e-3);
        sum += w * light[k].rgb;
        total += w;
    }
    return float4(lerp(near.rgb, lerp(sum / total, round_mean.rgb, turns), found), side * dist);
}

[shader("vertex")]
float4 vs_finish(uint vid : SV_VertexID) : SV_Position {
    float2 uv = float2((vid & 1) * 2, vid & 2) * glossSize();
    return float4(2 * uv.x / GI_SIZE.x - 1, 1 - uv.y / GI_SIZE.y, 0, 1);
}
#endif

#ifdef ROOMS
static const float GLOSS_ALPHA = 0.06;

#ifdef RAYS
bool mirrors(uint id, float3 local, float dist, inout float3 n, out float alpha, out float metal, out float curve, out float bend, out bool skin) {
    Pair pair = draws[id >> 7];
    Cluster c = clusters[pair.cluster & CLUSTER_MASK];
    Material m = materials[materialIndex(c)];
    alpha = metal = curve = bend = 0;
    skin = any(m.skin.rgb > 0) && m.vary.z == 0;
    if (isLeaf(m)) return false;
    Instance i = instances[pair.instance];
    Vertex v[3];
    for (uint k = 0; k < 3; k++) v[k] = standing(c, vertices[indices[c.index_offset + 3 * (id & 127) + k]]);
    float3 across = rotate(i.rotation, v[1].position - v[0].position) * i.scale, up = rotate(i.rotation, v[2].position - v[0].position) * i.scale;
    float3 at = local - (i.position - view.eye.xyz) - rotate(i.rotation, v[0].position) * i.scale;
    float3 plane = cross(across, up);
    float square = max(dot(plane, plane), 1e-24);
    float x = saturate(dot(cross(at, up), plane) / square), y = saturate(dot(cross(across, at), plane) / square);
    float2 uv0 = float2(v[0].u, v[0].v), a = float2(v[1].u, v[1].v) - uv0, b = float2(v[2].u, v[2].v) - uv0;
    float2 uv = uv0 + x * a + y * b;
    float turned = a.x * b.y - a.y * b.x;
    float wide = dist / view.proj_px * sqrt(abs(turned) * rsqrt(square));
    float4 mr = texelAt(m.metallic_roughness_texture, 1, roughs0, roughs1, roughs2, roughs3, colour_sampler, uv, wide);
    float rough = saturate(mr.g * m.roughness_factor);
    metal = saturate(mr.b * m.metallic_factor);
    bool coated = m.coat.w > 0.5 && m.skin.w < 0.05;
    if (coated) rough = m.skin.w;
    if (rough - (skin ? 0 : 0.1 * metal) > (skin ? 0.7 : 0.45)) return false;
    alpha = max(rough * rough, 0.002);
    bend = max(length(v[1].normal - v[0].normal) / max(length(across), 1e-6), length(v[2].normal - v[0].normal) / max(length(up), 1e-6));
    float3 smooth = rotate(i.rotation, v[0].normal + x * (v[1].normal - v[0].normal) + y * (v[2].normal - v[0].normal));
    float3 a_way = v[1].position - v[0].position, b_way = v[2].position - v[0].position;
    curve = (dot(v[1].normal - v[0].normal, a_way) + dot(v[2].normal - v[0].normal, b_way)) / max((dot(a_way, a_way) + dot(b_way, b_way)) * i.scale, 1e-12);
    if (dot(smooth, local) > 0) curve = -curve;
    smooth = normalize(dot(smooth, local) > 0 ? -smooth : smooth);
    if (dot(smooth, n) > 0.5) n = smooth;
    if (m.normal_texture != 0 && turned != 0 && !coated) {
        float2 xy = texelAt(m.normal_texture, 0.5, bumps0, bumps1, bumps2, bumps3, colour_sampler, uv, wide).xy * 2 - 1;
        float3 along = normalize((across * b.y - up * a.y) * sign(turned)), down = normalize((up * a.x - across * b.x) * sign(turned));
        // glTF's v runs down the image and its normal maps' green runs up it.
        n = normalize((along * xy.x - down * xy.y) * m.normal_scale + n * sqrt(saturate(1 - dot(xy, xy))));
    }
    return true;
}
#endif

static bool past_new = false;
static float past_blur = 1;

float4 pastGloss(float3 local, float3 p, float3 n) {
    float4 clip = projected(params.last_view_proj, 0, local + (view.eye.xyz - params.last_eye.xyz));
    float2 uv = clip.xy / clip.w * float2(0.5, -0.5) + 0.5;
    if (clip.w <= 0 || any(uv < 0) || any(uv >= 1)) return 0;
    float2 at = (uv * params.scene - 0.5 - float(params.gloss_factor / 2)) / float(params.gloss_factor);
    int2 base = int2(floor(at));
    float2 f = at - float2(base);
    float3 from = p - params.last_eye.xyz;
    float near = 0.005 * length(from) + 0.005;
    float4 sum = 0;
    float most = 0, blur = 0;
    for (uint k = 0; k < 4; k++) {
        int2 o = int2(k & 1, k >> 1);
        int2 q = clamp(base + o, int2(0), int2(glossSize()) - 1);
        float4 old = history.Load(int3(q + int2(GI_GLOSS, 0), 0));
        if (old.a <= 0) continue;
        float w = (o.x != 0 ? f.x : 1 - f.x) * (o.y != 0 ? f.y : 1 - f.y);
        w *= saturate(1.5 - abs(dot(lastRay(q * int(params.gloss_factor) + int(params.gloss_factor) / 2) * old.a - from, n)) / near);
        sum += float4(w * abs(old.rgb), w);
        blur += w * shareIn(old.rgb);
        if (w > most) past_new = (f32tof16(old.a) & 1) != 0;
        most = max(most, w);
    }
    if (sum.w > 0) past_blur = blur / sum.w;
    return float4(sum.rgb / max(sum.w, 1e-6), sum.w);
}

float leans(float x, float alpha, bool skin) {
    if (skin) {
        float share = filmShare(sqrt(alpha));
        alpha *= x < share ? 0.3 : 1;
        x = x < share ? x / share : (x - share) / (1 - share);
    }
    return alpha * sqrt(x / (1.1 - x));
}

#ifdef RAYS
void goBack(uint id, inout float3 at, inout float3 image, inout float3 plane, float3 n, float curve) {
    if (params.moved == 0 || id >= VOXEL_BASE) return;
    uint k = findMotion(movers, params.moved, draws[id >> 7].instance);
    if (k == params.moved) return;
    Instance now = movers[k].current, was = movers[k].previous;
    float4 undo = float4(-now.rotation.xyz, now.rotation.w);
    float3 shown = image - 2 * dot(image - at, n) * n;
    at = was.position - view.eye.xyz + rotate(was.rotation, rotate(undo, at - (now.position - view.eye.xyz))) * (was.scale / now.scale);
    plane = rotate(was.rotation, rotate(undo, plane));
    n = rotate(was.rotation, rotate(undo, n));
    float high = dot(shown - at, n);
    image = at + (shown - at - 2 * high * n) / max(1 + 2 * curve * high, 0.25);
}
#endif

[shader("fragment")]
float4 fs_gloss(float4 position : SV_Position) : SV_Target {
    int2 gp = int2(position.xy);
    if (any(gp >= int2(glossSize()))) discard;
    int2 px = min(gp * int(params.gloss_factor) + int(params.gloss_factor) / 2, int2(view.size) - 1);
    float d = depth.Load(int3(px, 0));
    // Never so: WebGPU's automatic layout leaves out what an entry point does not name, and this one takes the gather's group.
    if (params.factor == 0) return moments.Load(0) + horizons.Load(0) + probes[0] + looks[0];
    if (d <= 0) return float4(0, 0, 0, NO_SURFACE);
    float3 local = relativeAt(view, px, d);
    float dist = length(local);
    uint id = ids.Load(int3(px, 0));
    if (id >= VOXEL_BASE && (id != TERRAIN_ID || open_air)) return float4(0, 0, 0, -dist);
    if (open_air && (dist > params.cell.z || sunken(local))) return float4(0, 0, 0, -dist);
    float alpha = GLOSS_ALPHA, bend = 0;
    if (id < VOXEL_BASE) {
        Material m = materials[materialIndex(clusters[draws[id >> 7].cluster & CLUSTER_MASK])];
        if (isLeaf(m) || (m.metallic_roughness_texture == 0 && m.roughness_factor > 0.55)) return float4(0, 0, 0, -dist);
    }
    float3 p = view.eye.xyz + local;
    float3 plane = NORMAL(depth, view, px, local);
    float3 n = plane;
    bool skin = false;
#ifdef RAYS
    float metal = 0, curve = 0;
    if (id < VOXEL_BASE && !mirrors(id, local, dist, n, alpha, metal, curve, bend, skin)) return float4(0, 0, 0, -dist);
    bool bare = open_air && metal > 0.5 && alpha > GLOSS_SPREAD;
    filtered = bare;
    float3 stood = local, self = local, faced = plane;
    if (params.history != 0) goBack(id, stood, self, faced, n, curve);
    float4 kept = !raw && params.history != 0 && alpha > GLOSS_SPREAD ? pastGloss(stood, view.eye.xyz + stood, faced) : 0;
    if (alpha > BLURRY && !bare && kept.w > 0.5 && (((gp.x >> 1) + (gp.y >> 1) + int(params.frame)) & 1) != 0) return float4(withShare(kept.rgb, past_blur, hash01(uint2(gp), 64 + params.frame)), f16tof32(f32tof16(dist) & ~1u | (past_new ? 1 : 0)));
#endif
    float3 t, b;
    basis(n, t, b);
    float2 u = frac(float2(hash(uint2(px), 31), hash(uint2(px), 32)) + float(params.frame) * float2(0.7548777, 0.5698403));
    float s, c;
    sincos(2 * PI * u.y, s, c);
    float3 h = normalize(n + leans(u.x, alpha, skin) * (t * c + b * s));
    float3 r = reflect(local / dist, h);
    r = normalize(r + max(0.02 - dot(r, n), 0) * n);
#ifdef RAYS
    bool few = open_air || stirs(id);
    uint many = !raw && (bare || (alpha > GLOSS_SPREAD && kept.w < 0.24 && !few)) ? 4 : 1;
    float usual = 0, age;
    if (many > 1 && !few) usual = luminance(lookLight(px, p, n, dist, age).rgb) + rooms.shut;
    float3 light = 0;
    float reach = 0, all = 0;
    for_gloss = true;
    for (uint i = 0; i < many; i++) {
        if (i > 0) {
            float2 v = frac(u + float2(0.7548777, 0.5698403) * float(i) * 7);
            sincos(2 * PI * v.y, s, c);
            r = reflect(local / dist, normalize(n + leans(v.x, alpha, skin) * (t * c + b * s)));
            r = normalize(r + max(0.02 - dot(r, n), 0) * n);
        }
        float3 met, facing;
        float own;
        float3 from = rayStart(p, n, dist, r, own);
        float3 one = lightAlong(from, own, r, alpha + params.gloss_factor / view.proj_px, frac(float3(u, u.x + 0.5 + 0.37 * float(i)) * float3(97, 89, 83)), met, facing);
        float w = many > 1 && !few ? usual / (usual + luminance(one)) : 1;
        light += w * one;
        reach += w * length(met - p);
        all += w;
    }
    light /= max(all, 1e-6);
    reach /= max(all, 1e-6);
#else
    const bool few = true;
    Kept kept;
    float side = roomSide(rooms, p);
    float skip = min(0.35 / dot(r, n), 1.5) * side;
    float3 from = p + skip * r;
    RoomRay ray = traceRoom(kept, rooms, 0, from, r, true, sunLight(params));
    for (uint i = 1; i <= 4; i++) {
        int2 at;
        if (sight(depth, view, local + 0.25 * float(i) * skip * r, at) != HIDDEN) continue;
        ray.light = roomLight(kept, rooms, p, n, -local / dist).rgb * (0.5 / PI);
        ray.kept = 0;
        ray.t = 0;
        break;
    }
    float3 light = ray.light;
    float reach = ray.t;
    if (ray.kept > 0.01) {
        Cells cells;
        Cone cone = march(cells, params, from + r * ray.t, r, 0.1, side > 0 ? 0.5 : finestSide(params, p), 0);
        light += ray.kept * (cone.light + cone.kept * openRadiance(params, r));
        reach += 30 * ray.kept;
    }
    if (params.history == 1 && ray.kept < 0.5) {
        float3 met = from + r * (ray.t + 0.5 * ROOM_SIDES[0]);
        float4 clip = projected(params.last_view_proj, 0, met - params.last_eye.xyz);
        float2 uv = clip.xy / clip.w * float2(0.5, -0.5) + 0.5;
        if (clip.w > 0 && all(uv > 0) && all(uv < 1)) {
            int2 last = int2(uv * params.scene);
            float expected = length(met - params.last_eye.xyz);
            float off = abs(abs(history.Load(int3(last / int(params.factor), 0)).a) - expected);
            float2 rim = min(uv, 1 - uv);
            if (dot(decodeNormal(moments.Load(int3(last / int(params.factor), 0)).zw), r) < 0) light = lerp(light, last_lit.Load(int3(last, 0)).rgb, (1 - ray.kept) * (1 - smoothstep(0.12, 0.3, off)) * smoothstep(0, 0.05, min(rim.x, rim.y)));
        }
    }
#endif
#ifdef RAYS
    if (raw) return float4(light, dist);
    float blur = glossBlur(alpha * abs(dot(local, n)) / dist, reach, dist, bend, params.gloss_factor / view.proj_px);
    if (params.history == 0) return float4(withShare(light, blur, hash01(uint2(gp), 64 + params.frame)), dist);
#else
    const float blur = 1;
    if (params.history == 0) return float4(light, dist);
#endif
    float3 image = local * (1 + reach / dist), at = local;
#ifdef RAYS
    goBack(id, at, image, plane, n, curve);
#endif
    float4 past = pastGloss(image, view.eye.xyz + at, plane);
    if (past.w < 0.24) {
        float4 here = pastGloss(at, view.eye.xyz + at, plane);
        past = float4(lerp(here.rgb, past.rgb, past.w / 0.24), max(here.w, past.w));
    }
    float most = 4 * luminance(past.rgb) + rooms.shut;
    if (past.w > 0 && (few || params.on != 3)) light *= min(1, most / max(luminance(light), 1e-6));
#ifdef RAYS
    blur = lerp(blur, past_blur, (1 - GLOSS_BLEND) * smoothstep(0, 0.24, past.w));
#endif
    light = lerp(light, past.rgb, glossPast(glossShare(blur)) * smoothstep(0, 0.24, past.w));
#ifdef RAYS
    bool fresh = bare || alpha > GLOSS_SPREAD && !few && (past.w < 0.24 || (past_new && hash01(uint2(gp), 48 + params.frame) > 0.06));
    return float4(withShare(light, blur, hash01(uint2(gp), 64 + params.frame)), f16tof32(f32tof16(dist) & ~1u | (fresh ? 1 : 0)));
#else
    return float4(light, dist);
#endif
}

#ifdef RAYS
[shader("vertex")]
MirrorOut vs_glazing(uint vid : SV_VertexID) {
    return MirrorOut(view, glazing, vid);
}

[shader("fragment")]
float4 fs_glazing(MirrorOut input) : SV_Target {
    int2 px = int2(input.position.xy) * 2;
    if (view.near / input.position.z > view.near / max(depth.Load(int3(px, 0)), 1e-7) + 0.02) discard;
    float3 d = reflect(normalize(input.world - view.eye.xyz), facing(glazing[input.pane], view.eye.xyz));
    float3 at, met;
    float3 u = frac(float3(hash(uint2(px), 31), hash(uint2(px), 32), hash(uint2(px), 33)) + float(params.frame) * float3(0.8191725, 0.6710436, 0.5497005));
    sun_rays = 4;
    return float4(lightAlong(input.world, 0.002, d, 2 / view.proj_px, u, at, met), 1);
}
#endif

[shader("vertex")]
float4 vs_gloss_filter(uint vid : SV_VertexID) : SV_Position {
    float2 uv = float2((vid & 1) * 2, vid & 2) * glossSize() + float2(GI_GLOSS, 0);
    return float4(2 * uv.x / GI_SIZE.x - 1, 1 - uv.y / GI_SIZE.y, 0, 1);
}

[shader("fragment")]
float4 fs_gloss_filter(float4 position : SV_Position) : SV_Target {
    int2 i = int2(position.xy) - int2(GI_GLOSS, 0);
    int2 most = int2(glossSize());
    if (any(i < 0) || any(i >= most)) discard;
    float4 center = history.Load(int3(i, 0));
    if (raw || center.a < 0) return center;
#ifdef RAYS
    float blur = shareIn(center.rgb), beside = glossBeside(glossShare(blur));
#else
    const float beside = 0.5;
#endif
    float3 sum = 0;
    float total = 0, square = 0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float4 v = history.Load(int3(clamp(i + int2(x, y), int2(0), most - 1), 0));
        v.rgb = abs(v.rgb);
        float w = 4 * (x != 0 ? beside : 1) * (y != 0 ? beside : 1) * saturate(1 - abs(v.a - center.a) / (0.05 * center.a + 0.02));
        sum += w * v.rgb;
        square += w * luminance(v.rgb) * luminance(v.rgb);
        total += w;
    }
    float3 mean = sum / max(total, 1e-4);
#ifdef RAYS
    float y = luminance(mean), rough = sqrt(max(square / max(total, 1e-4) - y * y, 0)) / max(y, 1e-6);
    float wide = (f32tof16(center.a) & 1) != 0 ? smoothstep(0.05, 0.2, rough) * blur : 0;
    if (wide > 0) {
        float3 about = total * mean;
        int2 px = min(i * int(params.gloss_factor) + int(params.gloss_factor) / 2, int2(view.size) - 1);
        float3 at = open_air ? relativeAt(view, px, depth.Load(int3(px, 0))) : 0, n = open_air ? NORMAL(depth, view, px, at) : 0;
        for (int k = 0; k < 24; k++) {
            float r = 9 * sqrt((float(k) + 0.5) / 24), s, c;
            sincos(2.3999632 * float(k) + 6.2831853 * hash01(uint2(i), params.frame), s, c);
            int2 q = clamp(i + int2(round(r * float2(c, s))), int2(0), most - 1);
            float4 v = history.Load(int3(q, 0));
            float w = 4 * exp(-r * r / 40) * saturate(1 - abs(v.a - center.a) / (0.02 * center.a + 0.01)) * float(f32tof16(v.a) & 1);
            if (open_air) {
                int2 there = min(q * int(params.gloss_factor) + int(params.gloss_factor) / 2, int2(view.size) - 1);
                w *= saturate(1.5 - abs(dot(relativeAt(view, there, depth.Load(int3(there, 0))) - at, n)) / (0.0005 * center.a));
            }
            about += w * abs(v.rgb);
            total += w;
        }
        mean = lerp(mean, about / total, wide);
    }
    mean = asfloat(asuint(mean) | asuint(center.rgb) & 0x80000000);
#endif
    return float4(mean, center.a);
}
#endif
