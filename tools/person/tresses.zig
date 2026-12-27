//! Long hair. It leaves a parting, lies over the head and falls on the shoulders, wherever there is room for it. The middle of each
//! lock and of each strand in it is led over the skin step by step; the strand's hairs go along beside it, each with a mind of
//! its own, and some stray.

const std = @import("std");
const vec = @import("material").space;
const surface = @import("surface.zig");
const hair = @import("hair.zig");
const skin = @import("skin.zig");
const Look = @import("person.zig").Look;
const V = vec.V;
const smooth = vec.smooth;
const splat = vec.splat;

/// Points along each hair.
const along = 36;
/// Metres across a usual lock and a strand.
const lock_size = 0.026;
const strand_size = 0.0045;
/// How a strand's hairs lie, from the inmost out: what share of them, how far out from its middle, metres, and how closely they
/// keep to it. After charbaby (MIT), whose loose outermost ones are what makes hair look soft.
const Layer = struct { share: f32, out: f32, close: f32 };
const layers = [_]Layer{ .{ .share = 0.35, .out = 0, .close = 0.92 }, .{ .share = 0.35, .out = 0.0020, .close = 0.80 }, .{ .share = 0.22, .out = 0.0048, .close = 0.65 }, .{ .share = 0.08, .out = 0.0078, .close = 0.30 } };
/// Longer than this it is not cut to stand but falls.
pub const least = 0.15;

/// Metres from the parting to `q`, which is from between the eyes, below 0 on her right.
pub fn parted(q: V, look: Look) f32 {
    return q[0] - look.hair.parting - 0.0030 * vec.noise(.{ q[2] * 32, 0.5, 0.5 }, 71) - 0.0016 * vec.noise(.{ q[2] * 130, 0.5, 0.5 }, 72);
}
/// 1 where hair is parted: on top, before the crown.
pub fn onTop(q: V) f32 {
    return smooth(0.045, 0.065, q[1]) * smooth(-0.115, -0.095, q[2]);
}

const Led = struct { points: [along]V, long: f32, tone: f32, low: u16 };

