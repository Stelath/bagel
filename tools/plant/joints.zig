//! What of a plant turns about what in the wind: for each corner its leaf's foot, and those of the twig and the bough it hangs
//! on, from the limbs and leaves as the recipe drew them. The engine turns them (shaders/shared.slang, `windJoint`).

const std = @import("std");
const material = @import("material");
const plant = @import("plant.zig");
const V = plant.V;
const splat = plant.splat;
const dot = plant.dot;
const length = plant.length;

/// A limb or, without an axis, a leaf: the corners drawn for it, and where it begins.
pub const Grown = struct { first: u32, end: u32, foot: V, axis: ?plant.Axis = null };

const none: [4]f32 = @splat(0);
/// Metres a cell of the search is wide.
const cell = 0.25;
/// Metres outside a limb's bark at which something is still on it.
const near = 0.1;

const Limb = struct {
    axis: plant.Axis,
    foot: V,
    long: f32,
    /// What it grew on, null for one out of the ground, and whether it is only a cover on that.
    on: ?u32 = null,
    cover: bool = false,
    bears: bool = false,

    /// Metres from `q` to its bark, less than 0 inside.
    fn gap(l: Limb, q: V) f32 {
        const p = l.axis.points;
        var best: f32 = std.math.inf(f32);
        for (p[0 .. p.len - 1], p[1..], l.axis.radii[0 .. p.len - 1], l.axis.radii[1..]) |b, c, r, s| {
            const d = c - b;
            const f = std.math.clamp(dot(q - b, d) / @max(dot(d, d), 1e-12), 0, 1);
            best = @min(best, length(q - b - d * splat(f)) - std.math.lerp(r, s, f));
        }
        return best;
    }
};

const Limbs = struct {
    all: []Limb,
    cells: std.AutoHashMapUnmanaged([3]i32, std.ArrayList(u32)) = .empty,

    fn home(q: V) [3]i32 {
        return @as(@Vector(3, i32), @intFromFloat(@floor(q / splat(cell))));
    }

    /// The limb before `end` that `q` is on or deepest in.
    fn at(l: Limbs, q: V, end: usize) ?u32 {
        const h = home(q);
        var best: f32 = near;
        var found: ?u32 = null;
        for (0..27) |k| {
            const c = l.cells.get(.{ h[0] + @as(i32, @intCast(k % 3)) - 1, h[1] + @as(i32, @intCast(k / 3 % 3)) - 1, h[2] + @as(i32, @intCast(k / 9)) - 1 }) orelse continue;
            for (c.items) |i| if (i < end) {
                const g = l.all[i].gap(q);
                if (g >= best) continue;
                best = g;
                found = i;
            };
        }
        return found;
    }

    /// The feet of the twig and the bough that what is on limb `i` hangs on. `whole`: the plant stands on one limb, which the
    /// wind bends with all of it.
    fn feet(l: Limbs, i: u32, whole: bool) [2][4]f32 {
        var twig = i;
        while (l.all[twig].cover) twig = l.all[twig].on.?;
        var bough = twig;
        while (l.all[bough].on) |on| {
            if (l.all[on].on == null and whole) break;
            bough = on;
        }
        if (l.all[bough].on == null and whole) return .{ none, none };
        return .{ if (twig == bough or l.all[twig].bears) none else l.foot(twig), l.foot(bough) };
    }

    fn foot(l: Limbs, i: u32) [4]f32 {
        const f = l.all[i].foot;
        return .{ f[0], f[1], f[2], l.all[i].long };
    }
};

/// The feet of the leaf, the twig and the bough of each of `m`'s corners, with 1 or the limb's length in metres after them and 0
/// for none. `placed` for a piece that is put on something, whose first limb is a bough and no trunk. Null if nothing grew.
pub fn of(gpa: std.mem.Allocator, m: material.Mesh, grown: []const Grown, placed: bool) !?[]([3][4]f32) {
    if (grown.len == 0) return null;
    var limbs: Limbs = .{ .all = &.{} };
    var all: std.ArrayList(Limb) = .empty;
    for (grown) |g| if (g.axis) |a| {
        try all.append(gpa, .{ .axis = a, .foot = g.foot, .long = a.long() });
        const i: u32 = @intCast(all.items.len - 1);
        for (a.points[0 .. a.points.len - 1], a.points[1..]) |b, c| {
            const steps: usize = @intFromFloat(@ceil(length(c - b) / (0.5 * cell)) + 1);
            for (0..steps) |s| {
                const e = try limbs.cells.getOrPutValue(gpa, Limbs.home(b + (c - b) * splat(@as(f32, @floatFromInt(s)) / @as(f32, @floatFromInt(steps)))), .empty);
                if (std.mem.lastIndexOfScalar(u32, e.value_ptr.items, i) == null) try e.value_ptr.append(gpa, i);
            }
        }
    };
    limbs.all = all.items;
    var roots: usize = 0;
    for (limbs.all, 0..) |*l, i| {
        l.on = limbs.at(l.foot, i);
        if (l.on) |on| {
            l.cover = limbs.all[on].gap(l.axis.points[l.axis.points.len - 1]) < l.axis.radii[0];
            if (!l.cover) limbs.all[on].bears = true;
        } else roots += 1;
    }
    const whole = !placed and roots == 1;

    const joints = try gpa.alloc([3][4]f32, m.positions.items.len);
    var limb: u32 = 0;
    var next: usize = 0;
    for (grown) |g| {
        // What was drawn by hand between them is on the nearest limb.
        for (next..g.first) |i| joints[i] = loose(limbs, m.positions.items[i], whole);
        next = g.end;
        const on: ?u32 = if (g.axis != null) limb else limbs.at(g.foot, limbs.all.len);
        if (g.axis != null) limb += 1;
        const feet = if (on) |i| limbs.feet(i, whole) else .{ none, none };
        @memset(joints[g.first..g.end], .{ if (g.axis == null) .{ g.foot[0], g.foot[1], g.foot[2], 1 } else none, feet[0], feet[1] });
    }
    for (next..joints.len) |i| joints[i] = loose(limbs, m.positions.items[i], whole);
    return joints;
}

