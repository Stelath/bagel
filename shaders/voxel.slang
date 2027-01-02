import shared;
import lighting;

ConstantBuffer<View> view;
StructuredBuffer<Instance> instances;
StructuredBuffer<uint> far_list;
StructuredBuffer<uint4> voxels;

struct VsOutSolid {
    float4 position : SV_Position;
    nointerpolation uint id : ID;
};

struct VsOut {
    float4 position : SV_Position;
    nointerpolation uint id : ID;
    nointerpolation uint dither : DITHER;
};

float4 splatClip(uint vid, uint iid, out uint slot, out FarLevel l, out uint id, out Instance inst) {
    slot = vid >> 20;
    l = farLevel(voxels, (slot % FAR_SLOTS) / 2);
    uint local = (vid & 0xfffff) >> 2;
    uint record = l.first + local;
    uint corner = vid & 3;
    uint index = far_list[FAR_HEADER + far_list[slot] + iid];
    inst = instances[index];
    uint4 r = voxels[FAR_RECORDS + record];
    id = splatId(far_list[2 * FAR_SLOTS + slot] + iid * l.count + local, r);
    float3 world = voxelIn(view.wind, instances, index, l, inst, voxels[view.far_positions + record / 4][record % 4]);
    float3 to_eye = view.eye.xyz - world;
    float d2 = dot(to_eye, to_eye);
    float inv_dist = rsqrt(max(d2, 1e-12));
    float dist = d2 * inv_dist;
    float voxel = l.origin.w * inst.scale;
    float side = voxel * sqrt(blockedArea(r, rotate(conjugate(inst.rotation), to_eye * inv_dist)));
    float px = side * view.proj_px * inv_dist;
    if (px < 1) {
        if (hash01(uint2(index, record), 7 + 16 * view.frame) >= px * px) return float4(0, 0, -1, 1);
        side = dist / view.proj_px;
    }
    float2 shift = (float2(hash01(uint2(index, record), 8), hash01(uint2(index, record), 9)) - 0.5) * clamp(voxel - side + dist / view.proj_px, 0, voxel);
    float3 rx = view.ray_x.xyz * view.ray_x.w;
    float3 ry = view.ray_y.xyz * view.ray_y.w;
    float2 u = float2(side, 0), v = float2(0, side);
    layWood(r, rotate(conjugate(inst.rotation), rx), rotate(conjugate(inst.rotation), ry), voxel, u, v, shift);
    float2 c = ((corner == 1 ? 2.0 / 3 : -1.0 / 3) * u + (corner == 2 ? 2.0 / 3 : -1.0 / 3) * v) * 1.41421356 + shift;
    return projected(view.view_proj, view.eye.xyz, world + rx * c.x + ry * c.y);
}

[shader("vertex")]
VsOutSolid vs_solid(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    uint slot, id;
    FarLevel l;
    Instance inst;
    VsOutSolid o;
    o.position = splatClip(vid, iid, slot, l, id, inst);
    o.id = id;
    return o;
}

[shader("vertex")]
float4 vs_shadow(uint vid : SV_VertexID, uint iid : SV_InstanceID) : SV_Position {
    uint slot, id;
    FarLevel l;
    Instance inst;
    return splatClip(vid, iid, slot, l, id, inst);
}

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    uint slot, id;
    FarLevel l;
    Instance inst;
    VsOut o;
    o.position = splatClip(vid, iid, slot, l, id, inst);
    o.id = id;
    float3 centre = inst.position + rotate(inst.rotation, l.bounds.xyz) * inst.scale;
    float d = length(centre - view.eye.xyz);
    uint into = view.band > 0 ? min(ditherOf(view, d - switchDistance(view, l.size, switchOf(view, l.switch_px), inst.scale)), 16u) : 16;
    o.dither = into | handoverOf(view, d) << 8;
    return o;
}

[shader("fragment")]
uint fs_id(VsOutSolid input) : SV_Target {
    return input.id;
}

[shader("fragment")]
uint fs_id_band(VsOut input) : SV_Target {
    uint b = bayer(uint2(input.position.xy)) ^ view.dither;
    if (b >= (input.dither & 0xff) || b < (input.dither >> 8)) discard;
    return input.id;
}

[shader("fragment")]
float fs_shadow(float4 position : SV_Position) : SV_Depth {
    return shadowDepth(position.z, false);
}

[shader("fragment")]
float fs_shadow_band(VsOut input) : SV_Depth {
    if (bayer(uint2(input.position.xy)) >= (input.dither & 0xff)) discard;
    return shadowDepth(input.position.z, false);
}
