//! What makes a shirt of a cut cloth (wear.zig): a collar, the strip its snaps are on, and two pockets, each laid on the cloth as
//! that hangs.

const std = @import("std");
const material = @import("material");
const vec = material.space;
const Surface = @import("surface.zig").Surface;
const wear = @import("wear.zig");
const joined = @import("shoe.zig").joined;
const V = vec.V;
const splat = vec.splat;
const smooth = vec.smooth;
const Follow = material.Follow;

/// Where it is closed up to, metres over the eyes of one of size 1.
pub const top = -0.243;

pub const Trim = struct { cloth: Surface, buttons: Surface };

/// For `hung`, which `sewn` says of where each of its first points was before it hung; `quads` are how many of its own it has, before
/// those of its hems.
pub fn shirt(gpa: std.mem.Allocator, hung: Surface, sewn: []const V, quads: usize, eyes: V, tile: f32) !Trim {
    const w: Worn = try .init(gpa, hung, sewn, quads);
    const large = wear.size(eyes);
    var cloth: std.ArrayList(Surface) = .empty;
    var buttons: std.ArrayList(Surface) = .empty;
    const first = eyes + V{ 0, top * large, 0.02 };
    const long = 0.557 * large;
    try cloth.append(gpa, try w.patch(gpa, first + V{ -0.017, 0, 0 }, .{ 0.034, long }, .{ 24, 260 }, tile, struct {
        fn at(u: f32, v: f32) V {
            return .{ u, v, 0.0016 };
        }
    }.at));
    for (0..6) |i| try buttons.append(gpa, try snap(gpa, w.at(w.on(first - V{ 0, (0.045 + 0.088 * @as(f32, @floatFromInt(i))) * large, 0 })), 0.0021));
    for ([_]f32{ 1, -1 }) |side| {
        const corner = eyes + V{ (if (side > 0) @as(f32, 0.042) else -0.172) * large, -0.325 * large, 0 };
        const size = [2]f32{ 0.130 * large, 0.140 * large };
        try cloth.append(gpa, try w.patch(gpa, corner, size, .{ 72, 76 }, tile, struct {
            fn at(u: f32, v: f32) V {
                // Its lower corners are cut off.
                return .{ 0.5 + (u - 0.5) * (1 - 0.14 * smooth(0.86, 1, v)), v, 0.0012 };
            }
        }.at));
        const flap = corner + V{ -0.002, 0.006, 0 };
        try cloth.append(gpa, try w.patch(gpa, flap, .{ size[0] + 0.004, 0.052 * large }, .{ 76, 32 }, tile, struct {
            fn at(u: f32, v: f32) V {
                // Longest in the middle, in a point.
                const x = @abs(2 * u - 1);
                return .{ u, v * (0.76 + 0.24 * smooth(0.75, 0, x)), 0.0030 + 0.0012 * v };
            }
        }.at));
        try buttons.append(gpa, try snap(gpa, w.at(w.on(flap + V{ 0.5 * size[0] + 0.002, -0.040 * large, 0 })), 0.0046));
    }
    try cloth.append(gpa, try collar(gpa, w, eyes, tile));
    return .{ .cloth = try joined(gpa, cloth.items), .buttons = try joined(gpa, buttons.items) };
}

