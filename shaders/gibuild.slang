// The first passes of building one level of the indirect light's clipmap (src/render/gi.zig): cs_list keeps the
// instances that reach the level's new cells, cs_splat adds their baked voxel records into a fixed-point sum per
// cell, which shaders/giinject.slang then turns into light. Each entry point uses a prefix of the bindings below, as
// WebGPU's automatic layouts need: cs_list the first six, cs_splat all.
import shared;
import cones;

ConstantBuffer<View> view;
ConstantBuffer<Gi> params;
StructuredBuffer<Instance> instances;
StructuredBuffer<uint> instance_meshes;
StructuredBuffer<BakedMesh> meshes;
RWStructuredBuffer<Atomic<uint>> list; // a count per level, zeroed each frame, then the level built last's instance indices
StructuredBuffer<uint4> voxels;
RWStructuredBuffer<Atomic<uint>> accum; // GI_ACCUM words per cell of the level, by storage index (see giinject.slang)

/// Entries `list` has room for after its count: src/render/gi.zig's `list_capacity`.
static const uint LIST_CAPACITY = 1 << 19;
static const uint SPLAT_THREADS = 65536;
/// Threads splatting one instance.
static const uint LANES = 32;

float3 cornerOf(int3 origin, float side) {
    return float3(origin) * side;
}

/// Whether the sphere (centre, radius) reaches any cell the level builds now.
bool reachesNew(float3 centre, float radius) {
    float side = cellSide(params, params.level);
    float3 lo = cornerOf(params.origin[params.level].xyz, side);
    float3 hi = lo + float3(GI_DIM) * side;
    if (any(centre + radius < lo) || any(centre - radius > hi)) return false;
    if (params.old_origin.w == 0) return true;
    float3 old_lo = cornerOf(params.old_origin.xyz, side);
    float3 old_hi = old_lo + float3(GI_DIM) * side;
    return any(centre - radius < old_lo) || any(centre + radius > old_hi);
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_list(uint3 id : SV_DispatchThreadID) {
    if (id.x >= view.instance_total) return;
    BakedMesh m = meshes[meshOf(instance_meshes[id.x])];
    if (m.far_levels == 0) return;
    Instance inst = instances[id.x];
    if (inst.scale == 0) return;
    if (!reachesNew(inst.position + rotate(inst.rotation, m.bounds.xyz) * inst.scale, m.bounds.w * inst.scale)) return;
    uint at = list[params.level].add(1);
    if (at < LIST_CAPACITY) list[GI_LEVELS + at].store(id.x);
}

float unorm8(uint x, uint shift) {
    return float((x >> shift) & 0xff) / 255.0;
}

/// Each listed instance's records at the coarsest voxel level no wider than the level's cell, into the cells they
/// fall in: extinction per metre from the record's coverage, and that times the record's share of light scattered, its albedo once for solid surfaces and twice for thin ones, which pass on as much as they
/// reflect (as `shade` lights foliage from behind). A record narrower than the cell blocks the share of the cell's
/// face it covers, so the cell keeps the light that lines past it keep: spreading its extinction over the cell
/// instead darkened clumped foliage several times over (the self-test's reference, gitest.zig's (i3)).
[shader("compute")]
[numthreads(64, 1, 1)]
void cs_splat(uint3 id : SV_DispatchThreadID) {
    uint n = min(list[params.level].load(), LIST_CAPACITY);
    uint lane = id.x % LANES;
    uint level = params.level;
    float side = cellSide(params, level);
    for (uint e = id.x / LANES; e < n; e += SPLAT_THREADS / LANES) {
        uint index = list[GI_LEVELS + e].load();
        BakedMesh m = meshes[meshOf(instance_meshes[index])];
        Instance inst = instances[index];
        uint k = 0;
        while (k + 1 < m.far_levels && m.voxel * inst.scale * float(2u << k) <= side) k++;
        FarLevel l = farLevel(voxels, m.far_base + k);
        float s = l.origin.w * inst.scale;
        float face = s * s / (side * side);
        for (uint r = lane; r < l.count; r += LANES) {
            uint record = l.first + r;
            float3 p = voxelCentre(l, inst, voxels[view.far_positions + record / 4][record % 4]);
            int3 c = int3(floor(p / side));
            int4 o = params.origin[level];
            if (any(c < o.xyz) || any(c >= o.xyz + GI_DIM)) continue;
            int4 old = params.old_origin;
            if (old.w != 0 && all(c >= old.xyz) && all(c < old.xyz + GI_DIM)) continue;
            uint4 v = voxels[FAR_RECORDS + record];
            float3 coverage = min(float3(unorm8(v.x, 24), unorm8(v.y, 0), unorm8(v.y, 8)), 0.99);
            float sigma = dot(-log(1 - min(face, 1) * coverage), 1.0 / 3) * max(face, 1) / side;
            float3 albedo = float3(unorm8(v.x, 0), unorm8(v.x, 8), unorm8(v.x, 16));
            albedo = select(albedo <= 0.04045, albedo / 12.92, pow((albedo + 0.055) / 1.055, 2.4));
            float tr = unorm8(v.y, 16) + unorm8(v.y, 24) + unorm8(v.z, 0);
            float3 scattered = albedo * (1 + saturate(2 * tr - 1));
            int3 st = c & (GI_DIM - 1);
            uint at = ((st.z * GI_DIM.y + st.y) * GI_DIM.x + st.x) * GI_ACCUM;
            accum[at].add(uint(sigma * GI_FIXED + 0.5));
            accum[at + 1].add(uint(sigma * scattered.r * GI_FIXED + 0.5));
            accum[at + 2].add(uint(sigma * scattered.g * GI_FIXED + 0.5));
            accum[at + 3].add(uint(sigma * scattered.b * GI_FIXED + 0.5));
        }
    }
}
