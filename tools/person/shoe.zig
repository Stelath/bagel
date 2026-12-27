//! Laced shoes round the feet as they stand: rings about the foot from the sole's edge to the collar, each a little further back at
//! the toes, with a cup sole beneath and laces over the tongue.

const std = @import("std");
const vec = @import("material").space;
const surface = @import("surface.zig");
const wear = @import("wear.zig");
const V = vec.V;
const splat = vec.splat;
const smooth = vec.smooth;
const lerp = vec.lerp;
const Surface = surface.Surface;

/// Metres of sole under the foot, which whoever wears them stands higher by.
pub const sole = 0.020;

/// A foot of the ground plane: its heel, the way to its toes, its length, and which way is out from the other foot.
const Foot = struct {
    heel: V,
    ahead: V,
    long: f32,
    out: f32,

    fn place(f: Foot, along: f32, aside: f32, up: f32) V {
        return f.heel + f.ahead * splat(along * f.long) + V{ f.ahead[2], 0, -f.ahead[0] } * splat(aside) + V{ 0, up, 0 };
    }
};

/// `table`'s value at `x` of 0 to 1, evenly spread.
fn read(table: []const f32, x: f32) f32 {
    const at = std.math.clamp(x, 0, 1) * @as(f32, @floatFromInt(table.len - 1));
    const i: usize = @min(@as(usize, @intFromFloat(at)), table.len - 2);
    return lerp(table[i], table[i + 1], at - @as(f32, @floatFromInt(i)));
}

/// Half as wide as the shoe is at its sole, from heel to toe, in metres.
const widths = [_]f32{ 0.033, 0.036, 0.036, 0.037, 0.041, 0.046, 0.050, 0.052, 0.051, 0.047, 0.041 };
/// From the sole's edge up to the collar: how far along the foot a ring starts at the heel and ends at the toes, and how high.
const heel_at = [_]f32{ 0.000, -0.004, -0.006, -0.002, 0.010, 0.018, 0.012 };
const heel_up = [_]f32{ 0.000, 0.016, 0.034, 0.052, 0.066, 0.080, 0.094 };
const toes_at = [_]f32{ 1.000, 1.000, 0.930, 0.780, 0.640, 0.530, 0.460 };
const toes_up = [_]f32{ 0.000, 0.026, 0.046, 0.058, 0.076, 0.098, 0.126 };
/// The toes lift off the ground.
fn spring(along: f32) f32 {
    return 0.012 * smooth(0.70, 1.05, along) + 0.003 * smooth(0.12, -0.02, along);
}

/// Round the ring `up` of the way to the collar, `turn` of the way about from the heel by the left; `in` metres inside it.
fn upper(f: Foot, turn: f32, up: f32, in: f32) V {
    const angle = std.math.tau * turn;
    const ahead = 0.5 - 0.5 * @cos(angle);
    const from = read(&heel_at, up) + in / f.long;
    const to = read(&toes_at, up) - in / f.long;
    const along = lerp(from, to, ahead);
    const round = std.math.copysign(std.math.pow(f32, @abs(@sin(angle)), 0.72), @sin(angle));
    const wide = lerp(read(&widths, along), 0.037, smooth(0.45, 1, up)) - in;
    // The big toe's side is the straighter one.
    const curve = -f.out * 0.009 * smooth(0.45, 1, along);
    const high = lerp(read(&heel_up, up), read(&toes_up, up), ahead * ahead) - 0.012 * up * @sin(angle) * @sin(angle);
    return f.place(along, wide * round + curve, sole + high + spring(along));
}

const around = 44;

