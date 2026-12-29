//! The bake tool's only contact with meshoptimizer: the parts of its demo/clusterlod.h that the bake
//! uses, declared by hand because that header is C++ only. The comptime check below holds the layouts
//! to the sizeof and offsetof the C++ compiler gave for v1.3.

const std = @import("std");

pub const Config = extern struct {
    max_vertices: usize,
    min_triangles: usize,
    max_triangles: usize,
    partition_spatial: bool,
    partition_sort: bool,
    partition_size: usize,
    cluster_spatial: bool,
    cluster_fill_weight: f32,
    cluster_split_factor: f32,
    simplify_ratio: f32,
    simplify_threshold: f32,
    simplify_error_merge_previous: f32,
    simplify_error_merge_additive: f32,
    simplify_error_factor_sloppy: f32,
    simplify_error_edge_limit: f32,
    simplify_error_clamped: bool,
    simplify_permissive: bool,
    simplify_fallback_permissive: bool,
    simplify_fallback_sloppy: bool,
    simplify_regularize: bool,
    simplify_preserve_folds: bool,
    simplify_dilate_borders: bool,
    optimize_bounds: bool,
    optimize_clusters: bool,
    optimize_clusters_level: c_int,
};

pub const Mesh = extern struct {
    indices: [*]const u32,
    index_count: usize,
    vertex_count: usize,
    vertex_positions: [*]const f32,
    vertex_positions_stride: usize,
    vertex_attributes: ?[*]const f32 = null,
    vertex_attributes_stride: usize = 0,
    vertex_lock: ?[*]const u8 = null,
    attribute_weights: ?[*]const f32 = null,
    attribute_count: usize = 0,
    attribute_protect_mask: c_uint = 0,
};

pub const Bounds = extern struct {
    center: [3]f32,
    radius: f32,
    /// FLT_MAX for a group that is never replaced.
    @"error": f32,
};

pub const Cluster = extern struct {
    /// The group this cluster was simplified from, or -1 for original geometry.
    refined: c_int,
    bounds: Bounds,
    indices: [*]const u32,
    index_count: usize,
    vertex_count: usize,
};

pub const Group = extern struct {
    depth: c_int,
    simplified: Bounds,
};

/// Called once per group, in order; the returned id is what later clusters carry in `refined`.
pub const Output = *const fn (context: ?*anyopaque, group: Group, clusters: [*]const Cluster, cluster_count: usize) callconv(.c) c_int;

pub extern fn clodDefaultConfig(max_triangles: usize) Config;
pub extern fn clodBuild(config: Config, mesh: Mesh, context: ?*anyopaque, output: Output) void;
/// Ours, in clusterlod.cpp: clodBuild for a mesh whose texture must stay in place as it simplifies.
pub extern fn clodBuildTextured(config: Config, mesh: Mesh, context: ?*anyopaque, output: Output) void;
pub extern fn clodBuildFoliage(config: Config, mesh: Mesh, context: ?*anyopaque, output: Output) void;
/// The same for leaves that no image cuts out, each of which far off is one triangle.
pub extern fn clodBuildSolidFoliage(config: Config, mesh: Mesh, context: ?*anyopaque, output: Output) void;
/// Ours, in clusterlod.cpp: one simplification of the whole mesh as clodBuild simplifies a group, or `clodBuildFoliage` if `thin`.
pub extern fn clodSimplify(config: Config, mesh: Mesh, target_index_count: usize, thin: bool, destination: [*]u32, @"error": *f32) usize;

/// meshopt_SimplifyVertex_Lock, for `Mesh.vertex_lock`: the simplifier never moves the vertex.
pub const vertex_lock = 1;

/// meshopt_buildMeshlets* asserts max_vertices <= 256 (src/clusterizer.cpp).
pub const max_vertices_limit = 256;

comptime {
    // sizeof and offsetof from the C++ compiler on a 64-bit target.
    if (@sizeOf(usize) == 8) {
        std.debug.assert(@sizeOf(Config) == 96 and @offsetOf(Config, "partition_size") == 32 and @offsetOf(Config, "simplify_error_clamped") == 76 and @offsetOf(Config, "optimize_clusters_level") == 88);
        std.debug.assert(@sizeOf(Mesh) == 88 and @offsetOf(Mesh, "vertex_lock") == 56 and @offsetOf(Mesh, "attribute_protect_mask") == 80);
        std.debug.assert(@sizeOf(Cluster) == 48 and @offsetOf(Cluster, "indices") == 24 and @offsetOf(Cluster, "vertex_count") == 40);
        std.debug.assert(@sizeOf(Group) == 24 and @offsetOf(Group, "simplified") == 4);
    }
}
