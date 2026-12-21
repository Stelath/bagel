//! The wind in the trees, bushes and grass: what the wind variants of the shaders read (`shared.Wind`), from the
//! environment's weather and clock. The displacement itself is shaders/shared.slang's `windAt` and `windOffset`.
const std = @import("std");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const Environment = @import("environment.zig").Environment;

/// How much a material moves in the wind, 1 for the sample's trees: its bend with the whole, its branches' bob, its
/// leaves' flutter. All 0, the default, for one that does not move.
pub const Response = struct {
    bend: f32 = 0,
    branch: f32 = 0,
    flutter: f32 = 0,

    pub const still: Response = .{};
    /// Trunks and branches: they bend and bob but do not flutter.
    pub const wood: Response = .{ .bend = 1, .branch = 1 };
    pub const foliage: Response = .{ .bend = 1, .branch = 1, .flutter = 1 };

    pub fn vector(r: Response) [4]f32 {
        return .{ r.bend, r.branch, r.flutter, 0 };
    }
};

/// Metres per second the bend's strength is 1 at.
const unit_speed = 10;
/// The sway's, the branches' and the leaves' cycles a second.
const sway_hz = 0.25;
const branch_hz = 0.9;
const flutter_hz = 3.1;
/// shaders/shared.slang's GUST_CELL times GUST_PERIOD: the gust field's tile, which its scroll wraps by.
const gust_tile = 40 * 64;
/// The share of the fade distance over which the wind dies away.
const fade_band = 0.25;
/// Pixels a unit's focal length spans at 1080 pixels tall and 60 degrees, the fade distance's reference.
const reference_px = 935.3;

/// The wind of `e` for a view from `eye` whose focal length spans `proj_px` pixels, fading to nothing by `fade`
/// metres at 1080 pixels tall (further on taller views, as detail is); all zero, no wind, when it is still.
pub fn of(e: Environment, eye: math.Vec3, proj_px: f32, fade: f32) shared.Wind {
    const w = e.weather;
    if (!(w.wind_speed > 0) or !(fade > 0)) return .{};
    const t = e.seconds;
    const end = fade * proj_px / reference_px;
    const scroll = e.cloudOffset(gust_tile);
    return .{
        .field = .{ @cos(w.wind_direction), w.wind_speed / unit_speed, @sin(w.wind_direction), 1 / (end * fade_band) },
        .wave = cycle(t, sway_hz) ++ cycle(t, branch_hz),
        .flutter = cycle(t, flutter_hz) ++ scroll,
        .eye = .{ eye[0], eye[1], eye[2], end },
    };
}

/// Whether `w` moves anything, and so whether the wind variants draw.
pub fn on(w: shared.Wind) bool {
    return w.field[1] > 0;
}

/// sin and cos of a cycle of `hz` at `t` seconds, its phase wrapped in 64 bits.
fn cycle(t: f64, hz: f64) [2]f32 {
    const phase: f32 = @floatCast(@mod(t * hz, 1) * std.math.tau);
    return .{ @sin(phase), @cos(phase) };
}

/// `shared.BakedMesh.wind` of a mesh whose materials respond as `responses`: the bend's middle and half its range,
/// the most branch and flutter.
pub fn meshWind(responses: []const Response) [4]f32 {
    if (responses.len == 0) return @splat(0);
    var lo: f32 = std.math.inf(f32);
    var hi: f32 = 0;
    var branch: f32 = 0;
    var flutter: f32 = 0;
    for (responses) |r| {
        lo = @min(lo, r.bend);
        hi = @max(hi, r.bend);
        branch = @max(branch, r.branch);
        flutter = @max(flutter, r.flutter);
    }
    return .{ (lo + hi) / 2, (hi - lo) / 2, branch, flutter };
}

test "still air is no wind, and phases stay exact far into a run" {
    try std.testing.expect(!on(of(.{}, @splat(0), reference_px, 100)));
    var e: Environment = .{ .weather = .{ .wind_speed = 10 } };
    e.seconds = 1e9 + 1;
    const w = of(e, @splat(0), reference_px, 100);
    try std.testing.expect(on(w));
    // A billion seconds is a whole number of every cycle, so one second on is one second in.
    try std.testing.expectApproxEqAbs(@sin(@as(f32, std.math.tau * flutter_hz) - 3 * std.math.tau), w.flutter[0], 1e-4);
    try std.testing.expectEqual(@as(f32, 1), w.field[1]);
    try std.testing.expectEqualSlices(f32, &.{ 0.5, 0.5, 1, 0 }, &meshWind(&.{ .wood, .{ .branch = 1 } }));
}

const baked = @import("baked");

fn root(parents: []u32, start: u32) u32 {
    var i = start;
    while (i != parents[i]) {
        parents[i] = parents[parents[i]];
        i = parents[i];
    }
    return i;
}

const JointGrid = std.AutoHashMapUnmanaged([3]i32, u32);

fn bin(p: [3]f32) [3]i32 {
    var cell: [3]i32 = undefined;
    for (p, &cell) |x, *i| i.* = @intFromFloat(@floor(std.math.clamp(x * 2, -1e6, 1e6)));
    return cell;
}

// Ten bits per coordinate in a normal float, decoded by branchRoot.
// shortcut: 4 cm quantization for metre-scale props, use full pivots for giants.
fn packedJoint(p: [3]f32) f32 {
    var bits: u32 = 0;
    for (p, [_]f32{ 512, 128, 512 }) |x, bias| {
        bits = (bits << 10) | @as(u32, @intFromFloat(std.math.clamp(@round(x * 25) + bias, 0, 1023)));
    }
    return @bitCast(bits + 0x10000000);
}

