//! Meshes as a game hands them to the engine, and the ready-made shapes. No GPU code, so the tests can run it.

const std = @import("std");
const math = @import("../math/math.zig");

pub const Vertex = extern struct {
    position: [3]f32,
    normal: [3]f32,
};

/// Any triangle mesh: a triangle list, counter-clockwise seen from outside, with unit normals.
pub const Mesh = struct {
    vertices: []const Vertex,
    indices: []const u32,
    /// Linear diffuse reflectance.
    color: [3]f32 = @splat(0.5),
};

/// Fails unless `mesh` has at least one whole triangle and every index names a vertex.
pub fn validate(mesh: Mesh) error{InvalidMesh}!void {
    if (mesh.indices.len == 0 or mesh.indices.len % 3 != 0) return error.InvalidMesh;
    for (mesh.indices) |i| if (i >= mesh.vertices.len) return error.InvalidMesh;
}

/// A sphere around every vertex: xyz centre, w radius. Centred on the bounding box, so not the tightest.
pub fn boundingSphere(vertices: []const Vertex) math.Vec4 {
    var lo: math.Vec3 = @splat(std.math.inf(f32));
    var hi: math.Vec3 = @splat(-std.math.inf(f32));
    for (vertices) |v| {
        lo = @min(lo, @as(math.Vec3, v.position));
        hi = @max(hi, @as(math.Vec3, v.position));
    }
    const centre = (lo + hi) * @as(math.Vec3, @splat(0.5));
    var radius: f32 = 0;
    for (vertices) |v| radius = @max(radius, math.length(@as(math.Vec3, v.position) - centre));
    return .{ centre[0], centre[1], centre[2], radius };
}

/// A unit box centred on the origin: four vertices per face so each face has its own normal.
pub const box: Mesh = .{ .vertices = &box_vertices, .indices = &box_indices };

const box_vertices = blk: {
    var v: [24]Vertex = undefined;
    const axes = [_][3]f32{ .{ 1, 0, 0 }, .{ -1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, -1, 0 }, .{ 0, 0, 1 }, .{ 0, 0, -1 } };
    for (axes, 0..) |n, face| {
        const normal: math.Vec3 = n;
        // t x b = normal, so the corners below run counter-clockwise seen from outside.
        const t = math.cross(if (n[1] != 0) @as(math.Vec3, .{ 0, 0, 1 }) else .{ 0, 1, 0 }, normal);
        const b = math.cross(normal, t);
        const corners = [_][2]f32{ .{ -1, -1 }, .{ 1, -1 }, .{ 1, 1 }, .{ -1, 1 } };
        for (corners, 0..) |c, i| {
            const p = (normal + t * @as(math.Vec3, @splat(c[0])) + b * @as(math.Vec3, @splat(c[1]))) * @as(math.Vec3, @splat(0.5));
            v[face * 4 + i] = .{ .position = p, .normal = n };
        }
    }
    break :blk v;
};

const box_indices = blk: {
    var idx: [36]u32 = undefined;
    for (0..6) |face| {
        const base: u32 = @intCast(face * 4);
        for ([_]u32{ 0, 1, 2, 0, 2, 3 }, 0..) |k, i| idx[face * 6 + i] = base + k;
    }
    break :blk idx;
};

test "bounding sphere" {
    const s = boundingSphere(box.vertices);
    inline for (0..3) |i| try std.testing.expectApproxEqAbs(@as(f32, 0), s[i], 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, @sqrt(3.0) / 2.0), s[3], 1e-6);
    // Off-centre points: the box from (1, 0, 0) to (3, 2, 0) has centre (2, 1, 0) and half-diagonal sqrt(2).
    const n: [3]f32 = .{ 0, 1, 0 };
    const points = [_]Vertex{ .{ .position = .{ 1, 0, 0 }, .normal = n }, .{ .position = .{ 3, 2, 0 }, .normal = n }, .{ .position = .{ 2, 1.5, 0 }, .normal = n } };
    const t = boundingSphere(&points);
    try std.testing.expectEqual(math.Vec4{ 2, 1, 0, @sqrt(2.0) }, t);
}

test "validate" {
    try validate(box);
    try std.testing.expectError(error.InvalidMesh, validate(.{ .vertices = box.vertices, .indices = box.indices[0..4] }));
    try std.testing.expectError(error.InvalidMesh, validate(.{ .vertices = box.vertices[0..23], .indices = box.indices }));
    try std.testing.expectError(error.InvalidMesh, validate(.{ .vertices = box.vertices, .indices = &.{} }));
}
