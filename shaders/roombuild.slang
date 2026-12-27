// Fills part of the cells about the eye (shaders/rooms.slang) when it moves or something in them does, from the meshes'
// own triangles, so whatever is drawn blocks light and needs nothing baked for it. cs_clear empties the cells and lays
// the ground in them, cs_list keeps the instances that reach them, cs_walk those instances' clusters, as coarse as a
// cell can tell, and cs_fill marks what each triangle blocks along each axis. cs_bricks and cs_faces then go over the
// whole box: which bricks hold anything, and which sides of cells face open air, whose light they keep.
// Each entry point uses a prefix of its own bindings, as WebGPU's automatic layouts need.
import shared;
import sky;
import rooms;
import heightfield;

#if defined(CLEAR)
ConstantBuffer<Rooms> params;
RWStructuredBuffer<Atomic<uint>> cells;
RWStructuredBuffer<Atomic<uint>> paint; // for each side of the box's cells: how far out its outermost surface lies, a tie's lot, its colour
ConstantBuffer<Terrain> terrain;
[format("r16ui")] Texture2D<uint> heights;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_clear(uint3 id : SV_DispatchThreadID) {
    int3 size = params.hi.xyz - params.lo.xyz;
    if (id.x >= uint(size.x * size.y * size.z)) return;
    int3 c = params.lo.xyz + int3(int(id.x) % size.x, int(id.x) / size.x % size.y, int(id.x) / (size.x * size.y));
    uint i = roomIndex(c);
    uint2 v = 0;
    uint colour = 0;
    if (terrain.samples > 1) {
        float ground = roomAt(params.level, float3(0, heightAt(heights, terrain, roomWorld(params.level, float3(c) + 0.5).xz), 0)).y;
        if (ground > float(c.y)) {
            v.x = 0xffffffff;
            v.y = 0xffff;
            colour = packColour(sky.ground_albedo.rgb);
        }
    }
    uint base = params.level * ROOM_WORDS;
    for (uint k = 0; k < 2; k++) cells[base + 2 * i + k].store(v[k]);
    for (uint k = 0; k < 6; k++) paint[6 * i + k].store(colour);
    if (params.lo.w != 0) cells[base + ROOM_LINKS + i].store(0);
}
#elif defined(FIND)
ConstantBuffer<Rooms> params;
StructuredBuffer<Instance> instances;
StructuredBuffer<uint> instance_meshes;
StructuredBuffer<BakedMesh> meshes;
RWStructuredBuffer<Atomic<uint>> work; // see ROOM_LIST
StructuredBuffer<Selectable> selectables;