/// Infer the inboard end of each connected piece once per prototype. A reduced
/// cluster can join unrelated leaves, so only use original triangles to link them.
pub fn attachments(a: std.mem.Allocator, m: baked.Mesh, responses: []const Response) ![]shared.FoliageVertex {
    const vertices = try a.alloc(shared.FoliageVertex, m.vertices.len);
    errdefer a.free(vertices);
    for (vertices, m.vertices) |*out, v| out.* = .{ .position = v.position, .normal = v.normal, .u = v.u, .v = v.v, .pivot = @splat(0) };
    for (responses) |r| {
        if (r.branch != 0 or r.flutter != 0) break;
    } else return vertices;
    const parents = try a.alloc(u32, vertices.len);
    defer a.free(parents);
    for (parents, 0..) |*p, i| p.* = @intCast(i);
    for (m.clusters) |c| {
        if (c.self_error != 0) continue;
        const indices = m.indices[c.index_offset..][0 .. 3 * c.triangleCount()];
        var t: usize = 0;
        while (t < indices.len) : (t += 3) {
            const first = root(parents, indices[t]);
            for (indices[t + 1 ..][0..2]) |index| parents[root(parents, index)] = first;
        }
    }
    // Positions with the least radial reach tend to lie on the petiole.
    for (vertices, 0..) |v, i| {
        const joint = &vertices[root(parents, @intCast(i))].pivot;
        const p = v.position;
        for (p) |axis| if (!std.math.isFinite(axis)) return error.InvalidBakedMesh;
        const cost = p[0] * p[0] + p[2] * p[2] + 0.1 * p[1] * p[1] + 1;
        if (joint[3] == 0 or cost < joint[3]) joint.* = p ++ [1]f32{cost};
    }
    // Each disconnected spray inherits the rotation of the wood it touches.
    var wood: JointGrid = .empty;
    defer wood.deinit(a);
    for (m.clusters) |c| {
        if (c.self_error != 0 or responses[c.material()].flutter != 0) continue;
        for (m.indices[c.index_offset..][0 .. 3 * c.triangleCount()]) |i| {
            const entry = try wood.getOrPut(a, bin(vertices[i].position));
            if (!entry.found_existing) entry.value_ptr.* = i;
        }
    }
    for (vertices, 0..) |*v, i| {
        if (parents[i] != i) continue;
        const point = v.pivot[0..3].*;
        const cell = bin(point);
        var best: f32 = 0.65 * 0.65;
        var parent = point;
        if (wood.count() != 0) {
            for ([_]i32{ 0, -1, 1 }) |y| for ([_]i32{ 0, -1, 1 }) |x| for ([_]i32{ 0, -1, 1 }) |z| {
                const j = wood.get(.{ cell[0] + x, cell[1] + y, cell[2] + z }) orelse continue;
                const delta = @as(math.Vec3, vertices[j].position) - @as(math.Vec3, point);
                const distance = math.dot(delta, delta);
                if (distance >= best) continue;
                best = distance;
                parent = vertices[root(parents, j)].pivot[0..3].*;
            };
        }
        v.pivot[3] = packedJoint(parent);
    }
    for (vertices, 0..) |*v, i| v.pivot = vertices[root(parents, @intCast(i))].pivot;
    return vertices;
}

test "a leaf rotates around one petiole, separate leaves do not share pivots" {
    const verts = [_]baked.Vertex{
        .{ .position = .{ 2, 2, 0 }, .normal = .{ 0, 1, 0 } },
        .{ .position = .{ 1, 2, 0 }, .normal = .{ 0, 1, 0 } },
        .{ .position = .{ 2, 2, 1 }, .normal = .{ 0, 1, 0 } },
        .{ .position = .{ 3, 4, 0 }, .normal = .{ 0, 1, 0 } },
    };
    var c = std.mem.zeroes(baked.Cluster);
    c.triangle_count_material = baked.Cluster.pack(1, 0);
    var m = std.mem.zeroes(baked.Mesh);
    m.vertices = &verts;
    m.clusters = &.{c};
    m.indices = &.{ 0, 1, 2 };
    const v = try attachments(std.testing.allocator, m, &.{.foliage});
    defer std.testing.allocator.free(v);
    try std.testing.expectEqual(v[0].pivot, v[2].pivot);
    try std.testing.expectEqual(1, v[2].pivot[0]);
    try std.testing.expectEqual(3, v[3].pivot[0]);
}

test "a leaf inherits its supporting twig's inboard joint" {
    var verts = [_]baked.Vertex{
        .{ .position = .{ 1, 2, 0 }, .normal = .{ 0, 1, 0 } },
        .{ .position = .{ 2, 2, 0 }, .normal = .{ 0, 1, 0 } },
        .{ .position = .{ 2, 2, 1 }, .normal = .{ 0, 1, 0 } },
        .{ .position = .{ 2.1, 2, 0 }, .normal = .{ 0, 1, 0 } },
    };
    var c = std.mem.zeroes(baked.Cluster);
    c.triangle_count_material = baked.Cluster.pack(1, 0);
    var mesh = std.mem.zeroes(baked.Mesh);
    mesh.vertices = &verts;
    mesh.clusters = &.{c};
    mesh.indices = &.{ 0, 1, 2 };
    const v = try attachments(std.testing.allocator, mesh, &.{.wood});
    defer std.testing.allocator.free(v);
    try std.testing.expectEqual(packedJoint(verts[0].position), v[3].pivot[3]);
    verts[1].position[0] = std.math.nan(f32);
    try std.testing.expectError(error.InvalidBakedMesh, attachments(std.testing.allocator, mesh, &.{.wood}));
}
