import shared;
import sky;

static const int3 ROOM_DIM = int3(128, 64, 128);
static const uint ROOM_CELLS = 128 * 64 * 128;
static const uint ROOM_LEVELS = 2;
static const float ROOM_SIDES[ROOM_LEVELS] = { 0.125, 0.25 };
static const float3 ROOM_SHIFT = float3(0.047, 0.041, 0.053);
static const uint ROOM_BRICKS = 2 * ROOM_CELLS;
static const uint ROOM_LINKS = ROOM_BRICKS + ROOM_CELLS / 32;
static const uint ROOM_LINK = (1u << 24) - 1;
static const uint ROOM_WORDS = ROOM_LINKS + ROOM_CELLS;
static const uint ROOM_PANES = ROOM_LEVELS * ROOM_WORDS;
static const uint ROOM_PANE = 14;
static const uint ROOM_LEAF = 1u << 28;
static const uint ROOM_SOLID = 1u << 29;
static const uint ROOM_FACES = 1 << 19;
static const uint ROOM_RAYS = 4;
static const uint ROOM_NEW = 96;
static const uint ROOM_NEW_OUTSIDE = 8;
static const float OUTSIDE = 100;
static const uint ROOM_TURNS = 4;
static const uint ROOM_SAMPLES = 512;
static const uint ROOM_LIST = 1 << 16;
static const uint ROOM_PAIRS = 1 << 18;
static const uint ROOM_THREADS = 65536;

static const uint LOOK_MAX = 28800;
static const uint LOOK_SLOTS = 2;
static const uint LOOK_SIDE = 8;
static const uint LOOK_WAYS = LOOK_SIDE * LOOK_SIDE;
static const uint LOOK_WORDS = 14;
static const float LOOK_HAND = 0.15;

struct Rooms {
    int4 origin[ROOM_LEVELS];
    int4 lo;
    int4 hi;
    uint level;
    uint first;
    uint instances;
    uint frame;
    uint threads;
    uint most;
    uint rays;
    uint spent;
    float shut;
};

uint newUntil(Rooms g, Face f) {
    return luminance(f.light) > OUTSIDE * g.shut ? ROOM_NEW_OUTSIDE : ROOM_NEW;
}

bool waits(Rooms g, uint at, uint n, uint turn) {
    return g.threads < n && (at / 64 + turn) % ROOM_TURNS != 0;
}

struct Face {
    float3 light;
    float sun;
    uint count;
    float3 albedo;
    uint cell;
};

static const uint BURIED = 1u << 31;

uint crossed(uint cell, uint way) {
    return cell >> (23 + 4 * way) & 15;
}

float crossedAt(uint crossed) {
    return (float(crossed & 3) + 0.5) / 4;
}

float3 spline(float f) {
    return float3(0.5 * (1 - f) * (1 - f), 0.75 - (f - 0.5) * (f - 0.5), 0.5 * f * f);
}

bool sameSide(uint own, uint its, int o, float f) {
    bool beyond = f > crossedAt(own);
    if (own != 0 && (o == 0 ? beyond != ((own & 4) != 0) : beyond != (o > 0))) return false;
    return o == 0 || its == 0 || ((its & 4) != 0) == (o < 0);
}

uint packColour(float3 c) {
    uint3 q = uint3(sqrt(saturate(c)) * 127 + 0.5);
    return q.r | q.g << 7 | q.b << 14;
}

float3 unpackColour(uint v) {
    float3 q = float3(v & 127, v >> 7 & 127, v >> 14 & 127) / 127;
    return q * q;
}

uint4 packFace(Face f) {
    return uint4(f32tof16(f.light.r) | f32tof16(f.light.g) << 16, f32tof16(f.light.b) | f32tof16(f.sun) << 16, f.count | packColour(f.albedo) << 11, f.cell);
}

