//! Hairs as thin ribbons: on the head, brows and lashes, and the stubble of a beard. Each grows from a place of the skin,
//! follows its neighbours and is pushed out of the skin it lies on. A ribbon's normals are not its face's: they point along
//! the hair, which is what `bagel.people` lights it by.

const std = @import("std");
const vec = @import("vec.zig");
const model = @import("model.zig");
const surface = @import("surface.zig");
const skin = @import("skin.zig");
const Look = @import("person.zig").Look;
const V = vec.V;
const smooth = vec.smooth;
const splat = vec.splat;

/// Finds the skin's nearest vertex.
const Near = struct {
    const size = 0.006;
    s: surface.Surface,
    map: std.AutoHashMapUnmanaged([3]i32, std.ArrayList(u32)) = .empty,

    fn cell(p: V) [3]i32 {
        const c: @Vector(3, i32) = @intFromFloat(@floor(p / splat(size)));
        return c;
    }
    fn init(gpa: std.mem.Allocator, s: surface.Surface, used: []const bool) !Near {
        var out: Near = .{ .s = s };
        for (s.points, used, 0..) |p, u, i| if (u) {
            const got = try out.map.getOrPut(gpa, cell(p));
            if (!got.found_existing) got.value_ptr.* = .empty;
            try got.value_ptr.append(gpa, @intCast(i));
        };
        return out;
    }
    /// `p`, moved out to `over` metres above the skin where it was lower.
    fn outside(n: Near, p: V, over: f32) V {
        const c = cell(p);
        var best: f32 = 1;
        var found: ?u32 = null;
        for (0..27) |k| {
            const d = [3]i32{ @intCast(k % 3), @intCast(k / 3 % 3), @intCast(k / 9) };
            const list = n.map.get(.{ c[0] + d[0] - 1, c[1] + d[1] - 1, c[2] + d[2] - 1 }) orelse continue;
            for (list.items) |i| {
                const e = p - n.s.points[i];
                const far = vec.dot(e, e);
                if (far < best) {
                    best = far;
                    found = i;
                }
            }
        }
        const i = found orelse return p;
        const h = vec.dot(p - n.s.points[i], n.s.normals[i]);
        return if (h < over) p + n.s.normals[i] * splat(over - h) else p;
    }
};

