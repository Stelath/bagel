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

struct VsOut {
    float4 position : SV_Position;
    nointerpolation uint id : ID;
    nointerpolation uint dither : DITHER;
};

[shader("vertex")]
VsOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    uint slot = vid >> 20;
    FarLevel l = farLevel(voxels, (slot % FAR_SLOTS) / 2);
    uint local = (vid & 0xfffff) >> 2;
    uint record = l.first + local;
    uint corner = vid & 3;
    uint index = far_list[FAR_HEADER + far_list[slot] + iid];
    Instance inst = instances[index];
    uint4 r = voxels[FAR_RECORDS + record];
    float3 world = voxelCentre(l, inst, voxels[view.far_positions + record / 4][record % 4]);
    float3 to_eye = view.eye.xyz - world;
    float dist = length(to_eye);
    float voxel = l.origin.w * inst.scale;
    float side = voxel * sqrt(blockedArea(r, rotate(conjugate(inst.rotation), to_eye / dist)));
    float px = side * view.proj_px / dist;
    if (px < 1) side = hash01(uint2(index, record), 7 + 16 * view.frame) < px * px ? side / max(px, 1e-6) : 0;
    // Placed anywhere in the voxel's square, fixed per instance and voxel, and a pixel further: centred, voxels a
    // few pixels wide cover the pixel centres nearest theirs far more often than the rest, in stripes.
    float2 shift = (float2(hash01(uint2(index, record), 8), hash01(uint2(index, record), 9)) - 0.5) * clamp(voxel - side + dist / view.proj_px, 0, voxel);
    // One triangle of the square's area about its centre: splats are about four pixels at most, where the shape
    // barely shows and a quad's second triangle cost a tenth of the frame from the air.
    float2 c = float2(corner == 1 ? 2.0 / 3 : -1.0 / 3, corner == 2 ? 2.0 / 3 : -1.0 / 3) * (side * 1.41421356) + shift;
    VsOut o;
    o.position = mul(view.view_proj, float4(world + normalize(view.ray_x.xyz) * c.x + normalize(view.ray_y.xyz) * c.y, 1));
    // shortcut: ids wrap past 3.7 billion splats a frame, about a hundred times the most measured; widen ids if that nears.
    o.id = VOXEL_BASE + far_list[2 * FAR_SLOTS + slot] + iid * l.count + local;
    o.dither = 16;
    if ((slot & 1) != 0) {
        float3 centre = inst.position + rotate(inst.rotation, l.bounds.xyz) * inst.scale;
        float d = length(centre - view.eye.xyz);
        // The switch's share in the low byte (16 or more past its band), the hand-over's (`handOver`) above.
        uint into = view.band > 0 ? min(ditherOf(view, d - switchDistance(view, l.size, switchOf(view, l.switch_px), inst.scale)), 16u) : 16;
        o.dither = into | handoverOf(view, d) << 8;
    }
    return o;
}

[shader("fragment")]
uint fs_id(VsOut input) : SV_Target {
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
void fs_shadow(VsOut input) {}

[shader("fragment")]
void fs_shadow_band(VsOut input) {
    if (bayer(uint2(input.position.xy)) >= (input.dither & 0xff)) discard;
}
