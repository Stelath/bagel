// Mirrored by src/render/shared.zig; `zig build test` checks the layouts against slangc's reflection.

/// One placed copy of a mesh: 32 bytes.
struct Instance {
    float3 position;
    float scale; // uniform
    float4 rotation; // unit quaternion, xyz then w
};

/// Per instance set of a plain mesh, rewritten each frame.
struct Camera {
    float4x4 view_proj;
    float4 planes[6]; // inside where dot(xyz, p) + w >= 0, xyz normalised
    float4 bounds; // the mesh's bounding sphere: xyz centre, w radius
    float4 eye; // xyz; a float3 here would be 16 bytes in Metal and 12 elsewhere
    uint instance_total;
    uint _pad0, _pad1, _pad2;
};

/// The frame's view, for the baked geometry stream, its passes and the resolve.
struct View {
    float4x4 view_proj;
    float4 planes[6];
    float4 eye;
    // The view ray through the pixel at normalised device coordinates (x, y) is ray_z + x ray_x + y ray_y.
    float4 ray_x;
    float4 ray_y;
    float4 ray_z;
    float2 size; // surface in pixels
    float proj_px; // screen height in pixels / (2 tan(fov_y / 2))
    float threshold_px; // most error a drawn cluster may show, in pixels
    float near;
    uint instance_total; // baked instances
    uint capacity; // pairs each list keeps
    uint stride; // list l's pairs start at l * stride in the pair list
};

/// A baked mesh in the geometry stream.
struct BakedMesh {
    float4 bounds; // bounding sphere in the mesh's own space: xyz centre, w radius
    uint cluster_base; // its clusters, sorted by parent_error largest first
    uint cluster_count;
    uint _pad0, _pad1;
};

/// Which of the four pair lists a draw reads: alpha-tested in bit 1, two-sided in bit 0. Pass one fills each list
/// from its start, pass two from its end down (`top` 1), so the two share the list's room and pair indices.
struct List {
    uint index;
    uint top;
    uint _pad0, _pad1;
};

static const uint ALPHA_TESTED_LIST = 2;
static const uint TWO_SIDED_LIST = 1;

/// A visibility-buffer pixel: the pair (its index in the pair list) in the upper 25 bits, the triangle in its
/// cluster in the lower 7; NO_ID where nothing was drawn, TERRAIN_ID where the terrain is nearest, which the
/// forward pass shades.
static const uint NO_ID = 0xffffffff;
static const uint TERRAIN_ID = 0xfffffffe;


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

/// What selection counts in a frame: pass one's four lists, then pass two's; and what pass one left for pass
/// two to test against this frame's depth.
struct Counts {
    ClusterArgs lists[8];
    Atomic<uint> retest_instances;
    Atomic<uint> retest_pairs;
    uint _pad0, _pad1;
};

/// The parts of culling switched on, in `Occlusion.flags`.
static const uint CULL_INSTANCES = 1; // instance spheres against the depth pyramid
static const uint CULL_CLUSTERS = 2; // cluster spheres against the depth pyramid
static const uint CULL_FRUSTUM = 4; // cluster spheres against the frustum
static const uint CULL_CONES = 8; // clusters of one-sided materials facing away as a whole

/// One view's depth pyramid. Level k is ceil(size / 2^(k+1)) texels, each the farthest (smallest, since depth is
/// reversed) depth of the pixels it covers, so pixel p falls in texel p >> (k+1).
struct Occlusion {
    float4x4 view_proj;
    float2 size; // pixels of the depth it was built from
    float2 scale; // the projection's: clip x is scale.x times view-space x, clip y scale.y times y
    float near;
    uint valid; // 0 before a pyramid exists: everything counts as hidden, so pass one leaves it to pass two
    uint flags; // CULL_*
    uint levels;
    uint4 level[16]; // width, height, first texel in the pyramid buffer, unused
};

/// One compute pass of the pyramid's build: level `dst` from `src`, the depth itself for level 0.
struct PyramidLevel {
    uint2 src_size;
    uint2 dst_size;
    uint src_offset;
    uint dst_offset;
    uint _pad0, _pad1;
};

