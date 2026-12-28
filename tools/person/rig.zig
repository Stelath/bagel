//! What moves a person as the game runs, written beside the mesh (src/render/rigged.zig): the points of the model's own net as he
//! was baked, the joints they hang on, and where the shapes of a face take them.

const std = @import("std");
const material = @import("material");
const vec = material.space;
const rigged = material.rigged;
const model = @import("model.zig");
const pose = @import("pose.zig");
const Surface = @import("surface.zig").Surface;
const V = vec.V;
const splat = vec.splat;

/// A shape moves no point of it by less, metres.
const least = 3e-5;

/// `named` is the head with a shape for each name OpenXR has; `stands` is how he was baked, by `moves` if he poses; `hairs` are from `rooted`.
pub fn make(gpa: std.mem.Allocator, whole: model.Npz, named: model.Npz, body: model.Body, stands: pose.Skeleton, moves: ?[]const pose.Move, hairs: []const u16) !rigged.Rig {
    const count = model.body_vertices;
    var header: rigged.Header = .{ .points = count, .hairs = @intCast(hairs.len), .deltas = undefined, .joint = undefined, .eyes = undefined };
    for (&header.joint, stands.places, stands.turns, stands.parents) |*j, place, t, parent| {
        j.* = .{ .place = place, .parent = parent, .turn = .{ t[0][0], t[1][0], t[2][0], t[0][1], t[1][1], t[2][1], t[0][2], t[1][2], t[2][2] } };
    }

    // The model shares a limb's twist out over bones of their own between its joints.
    // shortcut: here those go with the joint, so an arm that is turned as the game runs pinches; share it out once arms move.
    const controls = try whole.array(i32, "deformation_rig/control_joint_indices");
    const weights = try whole.array(f32, "deformation_rig/skinning_weights");
    if (weights.len != controls.len * count) return error.BadSkeleton;
    const net: Net = try .init(gpa, body);
    const rest = try net.settled(gpa, body.points);
    const beside = try across(gpa, body.quads, rest);
    const points = try gpa.alloc(rigged.Point, count + 1 + hairs.len);
    const torso = try gpa.alloc(f32, count);
    for (points[0..count], torso, rest, beside, 0..) |*p, *of_torso, at, near, i| {
        var shares: [rigged.joints]f32 = @splat(0);
        for (controls, 0..) |c, r| shares[@intCast(c)] += weights[r * count + i];
        of_torso.* = shares[1] + shares[2] + shares[3];
        p.* = .{ .rest = if (moves) |m| pose.moved(m[i], at) else at, .first = 0, .beside = near, .bones = undefined, .shares = undefined };
        most(shares, &p.bones, &p.shares);
    }
    @memset(points[count..], std.mem.zeroes(rigged.Point));
    for (points[count + 1 ..], hairs) |*p, i| p.first = i;

    for (&header.eyes, body.eyes) |*to, e| {
        // The white itself, clear of the cornea's bulge.
        const middle: [3]f32 = stands.carried(pose.head, e.middle);
        to.* = middle ++ [1]f32{e.outside[60]};
    }

    const changes = try named.array(f32, "expression_basis");
    const rows = changes.len / (model.head_vertices * 3);
    var deltas: std.ArrayList(rigged.Delta) = .empty;
    var by_shape: [rigged.shapes][]V = undefined;
    const raw = try gpa.alloc(V, count);
    for (std.enums.values(rigged.Shape), &by_shape) |shape, *of| {
        if (shape == .breath) {
            for (raw, rest, torso) |*d, at, of_torso| d.* = breath(at, stands.rest[3], of_torso);
        } else {
            const k = try named.row("expression_names", rows, @tagName(shape));
            // Shut is shut, however far the lids were open as he was made.
            const less: ?[]const V = switch (shape) {
                .eyes_closed_l => body.opened[0],
                .eyes_closed_r => body.opened[1],
                else => null,
            };
            for (raw, body.from_head) |*d, from| {
                const d_head: V = changes[(k * model.head_vertices + from.vertex) * 3 ..][0..3].*;
                d.* = (if (less) |l| d_head - l[from.vertex] else d_head) * splat(from.share);
            }
            const side: ?usize = switch (shape) {
                .cheek_raiser_l => 0,
                .cheek_raiser_r => 1,
                else => null,
            };
            if (side) |i| for (raw, rest) |*d, at| {
                d.* += bunched(at, body.eyes[i].middle);
            };
        }
        of.* = try net.settled(gpa, raw);
    }
    for (points[0..count], 0..) |*p, i| {
        p.first = @intCast(deltas.items.len);
        for (by_shape, 0..) |of, shape| {
            const by = of[i];
            if (vec.length(by) < least) continue;
            const turned = if (moves) |m| pose.turned(m[i], by) else by;
            try deltas.append(gpa, .{ .shape = @intCast(shape), .by = @as(@Vector(3, f16), @floatCast(turned)) });
        }
    }
    header.deltas = @intCast(deltas.items.len);
    points[count].first = header.deltas;
    return .{ .header = header, .points = points, .deltas = deltas.items };
}