Face unpackFace(uint4 v) {
    Face f;
    f.light = float3(f16tof32(v.x), f16tof32(v.x >> 16), f16tof32(v.y));
    f.sun = f16tof32(v.y >> 16);
    f.count = v.z & 0x7ff;
    f.albedo = unpackColour(v.z >> 11);
    f.cell = v.w;
    return f;
}

struct Measured {
    float3 light;
    float near;
    float3 across;
};

uint4 packMeasured(Measured m) {
    return uint4(f32tof16(m.light.r) | f32tof16(m.light.g) << 16, f32tof16(m.light.b) | f32tof16(m.near) << 16, f32tof16(m.across.r) | f32tof16(m.across.g) << 16, f32tof16(m.across.b));
}

Measured unpackMeasured(uint4 v) {
    Measured m;
    m.light = float3(f16tof32(v.x), f16tof32(v.x >> 16), f16tof32(v.y));
    m.near = f16tof32(v.y >> 16);
    m.across = float3(f16tof32(v.z), f16tof32(v.z >> 16), f16tof32(v.w));
    return m;
}

/// Clarberg 2008.
float3 wayAt(float2 u) {
    float2 q = 2 * u - 1;
    float s = 1 - (abs(q.x) + abs(q.y));
    float r = 1 - abs(s);
    float phi = r == 0 ? 0 : ((abs(q.y) - abs(q.x)) / r + 1) * PI / 4;
    float c = r * sqrt(max(2 - r * r, 0));
    return float3((q.x < 0 ? -1 : 1) * cos(phi) * c, (q.y < 0 ? -1 : 1) * sin(phi) * c, (s < 0 ? -1 : 1) * (1 - r * r));
}

float2 wayOf(float3 d) {
    float r = sqrt(max(1 - abs(d.z), 0));
    float y = r * atan2(abs(d.y), abs(d.x)) * 2 / PI;
    float2 q = d.z < 0 ? float2(1 - y, 1 - r + y) : float2(r - y, y);
    return 0.5 + 0.5 * float2(d.x < 0 ? -q.x : q.x, d.y < 0 ? -q.y : q.y);
}

float2 r2(uint i) {
    return float2(i * uint2(3242174889u, 2447445414u) >> 8) / 16777216.0;
}

interface IRooms {
    uint word(uint i);
    uint4 face(uint i);
}

float3 roomAt(uint level, float3 world) {
    return (world - ROOM_SHIFT) / ROOM_SIDES[level];
}

float3 roomWorld(uint level, float3 at) {
    return at * ROOM_SIDES[level] + ROOM_SHIFT;
}

bool inRoom(Rooms g, uint level, int3 c) {
    return all(c >= g.origin[level].xyz) && all(c < g.origin[level].xyz + ROOM_DIM);
}

uint roomIndex(int3 c) {
    int3 s = c & (ROOM_DIM - 1);
    return uint((s.z * ROOM_DIM.y + s.y) * ROOM_DIM.x + s.x);
}

int3 roomCell(Rooms g, uint level, uint i) {
    int3 s = int3(i % ROOM_DIM.x, (i / ROOM_DIM.x) % ROOM_DIM.y, i / (ROOM_DIM.x * ROOM_DIM.y));
    return g.origin[level].xyz + ((s - g.origin[level].xyz) & (ROOM_DIM - 1));
}

uint brickIndex(int3 c) {
    int3 s = (c & (ROOM_DIM - 1)) >> 2;
    return uint((s.z * (ROOM_DIM.y / 4) + s.y) * (ROOM_DIM.x / 4) + s.x);
}

float3 roomCover(uint a, uint b) {
    return float3(countbits(a & 0xffff), countbits(a >> 16), countbits(b & 0xffff)) / 16;
}