pub const Grower = struct {
    mesh: *@import("material").Mesh,
    look: Look,
    s: surface.Surface,
    near: Near,
    /// Between the eyes.
    eyes: V,
    luck: std.Random,

    pub fn init(mesh: *@import("material").Mesh, look: Look, s: surface.Surface, eyes: V, luck: std.Random) !Grower {
        const used = try mesh.gpa.alloc(bool, s.points.len);
        @memset(used, false);
        for (s.quads) |q| for (q) |i| {
            used[i] = true;
        };
        return .{ .mesh = mesh, .look = look, .s = s, .near = try .init(mesh.gpa, s, used), .eyes = eyes, .luck = luck };
    }

    /// A ribbon along `points`, `wide` at its root and `tip` of that at its end.
    fn ribbon(g: Grower, points: []const V, wide: f32, face: V, tip: f32) !void {
        const m = g.mesh;
        const first: u32 = @intCast(m.positions.items.len);
        const column = 0.99 * g.luck.float(f32);
        const turn = (g.luck.float(f32) - 0.5) * 1.8;
        for (points, 0..) |p, i| {
            const way = vec.unit(points[@min(i + 1, points.len - 1)] - points[i -| 1]);
            const across = vec.unit(vec.cross(way, face));
            const side = across * splat(@cos(turn)) + vec.cross(way, across) * splat(@sin(turn));
            const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(points.len - 1));
            const half = 0.5 * wide * std.math.lerp(1, tip, t * t);
            _ = try m.vertex(p - side * splat(half), way, .{ column, t });
            _ = try m.vertex(p + side * splat(half), way, .{ column + 0.004, t });
        }
        for (0..points.len - 1) |i| {
            const a = first + @as(u32, @intCast(i * 2));
            try m.triangle("hair", .{ a, a + 1, a + 3 });
            try m.triangle("hair", .{ a, a + 3, a + 2 });
        }
    }

    fn place(g: Grower, quad: usize, a: f32, b: f32) surface.Place {
        const w = [4]f32{ (1 - a) * (1 - b), a * (1 - b), a * b, (1 - a) * b };
        var out: surface.Place = .{ .p = @splat(0), .n = @splat(0), .uv = @splat(0), .region = @splat(0) };
        for (g.s.quads[quad], w, g.s.uvs[quad]) |i, x, t| {
            out.p += g.s.points[i] * splat(x);
            out.n += g.s.normals[i] * splat(x);
            for (&out.uv, t) |*o, v| o.* += v * x;
            for (&out.region, g.s.regions[i]) |*o, v| o.* += v * x;
        }
        out.n = vec.unit(out.n);
        return out;
    }

    /// Calls `each` at places on the skin, `density` to a square metre where `much` is 1.
    fn strew(g: Grower, density: f32, much: fn (skin.Growth) f32, each: fn (Grower, surface.Place, f32) anyerror!void) !void {
        for (g.s.quads, 0..) |q, i| {
            const area = 0.5 * vec.length(vec.cross(g.s.points[q[2]] - g.s.points[q[0]], g.s.points[q[3]] - g.s.points[q[1]]));
            const middle = g.place(i, 0.5, 0.5);
            // The mouth's lining has its image among the scalp's.
            if (skin.mouth(middle.region) > 0.1) continue;
            const here = much(skin.growth(middle.uv, skin.ragged(middle.p - g.eyes, g.look)));
            const want = area * density * here;
            var n: usize = @intFromFloat(want);
            if (g.luck.float(f32) < want - @floor(want)) n += 1;
            for (0..n) |_| try each(g, g.place(i, g.luck.float(f32), g.luck.float(f32)), here);
        }
    }

    pub fn head(g: Grower) !void {
        try g.strew(850_000, struct {
            fn f(x: skin.Growth) f32 {
                return x.scalp * (0.4 + 0.6 * x.scalp);
            }
        }.f, onHead);
        if (g.look.hair.beard > 0) try g.strew(320_000 * g.look.hair.beard, struct {
            fn f(x: skin.Growth) f32 {
                return x.beard;
            }
        }.f, stubble);
        try g.strew(1_300_000, struct {
            fn f(x: skin.Growth) f32 {
                return x.brow;
            }
        }.f, onBrow);
    }

    fn onHead(g: Grower, x: surface.Place, much: f32) !void {
        const q = x.p - g.eyes;
        const seed: u32 = @truncate(g.look.seed +% 900);
        const whorl = V{ 0.012, 0.088, -0.135 };
        const top = smooth(0.035, 0.085, q[1]);
        const lock = vec.cells(q * splat(1.0 / 0.010), seed);
        const long = g.look.hair.length * std.math.lerp(g.look.hair.sides, 1, top) * (0.72 + 0.4 * g.luck.float(f32)) * (0.45 + 0.55 * much) * (0.85 + 0.3 * lock.id);
        // Away from the crown: forward on top and a little to one side, down and back at the sides.
        const sway = V{ vec.noise(q * splat(34), seed + 1), vec.noise(q * splat(34), seed + 2), vec.noise(q * splat(34), seed + 3) };
        const own = V{ g.luck.floatNorm(f32), g.luck.floatNorm(f32), g.luck.floatNorm(f32) };
        var way = vec.unit(q - whorl) + V{ 0.35 * top, -0.5 * (1 - top), -0.25 * (1 - top) } + sway * splat(0.42) + own * splat(0.13);
        way = vec.unit(way - x.n * splat(vec.dot(way, x.n)));
        const rise = std.math.lerp(0.22, 0.62, top) + 0.12 * g.luck.floatNorm(f32);
        var points: [6]V = undefined;
        points[0] = x.p - x.n * splat(0.0004);
        var dir = vec.unit(way + x.n * splat(rise));
        const step = long / @as(f32, points.len - 1);
        const over = 0.0006 + 0.006 * top * g.luck.float(f32) * @min(long / 0.03, 1);
        for (points[1..], points[0 .. points.len - 1], 1..) |*p, before, i| {
            const t = @as(f32, @floatFromInt(i)) / (points.len - 1);
            p.* = g.near.outside(before + dir * splat(step), over * t + 0.0003);
            dir = vec.unit(vec.unit(p.* - before) + way * splat(0.34) + V{ 0, -0.12 - 4 * step, 0 } + sway * splat(0.1));
        }
        // Locks: neighbours end nearer to each other than they begin.
        const pull = (lock.at * splat(0.010) - q) * splat(0.6 * g.luck.float(f32) + 0.22);
        const flat = pull - x.n * splat(vec.dot(pull, x.n));
        for (points[1..], 1..) |*p, i| {
            const t = @as(f32, @floatFromInt(i)) / (points.len - 1);
            p.* += flat * splat(t * @sqrt(t));
        }
        // Fewer than there are, and wider by as much.
        try g.ribbon(&points, 0.00020 + 0.00005 * much, x.n, 0.45);
    }

    fn stubble(g: Grower, x: surface.Place, much: f32) !void {
        const own = V{ g.luck.floatNorm(f32), g.luck.floatNorm(f32), g.luck.floatNorm(f32) };
        const way = vec.unit(x.n * splat(0.7) + V{ 0, -0.8, 0 } + own * splat(0.22));
        const long = (0.0004 + 0.0011 * g.luck.float(f32)) * (0.4 + 0.6 * much);
        try g.ribbon(&.{ x.p - x.n * splat(0.0001), x.p + way * splat(long) }, 0.00009, x.n, 0.7);
    }

    fn onBrow(g: Grower, x: surface.Place, _: f32) !void {
        const side: f32 = if (x.uv[0] > 0.5) 1 else -1;
        // Up at the nose, then out along the brow.
        const t = smooth(0.030, 0.075, @abs(x.uv[0] - 0.5));
        const under = smooth(0.318, 0.338, x.uv[1]);
        var way = V{ side * std.math.lerp(0.25, 1.0, t), std.math.lerp(1.0, -0.30 + 0.55 * under, t), -0.25 * t };
        way += V{ g.luck.floatNorm(f32), g.luck.floatNorm(f32), g.luck.floatNorm(f32) } * splat(0.16);
        way = vec.unit(way - x.n * splat(vec.dot(way, x.n)));
        const long = 0.0085 * (0.6 + 0.5 * g.luck.float(f32)) * (1 - 0.45 * smooth(0.10, 0.145, @abs(x.uv[0] - 0.5)));
        var points: [4]V = undefined;
        points[0] = x.p - x.n * splat(0.0002);
        for (points[1..], 1..) |*p, i| {
            const s = @as(f32, @floatFromInt(i)) / 3;
            p.* = g.near.outside(x.p + (way + x.n * splat(0.45 * (1 - 0.75 * s))) * splat(long * s) - V{ 0, 0.0012 * s * s, 0 }, 0.0002);
        }
        try g.ribbon(&points, 0.00010, x.n, 0.35);
    }

    /// Along the lids' rims, `rim` being one eye's in order round it.
    pub fn lashes(g: Grower, e: model.Eye, rim: []const V) !void {
        var left: V = rim[0];
        var right: V = rim[0];
        for (rim) |p| {
            if (p[0] < left[0]) left = p;
            if (p[0] > right[0]) right = p;
        }
        const outer: f32 = if (e.middle[0] > 0) 1 else -1;
        for ([_]struct { n: usize, long: f32, up: f32 }{ .{ .n = 260, .long = 0.0092, .up = 1 }, .{ .n = 110, .long = 0.0058, .up = -1 } }) |row| {
            for (0..row.n) |_| {
                const f = g.luck.float(f32) * @as(f32, @floatFromInt(rim.len));
                const i: usize = @min(@as(usize, @intFromFloat(f)), rim.len - 1);
                const root = vec.mix(rim[i], rim[(i + 1) % rim.len], f - @floor(f));
                const along = (root[0] - left[0]) / (right[0] - left[0]);
                const middle = std.math.lerp(left[1], right[1], along);
                const outward = if (outer > 0) along else 1 - along;
                if ((root[1] - middle) * row.up < 0.0006 or outward < 0.10) continue;
                const long = row.long * (0.55 + 0.45 * g.luck.float(f32)) * (0.55 + 0.55 * outward) * smooth(1.02, 0.93, outward);
                // Fanned about the eye; the upper ones bend up, the lower down.
                const fan = (along - 0.5) * 1.5 + 0.10 * g.luck.floatNorm(f32);
                var points: [6]V = undefined;
                const from = root + V{ 0, row.up * 0.0003, 0.0009 + 0.0005 * g.luck.float(f32) };
                const lift = 0.25 * g.luck.floatNorm(f32) * 0.5;
                for (&points, 0..) |*p, k| {
                    const t = @as(f32, @floatFromInt(k)) / (points.len - 1);
                    p.* = from + V{ fan * t * 0.75, row.up * (-0.28 * t + (1.05 + lift) * t * t), 0.95 * t - 0.42 * t * t } * splat(long);
                }
                try g.ribbon(&points, 0.00014, .{ 0, row.up, 0.4 }, 0.3);
            }
        }
    }
};