/// Quads between rings of `around` points, of `at(context, ring, turn)`.
fn rings(gpa: std.mem.Allocator, count: usize, context: anytype, at: fn (@TypeOf(context), usize, f32) V) !Surface {
    const points = try gpa.alloc(V, count * around);
    for (points, 0..) |*p, i| p.* = at(context, i / around, @as(f32, @floatFromInt(i % around)) / around);
    const quads = try gpa.alloc([4]u32, (count - 1) * around);
    const uvs = try gpa.alloc([4][2]f32, quads.len);
    for (quads, uvs, 0..) |*q, *uv, i| {
        const a: u32 = @intCast(i);
        const b: u32 = if (i % around == around - 1) a + 1 - around else a + 1;
        q.* = .{ b, a, a + around, b + around };
        const u = @as(f32, @floatFromInt(i % around)) / around;
        const v = @as(f32, @floatFromInt(i / around)) / @as(f32, @floatFromInt(count - 1));
        const du = 1.0 / @as(f32, around);
        const dv = 1.0 / @as(f32, @floatFromInt(count - 1));
        uv.* = .{ .{ u + du, v }, .{ u, v }, .{ u, v + dv }, .{ u + du, v + dv } };
    }
    return .{ .points = points, .regions = &.{}, .quads = quads, .uvs = uvs };
}

/// `s` with its image in metres: about 0.7 round a shoe, and `up` from its first ring to its last.
fn measured(gpa: std.mem.Allocator, s: Surface, up: f32) !Surface {
    const uvs = try gpa.dupe([4][2]f32, s.uvs);
    for (uvs) |*uv| for (uv) |*t| {
        t.* = .{ 0.7 * t[0], up * t[1] };
    };
    var out = s;
    out.uvs = uvs;
    return out;
}

pub fn joined(gpa: std.mem.Allocator, parts: []const Surface) !Surface {
    var points: std.ArrayList(V) = .empty;
    var quads: std.ArrayList([4]u32) = .empty;
    var uvs: std.ArrayList([4][2]f32) = .empty;
    var follows: std.ArrayList(@import("material").Follow) = .empty;
    for (parts) |s| {
        const first: u32 = @intCast(points.items.len);
        try points.appendSlice(gpa, s.points);
        for (s.quads) |q| try quads.append(gpa, .{ q[0] + first, q[1] + first, q[2] + first, q[3] + first });
        try uvs.appendSlice(gpa, s.uvs);
        try follows.appendSlice(gpa, s.follows);
    }
    return .{ .points = points.items, .regions = &.{}, .follows = follows.items, .quads = quads.items, .uvs = uvs.items };
}

/// The rings of the upper up to its collar, and those that turn in there.
const steps = 20;
const inside = [_][2]f32{ .{ 0.0045, 0.0035 }, .{ 0.0090, 0.0010 }, .{ 0.0100, -0.030 } };
/// How far either side of the tongue the laces' holes are, as a turn, and where up the shoe they start.
const holes = 0.085;
const laced = 0.46;

fn uppers(gpa: std.mem.Allocator, f: Foot) !Surface {
    var s = try rings(gpa, steps + 1 + inside.len, f, struct {
        fn at(foot: Foot, ring: usize, turn: f32) V {
            if (ring <= steps) return upper(foot, turn, @as(f32, @floatFromInt(ring)) / steps, 0);
            const in = inside[ring - steps - 1];
            return upper(foot, turn, 1, in[0]) + V{ 0, in[1], 0 };
        }
    }.at);
    s = try (try s.finer(gpa)).finer(gpa);
    try s.findNormals(gpa);
    // What is sewn on: a cap at the toes, a counter at the heel, the stays the laces go through, and a seam along each.
    const share = @as(f32, steps) / @as(f32, steps + inside.len);
    const where = try gpa.alloc([2]f32, s.points.len);
    for (s.quads, s.uvs) |q, uv| for (q, uv) |i, t| {
        where[i] = .{ @abs(t[0] - 0.5), t[1] / share };
    };
    for (s.points, s.normals, where) |*p, n, w| {
        if (w[1] > 1) continue;
        const cap = 0.30 - 0.9 * w[0] - w[1] * 0.55;
        const counter = w[0] - 0.36 - 0.10 * w[1];
        const stay = @min(@min(w[0] - holes + 0.022, 0.060 - w[0] + holes), (w[1] - laced + 0.05) * 0.5);
        const tongue = @min(holes - 0.022 - w[0], (w[1] - laced) * 0.5);
        var high: f32 = 0;
        for ([_]f32{ cap, counter, stay }) |edge| {
            const metres = edge * 0.35;
            high = @max(high, 0.0013 * smooth(0, 0.0025, metres) - 0.0005 * @exp(-std.math.pow(f32, (metres - 0.0050) / 0.0010, 2)));
        }
        p.* += n * splat(high - 0.003 * smooth(0, 0.012, tongue));
    }
    return measured(gpa, s, 0.19);
}

