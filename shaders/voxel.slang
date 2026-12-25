// The far field: one camera-facing triangle, of a square's area, per voxel of the level selection picked, for every
// instance of one voxel draw (shaders/far.slang). The square's side is the voxel's times the root of the area its
// surfaces block towards the eye, so a splat covers a pixel centre about as often as what it replaces; one under a
// pixel grows to a pixel and is kept with probability its area, by a hash fixed per instance and voxel, since rows of
// smaller ones fall between pixel centres in step, and each sits somewhere in its voxel's square. The visibility passes draw them, writing depth
// and the splat's id (VOXEL_BASE on), from which the resolve shades them. The draw's slot comes in through its own
// indices (slot << 20).
import shared;
import lighting;

ConstantBuffer<View> view;
StructuredBuffer<Instance> instances;
StructuredBuffer<uint> far_list; // shaders/far.slang's
StructuredBuffer<uint4> voxels; // see FAR_RECORDS

struct VsOutSolid {
    float4 position : SV_Position;
    nointerpolation uint id : ID;
};

struct VsOut {
    float4 position : SV_Position;
    nointerpolation uint id : ID;
    nointerpolation uint dither : DITHER;
};

float4 splatClip(uint vid, uint iid, out uint slot, out FarLevel l, out uint local, out Instance inst) {
    slot = vid >> 20;
    l = farLevel(voxels, (slot % FAR_SLOTS) / 2);
    local = (vid & 0xfffff) >> 2;
    uint record = l.first + local;
    uint corner = vid & 3;
    uint index = far_list[FAR_HEADER + far_list[slot] + iid];
    inst = instances[index];
    uint4 r = voxels[FAR_RECORDS + record];
    float3 world = voxelCentre(l, inst, voxels[view.far_positions + record / 4][record % 4]);
    float3 to_eye = view.eye.xyz - world;
    float d2 = dot(to_eye, to_eye);
    float inv_dist = rsqrt(max(d2, 1e-12));
    float dist = d2 * inv_dist;
    float voxel = l.origin.w * inst.scale;
    float3 way = rotate(conjugate(inst.rotation), to_eye * inv_dist);
    float side = voxel * sqrt(blockedArea(r, way));
    float px = side * view.proj_px * inv_dist;
    if (px < 1) {
        if (hash01(uint2(index, record), 7 + 16 * view.frame) >= px * px) return float4(0, 0, -1, 1);
        side = dist / view.proj_px;
    }
    // Placed anywhere in the voxel's square, fixed per instance and voxel, and a pixel further: centred, voxels a
    // few pixels wide cover the pixel centres nearest theirs far more often than the rest, in stripes.
    float2 shift = (float2(hash01(uint2(index, record), 8), hash01(uint2(index, record), 9)) - 0.5) * clamp(voxel - side + dist / view.proj_px, 0, voxel);
    // One triangle of the square's area about its centre: splats are about two pixels at most, where the shape
    // barely shows and a quad's second triangle cost a tenth of the frame from the air.
    float2 c = float2(corner == 1 ? 2.0 / 3 : -1.0 / 3, corner == 2 ? 2.0 / 3 : -1.0 / 3) * (side * 1.41421356) + shift;
    float3 rx = view.ray_x.xyz * view.ray_x.w;
    float3 ry = view.ray_y.xyz * view.ray_y.w;
    float4 clip = mul(view.view_proj, float4(world + rx * c.x + ry * c.y, 1));
    if (turnsBack(r, way)) {
        float4 back = mul(view.view_proj, float4(world - to_eye * (inv_dist * l.size * inst.scale), 1));
        clip.z = back.z / back.w * clip.w;
    }
    return clip;
}

[shader("vertex")]
VsOutSolid vs_solid(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    uint slot, local;
    FarLevel l;
    Instance inst;
    VsOutSolid o;
    o.position = splatClip(vid, iid, slot, l, local, inst);
    // shortcut: ids wrap past 3.7 billion splats a frame, about a hundred times the most measured; widen ids if that nears.
    o.id = VOXEL_BASE + far_list[2 * FAR_SLOTS + slot] + iid * l.count + local;
    return o;
}

[shader("vertex")]
float4 vs_shadow(uint vid : SV_VertexID, uint iid : SV_InstanceID) : SV_Position {
    uint slot, local;
    FarLevel l;
    Instance inst;
    return splatClip(vid, iid, slot, l, local, inst);
}

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    uint slot, local;
    FarLevel l;
    Instance inst;
    VsOut o;
    o.position = splatClip(vid, iid, slot, l, local, inst);
    o.id = VOXEL_BASE + far_list[2 * FAR_SLOTS + slot] + iid * l.count + local;
    float3 centre = inst.position + rotate(inst.rotation, l.bounds.xyz) * inst.scale;
    float d = length(centre - view.eye.xyz);
    // The switch's share in the low byte (16 or more past its band), the hand-over's (`handOver`) above.
    uint into = view.band > 0 ? min(ditherOf(view, d - switchDistance(view, l.size, switchOf(view, l.switch_px), inst.scale)), 16u) : 16;
    o.dither = into | handoverOf(view, d) << 8;
    return o;
}

[shader("fragment")]
uint fs_id(VsOutSolid input) : SV_Target {
    return input.id;
}

/// For the band: keeps the pixels the clusters give up, and of those the ones the canopy leaves.
[shader("fragment")]
uint fs_id_band(VsOut input) : SV_Target {
    uint b = bayer(uint2(input.position.xy)) ^ view.dither;
    if (b >= (input.dither & 0xff) || b < (input.dither >> 8)) discard;
    return input.id;
}

/// The sun's shadow maps (src/render/shadow.zig): depth only.
[shader("fragment")]
float fs_shadow(float4 position : SV_Position) : SV_Depth {
    return shadowDepth(position.z, false);
}

[shader("fragment")]
float fs_shadow_band(VsOut input) : SV_Depth {
    if (bayer(uint2(input.position.xy)) >= (input.dither & 0xff)) discard;
    return shadowDepth(input.position.z, false);
}