/// The rims of the lids of the eye `e`: where the skin turns into its socket, in order round it.
pub fn lids(gpa: std.mem.Allocator, s: surface.Surface, e: model.Eye) ![]V {
    const socket = comptime for (model.regions, 0..) |n, i| {
        if (std.mem.eql(u8, n, "eye_sockets")) break i;
    } else unreachable;
    var out: std.ArrayList(V) = .empty;
    for (s.points, s.regions) |p, r| if (r[socket] == 0.5 and vec.length(p - e.middle) < 0.03) try out.append(gpa, p);
    if (out.items.len < 8) return error.NoLids;
    var middle: V = @splat(0);
    for (out.items) |p| middle += p / splat(@floatFromInt(out.items.len));
    std.mem.sort(V, out.items, middle, struct {
        fn f(c: V, a: V, b: V) bool {
            // Wide and low as an eye is, the corners would crowd together.
            return std.math.atan2((a[1] - c[1]) * 2.5, a[0] - c[0]) < std.math.atan2((b[1] - c[1]) * 2.5, b[0] - c[0]);
        }
    }.f);
    return out.items;
}

/// Its images: each column is another hair, from the root down to the tip.
pub fn paint(gpa: std.mem.Allocator, look: Look, side: u32) !surface.Images {
    const out = try surface.blank(gpa, side);
    var random: std.Random.DefaultPrng = .init(look.seed +% 77);
    const luck = random.random();
    // Hairs lie eight texels wide, so that the smaller images still hold their colours apart.
    var own: V = undefined;
    for (0..side) |x| {
        if (x % 8 == 0) {
            var h = look.hair;
            h.melanin *= @exp(0.22 * luck.floatNorm(f32));
            own = if (luck.float(f32) < h.grey) @splat(0.42 + 0.2 * luck.float(f32)) else h.tint();
        }
        for (0..side) |y| {
            const t = @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(side));
            const color = own * splat(0.85 + 0.35 * t);
            inline for (0..3) |c| {
                out.color[(y * side + x) * 4 + c] = surface.byte(surface.srgb(color[c]));
                out.normal[(y * side + x) * 4 + c] = if (c == 2) 255 else 128;
                out.roughness[(y * side + x) * 4 + c] = surface.byte(0.38);
            }
        }
    }
    return out;
}

test "a hair that would dip into the skin is pushed out of it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var points = [_]V{ .{ 0, 0, 0 }, .{ 0.004, 0, 0 } };
    var normals: [2]V = @splat(.{ 0, 1, 0 });
    var regions: [2]model.Region = @splat(@splat(0));
    const near: Near = try .init(arena.allocator(), .{ .points = &points, .normals = &normals, .regions = &regions, .quads = &.{}, .uvs = &.{} }, &.{ true, true });
    try std.testing.expectApproxEqAbs(0.001, near.outside(.{ 0.001, -0.002, 0 }, 0.001)[1], 1e-6);
    try std.testing.expectEqual(V{ 0.001, 0.003, 0 }, near.outside(.{ 0.001, 0.003, 0 }, 0.001));
}