/// A garment as it hangs, found by where its cloth was as it was sewn.
const Worn = struct {
    const cell = 0.02;
    hung: Surface,
    sewn: []const V,
    outer: usize,
    cells: std.AutoHashMapUnmanaged([3]i32, std.ArrayList(u32)) = .empty,
    /// The quads each point is in.
    about: []std.ArrayList(u32),

    const Spot = struct { p: V, n: V, follow: ?Follow };

    fn key(p: V) [3]i32 {
        return @as(@Vector(3, i32), @intFromFloat(@floor(p / splat(cell))));
    }
    fn init(gpa: std.mem.Allocator, hung: Surface, sewn: []const V, quads: usize) !Worn {
        var w: Worn = .{ .hung = hung, .sewn = sewn, .outer = quads, .about = try gpa.alloc(std.ArrayList(u32), sewn.len) };
        @memset(w.about, .empty);
        for (hung.quads[0..quads], 0..) |q, i| for (q) |k| try w.about[k].append(gpa, @intCast(i));
        for (sewn, 0..) |p, i| {
            const got = try w.cells.getOrPutValue(gpa, key(p), .empty);
            try got.value_ptr.append(gpa, @intCast(i));
        }
        return w;
    }
    fn nearest(w: Worn, p: V) u32 {
        const c = key(p);
        var best: u32 = 0;
        var least: f32 = 1e9;
        // Further out until something is there, and once more: what is near may lie past a cell's edge.
        var reach: i32 = 1;
        while (reach < 12) : (reach += 1) {
            var x = -reach;
            while (x <= reach) : (x += 1) {
                var y = -reach;
                while (y <= reach) : (y += 1) {
                    var z = -reach;
                    while (z <= reach) : (z += 1) for ((w.cells.get(.{ c[0] + x, c[1] + y, c[2] + z }) orelse continue).items) |i| {
                        const far = vec.length(p - w.sewn[i]);
                        if (far < least) {
                            least = far;
                            best = i;
                        }
                    };
                }
            }
            if (least < cell * @as(f32, @floatFromInt(reach))) break;
        }
        return best;
    }
    /// The place on the cloth, as sewn, straight behind `p` or before it.
    fn on(w: Worn, p: V) V {
        var out = p;
        for (0..4) |_| out[2] = w.sewn[w.nearest(out)][2];
        return out;
    }
    /// Where the cloth that was at `p` hangs.
    fn at(w: Worn, p: V) Spot {
        const near = w.nearest(p);
        var best: Spot = .{ .p = w.hung.points[near], .n = w.hung.normals[near], .follow = if (w.hung.follows.len > 0) w.hung.follows[near] else null };
        var least: f32 = 1e9;
        for (w.about[near].items) |i| for (0..2) |t| {
            const q = w.hung.quads[i];
            const k = [3]u32{ q[0], q[t + 1], q[t + 2] };
            const a = w.sewn[k[0]];
            const e1 = w.sewn[k[1]] - a;
            const e2 = w.sewn[k[2]] - a;
            const n = vec.cross(e1, e2);
            const area = vec.dot(n, n);
            if (area < 1e-20) continue;
            const d = p - a;
            var share = [3]f32{ 0, vec.dot(vec.cross(d, e2), n) / area, vec.dot(vec.cross(e1, d), n) / area };
            share[0] = 1 - share[1] - share[2];
            for (&share) |*s| s.* = @max(s.*, 0);
            const all = share[0] + share[1] + share[2];
            var is: V = @splat(0);
            var spot: Spot = .{ .p = @splat(0), .n = @splat(0), .follow = best.follow };
            for (k, share) |c, s| {
                is += w.sewn[c] * splat(s / all);
                spot.p += w.hung.points[c] * splat(s / all);
                spot.n += w.hung.normals[c] * splat(s / all);
            }
            if (vec.length(is - p) >= least) continue;
            least = vec.length(is - p);
            spot.n = vec.unit(spot.n);
            best = spot;
        };
        return best;
    }

    /// A piece of cloth `size` metres wide and high sewn on it down from `corner`, its edges turned under and stitched. `shape` says
    /// where each of its places, 0 to 1 across and down, is instead, and how many metres it stands off.
    fn patch(w: Worn, gpa: std.mem.Allocator, corner: V, size: [2]f32, n: [2]usize, tile: f32, shape: fn (f32, f32) V) !Surface {
        const s = try grid(gpa, n, .{ size[0] / tile, size[1] / tile }, w.hung.follows.len > 0);
        for (s.points, 0..) |*p, i| {
            const u = @as(f32, @floatFromInt(i % (n[0] + 1))) / @as(f32, @floatFromInt(n[0]));
            const v = @as(f32, @floatFromInt(i / (n[0] + 1))) / @as(f32, @floatFromInt(n[1]));
            const to = shape(u, v);
            const spot = w.at(w.on(corner + V{ to[0] * size[0], -to[1] * size[1], 0 }));
            const edge = @min(@min(u, 1 - u) * size[0], @min(v, 1 - v) * size[1]);
            const stitch = (edge - 0.0045) / 0.0010;
            p.* = spot.p + spot.n * splat(if (edge <= 0) -0.0015 else to[2] * smooth(-0.001, 0.0012, edge) - 0.0005 * @exp(-stitch * stitch));
            if (spot.follow) |f| s.follows[i] = f;
        }
        return s;
    }
};