float3 roomMet(uint a, uint b, float3 p, float3 d, float3 inv, float t0, float t1) {
    uint3 rays = uint3(a & 0xffff, a >> 16, b & 0xffff);
    float3 met = float3(countbits(rays.x), countbits(rays.y), countbits(rays.z)) / 16 * abs(d) * (t1 - t0);
    for (uint k = 0; k < 3; k++) {
        uint quarters = b >> (16 + 4 * k) & 15;
        if (rays[k] == 0 || quarters == 0 || (quarters & (quarters - 1)) != 0) continue;
        float t = ((firstbitlow(quarters) + 0.5) / 4 - p[k]) * inv[k];
        float3 at = saturate(p + t * d) * 3.999;
        met[k] = t >= t0 && t < t1 ? float(rays[k] >> (uint(at[(k + 2) % 3]) * 4 + uint(at[(k + 1) % 3])) & 1) : 0;
    }
    return met;
}

float3 sideNormal(uint side) {
    float3 n = 0;
    n[side / 2] = (side & 1) == 0 ? 1 : -1;
    return n;
}

uint faceIndex(uint link, uint side) {
    uint sides = link >> 24;
    if ((sides >> side & 1) == 0) return 0;
    return (link & ROOM_LINK) + countbits(sides & ((1u << side) - 1));
}

struct RoomRay {
    float3 light;
    float kept;
    float t;
};

RoomRay followRoom<R : IRooms>(R r, Rooms g, uint level, float3 p, float3 d, bool lit, float3 sun) {
    RoomRay o = { float3(0), 1, 0 };
    float3 inv = 1 / select(abs(d) < 1e-6, float3(1e-6), d);
    int3 step = select(d >= 0, int3(1), int3(-1));
    int3 cell = int3(floor(p));
    float before = 1;
    float met = 0;
    float unlit = 0;
    uint base = level * ROOM_WORDS;
    for (uint i = 0; i < 220; i++) {
        if (!inRoom(g, level, cell)) break;
        uint brick = base + ROOM_BRICKS + 2 * brickIndex(cell);
        int3 at = cell & 3;
        uint bit = at.z * 16 + at.y * 4 + at.x;
        uint low = r.word(brick);
        uint high = r.word(brick + 1);
        if ((low | high) == 0) {
            int3 corner = (cell & ~3) + select(d >= 0, int3(4), int3(0));
            float3 out = (float3(corner) - p) * inv;
            float t = min(out.x, min(out.y, out.z));
            int3 to = int3(floor(p + d * t));
            if (out.x == t) to.x = corner.x + (step.x > 0 ? 0 : -1);
            else if (out.y == t) to.y = corner.y + (step.y > 0 ? 0 : -1);
            else to.z = corner.z + (step.z > 0 ? 0 : -1);
            cell = to;
            o.t = max(t, o.t);
            before = o.kept;
            met = 0;
            continue;
        }
        float3 out = (float3(cell + max(step, 0)) - p) * inv;
        float t = max(min(out.x, min(out.y, out.z)), o.t);
        if (((bit < 32 ? low >> bit : high >> (bit - 32)) & 1) != 0) {
            uint index = base + 2 * roomIndex(cell);
            uint more = r.word(index + 1);
            float3 cover = roomMet(r.word(index), more, p - float3(cell), d, inv, o.t, t);
            bool leaves = (more & (ROOM_LEAF | ROOM_SOLID)) == ROOM_LEAF;
            if (leaves) {
                before = o.kept;
                met = 0;
            }
            met += cover.x + cover.y + cover.z;
            float left = before * (1 - min(leaves ? met : met * 1.02, 1));
            if (lit && left < o.kept) {
                uint link = r.word(base + ROOM_LINKS + roomIndex(cell));
                float3 sent = 0;
                float total = 0;
                if (leaves) for (uint side = 2; side < 4; side++) {
                    uint face = faceIndex(link, side);
                    if (face == 0) continue;
                    Face f = unpackFace(r.face(face));
                    sent += f.albedo * (1.62 * f.light + 0.81 * sun * f.sun);
                    total += 1;
                }
                else for (uint k = 0; k < 3; k++) {
                    uint side = 2 * k + (d[k] > 0 ? 1 : 0);
                    uint face = faceIndex(link, side);
                    if (cover[k] <= 0 || face == 0) continue;
                    Face f = unpackFace(r.face(face));
                    sent += cover[k] * f.albedo * (f.light + sun * f.sun * max(-sign(d[k]) * sky.sun_direction[k], 0));
                    total += cover[k];
                }
                if (total > 0) o.light += (o.kept - left) / PI * sent / total;
                else unlit += o.kept - left;
            }
            o.kept = left;
            if (left < 0.01) break;
            if (leaves) {
                before = left;
                met = 0;
            }
        } else {
            before = o.kept;
            met = 0;
        }
        o.t = t;
        if (out.x <= out.y && out.x <= out.z) cell.x += step.x;
        else if (out.y <= out.z) cell.y += step.y;
        else cell.z += step.z;
    }
    if (unlit > 0 && 1 - o.kept - unlit > 0.05) o.light *= (1 - o.kept) / (1 - o.kept - unlit);
    return o;
}

