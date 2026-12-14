// Mirrored by src/render/shared.zig; `zig build test` checks the layouts against slangc's reflection.

/// One placed copy of a mesh: 32 bytes.
struct Instance {
    float3 position;
    float scale; // uniform
    float4 rotation; // unit quaternion, xyz then w
};

/// Per instance set, rewritten each frame.
struct Camera {
    float4x4 view_proj;
    float4 planes[6]; // inside where dot(xyz, p) + w >= 0, xyz normalised
    float4 bounds; // the mesh's bounding sphere: xyz centre, w radius
    uint instance_total;
};

/// Laid out as every API's indexed indirect draw arguments.
struct DrawArgs {
    uint index_count;
    Atomic<uint> instance_count;
    uint first_index;
    int base_vertex;
    uint first_instance;
};

float3 rotate(float4 q, float3 v) {
    return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v);
}