/// A flat net of `n` quads whose image is `size` tiles large; row by row from the top left, facing him who looks at it.
pub fn grid(gpa: std.mem.Allocator, n: [2]usize, size: [2]f32, bends: bool) !Surface {
    const quads = try gpa.alloc([4]u32, n[0] * n[1]);
    const uvs = try gpa.alloc([4][2]f32, quads.len);
    for (quads, uvs, 0..) |*q, *uv, i| {
        const x = i % n[0];
        const y = i / n[0];
        const a: u32 = @intCast(y * (n[0] + 1) + x);
        const down: u32 = @intCast(n[0] + 1);
        q.* = .{ a, a + down, a + down + 1, a + 1 };
        for (uv, [_][2]usize{ .{ x, y }, .{ x, y + 1 }, .{ x + 1, y + 1 }, .{ x + 1, y } }) |*t, c| {
            for (t, c, n, size) |*o, k, of, s| o.* = s * @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(of));
        }
    }
    const points = try gpa.alloc(V, (n[0] + 1) * (n[1] + 1));
    return .{ .points = points, .regions = &.{}, .follows = if (bends) try gpa.alloc(Follow, points.len) else &.{}, .quads = quads, .uvs = uvs };
}

/// A press stud, its middle `high` metres over the cloth's.
fn snap(gpa: std.mem.Allocator, spot: Worn.Spot, high: f32) !Surface {
    const profile = [_][2]f32{ .{ 0, 0.0026 }, .{ 0.0026, 0.0024 }, .{ 0.0042, 0.0015 }, .{ 0.0048, 0.0006 }, .{ 0.0054, 0.0011 }, .{ 0.0062, 0.0009 }, .{ 0.0066, -0.0010 } };
    const s = try grid(gpa, .{ 28, profile.len - 1 }, .{ 1, 1 }, spot.follow != null);
    const side = vec.unit(vec.cross(spot.n, .{ 0.2, 1, 0.1 }));
    const up = vec.cross(spot.n, side);
    for (s.points, 0..) |*p, i| {
        const r = profile[i / 29];
        const turn = std.math.tau * @as(f32, @floatFromInt(i % 29 % 28)) / 28;
        p.* = spot.p + (side * splat(@cos(turn)) + up * splat(@sin(turn))) * splat(r[0]) + spot.n * splat(high + r[1]);
    }
    if (spot.follow) |f| @memset(s.follows, f);
    return s;
}