float roomSide(Rooms g, float3 world) {
    for (uint level = 0; level < ROOM_LEVELS; level++)
        if (g.origin[level].w != 0 && inRoom(g, level, int3(floor(roomAt(level, world))))) return ROOM_SIDES[level];
    return 0;
}

float paneLight<R : IRooms>(R r, float3 from, float3 d, float far) {
    float kept = 1;
    uint count = r.word(ROOM_PANES);
    for (uint i = 0; i < count; i++) {
        uint at = ROOM_PANES + 1 + ROOM_PANE * i;
        float4 own[3];
        own[0] = asfloat(uint4(r.word(at), r.word(at + 1), r.word(at + 2), r.word(at + 3)));
        float slant = dot(own[0].xyz, d);
        float t = (own[0].w - dot(own[0].xyz, from)) / slant;
        if (!(t > 0.002 && t < far)) continue;
        float4 p = float4(from + t * d, -1);
        for (uint k = 1; k < 3; k++) own[k] = asfloat(uint4(r.word(at + 4 * k), r.word(at + 4 * k + 1), r.word(at + 4 * k + 2), r.word(at + 4 * k + 3)));
        float2 on = float2(dot(own[1], p), dot(own[2], p));
        if (any(on < 0) || any(on > 1)) continue;
        kept *= (1 - paneMirrors(asfloat(r.word(at + 12)), abs(slant))) * screenPasses(asfloat(r.word(at + 13)), abs(slant));
    }
    return kept;
}

RoomRay traceRoom<R : IRooms>(R r, Rooms g, uint level, float3 world, float3 d, bool lit, float3 sun) {
    RoomRay o = { float3(0), 1, 0 };
    for (; level < ROOM_LEVELS && o.kept > 0.01; level++) {
        if (g.origin[level].w == 0) continue;
        RoomRay part = followRoom(r, g, level, roomAt(level, world + d * o.t), d, lit, sun);
        o.light += o.kept * part.light;
        o.kept *= part.kept;
        o.t += part.t * ROOM_SIDES[level];
    }
    float glass = paneLight(r, world, d, o.t);
    o.light *= glass;
    o.kept *= glass;
    return o;
}

static const uint ROOM_ANY = 0;
static const uint ROOM_OWN = 1;
static const uint ROOM_BEHIND = 2;
static const uint ROOM_MET = 3;

float inTheLight(Rooms g, Face f) {
    return luminance(f.light) > g.shut ? 1 : 1e-4;
}