fn loose(limbs: Limbs, q: [3]f32, whole: bool) [3][4]f32 {
    const feet = if (limbs.at(q, limbs.all.len)) |i| limbs.feet(i, whole) else .{ none, none };
    return .{ none, feet[0], feet[1] };
}

test "a leaf hangs on its twig, that on its bough, and the bough on a trunk that only bends" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var random: std.Random.DefaultPrng = .init(1);
    var p: plant.Plant = try .init(gpa, random.random(), .{ .bark = plant.Bark(.{ .texels = 64 }), .leaf = plant.Leaf(.{ .texels = 64 }) });
    const Draw = struct {
        fn limbOf(q: *plant.Plant, at: V, way: V, long: f32, thick: f32) !plant.Axis {
            const a = try q.grow(.{ .at = at, .way = way, .long = long, .thick = .{ thick, 0.5 * thick }, .wander = 0, .pull = @splat(0) });
            try q.wood("bark", a);
            return a;
        }
        /// A bough with a branch in its middle that bears a twig with a leaf at its end; the corner each begins at.
        fn bough(q: *plant.Plant, at: V) ![4]u32 {
            var first: [4]u32 = undefined;
            var from = at;
            for (first[0..3], [_]V{ .{ 1, 0, 0 }, .{ 0, 0, 1 }, .{ 1, 0, 0 } }, [_]f32{ 2, 1, 0.4 }, [_]f32{ 0.03, 0.012, 0.004 }) |*f, way, long, thick| {
                f.* = @intCast(q.mesh.positions.items.len);
                from = (try limbOf(q, from, way, long, thick)).at(0.5);
            }
            first[3] = @intCast(q.mesh.positions.items.len);
            try q.leaf("leaf", from, .{ 0, 1, 0 }, .{ 1, 0, 0 }, 0.05);
            return first;
        }
    };
    _ = try Draw.limbOf(&p, @splat(0), plant.up, 4, 0.1);
    // Moss on the trunk's foot stays where that is.
    const moss: u32 = @intCast(p.mesh.positions.items.len);
    _ = try Draw.limbOf(&p, @splat(0), plant.up, 0.5, 0.11);
    const at: V = .{ 0, 2, 0 };
    const first = try Draw.bough(&p, at);
    const j = (try of(gpa, p.mesh, p.grown.items, false)).?;
    try std.testing.expectEqual(p.mesh.positions.items.len, j.len);
    try std.testing.expectEqual([3][4]f32{ none, none, none }, j[0]);
    try std.testing.expectEqual([3][4]f32{ none, none, none }, j[moss]);
    try std.testing.expectEqual([3][4]f32{ none, none, .{ 0, 2, 0, j[first[0]][2][3] } }, j[first[0]]);
    try std.testing.expectApproxEqAbs(2, j[first[0]][2][3], 1e-3);
    // The branch between them goes along with the bough, the twig has its own foot too, and the leaf all three.
    try std.testing.expectEqual(j[first[0]], j[first[1]]);
    try std.testing.expectApproxEqAbs(1, j[first[2]][1][0], 1e-3);
    try std.testing.expectApproxEqAbs(0.4, j[first[2]][1][3], 1e-3);
    try std.testing.expectEqual(j[first[2]][1..3].*, j[first[3]][1..3].*);
    try std.testing.expectEqual(1, j[first[3]][0][3]);
    try std.testing.expectApproxEqAbs(1.2, j[first[3]][0][0], 1e-3);
    // The same bough by itself, to be put on something: it is its first limb that turns.
    var q: plant.Plant = try .init(gpa, random.random(), .{ .bark = plant.Bark(.{ .texels = 64 }), .leaf = plant.Leaf(.{ .texels = 64 }) });
    _ = try Draw.bough(&q, @splat(0));
    try std.testing.expectApproxEqAbs(2, (try of(gpa, q.mesh, q.grown.items, true)).?[0][2][3], 1e-3);
    try std.testing.expectEqual(null, try of(gpa, q.mesh, &.{}, false));
}
