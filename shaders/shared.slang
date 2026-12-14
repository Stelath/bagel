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
    float4 eye; // xyz; a float3 here would be 16 bytes in Metal and 12 elsewhere
    float proj_px; // screen height in pixels / (2 tan(fov_y / 2))
    float threshold_px; // most error a drawn cluster may show, in pixels
    float near;
    uint instance_total;
    uint cluster_count; // baked meshes only, as are the fields above
    uint capacity; // pairs the draw list holds
    uint material_base; // where the mesh's materials start in the cluster shader's `materials`
};

/// Laid out as every API's indexed indirect draw arguments.
struct DrawArgs {
    uint index_count;
    Atomic<uint> instance_count;
    uint first_index;
    int base_vertex;
    uint first_instance;
};

/// A baked mesh's draw arguments, whose instance count is the pairs kept, then what selection counted.
struct ClusterArgs {
    DrawArgs draw;
    Atomic<uint> pairs; // selected, kept or not: more than `capacity` means some were dropped
    Atomic<uint> triangles; // in the pairs kept
};

/// The layouts of src/render/baked.zig.
struct Cluster {
    float4 self_sphere;
    float4 parent_sphere;
    float self_error;
    float parent_error; // FLT_MAX when nothing replaces the cluster's group
    uint index_offset;
    uint triangle_count_material; // triangles in the low 8 bits, the material index in the high 24
};

uint triangleCount(Cluster c) {
    return c.triangle_count_material & 0xff;
}

/// Into the mesh's own material table.
uint materialIndex(Cluster c) {
    return c.triangle_count_material >> 8;
}

/// `baked.Material` as the renderer uploads it: each texture is a layer of its kind's texture array, 0 for none.
struct Material {
    float4 base_color_factor;
    uint base_color_texture;
    uint normal_texture;
    uint metallic_roughness_texture;
    float normal_scale;
    float metallic_factor;
    float roughness_factor;
    float alpha_cutoff; // below it a pixel is discarded; 0 for opaque
    uint two_sided;
};

struct Vertex {
    float3 position;
    float u; // texture coordinates, (0, 0) at the top left of the image
    float3 normal;
    float v;
};

/// One cluster of one instance, drawn as one instance of the cluster draw.
struct Pair {
    uint instance;
    uint cluster;
};

static const float FLT_MAX = 3.402823466e+38;

float3 rotate(float4 q, float3 v) {
    return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v);
}

/// `error` (mesh units) projected to pixels at the nearest point of `sphere` (mesh space) on `inst`.
/// Same arithmetic order as `lod.pixels` in src/render/lod.zig.
float pixels(Camera camera, Instance inst, float4 sphere, float error) {
    float3 centre = inst.position + rotate(inst.rotation, sphere.xyz) * inst.scale;
    float d = max(length(centre - camera.eye.xyz) - sphere.w * inst.scale, camera.near);
    return error * inst.scale * camera.proj_px / d;
}