float4 roomLight<R : IRooms>(R r, Rooms g, uint level, float3 world, float3 n, float3 toward, uint which) {
    float3 q = roomAt(level, world) - 0.02 * n;
    int3 from = g.origin[level].xyz;
    float3 edge = min(q - float3(from), float3(from + ROOM_DIM) - q);
    float inside = saturate((min(edge.x, min(edge.y, edge.z)) - 1) / 8);
    if (g.origin[level].w == 0 || inside <= 0) return 0;
    uint links = level * ROOM_WORDS + ROOM_LINKS;
    float3 sum = 0;
    float total = 0;
    float wanted = 0;
    float against = 0;
    for (uint k = 0; k < 3; k++) {
        float facing = n[k] * n[k];
        if (facing < 0.03) continue;
        wanted += facing;
        uint side = 2 * k + (n[k] > 0 ? 0 : 1);
        uint u = (k + 1) % 3;
        uint v = (k + 2) % 3;
        float2 f = float2(frac(q[u]), frac(q[v]));
        float3 across = spline(f.x);
        float3 along = spline(f.y);
        uint2 own = 0;
        for (uint i = 0; i < 9; i++) {
            uint e = i == 0 ? 4 : (i <= 4 ? i - 1 : i);
            int2 o = int2(e % 3, e / 3) - 1;
            float w = facing * across[o.x + 1] * along[o.y + 1];
            int3 c = int3(floor(q));
            c[u] += o.x;
            c[v] += o.y;
            int out = n[k] > 0 ? 1 : -1;
            uint face = 0;
            for (uint j = 0; j < 3 && face == 0; j++) {
                int3 near = c;
                near[k] += j == 0 ? 0 : (j == 1 ? out : -out);
                face = faceIndex(r.word(links + roomIndex(near)), side);
            }
            if (face == 0) continue;
            Face found = unpackFace(r.face(face));
            if ((found.cell & BURIED) != 0) {
                int3 near = c;
                near[k] += out;
                uint outer = faceIndex(r.word(links + roomIndex(near)), side);
                if (which == ROOM_BEHIND) {
                    against += w;
                    continue;
                }
                if (outer != 0) found = unpackFace(r.face(outer));
            }
            uint2 its = uint2(crossed(found.cell, 0), crossed(found.cell, 1));
            if (i == 0) own = its;
            if (found.count == 0 || !sameSide(own.x, its.x, o.x, f.x) || !sameSide(own.y, its.y, o.y, f.y)) continue;
            if (which != ROOM_MET) w *= inTheLight(g, found);
            sum += w * found.light;
            total += w;
        }
    }
    if (which == ROOM_BEHIND) return total + against > 0 ? float4(sum / (total + 0.35 * against), inside) : 0;
    float lack = 1 - total / (0.3 * wanted);
    if (which == ROOM_OWN && lack > 0) return 0;
    if (lack > 0) {
        float3 round = 0;
        float found_all = 0;
        for (uint i = 0; i < 27; i++) {
            int3 c = int3(floor(q)) + int3(i % 3, i / 3 % 3, i / 9) - 1;
            uint link = r.word(links + roomIndex(c));
            if (link == 0) continue;
            for (uint side = 0; side < 6; side++) {
                float3 out = sideNormal(side);
                float w = max(dot(out, n), 0) + max(dot(out, toward), 0);
                uint face = w > 0.03 && dot(out, toward) > 0 ? faceIndex(link, side) : 0;
                if (face == 0) continue;
                Face found = unpackFace(r.face(face));
                if (found.count == 0) continue;
                float3 off = float3(c) + 0.5 * out + 0.5 - q;
                float3 near = max(1.5 - abs(off), 0);
                w *= near.x * near.x * near.y * near.y * near.z * near.z * smoothstep(-0.8, -0.2, dot(off, n)) * (which == ROOM_MET ? 1 : inTheLight(g, found));
                round += w * found.light;
                found_all += w;
            }
        }
        if (found_all > 0) {
            sum = lerp(total > 0 ? sum / total : 0, round / found_all, total > 0 ? lack : 1);
            total = 1;
        }
    }
    if (total <= 0) return 0;
    return float4(sum / total, inside);
}

bool faceNear<R : IRooms>(R r, uint links, int3 c, uint side, out Face found) {
    uint k = side >> 1;
    int out = (side & 1) == 0 ? 1 : -1;
    found = {};
    for (uint j = 0; j < 3; j++) {
        int3 near = c;
        near[k] += j == 0 ? 0 : (j == 1 ? out : -out);
        uint face = faceIndex(r.word(links + roomIndex(near)), side);
        if (face == 0) continue;
        found = unpackFace(r.face(face));
        if ((found.cell & BURIED) != 0) {
            near = c;
            near[k] += out;
            uint outer = faceIndex(r.word(links + roomIndex(near)), side);
            if (outer != 0) found = unpackFace(r.face(outer));
        }
        return found.count != 0;
    }
    return false;
}

