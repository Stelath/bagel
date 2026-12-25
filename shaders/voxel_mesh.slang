// Vulkan VK_EXT_mesh_shader far-field voxel splats for NVIDIA RTX and AMD RDNA2+. Mirrors shaders/voxel_mesh.metal.
import shared;
import lighting;

ConstantBuffer<View> view;
ConstantBuffer<List> slot_info;
StructuredBuffer<Instance> instances;
StructuredBuffer<uint> far_list;
StructuredBuffer<uint4> voxels;
StructuredBuffer<uint> counts;

struct VOutVoxel {
    float4 position : SV_Position;
};

struct POutVoxel {
    nointerpolation uint id : ID;
    nointerpolation uint dither : DITHER;
};

groupshared float4 s_c0[64];
groupshared float4 s_c1[64];
groupshared float4 s_c2[64];
groupshared uint s_id[64];
groupshared uint s_dither[64];
groupshared uint s_prim_count;

[shader("mesh")]
[outputtopology("triangle")]
[numthreads(64, 1, 1)]
void ms_voxel(
    uint3 gid : SV_GroupID,
    uint tid : SV_GroupIndex,
    OutputVertices<VOutVoxel, 192> out_verts,
    OutputIndices<uint3, 64> out_tris,
    OutputPrimitives<POutVoxel, 64> out_prims
) {
    uint slot = slot_info.index;
    uint inst_count = counts[64 + slot * 8 + 1];
    FarLevel l = farLevel(voxels, (slot % FAR_SLOTS) / 2);
    uint total_splats = inst_count * l.count;
    uint global_splat = (gid.y * 65535u + gid.x) * 64u + tid;

    if (tid == 0) s_prim_count = 0;
    GroupMemoryBarrierWithGroupSync();

    bool keep = false;
    float4 c0 = 0, c1 = 0, c2 = 0;
    uint out_id = 0;
    uint out_dither = 16;

    if (global_splat < total_splats) {
        uint iid = global_splat / l.count;
        uint local = global_splat - iid * l.count;
        uint record = l.first + local;
        uint index = far_list[FAR_HEADER + far_list[slot] + iid];
        Instance inst = instances[index];
        uint4 r = voxels[FAR_RECORDS + record];
        float3 world = voxelCentre(l, inst, voxels[view.far_positions + record / 4][record & 3]);
        float3 to_eye = view.eye.xyz - world;
        float d2 = dot(to_eye, to_eye);
        float inv_dist = rsqrt(max(d2, 1e-12));
        float dist = d2 * inv_dist;
        float voxel = l.origin.w * inst.scale;
        float3 way = rotate(conjugate(inst.rotation), to_eye * inv_dist);
        float side = voxel * sqrt(blockedArea(r, way));
        float px = side * view.proj_px * inv_dist;
        bool survived = true;
        if (px < 1) {
            if (hash01(uint2(index, record), 7 + 16 * view.frame) < px * px)
                side = dist / view.proj_px;
            else
                survived = false;
        }
        if (survived) {
            float2 shift = (float2(hash01(uint2(index, record), 8), hash01(uint2(index, record), 9)) - 0.5) * clamp(voxel - side + dist / view.proj_px, 0, voxel);
            float3 rx = view.ray_x.xyz * view.ray_x.w;
            float3 ry = view.ray_y.xyz * view.ray_y.w;
            float scale_tri = side * 1.41421356;
            float2 o0 = float2(-1.0 / 3, -1.0 / 3) * scale_tri + shift;
            float2 o1 = float2( 2.0 / 3, -1.0 / 3) * scale_tri + shift;
            float2 o2 = float2(-1.0 / 3,  2.0 / 3) * scale_tri + shift;
            c0 = mul(view.view_proj, float4(world + rx * o0.x + ry * o0.y, 1));
            c1 = mul(view.view_proj, float4(world + rx * o1.x + ry * o1.y, 1));
            c2 = mul(view.view_proj, float4(world + rx * o2.x + ry * o2.y, 1));
            if (turnsBack(r, way)) {
                float4 back = mul(view.view_proj, float4(world - to_eye * (inv_dist * l.size * inst.scale), 1));
                c0.z = back.z / back.w * c0.w;
                c1.z = back.z / back.w * c1.w;
                c2.z = back.z / back.w * c2.w;
            }
            bool in_frust = !((c0.x < -c0.w && c1.x < -c1.w && c2.x < -c2.w) ||
                              (c0.x >  c0.w && c1.x >  c1.w && c2.x >  c2.w) ||
                              (c0.y < -c0.w && c1.y < -c1.w && c2.y < -c2.w) ||
                              (c0.y >  c0.w && c1.y >  c1.w && c2.y >  c2.w) ||
                              (c0.z <  0.0  && c1.z <  0.0  && c2.z <  0.0 ) ||
                              (c0.z >  c0.w && c1.z >  c1.w && c2.z >  c2.w));
            if (in_frust && c0.w > 0 && c1.w > 0 && c2.w > 0) {
                float2 p0 = float2(c0.x / c0.w * 0.5 + 0.5, 0.5 - c0.y / c0.w * 0.5) * view.size;
                float2 p1 = float2(c1.x / c1.w * 0.5 + 0.5, 0.5 - c1.y / c1.w * 0.5) * view.size;
                float2 p2 = float2(c2.x / c2.w * 0.5 + 0.5, 0.5 - c2.y / c2.w * 0.5) * view.size;
                float2 lo = min(p0, min(p1, p2));
                float2 hi = max(p0, max(p1, p2));
                if (floor(hi.x - 0.5 + 1e-4) < ceil(lo.x - 0.5 - 1e-4) ||
                    floor(hi.y - 0.5 + 1e-4) < ceil(lo.y - 0.5 - 1e-4))
                    in_frust = false;
            }
            if (in_frust) {
                keep = true;
                out_id = VOXEL_BASE + far_list[2 * FAR_SLOTS + slot] + iid * l.count + local;
                if ((slot & 1) != 0) {
                    float3 centre = inst.position + rotate(inst.rotation, l.bounds.xyz) * inst.scale;
                    float d = length(centre - view.eye.xyz);
                    uint into = view.band > 0 ? min(ditherOf(view, d - switchDistance(view, l.size, switchOf(view, l.switch_px), inst.scale)), 16u) : 16;
                    out_dither = into | handoverOf(view, d) << 8;
                }
            }
        }
    }

    uint lane_off = WavePrefixCountBits(keep);
    uint wave_cnt = WaveActiveCountBits(keep);
    uint wave_base = 0;
    if (WaveIsFirstLane() && wave_cnt > 0) InterlockedAdd(s_prim_count, wave_cnt, wave_base);
    wave_base = WaveReadLaneFirst(wave_base);
    if (keep) {
        uint out_t = wave_base + lane_off;
        s_c0[out_t] = c0;
        s_c1[out_t] = c1;
        s_c2[out_t] = c2;
        s_id[out_t] = out_id;
        s_dither[out_t] = out_dither;
    }
    GroupMemoryBarrierWithGroupSync();

    uint total = s_prim_count;
    SetMeshOutputCounts(total * 3, total);
    if (tid < total) {
        uint vbase = tid * 3;
        VOutVoxel v0; v0.position = s_c0[tid]; out_verts[vbase + 0] = v0;
        VOutVoxel v1; v1.position = s_c1[tid]; out_verts[vbase + 1] = v1;
        VOutVoxel v2; v2.position = s_c2[tid]; out_verts[vbase + 2] = v2;
        out_tris[tid] = uint3(vbase + 0, vbase + 1, vbase + 2);
        POutVoxel po;
        po.id = s_id[tid];
        po.dither = s_dither[tid];
        out_prims[tid] = po;
    }
}

[shader("fragment")]
uint fs_id(VOutVoxel v, POutVoxel p) : SV_Target {
    return p.id;
}

[shader("fragment")]
uint fs_id_band(VOutVoxel v, POutVoxel p) : SV_Target {
    uint b = bayer(uint2(v.position.xy)) ^ view.dither;
    if (b >= (p.dither & 0xff) || b < (p.dither >> 8)) discard;
    return p.id;
}
