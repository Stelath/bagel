//! What moves a person as the game runs, written beside the mesh (src/render/rigged.zig): the points of the model's own net as he
//! was baked, the joints they hang on, and where the shapes of a face take them.

const std = @import("std");
const vec = @import("material").space;
const rigged = @import("material").rigged;
const model = @import("model.zig");
const pose = @import("pose.zig");
const V = vec.V;
const splat = vec.splat;

/// A shape moves no point of it by less, metres.
const least = 3e-5;

/// `named` is the head with a shape for each name OpenXR has; `stands` is how he was baked, by `moves` if he poses.
pub fn make(gpa: std.mem.Allocator, whole: model.Npz, named: model.Npz, body: model.Body, stands: pose.Skeleton, moves: ?[]const pose.Move) !rigged.Rig {
    const count = model.body_vertices;
    var header: rigged.Header = .{ .points = count, .deltas = undefined, .joint = undefined, .eyes = undefined };
    for (&header.joint, stands.places, stands.turns, stands.parents) |*j, place, t, parent| {
        j.* = .{ .place = place, .parent = parent, .turn = .{ t[0][0], t[1][0], t[2][0], t[0][1], t[1][1], t[2][1], t[0][2], t[1][2], t[2][2] } };
    }

    // The model shares a limb's twist out over bones of their own between its joints.
    // shortcut: here those go with the joint, so an arm that is turned as the game runs pinches; share it out once arms move.
    const controls = try whole.array(i32, "deformation_rig/control_joint_indices");
    const weights = try whole.array(f32, "deformation_rig/skinning_weights");
    if (weights.len != controls.len * count) return error.BadSkeleton;
    const beside = try across(gpa, body);
    const points = try gpa.alloc(rigged.Point, count + 1);
    const torso = try gpa.alloc(f32, count);
    for (points[0..count], torso, body.points, beside, 0..) |*p, *of_torso, at, near, i| {
        var shares: [rigged.joints]f32 = @splat(0);
        for (controls, 0..) |c, r| shares[@intCast(c)] += weights[r * count + i];
        of_torso.* = shares[1] + shares[2] + shares[3];
        p.* = .{ .rest = if (moves) |m| pose.moved(m[i], at) else at, .first = 0, .beside = near, .bones = undefined, .shares = undefined };
        most(shares, &p.bones, &p.shares);
    }
    points[count] = std.mem.zeroes(rigged.Point);

    for (&header.eyes, body.eyes) |*to, e| {
        // The white itself, clear of the cornea's bulge.
        const middle: [3]f32 = stands.carried(pose.head, e.middle);
        to.* = middle ++ [1]f32{e.outside[60]};
    }

    const changes = try named.array(f32, "expression_basis");
    const rows = changes.len / (model.head_vertices * 3);
    var deltas: std.ArrayList(rigged.Delta) = .empty;
    var row: [rigged.shapes]?usize = @splat(null);
    for (std.enums.values(rigged.Shape), &row) |shape, *r| if (shape != .breath) {
        r.* = try named.row("expression_names", rows, @tagName(shape));
    };
    for (points[0..count], body.points, body.from_head, torso, 0..) |*p, at, from, of_torso, i| {
        p.first = @intCast(deltas.items.len);
        for (row, 0..) |r, shape| {
            const by: V = if (r) |k| of: {
                if (from.share == 0) break :of @splat(0);
                var d: V = changes[(k * model.head_vertices + from.vertex) * 3 ..][0..3].*;
                // Shut is shut, however far the lids were open as he was made.
                if (shape == @backingInt(rigged.Shape.eyes_closed_l)) d -= body.opened[0][from.vertex];
                if (shape == @backingInt(rigged.Shape.eyes_closed_r)) d -= body.opened[1][from.vertex];
                break :of d * splat(from.share);
            } else breath(at, stands.rest[3], of_torso);
            if (vec.length(by) < least) continue;
            const turned = if (moves) |m| pose.turned(m[i], by) else by;
            try deltas.append(gpa, .{ .shape = @intCast(shape), .by = @as(@Vector(3, f16), @floatCast(turned)) });
        }
    }
    header.deltas = @intCast(deltas.items.len);
    points[count].first = header.deltas;
    return .{ .header = header, .points = points, .deltas = deltas.items };
}

/// Where a full breath takes the point `at` of the trunk, all of whose weight hangs on it at `share` 1: out, in front most.
fn breath(at: V, chest: V, share: f32) V {
    const out = V{ at[0], 0, at[2] - chest[2] };
    const way = out / splat(@max(vec.length(out), 1e-4));
    return (way * splat(0.007 * (0.35 + 0.65 * vec.smooth(-0.3, 0.7, way[2]))) + V{ 0, 0.0025, 0 }) * splat(vec.smooth(0.2, 1, share));
}

