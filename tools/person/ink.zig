//! Tattoos from the sleeve to the wrist, drawn by the seed: flowers, stars and sprays of leaves over waves, and bands about the wrist.

const std = @import("std");
const vec = @import("material").space;
const wear = @import("wear.zig");
const V = vec.V;
const splat = vec.splat;
const smooth = vec.smooth;
const Q = [2]f32;

/// How dark `p` on the skin of somebody who stands is inked, 0 to 1.
pub fn at(limbs: wear.Limbs, p: V, seed: u32) f32 {
    const side: usize = if (p[0] > 0) 0 else 1;
    const elbow = limbs.elbows[side];
    const wrist = limbs.wrists[side];
    const upper = if (limbs.sleeves) |s| s[side][1] else vec.unit(wrist - elbow);
    const lower = vec.unit(wrist - elbow);
    // Metres down the arm from the elbow, and round it from its outer side; the bones' ways are one where they meet.
    const past = vec.dot(p - elbow, lower);
    const way = vec.unit(vec.mix(upper, lower, smooth(-0.04, 0.04, past)));
    const down = if (past > 0) past else vec.dot(p - elbow, upper);
    const from = p - elbow - way * splat(vec.dot(p - elbow, way));
    const out = vec.unit(vec.cross(way, .{ 0, 0, 1 }));
    const turn = std.math.atan2(vec.dot(from, vec.cross(way, out)), vec.dot(from, out));
    const ends = vec.length(wrist - elbow) - 0.012;
    if (down > ends or down < -0.16) return 0;
    const q = Q{ 0.040 * turn, down };
    return @max(bands(ends - down, q[0]), drawn(q, seed + 40 * @as(u32, @intCast(side))) * smooth(ends - 0.036, ends - 0.044, down));
}

/// Three about the wrist, the middle one of teeth.
fn bands(up: f32, round: f32) f32 {
    const tooth = @abs(@mod(round / (0.04 * std.math.tau) * 24, 1) - 0.5) * 2;
    return @max(@max(within(@abs(up - 0.004) - 0.0022), within(@abs(up - 0.028) - 0.0045)), within(@max(@abs(up - 0.0145) - 0.0060, up - 0.0085 - 0.012 * tooth)));
}

const ways = [_]Q{ .{ 0, 0 }, .{ 1, 0 }, .{ 0, 1 }, .{ 1, 1 }, .{ -1, 0 }, .{ 0, -1 }, .{ -1, -1 }, .{ 1, -1 }, .{ -1, 1 } };
/// Four pictures fit round an arm.
const across = 0.04 * std.math.tau / 4.0;
const high = 0.066;

fn drawn(q: Q, seed: u32) f32 {
    const row = @floor(q[1] / high);
    var all: [ways.len]Laid = undefined;
    for (ways, &all) |w, *to| {
        const j = row + w[1];
        const shift: f32 = if (@mod(j, 2) == 0) 0 else 0.5;
        const i = @floor(q[0] / across - shift) + w[0];
        const cell = V{ @mod(i, 4) * 7.3 + 0.5, j * 5.1 + 0.5, 0.5 };
        const luck = [4]f32{ any(cell, seed), any(cell, seed + 1), any(cell, seed + 2), any(cell, seed + 3) };
        const c = Q{ (i + shift + 0.5 + 0.12 * (luck[0] - 0.5)) * across, (j + 0.5 + 0.16 * (luck[1] - 0.5)) * high };
        const r = 0.030 + 0.007 * luck[2];
        const a = std.math.tau * luck[3];
        const d = Q{ q[0] - c[0], q[1] - c[1] };
        const t = Q{ (d[0] * @cos(a) + d[1] * @sin(a)) / r, (d[1] * @cos(a) - d[0] * @sin(a)) / r };
        const kind: u32 = @intFromFloat(@mod(@mod(i, 4) + 3 * j + 5 * @floor(4 * luck[0]), 3));
        to.* = .{ .order = any(cell, seed + 4), .got = switch (kind) {
            0 => flower(t, r),
            1 => star(t, r),
            else => leaves(t, r),
        } };
    }
    // Each hides those that come after it, in the same order from wherever one asks.
    std.mem.sort(Laid, &all, {}, Laid.before);
    var ink: f32 = 0;
    var clear: f32 = 1;
    for (all) |l| {
        ink += clear * l.got.ink;
        clear *= 1 - l.got.over;
    }
    return @min(ink + clear * waves(q, seed), 1);
}