/// Threads of selection's pass two, which walk its lists in strides of this many.
static const uint RETEST_THREADS = 65536;
/// Threads that share the walk of one instance's clusters in selection.
static const uint WALK_LANES = 32;

/// The layouts of src/render/baked.zig.
struct Cluster {
    float4 self_sphere;
    float4 parent_sphere;
    float self_error;
    float parent_error; // FLT_MAX when nothing replaces the cluster's group
    uint index_offset;
    uint triangle_count_material; // triangles in the low 8 bits, the material index in the high 24
};

static const float PI = 3.14159265358979;

uint triangleCount(Cluster c) {
    return c.triangle_count_material & 0xff;
}

/// Into the material table: the mesh's own as baked, every mesh's once in the geometry stream.
uint materialIndex(Cluster c) {
    return c.triangle_count_material >> 8;
}

/// `baked.Material` as the renderer uploads it: each texture is 0 for none, else ((layer << 2) | class) + 1, a
/// layer of one of its kind's four texture arrays, one per size class.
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

/// The texel of material texture `texture` at `uv`, from its class's array; `none` without a texture. The gradients
/// are explicit since the class varies from pixel to pixel.
float4 materialTexel(uint texture, float4 none, Texture2DArray<float4> c0, Texture2DArray<float4> c1, Texture2DArray<float4> c2,
                     Texture2DArray<float4> c3, SamplerState s, float2 uv, float2 uv_dx, float2 uv_dy) {
    if (texture == 0) return none;
    float3 at = float3(uv, (texture - 1) >> 2);
    switch ((texture - 1) & 3) {
    case 0: return c0.SampleGrad(s, at, uv_dx, uv_dy);
    case 1: return c1.SampleGrad(s, at, uv_dx, uv_dy);
    case 2: return c2.SampleGrad(s, at, uv_dx, uv_dy);
    default: return c3.SampleGrad(s, at, uv_dx, uv_dy);
    }
}

struct Vertex {
    float3 position;
    float u; // texture coordinates, (0, 0) at the top left of the image
    float3 normal;
    float v;
};

/// What selection reads of one cluster: the baked cluster's level-of-detail fields, then what the renderer computes
/// from its triangles and material when the stream is built (`lod.Bounds`).
struct Selectable {
    float4 self_sphere;
    float4 parent_sphere;
    float self_error;
    float parent_error;
    uint triangles;
    uint list; // the pair list its material draws in, as `listOf`
    float4 sphere; // around the cluster's own triangles, mesh space
    float4 cone; // xyz unit axis of its triangles' normals, w the sine of their spread; w >= 1 when it never faces away whole
};

/// One cluster of one instance, drawn as one instance of the cluster draw.
struct Pair {
    uint instance;
    uint cluster;
};

static const float FLT_MAX = 3.402823466e+38;

uint listOf(Material m) {
    return (m.alpha_cutoff > 0 ? ALPHA_TESTED_LIST : 0) + (m.two_sided != 0 ? TWO_SIDED_LIST : 0);
}

float3 rotate(float4 q, float3 v) {
    return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v);
}

/// `error` (mesh units) projected to pixels at the nearest point of `sphere` (mesh space) on `inst`.
/// Same arithmetic order as `lod.pixels` in src/render/lod.zig.
float pixels(View view, Instance inst, float4 sphere, float error) {
    float3 centre = inst.position + rotate(inst.rotation, sphere.xyz) * inst.scale;
    float d = max(length(centre - view.eye.xyz) - sphere.w * inst.scale, view.near);
    return error * inst.scale * view.proj_px / d;
}

/// A full-screen triangle from vertex indices 0, 1 and 2.
float4 fullScreen(uint vid) {
    return float4(vid == 1 ? 3.0 : -1.0, vid == 2 ? 3.0 : -1.0, 0, 1);
}

/// The unit view ray through the pixel whose centre is at `pixel` (SV_Position.xy).
float3 viewRay(View view, float2 pixel) {
    float2 ndc = float2(pixel.x / view.size.x * 2 - 1, 1 - pixel.y / view.size.y * 2);
    return normalize(view.ray_z.xyz + ndc.x * view.ray_x.xyz + ndc.y * view.ray_y.xyz);
}