/// Has the vertices of `mesh` in its parts `names` go with moves of hairs, and says which points of the net those are of.
pub fn rooted(gpa: std.mem.Allocator, mesh: material.Mesh, names: []const []const u8) ![]const u16 {
    var roots: std.AutoArrayHashMapUnmanaged(u16, void) = .empty;
    const done = try gpa.alloc(bool, mesh.positions.items.len);
    @memset(done, false);
    for (mesh.parts.items) |part| for (names) |name| if (std.mem.eql(u8, part.material, name)) for (part.triangles.items) |t| for (t) |v| {
        if (done[v]) continue;
        done[v] = true;
        const f = &mesh.follows.items[v];
        for (&f.at, f.share) |*at, share| if (share > 0) {
            at.* = @intCast(model.body_vertices + 2 + (try roots.getOrPut(gpa, at.*)).index);
        };
    };
    return roots.keys();
}

/// Where a full breath takes the point `at` of the trunk, all of whose weight hangs on it at `share` 1: out, in front most.
fn breath(at: V, chest: V, share: f32) V {
    const out = V{ at[0], 0, at[2] - chest[2] };
    const way = out / splat(@max(vec.length(out), 1e-4));
    return (way * splat(0.007 * (0.35 + 0.65 * vec.smooth(-0.3, 0.7, way[2]))) + V{ 0, 0.0025, 0 }) * splat(vec.smooth(0.2, 1, share));
}