const Got = struct { ink: f32, over: f32 };
const Laid = struct {
    order: f32,
    got: Got,
    fn before(_: void, a: Laid, b: Laid) bool {
        return a.order < b.order;
    }
};

/// Petals in three rounds, each shaded towards the one over it.
fn flower(t: Q, r: f32) Got {
    const far = std.math.hypot(t[0], t[1]);
    const turn = std.math.atan2(t[1], t[0]);
    var ink: f32 = 0;
    var over: f32 = 0;
    for ([_]f32{ 0.34, 0.64, 0.96 }, [_]f32{ 5, 7, 9 }, 0..) |out, n, k| {
        const petal = out * (0.80 + 0.20 * std.math.pow(f32, @abs(@cos(0.5 * n * turn + @as(f32, @floatFromInt(k)))), 0.6));
        const d = (far - petal) * r;
        const here = within(d) * (1 - over);
        const under = if (k == 0) 0 else out - 0.32;
        ink += here * 0.75 * smooth(under + 0.26, under, far) + line(d, 0.00055) * (1 - over);
        // A vein along each.
        const vein = @abs(@sin(0.5 * n * turn + @as(f32, @floatFromInt(k)))) * far * r / n * 2;
        ink += here * 0.6 * line(vein, 0.0003) * smooth(out, under + 0.1, far);
        over = @max(over, within(d));
    }
    ink = @max(ink, within((far - 0.10) * r));
    return .{ .ink = @min(ink, 1), .over = within((far - 1.0) * r) };
}

/// Eight points, each half black, in a ring.
fn star(t: Q, r: f32) Got {
    const far = std.math.hypot(t[0], t[1]);
    const eighth = std.math.pi / 4.0;
    const turn = std.math.atan2(t[1], t[0]);
    const n = @round(turn / eighth);
    const long: f32 = if (@mod(n, 2) == 0) 0.90 else 0.62;
    const a = turn - n * eighth;
    const x = far * @cos(a);
    const y = far * @sin(a);
    // From the middle's edge to the point.
    const d = (@abs(y) - (long - x) * 0.30) * r;
    const in = within(d);
    var ink = in * within(y * r) + line(d, 0.0005);
    ink = @max(ink, line((far - 0.97) * r, 0.0007));
    ink = @max(ink, line((far - 0.86) * r, 0.0003) * (1 - in));
    const dots = std.math.hypot((@mod(turn / std.math.tau * 32, 1) - 0.5) / 32 * std.math.tau * 0.74, far - 0.74);
    ink = @max(ink, within((dots - 0.018) * r) * (1 - in));
    return .{ .ink = @min(ink, 1), .over = within((far - 0.99) * r) };
}

/// A bent stem with leaves on both sides, dark along one edge.
fn leaves(t: Q, r: f32) Got {
    const x = t[0];
    const y = t[1] + 0.28 * x * x - 0.10;
    var ink = line(y * r, 0.0006) * within((@abs(x) - 0.95) * r);
    var over: f32 = 0;
    for ([_]f32{ 1, -1 }) |side| for (0..6) |k| {
        const root = -0.95 + 0.30 * @as(f32, @floatFromInt(k));
        const long = 0.62 - 0.05 * @abs(@as(f32, @floatFromInt(k)) - 2.5);
        const c = @cos(@as(f32, 0.85));
        const s = @sin(@as(f32, 0.85)) * side;
        const u = ((x - root) * c + y * s) / long;
        const v = (y * c - (x - root) * s) / long;
        if (u < 0 or u > 1) continue;
        const d = (@abs(v) - 0.20 * @sin(std.math.pi * std.math.pow(f32, u, 0.8))) * long * r;
        const here = within(d) * (1 - over);
        ink = @max(ink * (1 - here), here * @max(0.85 * within(v * side * long * r) * smooth(1.1, 0.1, u), line(v * long * r, 0.0003)));
        ink = @max(ink, line(d, 0.0005) * (1 - over));
        over = @max(over, within(d));
    };
    return .{ .ink = @min(ink, 1), .over = @max(over, within((@abs(y) - 0.03) * r) * within((@abs(x) - 0.95) * r)) };
}

