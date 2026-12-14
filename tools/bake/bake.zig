//! Turns a triangle mesh into the baked format (src/render/baked.zig): a cluster hierarchy built by
//! meshoptimizer's clodBuild, sorted for the selection walk.

const std = @import("std");
const baked = @import("baked");
const meshopt = @import("meshopt.zig");

pub const Result = struct {
    blob: []u8,
    /// Levels of simplification in the hierarchy, the original geometry included.
    levels: u32,
};

/// Bakes a triangle list (counter-clockwise seen from outside, unit normals) into a blob that `baked.read` accepts.
/// Deterministic: the same input gives the same bytes. The caller owns `blob`.
pub fn bake(gpa: std.mem.Allocator, vertices: []const baked.Vertex, indices: []const u32) !Result {
    if (indices.len == 0 or indices.len % 3 != 0 or vertices.len >= std.math.maxInt(u32)) return error.InvalidMesh;
    for (indices) |i| if (i >= vertices.len) return error.InvalidMesh;
    for (vertices) |v| for (v.position ++ v.normal) |x| if (!std.math.isFinite(x)) return error.InvalidMesh;

    var config = meshopt.clodDefaultConfig(baked.max_triangles);
    // Leaves share no vertices: 64 quads need 256 vertices, twice the default, to fill a cluster.
    config.max_vertices = meshopt.max_vertices_limit;
    // Normals as simplification attributes, with the weight meshoptimizer's README and demo use.
    const normal_weights = [3]f32{ 0.5, 0.5, 0.5 };
    const mesh: meshopt.Mesh = .{
        .indices = indices.ptr,
        .index_count = indices.len,
        .vertex_count = vertices.len,
        .vertex_positions = &vertices[0].position,
        .vertex_positions_stride = @sizeOf(baked.Vertex),
        .vertex_attributes = &vertices[0].normal,
        .vertex_attributes_stride = @sizeOf(baked.Vertex),
        .attribute_weights = &normal_weights,
        .attribute_count = normal_weights.len,
    };

    var out: Output = .{ .gpa = gpa };
    defer out.deinit();
    meshopt.clodBuild(config, mesh, &out, Output.callback);
    if (out.failed) return error.OutOfMemory;

    const clusters = try gpa.alloc(baked.Cluster, out.clusters.items.len);
    defer gpa.free(clusters);
    for (out.clusters.items, clusters) |p, *c| {
        const parent = out.groups.items[p.group].simplified;
        const self = if (p.refined >= 0) out.groups.items[@intCast(p.refined)].simplified else p.bounds;
        c.* = .{
            .self_sphere = sphere(self),
            .parent_sphere = sphere(parent),
            .self_error = if (p.refined >= 0) self.@"error" else 0,
            .parent_error = parent.@"error",
            .index_offset = p.index_offset, // into `out.indices` until the indices are reordered below
            .triangle_count = p.triangle_count,
        };
    }
    // Stable, so equal errors keep clodBuild's order and the bytes stay deterministic.
    std.mem.sort(baked.Cluster, clusters, {}, struct {
        fn greater(_: void, a: baked.Cluster, b: baked.Cluster) bool {
            return a.parent_error > b.parent_error;
        }
    }.greater);
    const sorted_indices = try gpa.alloc(u32, out.indices.items.len);
    defer gpa.free(sorted_indices);
    var next: u32 = 0;
    for (clusters) |*c| {
        const n = c.triangle_count * 3;
        @memcpy(sorted_indices[next..][0..n], out.indices.items[c.index_offset..][0..n]);
        c.index_offset = next;
        next += n;
    }

    var levels: u32 = 0;
    for (out.groups.items) |g| levels = @max(levels, @as(u32, @intCast(g.depth)) + 1);
    return .{ .blob = try baked.write(gpa, bounds(vertices, clusters), vertices, sorted_indices, clusters), .levels = levels };
}

/// A sphere around every vertex and every cluster sphere, centred on the vertices' bounding box.
fn bounds(vertices: []const baked.Vertex, clusters: []const baked.Cluster) [4]f32 {
    const V = @Vector(3, f32);
    var lo: V = @splat(std.math.inf(f32));
    var hi: V = @splat(-std.math.inf(f32));
    for (vertices) |v| {
        lo = @min(lo, @as(V, v.position));
        hi = @max(hi, @as(V, v.position));
    }
    const centre = (lo + hi) * @as(V, @splat(0.5));
    var radius: f32 = 0;
    for (vertices) |v| radius = @max(radius, length(@as(V, v.position) - centre));
    for (clusters) |c| for ([_][4]f32{ c.self_sphere, c.parent_sphere }) |s| {
        radius = @max(radius, length(@as(V, s[0..3].*) - centre) + s[3]);
    };
    // Slack for rounding: the early stop needs every cluster's distance to the camera to stay at or beyond the mesh sphere's.
    return .{ centre[0], centre[1], centre[2], radius * 1.0001 };
}

fn length(v: @Vector(3, f32)) f32 {
    return @sqrt(@reduce(.Add, v * v));
}

fn sphere(b: meshopt.Bounds) [4]f32 {
    return .{ b.center[0], b.center[1], b.center[2], b.radius };
}

/// What clodBuild hands back, collected by its callback.
const Output = struct {
    gpa: std.mem.Allocator,
    groups: std.ArrayList(meshopt.Group) = .empty,
    clusters: std.ArrayList(Pending) = .empty,
    indices: std.ArrayList(u32) = .empty,
    /// An allocation failed inside the callback, which cannot return an error through C++.
    failed: bool = false,

    const Pending = struct { refined: c_int, group: u32, bounds: meshopt.Bounds, index_offset: u32, triangle_count: u32 };

    fn deinit(o: *Output) void {
        o.groups.deinit(o.gpa);
        o.clusters.deinit(o.gpa);
        o.indices.deinit(o.gpa);
    }

    fn callback(context: ?*anyopaque, group: meshopt.Group, clusters: [*]const meshopt.Cluster, count: usize) callconv(.c) c_int {
        const o: *Output = @ptrCast(@alignCast(context));
        const id: u32 = @intCast(o.groups.items.len);
        o.add(id, group, clusters[0..count]) catch {
            o.failed = true;
        };
        return @intCast(id);
    }

    fn add(o: *Output, id: u32, group: meshopt.Group, clusters: []const meshopt.Cluster) !void {
        try o.groups.append(o.gpa, group);
        for (clusters) |c| {
            try o.clusters.append(o.gpa, .{
                .refined = c.refined,
                .group = id,
                .bounds = c.bounds,
                .index_offset = @intCast(o.indices.items.len),
                .triangle_count = @intCast(c.index_count / 3),
            });
            try o.indices.appendSlice(o.gpa, c.indices[0..c.index_count]);
        }
    }
};