/// A lace pressed flat from hole to hole over the tongue.
fn lace(gpa: std.mem.Allocator, f: Foot, from: f32, to: f32) !Surface {
    const long = 14;
    const sides = 8;
    var points: [long][sides]V = undefined;
    for (&points, 0..) |*ring, i| {
        const t = @as(f32, @floatFromInt(i)) / (long - 1);
        const Path = struct {
            fn at(foot: Foot, x: f32, a: f32, b: f32) V {
                return upper(foot, 0.5 + holes * (2 * x - 1), lerp(a, b, x), 0);
            }
        };
        const p = Path.at(f, t, from, to);
        const way = vec.unit(Path.at(f, t + 0.02, from, to) - Path.at(f, t - 0.02, from, to));
        const up = lerp(from, to, t);
        const n = vec.unit(vec.cross(upper(f, 0.5 + holes * (2 * t - 1), up + 0.02, 0) - upper(f, 0.5 + holes * (2 * t - 1), up - 0.02, 0), way) * splat(-1));
        const aside = vec.unit(vec.cross(way, n));
        // Out of one hole and into the other.
        const off = 0.0030 * smooth(0, 0.10, @min(t, 1 - t)) - 0.0005;
        for (ring, 0..) |*o, k| {
            const angle = std.math.tau * @as(f32, @floatFromInt(k)) / sides;
            o.* = p + n * splat(off + 0.0012 * @sin(angle)) + aside * splat(0.0034 * @cos(angle));
        }
    }
    const quads = try gpa.alloc([4]u32, (long - 1) * sides);
    const uvs = try gpa.alloc([4][2]f32, quads.len);
    for (quads, uvs, 0..) |*q, *uv, i| {
        const a: u32 = @intCast(i);
        const b: u32 = if (i % sides == sides - 1) a + 1 - sides else a + 1;
        q.* = .{ b, a, a + sides, b + sides };
        const u = @as(f32, @floatFromInt(i % sides)) / sides * 0.03;
        const v = @as(f32, @floatFromInt(i / sides)) / (long - 1) * 0.25;
        uv.* = .{ .{ u, v }, .{ u + 0.004, v }, .{ u + 0.004, v + 0.02 }, .{ u, v + 0.02 } };
    }
    return .{ .points = try gpa.dupe(V, @ptrCast(&points)), .regions = &.{}, .quads = quads, .uvs = uvs };
}

/// Out from the upper's edge and up from the ground, from the lip that holds it down to the tread, and then in to the middle.
const cup = [_][2]f32{ .{ -0.0010, 0.024 }, .{ 0.0026, 0.025 }, .{ 0.0044, 0.021 }, .{ 0.0046, 0.014 }, .{ 0.0036, 0.012 }, .{ 0.0056, 0.009 }, .{ 0.0060, 0.003 }, .{ 0.0030, 0 }, .{ -0.012, 0 }, .{ -0.024, 0 }, .{ -0.0335, 0 } };

fn soles(gpa: std.mem.Allocator, f: Foot) !Surface {
    const s = try rings(gpa, cup.len, f, struct {
        fn at(foot: Foot, ring: usize, turn: f32) V {
            // From the ground up, as the upper goes.
            const c = cup[cup.len - 1 - ring];
            var p = upper(foot, turn, 0, -c[0]);
            p[1] += c[1] - sole;
            return p;
        }
    }.at);
    return measured(gpa, try (try s.finer(gpa)).finer(gpa), 0.09);
}

/// `outside` is the uppers without laces or what is within them, for cloth to lie on.
pub const Pair = struct { uppers: Surface, soles: Surface, outside: Surface };