const Tresses = struct {
    g: hair.Grower,
    /// The whole body's, to lie on.
    body: hair.Near,
    locks: std.AutoHashMapUnmanaged([4]u32, Led) = .empty,
    strands: std.AutoHashMapUnmanaged([4]u32, Led) = .empty,

    fn seed(t: *const Tresses) u32 {
        return @truncate(t.g.look.seed +% 1300);
    }

    /// Combed away from the parting: forward over the temples in front, and back past the crown.
    fn comb(q: V, side: f32) V {
        const back = smooth(-0.04, -0.12, q[2]);
        return .{ side * std.math.lerp(1.0, 0.35, back), 0, std.math.lerp(std.math.lerp(-0.38, 0.35, smooth(-0.055, -0.015, q[2])), -1.0, back) };
    }

    /// How near to the face's middle it falls at the height `y` from the eyes: it covers the forehead's sides and leaves the cheeks.
    fn frames(y: f32) f32 {
        return std.math.lerp(0.066, 0.020, smooth(-0.030, 0.085, y));
    }

    /// The way of a hair from the skin at `from`, `id` of all there are, 0 to 1. It lies `higher` than most, as a share.
    fn lead(t: *const Tresses, from: V, side: f32, id: f32, higher: f32) Led {
        const eyes = t.g.eyes;
        const start = t.body.vertex(from).?;
        const step = 0.004;
        const long = t.g.look.hair.length * (0.78 + 0.24 * id);
        // Hair that grows together lies at one height, in sheets, and its strands a little over and under each other.
        const lies = @max(0.85 + 0.70 * vec.noise((from - eyes) * splat(24), t.seed() + 12) + 0.50 * (id - 0.5) + higher, 0.3);
        // From the temples forward it comes to lie on the breast, and what grows further back stays there.
        const ahead = std.math.lerp(-1.1, 0.5, smooth(-0.108, -0.100, from[2] - eyes[2] + 0.012 * (id - 0.5)));
        // What does not stay behind an ear hangs before it, a lock at a time.
        const tucked = ahead > 0 and t.g.look.hair.tucked > 0.5 + 0.5 * vec.noise((from - eyes) * splat(30), t.seed() + 17);
        var out: Led = .{ .points = undefined, .long = long, .tone = undefined, .low = 0 };
        var p = from;
        // At the forehead it grows up and back before it falls.
        const rises = V{ 0, 0.3, -0.9 } * splat(smooth(-0.055, -0.015, from[2] - eyes[2]) * onTop(from - eyes));
        var way = vec.unit(comb(from - eyes, side) * splat(0.7) + rises + t.body.s.normals[start] * splat(1 - 0.5 * onTop(from - eyes)));
        var went: f32 = 0;
        out.points[0] = p;
        var next: usize = 1;
        while (next < along) {
            const q = p - eyes;
            const over_head = t.body.vertex(p);
            const above = if (over_head) |i| vec.dot(p - t.body.s.points[i], t.body.s.normals[i]) else 1;
            // Combed as long as it lies on the head; off it, it falls.
            // In front it falls sooner, over the sides of the forehead.
            const soon = std.math.lerp(1, 0.30, smooth(-0.045, -0.010, q[2]) * smooth(0.012, 0.040, side * q[0]));
            var to = V{ 0, -1, 0 } + comb(q, side) * splat(2.4 * soon * smooth(0.015, 0.085, q[1]) * smooth(0.030, 0.014, above));
            // Not into the face, and out over the shoulders.
            const edge = frames(q[1]);
            to[0] += side * 2.6 * smooth(edge + 0.008, edge - 0.008, side * q[0]) * smooth(-0.03, 0.01, q[2]) * smooth(0.100, 0.070, q[1]);
            // Back over the ear's top and down behind it, whose back edge is 0.106 from the eyes.
            if (tucked) to[2] += std.math.clamp((-0.110 - q[2]) / 0.012, -2.2, 1.5) * smooth(0.048, 0.028, q[1]) * smooth(-0.070, -0.050, q[1]);
            // And down before or behind them, not along the arm.
            to[0] -= side * (if (ahead > 0) @as(f32, 1.1) else 2.2) * smooth(0.085, 0.130, side * q[0]) * smooth(-0.11, -0.16, q[1]);
            to[2] += 1.3 * ahead * smooth(if (tucked) -0.055 else -0.10, if (tucked) -0.10 else -0.15, q[1]) * (if (ahead > 0) 1 else smooth(-0.205, -0.165, q[2]));
            way = vec.unit(way * splat(0.82) + vec.unit(to) * splat(0.18));
            p += way * splat(step);
            // Behind, what lies on the shoulder slides in to the back.
            if (ahead < 0) p[0] -= side * 0.6 * step * smooth(0.090, 0.130, side * q[0]) * smooth(-0.09, -0.13, q[1]);
            went += step;
            if (t.body.vertex(p)) |i| {
                const n = t.body.s.normals[i];
                const high = vec.dot(p - t.body.s.points[i], n);
                // Hair from higher up lies over what grows lower down; below the neck there is a shirt.
                // It rises slowly, or a parting would lie between two humps.
                const over = 0.0012 + (@min(0.06 * went, 0.0040) + 0.0110 * smooth(0.02, 0.20, went)) * lies + 0.009 * smooth(-0.135, -0.165, q[1]);
                if (high < over) {
                    p += n * splat(@max((over - high) * 0.4, 0.0012 - high));
                    way = vec.unit(way - n * splat(@min(vec.dot(way, n), 0)));
                } else {
                    // Its own weight and what lies over it hold it down, as far as the head's widest.
                    const held = smooth(-0.02, 0.03, q[1]);
                    p -= n * splat(@min(high - over, step) * 0.45 * held);
                    way = vec.unit(way - n * splat(@max(vec.dot(way, n), 0) * 0.5 * held));
                }
            }
            while (next < along and went >= long * @as(f32, @floatFromInt(next)) / (along - 1)) : (next += 1) out.points[next] = p;
        }
        out.low = @intCast(t.nearest(p));
        return out;
    }

    /// Of all the body's points, however far.
    fn nearest(t: *const Tresses, p: V) usize {
        var best: f32 = 9;
        var at: usize = 0;
        for (t.body.s.quads) |quad| {
            const d = t.body.s.points[quad[0]] - p;
            if (vec.dot(d, d) < best) {
                best = vec.dot(d, d);
                at = quad[0];
            }
        }
        return at;
    }

    /// The middle of the cell of `size` metres that `p` is in, on the skin and on that side of the parting.
    fn heart(t: *const Tresses, at: V, side: f32) V {
        var p = t.g.eyes + at;
        const off = side * parted(at, t.g.look);
        if (off < 0.001 and onTop(at) > 0) p[0] += side * (0.001 - off);
        // Some cells only touch the skin with a corner.
        const i = t.g.near.vertex(p) orelse t.body.vertex(p) orelse t.nearest(p);
        return if (t.g.near.vertex(p) != null) t.g.s.points[i] else t.body.s.points[i];
    }

    fn lock(t: *Tresses, q: V, side: f32) !Led {
        // Of every width, from a finger's to a hand's.
        const cell = vec.cells(q * splat(1.0 / lock_size) + V{ vec.noise(q * splat(24), t.seed() + 14), vec.noise(q * splat(24), t.seed() + 15), vec.noise(q * splat(24), t.seed() + 16) } * splat(0.55), t.seed());
        const got = try t.locks.getOrPut(t.g.mesh.gpa, key(cell.at, side));
        if (!got.found_existing) {
            got.value_ptr.* = t.lead(t.heart(cell.at * splat(lock_size), side), side, cell.id, 0);
            got.value_ptr.tone = @mod(cell.id * 7.7, 1);
        }
        return got.value_ptr.*;
    }

    fn strand(t: *Tresses, q: V, side: f32) !Led {
        const cell = vec.cells(q * splat(1.0 / strand_size) + splat(0.3 * vec.noise(q * splat(420), t.seed() + 5)), t.seed() + 1);
        const got = try t.strands.getOrPut(t.g.mesh.gpa, key(cell.at, side));
        if (got.found_existing) return got.value_ptr.*;
        const from = t.heart(cell.at * splat(strand_size), side);
        const its = try t.lock(from - t.g.eyes, side);
        // Locks lie over and under one another.
        var led = t.lead(from, side, cell.id, 0.7 * (its.tone - 0.5));
        const look = t.g.look;
        const about = from * splat(26);
        const s = t.seed();
        for (&led.points, its.points, 0..) |*p, to, i| {
            const u = @as(f32, @floatFromInt(i)) / (along - 1);
            // A lock closes up on its way down.
            p.* = vec.mix(p.*, to, (0.35 + 0.45 * its.tone) * smooth(0.14, 0.80, u));
            const ahead = its.points[@min(i + 1, along - 1)] - its.points[i -| 1];
            const flat = vec.unit(vec.cross(ahead, V{ 0, 0.01, 1 }));
            // Hair that grows close together waves together, in sweeps of its own length and width.
            const turn = std.math.tau * (u * led.long / (0.120 + 0.045 * vec.noise(from * splat(11), s + 10)) + 0.6 * vec.noise(from * splat(9), s + 6) + 0.08 * its.tone);
            const wide = look.hair.wave * 0.018 * smooth(0.18, 0.80, u) * (0.85 + 0.8 * vec.noise(from * splat(9), s + 11) + 0.25 * its.tone);
            p.* += (flat * splat(@sin(turn)) + vec.unit(vec.cross(ahead, flat)) * splat(0.4 * @cos(turn))) * splat(wide);
            p.* += (V{ vec.noise(about + splat(9 * u), s + 7), vec.noise(about + splat(9 * u), s + 8), vec.noise(about + splat(9 * u), s + 9) }) * splat(0.004 * smooth(0.05, 0.8, u));
        }
        led.points[0] = from;
        // Those on top are the palest: the sun has bleached them, and they stand in no shade, which is finer than the light is found.
        led.tone = std.math.clamp(0.5 + 1.4 * (0.35 * its.tone + 0.65 * cell.id - 0.5), 0, 1);
        got.value_ptr.* = led;
        return led;
    }

    /// Elsewhere hairs from further up hide the skin; beside the parting only its own do, so there are all that grow on a real head.
    fn beside(t: *Tresses, x: surface.Place, much: f32) !void {
        const q = x.p - t.g.eyes;
        if (@abs(parted(q, t.g.look)) < 0.014 * t.g.luck.float(f32) and onTop(q) > 0.5) try t.one(x, much);
    }

    fn one(t: *Tresses, x: surface.Place, much: f32) !void {
        const g = t.g;
        const luck = g.luck;
        const q = x.p - g.eyes;
        const off = parted(q, g.look);
        // Some beside it go over to the other side.
        const side: f32 = if (off + 0.0016 * luck.floatNorm(f32) + 0.0040 * vec.noise(q * splat(330), t.seed() + 13) > 0) 1 else -1;
        // The parting is bare, and not as straight as a ruler.
        if (@abs(off) < 0.0003 * luck.float(f32) and onTop(q) > 0.5) return;
        // Where hair begins no strands show yet: there each goes with one near by.
        const grown = smooth(0.05, 0.50, much);
        const led = try t.strand(q + normal(luck) * V{ 1, 0, 1 } * splat(0.004 * (1 - grown)), side);
        var which = luck.float(f32);
        const layer = for (layers) |l| {
            if (which < l.share) break l;
            which -= l.share;
        } else layers[0];
        const stray = luck.float(f32) < 0.03;
        const broken = luck.float(f32) < 0.03;
        // It is short and fine there too, and short right before the ear.
        const low = smooth(0.026, 0.002, q[1]) * smooth(-0.102, -0.092, q[2]);
        const full = (1 - (0.80 + 0.14 * luck.float(f32)) * low) * (if (broken) 0.06 + 0.30 * luck.float(f32) else 0.80 + 0.20 * @sqrt(luck.float(f32))) * std.math.lerp(0.05 + 0.10 * luck.float(f32), 1, grown);
        const from = x.p - led.points[0];
        // Those about a strand's edge end before its middle.
        const cut = full * (1 - 0.095 * smooth(0.0005, 0.0030, vec.length(from)));
        const n: usize = @max(5, @as(usize, @intFromFloat(@ceil(cut * (along - 1)))) + 1);
        const loose: f32 = if (stray) 6 else if (broken) 3 else 0.2 + 1.1 * (1 - layer.close);
        const a = normal(luck) * splat(loose);
        const b = normal(luck) * splat(loose);
        const thick = normal(luck);
        const pace = (1.5 + luck.float(f32)) * std.math.tau;
        const phase = luck.float(f32) * std.math.tau;
        var points: [along]V = undefined;
        for (points[0..n], 0..) |*p, i| {
            const u = cut * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n - 1));
            const f = u * (along - 1);
            const k: usize = @min(@as(usize, @intFromFloat(f)), along - 2);
            const spread = std.math.lerp(1, 1 - layer.close, smooth(0.10, 0.65, u));
            p.* = vec.mix(led.points[k], led.points[k + 1], f - @as(f32, @floatFromInt(k))) + from * splat(spread);
            // Off the head, out is away from the neck.
            const away = vec.unit(vec.mix(x.n, vec.unit(V{ p.*[0] - g.eyes[0], 0, p.*[2] - g.eyes[2] + 0.09 }), smooth(0.10, 0.40, u)));
            // Its end draws to a point.
            p.* += away * splat(layer.out * smooth(0, 0.15, u) * (1 - 0.6 * smooth(0.65, 1, u))) + thick * splat(0.0009 * smooth(0, 0.15, u)) + (a * splat(@sin(pace * u + phase)) + b * splat(@sin(2.7 * pace * u + phase) * 0.35)) * splat(0.0011 * @sqrt(u));
            if (u * led.long < 0.12) p.* = g.near.outside(p.*, 0.0003);
        }
        points[0] = x.p - x.n * splat(0.0004);
        const wide = 0.000105 * (0.75 + 0.5 * luck.float(f32)) * std.math.lerp(0.6, 1, grown);
        if (much < 0.45) g.covers(points[0..@min(n, 4)], wide, 1);
        try g.ribbon(.head, points[0..n], wide, x.n, 0.35, .{ .tone = std.math.clamp(0.85 * led.tone + 0.15 * luck.float(f32), 0, 0.999), .low = led.low });
    }
};