/// The four largest of `shares`, of 255 together.
fn most(shares: [rigged.joints]f32, bones: *[4]u8, of: *[4]u8) void {
    var left = shares;
    var sum: f32 = 0;
    var values: [4]f32 = undefined;
    for (bones, &values) |*b, *v| {
        const i = std.mem.indexOfMax(f32, &left);
        b.* = @intCast(i);
        v.* = @max(left[i], 0);
        sum += v.*;
        left[i] = -1;
    }
    var rest: u8 = 255;
    for (values[1..], of[1..]) |v, *o| {
        o.* = @intFromFloat(@round(255 * v / @max(sum, 1e-6)));
        rest -= o.*;
    }
    of[0] = rest;
}

/// For each point of the skin two of its neighbours that lie across it from each other, as nearly as may be, and two across the
/// other way. Where there are none it is its own, and it goes only with its joints.
fn across(gpa: std.mem.Allocator, body: model.Body) ![][4]u16 {
    const around = try gpa.alloc(std.ArrayList(u16), body.points.len);
    @memset(around, .empty);
    for (body.quads) |q| for (0..4) |k| for ([_]u32{ q[(k + 1) % 4], q[(k + 3) % 4] }) |i| {
        if (std.mem.indexOfScalar(u16, around[q[k]].items, @intCast(i)) == null) try around[q[k]].append(gpa, @intCast(i));
    };
    const out = try gpa.alloc([4]u16, body.points.len);
    for (out, around, 0..) |*o, *near, i| {
        o.* = @splat(@intCast(i));
        if (near.items.len < 2) continue;
        var furthest: f32 = 0;
        for (near.items, 0..) |a, n| for (near.items[n + 1 ..]) |b| {
            const far = vec.length(vec.unit(body.points[a] - body.points[i]) - vec.unit(body.points[b] - body.points[i]));
            if (far > furthest) {
                furthest = far;
                o[0..2].* = .{ a, b };
            }
        };
        // On an open edge the point itself is one end of the other way.
        try near.append(gpa, @intCast(i));
        const one = vec.unit(body.points[o[1]] - body.points[o[0]]);
        var widest: f32 = 0;
        for (near.items, 0..) |a, n| for (near.items[n + 1 ..]) |b| {
            const wide = vec.length(vec.cross(one, body.points[b] - body.points[a]));
            if (wide > widest) {
                widest = wide;
                o[2..4].* = .{ a, b };
            }
        };
    }
    return out;
}

test "a point's neighbours lie across it both ways, and its bones share all of it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // Three by three points in a plane.
    var points: [9]V = undefined;
    for (&points, 0..) |*p, i| p.* = .{ @floatFromInt(i % 3), @floatFromInt(i / 3), 0 };
    var quads: [4][4]u32 = undefined;
    for (&quads, [_]u32{ 0, 1, 3, 4 }) |*q, a| q.* = .{ a, a + 1, a + 4, a + 3 };
    const near = try across(arena.allocator(), .{ .points = &points, .quads = &quads, .uvs = &.{}, .regions = &.{}, .eyes = undefined });
    const a = points[near[4][1]] - points[near[4][0]];
    const b = points[near[4][3]] - points[near[4][2]];
    try std.testing.expectApproxEqAbs(@as(f32, 4), vec.length(vec.cross(a, b)), 1e-5);
    // A corner's two neighbours are one way, and from it to one of them the other.
    try std.testing.expect(vec.length(vec.cross(points[near[0][1]] - points[near[0][0]], points[near[0][3]] - points[near[0][2]])) > 0.9);

    var shares: [rigged.joints]f32 = @splat(0);
    shares[5] = 0.7;
    shares[4] = 0.2;
    shares[9] = 0.1;
    var bones: [4]u8 = undefined;
    var of: [4]u8 = undefined;
    most(shares, &bones, &of);
    try std.testing.expectEqual([3]u8{ 5, 4, 9 }, bones[0..3].*);
    try std.testing.expectEqual(@as(u32, 255), @as(u32, of[0]) + of[1] + of[2] + of[3]);
    try std.testing.expect(vec.length(breath(.{ 0, 1.3, 0.12 }, .{ 0, 1.2, 0 }, 1)) > 0.007 and vec.length(breath(.{ 0, 1.3, 0.12 }, .{ 0, 1.2, 0 }, 0)) == 0);
}
