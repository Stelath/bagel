// TRIAL (milestone 10): a camera-centred clipmap of GI_LEVELS levels of GI_DIM cells, each the extinction (per metre)
// and the sun's light scattered by what the instances' voxel forms put in it. Rebuilt from scratch every frame:
// cs_list gathers instances within the coarsest level, cs_splat adds each one's voxel records at the level matching
// each clipmap level's cell into fixed-point sums, cs_inject turns the sums into extinction and radiance, lit by the
// shadow cascades, and clears the sums.
import shared;
import heightfield;
import lighting;
import sky;
import shadow;

ConstantBuffer<View> view;
ConstantBuffer<Gi> build;
StructuredBuffer<Instance> instances;
StructuredBuffer<uint> instance_meshes;
StructuredBuffer<BakedMesh> meshes;
StructuredBuffer<uint4> voxels;
RWStructuredBuffer<uint> list; // [0] count, then instance indices
RWStructuredBuffer<uint> accum; // 4 per cell: extinction, extinction times linear albedo rgb, fixed point
RWStructuredBuffer<float4> grid; // rgb scattered radiance, a extinction per metre
ConstantBuffer<Terrain> terrain;
Texture2D<uint> heights;

static const float FIXED = 4096;
static const uint SPLAT_THREADS = 65536;
static const uint LANES = 32;

bool inLevel(uint L, float3 p) {
    float4 l = build.level[L];
    float3 q = (p - l.xyz) / l.w;
    return all(q >= 0) && all(q < float3(GI_DIM_X, GI_DIM_Y, GI_DIM_Z));
}

uint cellOf(uint L, float3 p) {
    float4 l = build.level[L];
    uint3 q = uint3((p - l.xyz) / l.w);
    return L * GI_CELLS + (q.z * GI_DIM_Y + q.y) * GI_DIM_X + q.x;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_list(uint3 id : SV_DispatchThreadID) {
    if (id.x >= view.instance_total) return;
    BakedMesh m = meshes[instance_meshes[id.x]];
    if (m.far_levels == 0) return;
    Instance inst = instances[id.x];
    float3 c = inst.position + rotate(inst.rotation, m.bounds.xyz) * inst.scale;
    if (!inLevel(GI_LEVELS - 1, c)) return;
    uint at;
    InterlockedAdd(list[0], 1u, at);
    list[1 + at] = id.x;
}

float unorm8b(uint x, uint shift) {
    return float((x >> shift) & 0xff) / 255.0;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_splat(uint3 id : SV_DispatchThreadID) {
    uint n = list[0];
    uint lane = id.x % LANES;
    for (uint e = id.x / LANES; e < n; e += SPLAT_THREADS / LANES) {
        uint index = list[1 + e];
        BakedMesh m = meshes[instance_meshes[index]];
        Instance inst = instances[index];
        float3 c = inst.position + rotate(inst.rotation, m.bounds.xyz) * inst.scale;
        for (uint L = 0; L < GI_LEVELS; L++) {
            if (!inLevel(L, c)) continue;
            float cell = build.level[L].w;
            // The coarsest voxel level no larger than the cell.
            uint k = 0;
            float s = m.voxel * inst.scale;
            while (k + 1 < m.far_levels && s * 2 <= cell) {
                s *= 2;
                k++;
            }
            FarLevel fl = farLevel(voxels, m.far_base + k);
            s = fl.origin.w * inst.scale;
            float share = s * s * s / (cell * cell * cell);
            for (uint r = lane; r < fl.count; r += LANES) {
                uint record = fl.first + r;
                float3 p = voxelCentre(fl, inst, voxels[view.far_positions + record / 4][record % 4]);
                if (!inLevel(L, p)) continue;
                uint4 v = voxels[FAR_RECORDS + record];
                float3 cov = min(float3(unorm8b(v.x, 24), unorm8b(v.y, 0), unorm8b(v.y, 8)), 0.99);
                float sigma = dot(-log(1 - cov), 1.0 / 3) / s * share;
                float3 a = float3(unorm8b(v.x, 0), unorm8b(v.x, 8), unorm8b(v.x, 16));
                a = select(a <= 0.04045, a / 12.92, pow((a + 0.055) / 1.055, 2.4));
                uint cid = cellOf(L, p) * 4;
                InterlockedAdd(accum[cid], uint(sigma * FIXED));
                InterlockedAdd(accum[cid + 1], uint(sigma * a.r * FIXED));
                InterlockedAdd(accum[cid + 2], uint(sigma * a.g * FIXED));
                InterlockedAdd(accum[cid + 3], uint(sigma * a.b * FIXED));
            }
        }
    }
}

[shader("compute")]
[numthreads(64, 1, 1)]
void cs_inject(uint3 id : SV_DispatchThreadID) {
    if (id.x == 0) list[0] = 0;
    if (id.x >= GI_LEVELS * GI_CELLS) return;
    uint4 a = uint4(accum[4 * id.x], accum[4 * id.x + 1], accum[4 * id.x + 2], accum[4 * id.x + 3]);
    accum[4 * id.x] = 0;
    accum[4 * id.x + 1] = 0;
    accum[4 * id.x + 2] = 0;
    accum[4 * id.x + 3] = 0;
    uint L = id.x / GI_CELLS;
    uint i = id.x % GI_CELLS;
    float4 l = build.level[L];
    float3 centre = l.xyz + (float3(i % GI_DIM_X, (i / GI_DIM_X) % GI_DIM_Y, i / (GI_DIM_X * GI_DIM_Y)) + 0.5) * l.w;
    // The ground's share of the cell, as a medium: a cone across it keeps the share above.
    float h = heightAt(heights, terrain, centre.xz);
    float below = saturate((h - (centre.y - 0.5 * l.w)) / l.w);
    float sigma_ground = below >= 0.999 ? 30.0 / l.w : -log(1 - below) / l.w;
    float sigma = float(a.x) / FIXED;
    if (sigma + sigma_ground <= 0) {
        grid[id.x] = 0;
        return;
    }
    uint cascade;
    float3 radiance = 0;
    if (sigma > 0) {
        float3 albedo = float3(a.yzw) / float(a.x);
        float vis = sunVisibility(centre, sky.sun_direction.xyz, cascade);
        // Leaves at random turns: half the sun's light on a face, scattered as much as reflected to either side.
        radiance = albedo / PI * sky.sun_illuminance.rgb * vis * 0.5;
    }
    if (sigma_ground > 0) {
        float3 top = float3(centre.x, h, centre.z);
        float vis = below < 0.999 ? sunVisibility(top, float3(0, 1, 0), cascade) : 0;
        float3 ground = sky.ground_albedo.rgb / PI * (sky.sun_illuminance.rgb * vis * saturate(sky.sun_direction.y) + skyIrradiance(float3(0, 1, 0)) * 0.5);
        radiance = (radiance * sigma + ground * sigma_ground) / (sigma + sigma_ground);
    }
    grid[id.x] = float4(radiance, sigma + sigma_ground);
}
