// Lights the faces of the cells about the eye (shaders/rooms.slang), some each frame in turn: rays from a face find what
// the faces they meet send back, so each round adds a bounce; past the boxes they go on as cones through the indirect
// light's clipmap to the sky. Faces look the same ways at the same turn but for a shift by their place in a square of nine,
// which the average with those about it (shaders/roomsmooth.slang) puts together. A face that has counted all its samples
// rests until something changes.
import shared;
import cones;
import sky;
import rooms;

ConstantBuffer<Rooms> params;
ConstantBuffer<Gi> gi_params;
StructuredBuffer<uint> cells;
RWStructuredBuffer<uint4> faces;
StructuredBuffer<float4> grid;
RWStructuredBuffer<uint4> measured;

struct Cells : IGrid {
    float4 cell(uint index) {
        return grid[index];
    }
};

struct Kept : IRooms {
    uint word(uint i) {
        return cells[i];
    }
    uint4 face(uint i) {
        return faces[i];
    }
};

/// Half-width over distance of the cones past the box.
static const float FAR_TANGENT = 0.15;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_main(uint3 id : SV_DispatchThreadID) {
    uint n = min(faces[params.first].x, ROOM_FACES - 1);
    if (id.x >= min(n, params.threads)) return;
    uint at = params.first + 1 + (params.spent + id.x) % n;
    uint turn = params.threads < n ? (params.spent + id.x) / n : params.frame;
    Face f = unpackFace(faces[at]);
    uint count = min(f.count, params.most);
    bool fresh = count < newUntil(params, f);
    if (count >= ROOM_SAMPLES || (!fresh && waits(params, at, n, turn))) return;
    // At a cold start every face is new, and lit every frame instead.
    uint rays = fresh && params.threads < n ? max(params.rays, 4 * ROOM_RAYS) : params.rays;
    uint side = f.cell >> 20 & 7;
    float3 normal = sideNormal(side);
    uint2 ways = uint2(side / 2 + 1, side / 2 + 2) % 3;
    float3 t = 0;
    float3 b = 0;
    t[ways.x] = 1;
    b[ways.y] = 1;
    int3 cell = roomCell(params, params.level, f.cell & (ROOM_CELLS - 1));
    Kept kept;
    Cells far;
    float2 spot = 0.05 + 0.9 * r2(turn);
    for (uint k = 0; k < 2; k++) {
        // On the lit side of what stands across it.
        uint c = crossed(f.cell, k);
        if (c != 0) spot[k] = (c & 4) != 0 ? lerp(min(crossedAt(c) + 0.15, 0.95), 1, spot[k]) : max(crossedAt(c) - 0.15, 0.05) * spot[k];
    }
    // Nine neighbours look nine sets of ways, which the average of them puts together.
    float2 tile = float2(uint2(cell[ways.x], cell[ways.y]) % 3);
    float2 turned = tile / 3 + tile.yx / 9;
    float3 from = roomWorld(params.level, float3(cell) + 0.5 + 0.51 * normal + (spot.x - 0.5) * t + (spot.y - 0.5) * b);
    float3 sun = sunLight(gi_params);
    float3 light = 0;
    float near = 0;
    for (uint k = 0; k < rays; k++) {
        float2 u = frac(r2(turn * rays + k) + turned);
        float s, c;
        sincos(2 * PI * u.y, s, c);
        float3 d = (t * c + b * s) * sqrt(u.x) + normal * sqrt(max(1 - u.x, 1e-4));
        RoomRay ray = traceRoom(kept, params, params.level, from, d, true, sun);
        light += ray.light;
        near += 1 / max(ray.t, 0.5 * ROOM_SIDES[params.level]);
        if (ray.kept > 0.01) {
            Cone cone = march(far, gi_params, from + d * ray.t, d, FAR_TANGENT, 0.5, 0);
            light += ray.kept * (cone.light + cone.kept * openRadiance(gi_params, d));
        }
    }
    light *= PI / rays;
    float seen = 0;
    float3 l = sky.sun_direction.xyz;
    if (dot(l, normal) > 0 && any(sun > 0)) {
        RoomRay ray = traceRoom(kept, params, params.level, from, l, false, 0);
        seen = ray.kept;
        if (seen > 0.01) seen *= march(far, gi_params, from + l * ray.t, l, FAR_TANGENT, 0.5, 0).kept;
    }
    // Later samples count for more, as they hold more bounces.
    float more = float(rays) / ROOM_RAYS;
    float w = min(1, 3 * more / (count + 3 * more));
    Measured own = unpackMeasured(measured[at]);
    own.light = lerp(own.light, light, w);
    own.near = lerp(own.near, near / rays, w);
    measured[at] = packMeasured(own);
    f.sun = lerp(f.sun, seen, w);
    f.count = min(count + rays / ROOM_RAYS, ROOM_SAMPLES);
    faces[at] = packFace(f);
}