/// For the feet of `all`, which stands on `sole`.
pub fn pair(gpa: std.mem.Allocator, all: Surface, garment: wear.Garment) !Pair {
    var made: [2]Pair = undefined;
    for (&made, [_]f32{ 1, -1 }) |*to, out| {
        // The heel's back and the longest toe.
        var ends = [2]V{ @splat(9), @splat(-9) };
        for (all.points) |p| if (p[1] < sole + 0.05 and p[0] * out > 0) {
            if (p[2] < ends[0][2]) ends[0] = p;
            if (p[2] > ends[1][2]) ends[1] = p;
        };
        for (&ends) |*e| e.*[1] = 0;
        if (!(ends[1][2] > ends[0][2])) return error.NoFeet;
        const ahead = vec.unit(ends[1] - ends[0]);
        const room = [2]f32{ 0.004, 0.012 };
        const foot: Foot = .{ .heel = ends[0] - ahead * splat(room[0]), .ahead = ahead, .long = vec.length(ends[1] - ends[0]) + room[0] + room[1], .out = out };
        var parts: std.ArrayList(Surface) = .empty;
        try parts.append(gpa, try uppers(gpa, foot));
        for (0..5) |k| {
            const up = laced + 0.04 + 0.105 * @as(f32, @floatFromInt(k));
            const step: f32 = if (k == 0) 0 else 0.075;
            try parts.append(gpa, try lace(gpa, foot, up - step, up));
            if (k > 0) try parts.append(gpa, try lace(gpa, foot, up, up - step));
        }
        const outside = try rings(gpa, steps + 1, foot, struct {
            fn at(f: Foot, ring: usize, turn: f32) V {
                return upper(f, turn, @as(f32, @floatFromInt(ring)) / steps, -0.002);
            }
        }.at);
        to.* = .{ .uppers = try joined(gpa, parts.items), .soles = try soles(gpa, foot), .outside = try outside.finer(gpa) };
        // A shoe goes as the middle of the foot in it does.
        if (all.moves.len == 0 and all.follows.len == 0) continue;
        const middle = foot.place(0.4, 0, sole + 0.04);
        var near: usize = 0;
        for (all.points, 0..) |p, i| if (vec.length(p - middle) < vec.length(all.points[near] - middle)) {
            near = i;
        };
        inline for (.{ &to.uppers, &to.soles, &to.outside }) |s| {
            if (all.moves.len > 0) for (s.points) |*p| {
                p.* = @import("pose.zig").moved(all.moves[near], p.*);
            };
            if (all.follows.len > 0) {
                s.follows = try gpa.alloc(@import("material").Follow, s.points.len);
                @memset(s.follows, all.follows[near]);
            }
        }
    }
    var both: Pair = .{ .uppers = try joined(gpa, &.{ made[0].uppers, made[1].uppers }), .soles = try joined(gpa, &.{ made[0].soles, made[1].soles }), .outside = try joined(gpa, &.{ made[0].outside, made[1].outside }) };
    try both.outside.findNormals(gpa);
    inline for (.{ &both.uppers, &both.soles }) |s| {
        try s.findNormals(gpa);
        try wear.byTheMetre(gpa, s, garment.tile);
    }
    return both;
}

test "shoes stand on the ground, face out, and hold the foot" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var points: [4]V = .{ .{ 0.1, sole, -0.08 }, .{ 0.12, sole, 0.18 }, .{ -0.1, sole, -0.08 }, .{ -0.12, sole, 0.18 } };
    const feet: Surface = .{ .points = &points, .regions = &.{}, .quads = &.{}, .uvs = &.{} };
    const worn = try pair(gpa, feet, .{});
    var low: f32 = 1;
    var most: f32 = -1;
    for (worn.soles.points) |p| {
        low = @min(low, p[1]);
        most = @max(most, p[2]);
    }
    try std.testing.expectApproxEqAbs(0, low, 0.001);
    try std.testing.expect(most > 0.18 and most < 0.21);
    // Of the outer half of each upper, the sides look out.
    for (worn.uppers.points[0 .. worn.uppers.points.len / 2], worn.uppers.normals[0 .. worn.uppers.points.len / 2]) |p, n| {
        if (p[0] > 0.155 and p[1] < 0.05) try std.testing.expect(n[0] > 0);
    }
}