bool reaches(float3 centre, float radius) {
    float3 lo = roomWorld(params.level, float3(params.lo.xyz));
    float3 hi = roomWorld(params.level, float3(params.hi.xyz));
    float3 off = centre - clamp(centre, lo, hi);
    return dot(off, off) <= radius * radius;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_list(uint3 id : SV_DispatchThreadID) {
    if (id.x >= params.instances) return;
    BakedMesh m = meshes[meshOf(instance_meshes[id.x])];
    Instance inst = instances[id.x];
    if (m.cluster_count == 0 || inst.scale == 0) return;
    if (!reaches(inst.position + rotate(inst.rotation, m.bounds.xyz) * inst.scale, m.bounds.w * inst.scale)) return;
    uint at = work[0].add(1);
    if (at < ROOM_LIST) work[2 + at].store(id.x);
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_walk(uint3 id : SV_DispatchThreadID) {
    uint n = min(work[0].load(), ROOM_LIST);
    for (uint e = id.x / WALK_LANES; e < n; e += ROOM_THREADS / WALK_LANES) {
        uint index = work[2 + e].load();
        BakedMesh m = meshes[meshOf(instance_meshes[index])];
        Instance inst = instances[index];
        for (uint c = m.cluster_base + id.x % WALK_LANES; c < m.cluster_base + m.cluster_count; c += WALK_LANES) {
            Selectable s = selectables[c];
            // The one cut through the mesh's detail whose error is under a quarter of a cell.
            float most = 0.25 * ROOM_SIDES[params.level] / inst.scale;
            if (s.self_error > most || s.parent_error <= most) continue;
            if (!reaches(inst.position + rotate(inst.rotation, s.sphere.xyz) * inst.scale, s.sphere.w * inst.scale)) continue;
            uint at = work[1].add(1);
            if (at >= ROOM_PAIRS) continue;
            work[2 + ROOM_LIST + 2 * at].store(index);
            work[2 + ROOM_LIST + 2 * at + 1].store(c);
        }
    }
}
#elif defined(FILL)
ConstantBuffer<Rooms> params;
RWStructuredBuffer<Atomic<uint>> cells;
RWStructuredBuffer<Atomic<uint>> paint;
StructuredBuffer<uint> work;
StructuredBuffer<Instance> instances;
StructuredBuffer<Cluster> clusters;
StructuredBuffer<uint> indices;
StructuredBuffer<Vertex> vertices;
StructuredBuffer<Material> materials;
Texture2DArray<float4> b0, b1, b2, b3;
SamplerState material_sampler;

/// Rays through a cell's section along each side.
static const float RAYS = 4;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_fill(uint3 id : SV_DispatchThreadID) {
    uint total = min(work[1], ROOM_PAIRS) * 128;
    for (uint e = id.x; e < total; e += ROOM_THREADS) {
        uint pair = 2 + ROOM_LIST + 2 * (e / 128);
        Cluster cluster = clusters[work[pair + 1]];
        uint triangle = e % 128;
        if (triangle >= (cluster.triangle_count_material & 0xff)) continue;
        Instance inst = instances[work[pair]];
        Material m = materials[materialIndex(cluster)];
        float3 p[3];
        float2 uv[3];
        for (uint k = 0; k < 3; k++) {
            Vertex v = standing(cluster, vertices[indices[cluster.index_offset + 3 * triangle + k]]);
            p[k] = roomAt(params.level, inst.position + rotate(inst.rotation, v.position) * inst.scale);
            uv[k] = float2(v.u, v.v);
        }
        float3 lo = min(p[0], min(p[1], p[2]));
        float3 hi = max(p[0], max(p[1], p[2]));
        if (any(hi < float3(params.lo.xyz)) || any(lo >= float3(params.hi.xyz))) continue;
        // The texture's change over the triangle, for a level fine enough not to mix what an atlas keeps apart.
        float area = length(cross(p[1] - p[0], p[2] - p[0]));
        float2 e1 = uv[1] - uv[0];
        float2 e2 = uv[2] - uv[0];
        float grad = sqrt(abs(e1.x * e2.y - e1.y * e2.x) / max(area, 1e-9)) / 16;
        for (uint axis = 0; axis < 3; axis++) {
            uint u = (axis + 1) % 3;
            uint v = (axis + 2) % 3;
            float2 a = float2(p[0][u], p[0][v]) * RAYS;
            float2 ab = float2(p[1][u], p[1][v]) * RAYS - a;
            float2 ac = float2(p[2][u], p[2][v]) * RAYS - a;
            float det = ab.x * ac.y - ab.y * ac.x;
            if (abs(det) < 1e-9) continue;
            int2 from = int2(ceil(max(float2(lo[u], lo[v]), float2(params.lo[u], params.lo[v])) * RAYS - 0.5));
            int2 to = int2(floor(min(float2(hi[u], hi[v]), float2(params.hi[u], params.hi[v])) * RAYS - 0.5));
            for (int y = from.y; y <= to.y; y++) for (int x = from.x; x <= to.x; x++) {
                float2 q = float2(x, y) + 0.5 - a;
                float s = (q.x * ac.y - q.y * ac.x) / det;
                float t = (ab.x * q.y - ab.y * q.x) / det;
                if (s < 0 || t < 0 || s + t > 1) continue;
                float depth = p[0][axis] + s * (p[1][axis] - p[0][axis]) + t * (p[2][axis] - p[0][axis]);
                int3 c;
                c[axis] = int(floor(depth));
                c[u] = x >> 2;
                c[v] = y >> 2;
                if (any(c < params.lo.xyz) || any(c >= params.hi.xyz)) continue;
                float4 colour = m.base_color_factor * materialTexel(m.base_color_texture, float4(1), b0, b1, b2, b3, material_sampler, uv[0] + s * e1 + t * e2, float2(grad, 0), float2(0, grad));
                if (m.alpha_cutoff != 0 && colour.a < abs(m.alpha_cutoff)) continue;
                uint i = params.level * ROOM_WORDS + 2 * roomIndex(c);
                uint bit = 1u << ((y & 3) * 4 + (x & 3) + (axis == 1 ? 16 : 0));
                cells[i + axis / 2].or(bit);
                float into = frac(depth);
                cells[i + 1].or(1u << (16 + 4 * axis + uint(4 * into)) | (isLeaf(m) ? ROOM_LEAF : ROOM_SOLID));
                // Of a side's surfaces the outermost is seen; of the rays that meet that, any one.
                if (isLeaf(m)) colour.rgb *= leafSends(m.through);
                uint of = packColour(colour.rgb) | (x * 5 + y * 3 + axis & 7) << 21;
                uint side = 6 * roomIndex(c) + 2 * axis;
                paint[side].max(of | uint(into * 255) << 24);
                paint[side + 1].max(of | uint((1 - into) * 255) << 24);
            }
        }
    }
}
#else
RWStructuredBuffer<Atomic<uint>> cells;
ConstantBuffer<Rooms> params;
RWStructuredBuffer<Atomic<uint>> faces; // `Face`s, four words each
RWStructuredBuffer<Atomic<uint>> paint;
RWStructuredBuffer<uint4> measured;

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_bricks(uint3 id : SV_DispatchThreadID) {
    if (id.x >= ROOM_CELLS / 64) return;
    uint base = params.level * ROOM_WORDS;
    int3 b = int3(id.x % (ROOM_DIM.x / 4), (id.x / (ROOM_DIM.x / 4)) % (ROOM_DIM.y / 4), id.x / (ROOM_DIM.x / 4 * (ROOM_DIM.y / 4))) * 4;
    uint2 bits = 0;
    for (uint k = 0; k < 64; k++) {
        int3 s = b + int3(k & 3, (k >> 2) & 3, k >> 4);
        uint i = base + 2 * uint((s.z * ROOM_DIM.y + s.y) * ROOM_DIM.x + s.x);
        if ((cells[i].load() | (cells[i + 1].load() & 0xffff)) != 0) bits[k / 32] |= 1u << (k & 31);
    }
    cells[base + ROOM_BRICKS + 2 * id.x].store(bits.x);
    cells[base + ROOM_BRICKS + 2 * id.x + 1].store(bits.y);
}

float3 coverOf(int3 c) {
    if (!inRoom(params, params.level, c)) return 0;
    uint i = params.level * ROOM_WORDS + 2 * roomIndex(c);
    return roomCover(cells[i].load(), cells[i + 1].load());
}

/// Not a crossing: the face's surface lies so close to what crosses it that nothing tells which side it is on.
static const uint UNSURE = 1;

/// What stands across side `side` of cell `c` along the axis `turn` (0 or 1) after its own (see `crossed`): in the cell or in
/// the open one before it. The face is lit on the side of it where its own surface lies, or the wider one.
uint crossing(int3 c, uint side, uint turn) {
    uint way = (side / 2 + 1 + turn) % 3;
    int3 step = 0;
    step[way] = 1;
    int3 out = int3(sideNormal(side));
    uint quarters = 0;
    for (uint k = 0; k < 2 && quarters == 0; k++) {
        int3 at = c + int(k) * out;
        if (coverOf(at)[way] >= 0.45) quarters = cells[params.level * ROOM_WORDS + 2 * roomIndex(at) + 1].load() >> (16 + 4 * way) & 15;
    }
    if (quarters == 0) return 0;
    uint at = (firstbitlow(quarters) + firstbithigh(quarters)) / 2;
    // Which quarters its own surface reaches to, among the 4 by 4 rays along its axis.
    uint own = cells[params.level * ROOM_WORDS + 2 * roomIndex(c) + side / 4].load() >> (side / 2 == 1 ? 16 : 0) & 0xffff;
    uint reached = turn == 0 ? (own | own >> 4 | own >> 8 | own >> 12) & 15 : 0;
    if (turn != 0) for (uint k = 0; k < 4; k++) if ((own >> (4 * k) & 15) != 0) reached |= 1u << k;
    bool before = (reached & ((1u << at) - 1)) != 0;
    bool beyond = reached >> (at + 1) != 0;
    if (!before && !beyond) return UNSURE;
    bool on[2] = { before, beyond };
    if (before && beyond) for (uint j = 0; j < 2; j++) {
        on[j] = false;
        for (int k = -1; k <= 1; k++) on[j] = on[j] || coverOf(c + (j != 0 ? step : -step) + k * out)[side / 2] > 0.1;
    }
    bool far = on[0] == on[1] ? at < 2 : on[1];
    return 8 | (far ? 4 : 0) | at;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_faces(uint3 id : SV_DispatchThreadID) {
    if (id.x >= ROOM_CELLS) return;
    uint at_link = params.level * ROOM_WORDS + ROOM_LINKS + id.x;
    uint link = cells[at_link].load();
    int3 c = roomCell(params, params.level, id.x);
    float3 cover = coverOf(c);
    uint sides = 0;
    uint2 across[6] = {};
    // Loose leaves keep two sides, and none deep in a crown: more would leave no room for the walls.
    bool leaves = (cells[params.level * ROOM_WORDS + 2 * id.x + 1].load() & (ROOM_LEAF | ROOM_SOLID)) == ROOM_LEAF;
    if (leaves) {
        bool deep = true;
        for (uint side = 0; side < 6 && deep; side++) deep = any(coverOf(c + int3(sideNormal(side))) > 0.1);
        sides = any(cover > 0.1) && !deep ? 12 : 0;
    }
    else if (any(cover > 0)) for (uint side = 0; side < 6; side++) {
        // A side against what blocks it whole gets no light and is never seen.
        if (cover[side / 2] <= 0.1 || coverOf(c + int3(sideNormal(side)))[side / 2] >= 0.95) continue;
        across[side] = uint2(crossing(c, side, 0), crossing(c, side, 1));
        if (all(across[side] != UNSURE)) sides |= 1u << side;
    }
    uint n = countbits(sides);
    bool filled = all(c >= params.lo.xyz) && all(c < params.hi.xyz);
    uint first = n == 0 ? 0 : 1 + faces[4 * params.first].add(n);
    if (n == 0 || first + n > ROOM_FACES) {
        cells[at_link].store(0);
        return;
    }
    first += params.first;
    uint at = first;
    for (uint side = 0; side < 6; side++) if ((sides >> side & 1) != 0) {
        uint old = faceIndex(link, side);
        uint4 v = 0;
        if (old != 0) for (uint k = 0; k < 3; k++) v[k] = faces[4 * old + k].load();
        if (filled) v.z = v.z & 0x7ff | paint[6 * id.x + side].load() << 11;
        v.w = id.x | side << 20 | across[side].x << 23 | across[side].y << 27;
        if (coverOf(c + int3(sideNormal(side)))[side / 2] > 0.2) v.w |= BURIED;
        for (uint k = 0; k < 4; k++) faces[4 * at + k].store(v[k]);
        measured[at] = old != 0 ? measured[old] : uint4(0);
        at++;
    }
    cells[at_link].store(first | sides << 24);
}
#endif