/// What the model's raised cheeks leave out: the pad of flesh under the eye whose middle is `eye` comes up and forward.
fn bunched(at: V, eye: V) V {
    const side: f32 = if (eye[0] > 0) 1 else -1;
    const q = (at - eye) * V{ side, 1, 1 };
    const x = (q[0] - 0.013) / 0.018;
    const y = (q[1] + 0.036 - 0.25 * (q[0] - 0.013)) / 0.013;
    const pad = @exp(-x * x - y * y) * vec.smooth(-0.035, -0.015, q[2]);
    return V{ side * 0.0008, 0.0022, 0.0036 } * splat(pad);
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

/// The model's net, and where its points come to lie once `Surface.finer` has rounded it: what of the mesh goes with a point
/// then lies on it, folds and all.
const Net = struct {
    quads: []const [4]u32,
    faces: []f32,
    /// The points beside each along an open edge: two, or none.
    ends: []std.ArrayList(u32),

    fn init(gpa: std.mem.Allocator, body: model.Body) !Net {
        const n: Net = .{ .quads = body.quads, .faces = try gpa.alloc(f32, body.points.len), .ends = try gpa.alloc(std.ArrayList(u32), body.points.len) };
        @memset(n.faces, 0);
        @memset(n.ends, .empty);
        var ways: std.AutoHashMapUnmanaged([2]u32, void) = .empty;
        for (body.quads) |q| for (0..4) |k| {
            n.faces[q[k]] += 1;
            try ways.put(gpa, .{ q[k], q[(k + 1) % 4] }, {});
        };
        for (body.quads) |q| for (0..4) |k| {
            const a = q[k];
            const b = q[(k + 1) % 4];
            // The quad across an edge goes along it the other way.
            if (ways.contains(.{ b, a })) continue;
            try n.ends[a].append(gpa, b);
            try n.ends[b].append(gpa, a);
        };
        return n;
    }

    /// The limit of Catmull and Clark's rules, which is as good for changes of place as for places.
    fn settled(n: Net, gpa: std.mem.Allocator, at: []const V) ![]V {
        const sums = try gpa.alloc(V, at.len);
        @memset(sums, @splat(0));
        for (n.quads) |q| for (0..4) |k| {
            sums[q[k]] += (at[q[(k + 1) % 4]] + at[q[(k + 3) % 4]]) * splat(2) + at[q[(k + 2) % 4]];
        };
        for (sums, at, n.faces, n.ends) |*s, p, f, ends| {
            s.* = if (f == 0 or ends.items.len > 2) p else if (ends.items.len == 2) (p * splat(4) + at[ends.items[0]] + at[ends.items[1]]) / splat(6) else (s.* + p * splat(f * f)) / splat(f * (f + 5));
        }
        return sums;
    }
};

/// For each point of the skin two of its neighbours that lie across it from each other, as nearly as may be, and two across the
/// other way. Where there are none it is its own, and it goes only with its joints.
fn across(gpa: std.mem.Allocator, quads: []const [4]u32, points: []const V) ![][4]u16 {
    const around = try gpa.alloc(std.ArrayList(u16), points.len);
    @memset(around, .empty);
    for (quads) |q| for (0..4) |k| for ([_]u32{ q[(k + 1) % 4], q[(k + 3) % 4] }) |i| {
        if (std.mem.indexOfScalar(u16, around[q[k]].items, @intCast(i)) == null) try around[q[k]].append(gpa, @intCast(i));
    };
    const out = try gpa.alloc([4]u16, points.len);
    for (out, around, 0..) |*o, *near, i| {
        o.* = @splat(@intCast(i));
        if (near.items.len < 2) continue;
        var furthest: f32 = 0;
        for (near.items, 0..) |a, n| for (near.items[n + 1 ..]) |b| {
            const far = vec.length(vec.unit(points[a] - points[i]) - vec.unit(points[b] - points[i]));
            if (far > furthest) {
                furthest = far;
                o[0..2].* = .{ a, b };
            }
        };
        // On an open edge the point itself is one end of the other way.
        try near.append(gpa, @intCast(i));
        const one = vec.unit(points[o[1]] - points[o[0]]);
        var widest: f32 = 0;
        for (near.items, 0..) |a, n| for (near.items[n + 1 ..]) |b| {
            const wide = vec.length(vec.cross(one, points[b] - points[a]));
            if (wide > widest) {
                widest = wide;
                o[2..4].* = .{ a, b };
            }
        };
    }
    return out;
}

test "hairs go with moves of their own" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var mesh: material.Mesh = .{ .gpa = arena.allocator() };
    for ([_]u16{ 5, 9, 5, 9 }) |i| {
        mesh.follow = .whole(i);
        _ = try mesh.vertex(@splat(0), .{ 0, 1, 0 }, @splat(0));
    }
    try mesh.triangle("skin", .{ 0, 1, 0 });
    try mesh.triangle("hair", .{ 3, 2, 3 });
    try std.testing.expectEqualSlices(u16, &.{ 9, 5 }, try rooted(arena.allocator(), mesh, &.{"hair"}));
    for ([_]u16{ 5, 9, model.body_vertices + 3, model.body_vertices + 2 }, mesh.follows.items) |at, f| try std.testing.expectEqual(at, f.at[0]);
}

test "a point's neighbours lie across it both ways, and its bones share all of it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // Three by three points in a plane.
    var points: [9]V = undefined;
    for (&points, 0..) |*p, i| p.* = .{ @floatFromInt(i % 3), @floatFromInt(i / 3), 0 };
    var quads: [4][4]u32 = undefined;
    for (&quads, [_]u32{ 0, 1, 3, 4 }) |*q, a| q.* = .{ a, a + 1, a + 4, a + 3 };
    const near = try across(arena.allocator(), &quads, &points);
    const a = points[near[4][1]] - points[near[4][0]];
    const b = points[near[4][3]] - points[near[4][2]];
    try std.testing.expectApproxEqAbs(@as(f32, 4), vec.length(vec.cross(a, b)), 1e-5);
    // A corner's two neighbours are one way, and from it to one of them the other.
    try std.testing.expect(vec.length(vec.cross(points[near[0][1]] - points[near[0][0]], points[near[0][3]] - points[near[0][2]])) > 0.9);

    // Rounded over and over the net's points come to lie where they settle.
    points[4][2] = 1;
    points[8][2] = 1;
    var uvs: [4][4][2]f32 = @splat(@splat(@splat(0)));
    const body: model.Body = .{ .points = &points, .quads = &quads, .uvs = &uvs, .regions = &.{}, .eyes = undefined };
    var fine: Surface = .{ .points = body.points, .regions = &.{}, .quads = body.quads, .uvs = body.uvs };
    for (0..5) |_| fine = try fine.finer(arena.allocator());
    for (try (try Net.init(arena.allocator(), body)).settled(arena.allocator(), &points), fine.points[0..9]) |a_, b_| try std.testing.expect(vec.length(a_ - b_) < 0.002);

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
