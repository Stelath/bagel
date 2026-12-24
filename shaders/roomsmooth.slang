// Shares light between the faces of one surface (shaders/rooms.slang) after some have been lit: a face's own rays are few
// and a window is a small mark for them, so faces side by side come out unlike and a plain wall looks stained. Two passes,
// along each of a face's axes in turn, average what the faces within a metre measured, more of it for those with more
// samples. A walk ends where the surface does or something stands on it, so none crosses into another room. Faces that
// have things nearer or farther than this one count for less, and it looks less far the nearer things are, as light changes
// faster there, and the more samples it has. How alike their light is does not count: that would gather noise into spots.
import shared;
import rooms;

ConstantBuffer<Rooms> params;
StructuredBuffer<uint> cells;
RWStructuredBuffer<uint4> faces;
RWStructuredBuffer<uint4> measured; // see `Measured`

/// Metres a face looks each way at most, and as a share of how far off things are.
static const float REACH = 1;
static const float REACH_SHARE = 0.25;
/// Samples from which on it looks less far.
static const float ENOUGH = 96;

/// Whether something stands between a face and the next one along its axis `way` (0 or 1 after its own), from their cell
/// words; `on` for the way of greater coordinates.
bool parted(uint from, uint to, uint way, bool on) {
    uint a = crossed(from, way);
    uint b = crossed(to, way);
    return (a != 0 && ((a & 4) != 0) != on) || (b != 0 && ((b & 4) != 0) == on);
}

/// The face on side `side` of cell `c`, or of the next cell out or in where a slanted surface goes on; moves `c` there.
uint follow(inout int3 c, uint side) {
    for (uint j = 0; j < 3; j++) {
        int3 near = c + (j == 0 ? 0 : (j == 1 ? 1 : -1)) * int3(sideNormal(side));
        if (!inRoom(params, params.level, near)) continue;
        uint face = faceIndex(cells[params.level * ROOM_WORDS + ROOM_LINKS + roomIndex(near)], side);
        if (face == 0) continue;
        c = near;
        return face;
    }
    return 0;
}

/// Averages along axis `way` for the face at `at`; `again` for the second pass, over what the first left.
float3 spread(uint at, uint way, bool again) {
    uint4 own = faces[at];
    uint side = own.w >> 20 & 7;
    int3 step = 0;
    step[(side / 2 + 1 + way) % 3] = 1;
    // A row that lies half in a floor or a ceiling does not see what stands on it: the row beside it, on the lit side, does.
    int3 beside = 0;
    uint across = crossed(own.w, 1 - way);
    if (across != 0) beside[(side / 2 + 2 - way) % 3] = (across & 4) != 0 ? 1 : -1;
    Measured mine = unpackMeasured(measured[at]);
    uint count = own.z & 0x7ff;
    // In cells. A face's error falls with about that power of its samples.
    float reach = max(min(REACH, REACH_SHARE / max(mine.near, 0.01)) / ROOM_SIDES[params.level], 1) * min(1, pow(ENOUGH / count, 0.7)) + 1;
    float3 sum = count * (again ? mine.across : mine.light);
    float total = count;
    for (int on = -1; on <= 1; on += 2) {
        int3 c = roomCell(params, params.level, own.w & (ROOM_CELLS - 1));
        uint last = own.w;
        int3 row = c + beside;
        uint face = across == 0 ? 0 : follow(row, side);
        uint last_beside = face == 0 ? 0 : faces[face].w;
        for (int i = 1; float(i) < reach; i++) {
            c += on * step;
            face = follow(c, side);
            if (face == 0) break;
            uint4 next = faces[face];
            if (parted(last, next.w, way, on > 0)) break;
            last = next.w;
            if (last_beside != 0) {
                row += on * step;
                uint other = follow(row, side);
                uint word = other == 0 ? 0 : faces[other].w;
                if (other == 0 || parted(last_beside, word, way, on > 0)) break;
                last_beside = word;
            }
            if (((next.w ^ own.w) & BURIED) != 0) continue;
            Measured its = unpackMeasured(measured[face]);
            float far = float(i) / reach;
            float unlike = abs(its.near - mine.near) / (its.near + mine.near + 1e-4);
            float w = float(next.z & 0x7ff) * (1 - far * far) * (1 - far * far) * (1 - smoothstep(0.2, 0.6, unlike));
            sum += w * (again ? its.across : its.light);
            total += w;
        }
    }
    return sum / total;
}

/// The face thread `i` has to do, the same ones as just lit; 0 for none.
uint turn(uint i) {
    uint n = min(faces[params.first].x, ROOM_FACES - 1);
    if (i >= min(n, params.threads)) return 0;
    uint at = params.first + 1 + (params.spent + i) % n;
    Face f = unpackFace(faces[at]);
    // What was new when it was lit has the samples of that turn by now.
    return f.count == 0 || (f.count >= newUntil(params, f) + 4 && waits(params, at, n, (params.spent + i) / n)) ? 0 : at;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_across(uint3 id : SV_DispatchThreadID) {
    uint at = turn(id.x);
    if (at == 0) return;
    float3 l = spread(at, 0, false);
    measured[at].zw = uint2(f32tof16(l.r) | f32tof16(l.g) << 16, f32tof16(l.b));
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_along(uint3 id : SV_DispatchThreadID) {
    uint at = turn(id.x);
    if (at == 0) return;
    float3 l = spread(at, 1, true);
    uint4 v = faces[at];
    v.xy = uint2(f32tof16(l.r) | f32tof16(l.g) << 16, f32tof16(l.b) | (v.y & 0xffff0000));
    faces[at] = v;
}
