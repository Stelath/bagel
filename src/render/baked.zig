//! The baked mesh format: one little-endian blob, written by the bake tool (tools/bake) and read by
//! the engine, usually straight from `@embedFile`. A header, then vertices, indices and clusters,
//! packed in that order with no gaps. No GPU code and no imports beyond std: the build makes this
//! file its own module, so import it as `@import("baked")`, never by path.
//!
//! What a valid blob guarantees, because selection at run time relies on it:
//! - every cluster has 1 to `max_triangles` triangles, contiguous in the index array;
//! - clusters are sorted by `parent_error`, largest first, so the selection walk can stop early;
//! - `parent_error` is never below `self_error`, and the parent sphere contains the self sphere (up to rounding);
//! - the header's sphere contains every vertex and every cluster's two spheres.
//! `read` checks the parts a corrupt blob could use to read out of bounds, plus the sort order.

const std = @import("std");
const builtin = @import("builtin");

comptime {
    std.debug.assert(builtin.cpu.arch.endian() == .little);
}

pub const magic = "BGLM".*;
pub const version: u32 = 1;
/// Most triangles in one cluster.
pub const max_triangles = 128;

/// 36 bytes, at the start of the blob.
pub const Header = extern struct {
    magic: [4]u8 = magic,
    version: u32 = version,
    vertex_count: u32,
    /// Three per triangle.
    index_count: u32,
    cluster_count: u32,
    /// Mesh space, xyz centre and w radius; contains every vertex and every cluster sphere.
    bounds: [4]f32,
};

/// 32 bytes, the layout the shaders read from a storage buffer.
pub const Vertex = extern struct {
    position: [3]f32,
    _pad0: f32 = 0,
    /// Unit length.
    normal: [3]f32,
    _pad1: f32 = 0,
};

/// 48 bytes, the layout the shaders read from a storage buffer.
pub const Cluster = extern struct {
    /// The group this cluster was simplified from: xyz centre, w radius. For original geometry, the cluster's own bounds.
    self_sphere: [4]f32,
    /// The group this cluster is in, which a coarser group replaces once its error is small enough on screen.
    parent_sphere: [4]f32,
    /// Error of the group this cluster was simplified from, in mesh units; 0 for original geometry.
    self_error: f32,
    /// Error of the group this cluster is in; `std.math.floatMax(f32)` for a group nothing replaces.
    parent_error: f32,
    /// First index of the cluster's triangles in the index array.
    index_offset: u32,
    triangle_count: u32,
};

/// Typed views into a blob. Not aligned, since `@embedFile` data is not.
pub const Mesh = struct {
    bounds: [4]f32,
    vertices: []align(1) const Vertex,
    /// Into `vertices`, three per triangle.
    indices: []align(1) const u32,
    clusters: []align(1) const Cluster,
};

/// Checks `blob` and returns views into it. Fails on any length, count, offset or index that does not fit,
/// and on clusters out of order, so a truncated or corrupt blob is never read out of bounds.
pub fn read(blob: []const u8) error{InvalidBakedMesh}!Mesh {
    if (blob.len < @sizeOf(Header)) return error.InvalidBakedMesh;
    const h = std.mem.bytesToValue(Header, blob[0..@sizeOf(Header)]);
    if (!std.mem.eql(u8, &h.magic, &magic) or h.version != version or h.index_count % 3 != 0) return error.InvalidBakedMesh;
    const vertex_end = @sizeOf(Header) + @as(u64, h.vertex_count) * @sizeOf(Vertex);
    const index_end = vertex_end + @as(u64, h.index_count) * @sizeOf(u32);
    if (index_end + @as(u64, h.cluster_count) * @sizeOf(Cluster) != blob.len) return error.InvalidBakedMesh;

    const mesh: Mesh = .{
        .bounds = h.bounds,
        .vertices = std.mem.bytesAsSlice(Vertex, blob[@sizeOf(Header)..@intCast(vertex_end)]),
        .indices = std.mem.bytesAsSlice(u32, blob[@intCast(vertex_end)..@intCast(index_end)]),
        .clusters = std.mem.bytesAsSlice(Cluster, blob[@intCast(index_end)..]),
    };
    for (mesh.indices) |i| if (i >= h.vertex_count) return error.InvalidBakedMesh;
    for (mesh.clusters, 0..) |c, n| {
        if (c.triangle_count == 0 or c.triangle_count > max_triangles) return error.InvalidBakedMesh;
        if (@as(u64, c.index_offset) + c.triangle_count * 3 > h.index_count) return error.InvalidBakedMesh;
        // Also rejects NaN, which would break the early stop.
        if (n > 0 and !(mesh.clusters[n - 1].parent_error >= c.parent_error)) return error.InvalidBakedMesh;
    }
    return mesh;
}