fn key(at: V, side: f32) [4]u32 {
    const p: [3]f32 = at;
    return @as([3]u32, @bitCast(p)) ++ [1]u32{if (side > 0) 1 else 0};
}
fn normal(luck: std.Random) V {
    return .{ luck.floatNorm(f32), luck.floatNorm(f32), luck.floatNorm(f32) };
}

/// On all of the scalp; `body` is the model's own net with its normals.
pub fn grow(g: hair.Grower, body: surface.Surface) !void {
    const used = try g.mesh.gpa.alloc(bool, body.points.len);
    @memset(used, false);
    for (body.quads) |q| for (q) |i| {
        used[i] = true;
    };
    var t: Tresses = .{ .g = g, .body = try .init(g.mesh.gpa, body, used, 0.014) };
    const much = struct {
        fn f(x: skin.Growth) f32 {
            // Unlike short hair it is as thick a few millimetres in as anywhere.
            return smooth(0.03, 0.40, x.scalp);
        }
    }.f;
    try g.strew(800_000, much, &t, Tresses.one);
    try g.strew(2_400_000, much, &t, Tresses.beside);
}

test "long hair falls past the skin it grows on and stays out of it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    // A ball for a head, whose eyes look along z.
    const rows = 60;
    const around = 90;
    const r = 0.09;
    const middle = V{ 0, 1.6, 0 };
    var points: [rows * around]V = undefined;
    var normals: [points.len]V = undefined;
    var quads: std.ArrayList([4]u32) = .empty;
    for (0..rows) |i| for (0..around) |j| {
        const a = std.math.pi * (@as(f32, @floatFromInt(i)) + 0.5) / rows;
        const b = std.math.tau * @as(f32, @floatFromInt(j)) / around;
        const n = V{ @sin(a) * @sin(b), @cos(a), @sin(a) * @cos(b) };
        normals[i * around + j] = n;
        points[i * around + j] = middle + n * splat(r);
        if (i + 1 < rows) try quads.append(gpa, .{ @intCast(i * around + j), @intCast((i + 1) * around + j), @intCast((i + 1) * around + (j + 1) % around), @intCast(i * around + (j + 1) % around) });
    };
    const ball: surface.Surface = .{ .points = &points, .normals = &normals, .regions = &.{}, .quads = quads.items, .uvs = &.{} };
    var mesh: @import("material").Mesh = .{ .gpa = gpa };
    var random: std.Random.DefaultPrng = .init(1);
    const eyes = V{ 0, 1.6, 0.09 };
    const g: hair.Grower = try .init(&mesh, .{ .seed = 1, .hair = .{ .length = 0.4 } }, ball, eyes, random.random(), null);
    const used: [points.len]bool = @splat(true);
    const t: Tresses = .{ .g = g, .body = try .init(gpa, ball, &used, 0.014) };
    for ([_]f32{ 1, -1 }) |side| {
        const led = t.lead(middle + V{ side * 0.02, @sqrt(r * r - 0.0004), 0 }, side, 0.5, 0);
        for (led.points) |p| try std.testing.expect(vec.length(p - middle) > r - 0.001);
        try std.testing.expect(led.points[along - 1][1] < 1.42 and side * led.points[along - 1][0] > 0.05);
        // What grows in front frames the face: beside the eyes, not over them.
        const front = t.lead(middle + V{ side * 0.015, 0.070, 0.0545 }, side, 0.5, 0);
        for (front.points) |p| if (@abs(p[1] - 1.6) < 0.015) try std.testing.expect(side * p[0] > 0.045 and side * p[0] < 0.115 and p[2] > 0.01);
    }
}
