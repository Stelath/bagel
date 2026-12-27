//! A cap of six sewn panels with a flat peak, made to the head that wears it, and a ring stitched on its front.

const std = @import("std");
const vec = @import("material").space;
const Surface = @import("surface.zig").Surface;
const wear = @import("wear.zig");
const grid = @import("trim.zig").grid;
const joined = @import("shoe.zig").joined;
const V = vec.V;
const splat = vec.splat;

pub const Cap = struct { cloth: Surface, badge: Surface };

/// Metres over the eyes that its edge lies in front, and how much of a head's hair fits under it.
pub const edge = 0.030;
pub const room = 0.004;

/// How a head's upper part is: half as wide and as long as the cap is, its middle from front to back, the height of its edge, and how
/// high it stands over that.
const Head = struct {
    wide: f32,
    half: f32,
    middle: f32,
    low: f32,
    high: f32,

    /// The cloth at `turn` round from his front and `v` of the way up.
    fn crown(h: Head, turn: f32, v: f32) V {
        const ahead = std.math.pow(f32, @max(@cos(turn), 0), 1.5);
        const past = std.math.clamp((v - 0.30) / 0.70, 0, 1);
        const wide = std.math.pow(f32, @max(1 - std.math.pow(f32, past, 2.3), 0), 0.62) + (if (v < 0.999) 0.10 * ahead * @sin(std.math.pi * v) else 0);
        const up = h.high * std.math.pow(f32, @sin(v * std.math.pi / 2.0), 1.05) + 0.010 * ahead * @sin(std.math.pi * v) - 0.006 * (1 - @cos(turn)) * (1 - v);
        return .{ h.wide * wide * @sin(turn), h.low + up, h.middle + h.half * wide * @cos(turn) };
    }
};

pub fn make(gpa: std.mem.Allocator, skin: Surface, eyes: V, tile: f32) !Cap {
    const low = eyes[1] + edge;
    var wide: f32 = 0;
    var ahead: f32 = -9;
    var behind: f32 = 9;
    var top: f32 = 0;
    for (skin.points) |p| {
        if (@abs(p[0]) > 0.12 or p[1] < low) continue;
        top = @max(top, p[1]);
        if (@abs(p[1] - low - 0.02) > 0.02) continue;
        wide = @max(wide, @abs(p[0]));
        ahead = @max(ahead, p[2]);
        behind = @min(behind, p[2]);
    }
    const h: Head = .{ .wide = wide + 0.007, .half = 0.5 * (ahead - behind) + 0.008, .middle = 0.5 * (ahead + behind), .low = low, .high = top - low + 0.018 };

    const around = 288;
    const n = [2]usize{ around, 70 };
    var crown = try grid(gpa, n, .{ std.math.tau * 0.09 / tile, 0.19 / tile }, false);
    for (crown.points, 0..) |*p, i| p.* = h.crown(std.math.tau * @as(f32, @floatFromInt(i % (around + 1) % around)) / around, 1 - @as(f32, @floatFromInt(i / (around + 1))) / 70.0);
    // The seams between the panels, with a row of stitches along either side.
    try crown.findNormals(gpa);
    for (crown.points, crown.normals, 0..) |*p, nrm, i| {
        const turn = 6 * @as(f32, @floatFromInt(i % (around + 1))) / around + 0.5;
        const off = @abs(turn - @floor(turn) - 0.5) / 6 * std.math.tau * @max(std.math.hypot(p.*[0], p.*[2] - h.middle), 0.01);
        p.* += nrm * splat(0.0006 * bump(off - 0.0045, 0.0012) - 0.0014 * bump(off, 0.0012));
    }
    const closed = try wear.turnedIn(gpa, try welded(gpa, crown), 0.0020, 6);

    const peak = try grid(gpa, .{ 120, 46 }, .{ 0.20 / tile, 0.075 / tile }, false);
    for (peak.points, 0..) |*p, i| {
        const t = 1.12 * (2 * @as(f32, @floatFromInt(i % 121)) / 120 - 1);
        const v = 1.12 * @as(f32, @floatFromInt(i / 121)) / 46 - 0.12;
        const share = @abs(t) / 1.12;
        const reach = 0.002 + 0.070 * std.math.pow(f32, @max(1 - std.math.pow(f32, share, 3.2), 0), 0.55);
        const x = h.wide * @sin(t) * (1 + 0.10 * @max(v, 0) * (1 - share * share * share * share));
        var y = h.low + 0.0008 - 0.55 * x * x - 0.05 * reach * v;
        for ([_]f32{ 0.16, 0.30, 0.44, 0.58, 0.72, 0.86 }) |k| y -= 0.0006 * bump((v - k) * reach, 0.0009);
        p.* = .{ x, y, h.middle + h.half * @cos(t) + reach * v };
    }

    const button = try grid(gpa, .{ 28, 5 }, .{ 0.02 / tile, 0.01 / tile }, false);
    const peakmost = h.crown(0, 1);
    for (button.points, 0..) |*p, i| {
        const profile = [_][2]f32{ .{ 0, 0.0044 }, .{ 0.0045, 0.0038 }, .{ 0.0072, 0.0018 }, .{ 0.0076, 0 }, .{ 0.0070, -0.001 }, .{ 0.006, -0.0015 } };
        const r = profile[i / 29];
        const turn = std.math.tau * @as(f32, @floatFromInt(i % 29 % 28)) / 28;
        p.* = peakmost + V{ r[0] * @sin(turn), r[1], r[0] * @cos(turn) };
    }

    // A ring with a bite's worth of seeds on it, stitched thick.
    const badge = try grid(gpa, .{ 144, 22 }, .{ 0.14 / tile, 0.02 / tile }, false);
    const on: wear.Under = try .init(gpa, crown);
    for (badge.points, 0..) |*p, i| {
        const turn = std.math.tau * @as(f32, @floatFromInt(i % 145 % 144)) / 144;
        const v = @as(f32, @floatFromInt(i / 145)) / 22;
        const r = 0.0225 + 0.0100 * (1 - 2 * v);
        const at = V{ r * @sin(turn), h.low + 0.050 + r * @cos(turn), h.middle + h.half + 0.004 };
        const thick = 0.0022 * @sqrt(@max(1 - (2 * v - 1) * (2 * v - 1), 0)) - 0.0004 + 0.0002 * @sin(turn * 110 + 30 * v);
        const k = on.near(at) orelse return error.NoHead;
        p.* = at + on.of.normals[k] * splat(thick - vec.dot(at - on.of.points[k], on.of.normals[k]));
    }
    return .{ .cloth = try joined(gpa, &.{ closed, try wear.turnedIn(gpa, peak, 0.0034, 23), button }), .badge = badge };
}

fn bump(x: f32, wide: f32) f32 {
    return @exp(-(x / wide) * (x / wide));
}

/// The first and last columns of a net that goes round are one.
fn welded(gpa: std.mem.Allocator, s: Surface) !Surface {
    var at: std.AutoHashMapUnmanaged([3]u32, u32) = .empty;
    const quads = try gpa.dupe([4]u32, s.quads);
    for (quads) |*q| for (q) |*k| {
        const got = try at.getOrPutValue(gpa, @bitCast(@as([3]f32, s.points[k.*])), k.*);
        k.* = got.value_ptr.*;
    };
    var out = s;
    out.quads = quads;
    return out;
}