/// Stands up round the neck, folds over and lies on the shirt, open in front, where it ends in points.
fn collar(gpa: std.mem.Allocator, w: Worn, eyes: V, tile: f32) !Surface {
    // The neck's edge of the shirt, by the turn about the neck from his front.
    const Rim = struct {
        turn: f32,
        i: u32,
        fn less(_: void, a: @This(), b: @This()) bool {
            return a.turn < b.turn;
        }
    };
    var rim: std.ArrayList(Rim) = .empty;
    var middle: V = @splat(0);
    const cloth: Surface = .{ .points = w.hung.points[0..w.sewn.len], .regions = &.{}, .quads = w.hung.quads[0..w.outer], .uvs = &.{} };
    const ends = try cloth.rim(gpa);
    for (ends, w.sewn, 0..) |end, p, i| {
        const q = p - eyes;
        if (!end or @abs(q[0]) > 0.15 or q[1] < -0.28 * wear.size(eyes)) continue;
        try rim.append(gpa, .{ .turn = @mod(std.math.atan2(q[0], q[2] + 0.088), std.math.tau), .i = @intCast(i) });
        middle += w.hung.points[i];
    }
    if (rim.items.len < 8) return error.NoNeck;
    std.mem.sort(Rim, rim.items, {}, Rim.less);
    middle /= splat(@as(f32, @floatFromInt(rim.items.len)));
    // The neck's own way up is square to its edge's ring.
    var up: V = @splat(0);
    for (rim.items, 0..) |r, k| up += vec.cross(w.hung.points[r.i] - middle, w.hung.points[rim.items[(k + 1) % rim.items.len].i] - middle);
    up = vec.unit(up);

    const n = [2]usize{ 160, 44 };
    const s = try grid(gpa, n, .{ 0.42 / tile, 0.095 / tile }, w.hung.follows.len > 0);
    const under: wear.Under = try .init(gpa, cloth);
    for (0..n[0] + 1) |x| {
        const u = @as(f32, @floatFromInt(x)) / @as(f32, @floatFromInt(n[0]));
        const turn = std.math.lerp(0.20, std.math.tau - 0.20, u);
        const front = @min(u, 1 - u);
        // Evened out over a few centimetres.
        var base: V = @splat(0);
        var shares: f32 = 0;
        var near: Rim = rim.items[0];
        for (rim.items) |r| {
            const off = (@mod(r.turn - turn + std.math.pi, std.math.tau) - std.math.pi) / 0.14;
            const share = @exp(-off * off);
            base += w.hung.points[r.i] * splat(share);
            shares += share;
            if (@abs(r.turn - turn) < @abs(near.turn - turn)) near = r;
        }
        base /= splat(shares);
        const flat = base - middle;
        const out = vec.unit(flat - up * splat(vec.dot(flat, up)));
        const along = vec.cross(up, out) * splat(if (u < 0.5) @as(f32, -1) else 1);
        const stand = std.math.lerp(0.020, 0.032, smooth(0, 0.3, front));
        const fold = base + up * splat(stand) + out * splat(0.004);
        const long = std.math.lerp(0.074, 0.050, smooth(0, 0.22, front));
        // It lands on the shirt, the points drawn to the front.
        var end = fold + out * splat(0.80 * long) - up * splat(0.60 * long) + along * splat(0.016 * smooth(0.12, 0, front));
        for (0..3) |_| if (under.near(end)) |i| {
            end += under.of.normals[i] * splat(0.0032 - vec.dot(end - under.of.points[i], under.of.normals[i]));
        };
        for (0..n[1] + 1) |y| {
            const v = @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(n[1]));
            const i = y * (n[0] + 1) + x;
            const t = (v - 0.28) / 0.72;
            var p = if (t < 0) vec.mix(base - up * splat(0.006), fold - out * splat(0.0035), v / 0.28) else bent: {
                const over = fold + up * splat(0.004) + out * splat(0.016);
                break :bent fold * splat((1 - t) * (1 - t)) + over * splat(2 * t * (1 - t)) + end * splat(t * t);
            };
            var follow = if (w.hung.follows.len > 0) w.hung.follows[near.i] else null;
            if (t > 0) if (under.near(p)) |k| {
                p = under.clear(k, p, 0.0028);
                if (follow) |*f| f.* = if (t > 0.66) w.hung.follows[k] else if (t > 0.33) .mean(&.{ f.*, w.hung.follows[k] }) else f.*;
            };
            s.points[i] = p;
            if (follow) |f| s.follows[i] = f;
        }
    }
    return wear.turnedIn(gpa, s, 0.0014, 3);
}