/// Scales of rings over each other, thinned out with dots.
fn waves(q: Q, seed: u32) f32 {
    const wide = across / 5.0;
    const row = @floor(q[1] / (0.5 * wide));
    var ink: f32 = 0;
    var k: f32 = 2;
    while (k >= 0) : (k -= 1) {
        const j = row + k;
        const shift: f32 = if (@mod(j, 2) == 0) 0 else 0.5;
        const x = (@mod(q[0] / wide - shift, 1) - 0.5) * wide;
        const y = q[1] - j * 0.5 * wide;
        const far = std.math.hypot(x, y);
        if (far > 0.5 * wide * 1.05) continue;
        ink = 0;
        for ([_]f32{ 0.98, 0.70, 0.42 }) |ring| ink = @max(ink, line(far - 0.5 * wide * ring, 0.0004));
        ink = @max(ink, 0.7 * smooth(0.42, 0, far / (0.5 * wide)));
    }
    // Its shade goes round with the arm, so that it meets itself.
    const turn = q[0] / 0.04;
    return ink * (0.55 + 0.35 * vec.noise(.{ 1.6 * @cos(turn), q[1] * 40, 1.6 * @sin(turn) }, seed + 9));
}

/// 0 to 1, the same all over a cell.
fn any(cell: V, seed: u32) f32 {
    return std.math.clamp(0.5 + 0.9 * vec.noise(cell * splat(3.71), seed), 0, 0.999);
}
/// The needle's edge has run a little.
fn within(d: f32) f32 {
    return smooth(0.00035, -0.00035, d);
}
fn line(d: f32, half: f32) f32 {
    return within(@abs(d) - half);
}

test "ink covers a forearm in part, ends at the wrist and meets round the arm" {
    const limbs: wear.Limbs = .{ .elbows = .{ .{ 0.36, 1.19, -0.03 }, .{ -0.36, 1.19, -0.03 } }, .wrists = .{ .{ 0.36, 0.94, -0.03 }, .{ -0.36, 0.94, -0.03 } }, .eyes = .{ 0, 1.6, 0.1 } };
    var sum: f32 = 0;
    for (0..400) |i| for (0..100) |j| {
        const turn = std.math.tau * @as(f32, @floatFromInt(i)) / 400;
        const ink = at(limbs, .{ 0.36 + 0.04 * @cos(turn), 1.18 - 0.002 * @as(f32, @floatFromInt(j)), -0.03 + 0.04 * @sin(turn) }, 7);
        try std.testing.expect(ink >= 0 and ink <= 1);
        sum += ink / 40000;
    };
    try std.testing.expect(sum > 0.15 and sum < 0.65);
    try std.testing.expectEqual(0, at(limbs, .{ 0.40, 0.90, -0.03 }, 7));
    // Behind the seam, where the turn leaps from half round one way to half round the other.
    for (0..60) |j| {
        const y = 1.17 - 0.003 * @as(f32, @floatFromInt(j));
        const out = vec.unit(vec.cross(.{ 0, -1, 0 }, .{ 0, 0, 1 }));
        const p = V{ 0.36, y, -0.03 } - out * splat(0.04);
        try std.testing.expectApproxEqAbs(at(limbs, p + V{ 0, 0, 1e-6 }, 7), at(limbs, p - V{ 0, 0, 1e-6 }, 7), 0.02);
    }
}