float4 roomLightMet<R : IRooms>(R r, Rooms g, float3 world, float3 n, float3 u) {
    float3 facing = n * n;
    uint k = u.x < facing.x ? 0 : (u.x < facing.x + facing.y ? 1 : 2);
    uint side = 2 * k + (n[k] > 0 ? 0 : 1);
    uint2 along = uint2((k + 1) % 3, (k + 2) % 3);
    for (uint level = 0; level < ROOM_LEVELS; level++) {
        float3 q = roomAt(level, world) - 0.02 * n;
        float3 edge = min(q - float3(g.origin[level].xyz), float3(g.origin[level].xyz + ROOM_DIM) - q);
        if (g.origin[level].w == 0 || min(edge.x, min(edge.y, edge.z)) - 1 <= 8 * frac(u.x * 61)) continue;
        uint links = level * ROOM_WORDS + ROOM_LINKS;
        int3 c = int3(floor(q));
        Face own;
        if (!faceNear(r, links, c, side, own)) continue;
        float2 f = float2(frac(q[along.x]), frac(q[along.y]));
        int2 o = int2(floor(f + u.yz - 0.5));
        uint2 its = uint2(crossed(own.cell, 0), crossed(own.cell, 1));
        if (all(o == 0)) return sameSide(its.x, its.x, 0, f.x) && sameSide(its.y, its.y, 0, f.y) ? float4(own.light, 1) : 0;
        c[along.x] += o.x;
        c[along.y] += o.y;
        Face beside;
        if (faceNear(r, links, c, side, beside) && sameSide(its.x, crossed(beside.cell, 0), o.x, f.x) && sameSide(its.y, crossed(beside.cell, 1), o.y, f.y)) return float4(beside.light, 1);
        return sameSide(its.x, its.x, 0, f.x) && sameSide(its.y, its.y, 0, f.y) ? float4(own.light, 1) : 0;
    }
    return 0;
}

float4 roomLightAbout<R : IRooms>(R r, Rooms g, float3 world) {
    float3 q = roomAt(0, world);
    float3 edge = min(q - float3(g.origin[0].xyz), float3(g.origin[0].xyz + ROOM_DIM) - q);
    float inside = saturate((min(edge.x, min(edge.y, edge.z)) - 1) / 8);
    if (g.origin[0].w == 0 || inside <= 0) return 0;
    float3 sum = 0;
    float total = 0;
    for (uint i = 0; i < 27; i++) {
        int3 c = int3(floor(q)) + int3(i % 3, i / 3 % 3, i / 9) - 1;
        uint link = r.word(ROOM_LINKS + roomIndex(c));
        if (link == 0) continue;
        float3 near = max(1.5 - abs(float3(c) + 0.5 - q), 0);
        for (uint side = 0; side < 6; side++) {
            uint face = faceIndex(link, side);
            if (face == 0) continue;
            Face found = unpackFace(r.face(face));
            if (found.count == 0) continue;
            float w = near.x * near.y * near.z * inTheLight(g, found);
            sum += w * found.light;
            total += w;
        }
    }
    return float4(sum / max(total, 1e-9), inside * smoothstep(0, 0.05, total));
}

float4 roomLight<R : IRooms>(R r, Rooms g, float3 world, float3 n, float3 toward, uint which = ROOM_ANY) {
    float4 near = roomLight(r, g, 0, world, n, toward, which);
    if (near.w >= 1) return near;
    float4 far = roomLight(r, g, 1, world, n, toward, which);
    float w = near.w + (1 - near.w) * far.w;
    return w > 0 ? float4((near.w * near.rgb + (1 - near.w) * far.w * far.rgb) / w, w) : 0;
}