/// Packs a mesh into a blob that `read` accepts. The caller (the bake tool) guarantees the rules above.
pub fn write(gpa: std.mem.Allocator, bounds: [4]f32, vertices: []const Vertex, indices: []const u32, clusters: []const Cluster) ![]u8 {
    const header: Header = .{
        .vertex_count = @intCast(vertices.len),
        .index_count = @intCast(indices.len),
        .cluster_count = @intCast(clusters.len),
        .bounds = bounds,
    };
    const parts = [_][]const u8{ std.mem.asBytes(&header), std.mem.sliceAsBytes(vertices), std.mem.sliceAsBytes(indices), std.mem.sliceAsBytes(clusters) };
    return std.mem.concat(gpa, u8, &parts);
}

test "read rejects truncated and corrupt blobs" {
    const gpa = std.testing.allocator;
    const n: [3]f32 = .{ 0, 0, 1 };
    const vertices = [_]Vertex{ .{ .position = .{ 0, 0, 0 }, .normal = n }, .{ .position = .{ 1, 0, 0 }, .normal = n }, .{ .position = .{ 0, 1, 0 }, .normal = n } };
    const indices = [_]u32{ 0, 1, 2, 0, 1, 2 };
    const sphere: [4]f32 = .{ 0.5, 0.5, 0, 1 };
    const clusters = [_]Cluster{
        .{ .self_sphere = sphere, .parent_sphere = sphere, .self_error = 0.1, .parent_error = std.math.floatMax(f32), .index_offset = 3, .triangle_count = 1 },
        .{ .self_sphere = sphere, .parent_sphere = sphere, .self_error = 0, .parent_error = 0.1, .index_offset = 0, .triangle_count = 1 },
    };
    const blob = try write(gpa, sphere, &vertices, &indices, &clusters);
    defer gpa.free(blob);
    try std.testing.expectEqual(@as(usize, 36 + 3 * 32 + 6 * 4 + 2 * 48), blob.len);

    const mesh = try read(blob);
    try std.testing.expectEqualSlices(u8, std.mem.sliceAsBytes(&vertices), std.mem.sliceAsBytes(mesh.vertices));
    try std.testing.expectEqual(@as(u32, 3), mesh.clusters[0].index_offset);
    try std.testing.expectEqual(sphere, mesh.bounds);
    // Unaligned, as `@embedFile` data can be.
    const shifted = try gpa.alloc(u8, blob.len + 1);
    defer gpa.free(shifted);
    @memcpy(shifted[1..], blob);
    try std.testing.expectEqual(@as(u32, 2), (try read(shifted[1..])).indices[2]);

    for (0..blob.len) |len| try std.testing.expectError(error.InvalidBakedMesh, read(blob[0..len]));
    try std.testing.expectError(error.InvalidBakedMesh, read(shifted)); // one byte too many, and shifted

    const bad = try gpa.dupe(u8, blob);
    defer gpa.free(bad);
    const vertices_end = 36 + 3 * 32;
    const clusters_start = vertices_end + 6 * 4;
    const Corruption = struct { offset: usize, value: u32 };
    const corruptions = [_]Corruption{
        .{ .offset = 0, .value = 0x4d4c4742 + 1 }, // magic
        .{ .offset = 4, .value = 2 }, // version
        .{ .offset = 8, .value = 4 }, // vertex count, so lengths no longer add up
        .{ .offset = 12, .value = 5 }, // index count not a multiple of three
        .{ .offset = 16, .value = 0xffff_ffff }, // cluster count overflowing 32 bits of length
        .{ .offset = vertices_end + 4, .value = 3 }, // an index past the last vertex
        .{ .offset = clusters_start + 40, .value = 4 }, // first cluster's triangles run past the indices
        .{ .offset = clusters_start + 40, .value = 0xffff_fffe }, // index offset that overflows 32 bits
        .{ .offset = clusters_start + 44, .value = 0 }, // empty cluster
        .{ .offset = clusters_start + 44, .value = max_triangles + 1 },
        .{ .offset = clusters_start + 36, .value = @bitCast(@as(f32, 0.05)) }, // clusters no longer sorted
        .{ .offset = clusters_start + 48 + 36, .value = @bitCast(std.math.nan(f32)) },
    };
    for (corruptions) |c| {
        @memcpy(bad, blob);
        std.mem.writeInt(u32, bad[c.offset..][0..4], c.value, .little);
        try std.testing.expectError(error.InvalidBakedMesh, read(bad));
    }
}
