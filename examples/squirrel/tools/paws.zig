//! The squirrel's arm and its hand in three poses, skin and claws under a coat of separate hairs, after `geo_paw.py` of
//! the film (README.md). Each lies with its wrist at the origin, the fingers along x and its back up; left and right are
//! alike.

const std = @import("std");
const layout = @import("layout");
const Tool = @import("shapes.zig").Tool;
const Mesh = @import("material").Mesh;
const V = layout.V;
const splat = layout.splat;
const unit = layout.unit;
const cross = layout.cross;
const dot = layout.dot;
const smooth = layout.smooth;

const mm = 1e-3;

/// How far each finger's three bones dip, radians, and how wide the fingers spread, against a hand at rest.
const Pose = struct { name: []const u8, spread: f32, dip: [3]f32 };

pub fn make(t: Tool) !void {
    try arm(t);
    for ([_]Pose{
        .{ .name = "hand_flat", .spread = 1.05, .dip = .{ 0.20, 0.50, 0.75 } },
        .{ .name = "hand_reach", .spread = 1.25, .dip = .{ 0.30, 0.80, 1.15 } },
        .{ .name = "hand_grip", .spread = 0.9, .dip = .{ 0.45, 1.05, 1.60 } },
    }) |pose| try hand(t, pose);
}

/// Where its four knuckles are and how long the bones past them, millimetres.
const knuckles = [4]V{ .{ 11.4, 0.9, -4.1 }, .{ 12.6, 1.25, -1.35 }, .{ 12.3, 1.2, 1.5 }, .{ 10.6, 0.7, 4.1 } };
const spread = [4]f32{ -0.227, -0.061, 0.087, 0.297 };
const bones = [4][3]f32{ .{ 4.9, 3.7, 2.7 }, .{ 5.7, 4.4, 2.9 }, .{ 5.8, 4.5, 2.9 }, .{ 4.7, 3.5, 2.6 } };

fn bone(p: V, a: V, b: V, ra: f32, rb: f32) f32 {
    const f = std.math.clamp(dot(p - a, b - a) / dot(b - a, b - a), 0, 1);
    return layout.length(p - a - (b - a) * splat(f)) - std.math.lerp(ra, rb, f);
}
fn join(a: f32, b: f32, k: f32) f32 {
    const h = std.math.clamp(0.5 + 0.5 * (b - a) / k, 0, 1);
    return b + (a - b) * h - k * h * (1 - h);
}

/// Millimetres from `p` to the skin of arm and palm, below 0 inside.
fn skin(p: V) f32 {
    const back = std.math.clamp(-p[0] / 50, 0, 2.6);
    var d = layout.length(p - V{ @min(p[0], 0), 0, 0 }) - (2.85 + 1.55 * @min(back, 1) + 1.3 * @max(back - 1, 0) + 0.75 * square(@sin(std.math.pi * std.math.clamp(1.5 * (1 - back), 0, 1))));
    if (p[0] < -8) return d;
    var palm: f32 = 1e3;
    for (knuckles) |k| palm = join(palm, bone(p, .{ 1, 0.1, 0.3 * k[2] }, k, 2.2, 1.75), 1.6);
    d = join(d, palm, 4.2);
    // The thumb's stump and the pads of the palm.
    for ([_][4]f32{ .{ 3.0, -0.7, -3.6, 1.35 }, .{ 5.2, -0.9, -4.7, 1.05 }, .{ 3.2, -1.9, -2.1, 1.75 }, .{ 3.0, -1.9, 2.2, 1.85 }, .{ 10.4, -1.25, -3.1, 1.55 }, .{ 11.4, -1.2, 0, 1.7 }, .{ 10.0, -1.25, 3.0, 1.55 } }) |b| d = join(d, layout.length(p - V{ b[0], b[1], b[2] }) - b[3], 0.7);
    return d;
}
fn square(a: f32) f32 {
    return a * a;
}

fn off(p: V) V {
    const e = 0.05;
    return unit(.{ skin(p + V{ e, 0, 0 }) - skin(p - V{ e, 0, 0 }), skin(p + V{ 0, e, 0 }) - skin(p - V{ 0, e, 0 }), skin(p + V{ 0, 0, e }) - skin(p - V{ 0, 0, e }) });
}

/// The skin `turn` round from its back, `x` millimetres along.
fn at(x: f32, turn: f32) V {
    const way: V = .{ 0, @cos(turn), @sin(turn) };
    var p: V = .{ x, 0, 0 };
    for (0..24) |_| p += way * splat(@max(-0.8 * skin(p), 0));
    return p;
}

/// The skin itself between two places along it, a ring every `step` millimetres.
fn body(m: *Mesh, from: f32, to: f32, step: f32) !void {
    const sides = 40;
    const rows: u32 = @intFromFloat((to - from) / step);
    const first: u32 = @intCast(m.positions.items.len);
    for (0..rows + 1) |j| for (0..sides + 1) |i| {
        const p = at(to - step * @as(f32, @floatFromInt(j)), Mesh.around(i, sides));
        _ = try m.vertex(p * splat(mm), off(p), .{ p[0] / 20, @as(f32, @floatFromInt(i)) / sides });
    };
    for (0..rows) |j| for (0..sides) |i| try m.cell("hide", first, sides, @intCast(i), @intCast(j));
}

/// The columns of the fur's image: the arm's, its long dark hairs, the hand's and the belly's.
const Coat = enum { back, dark, hand, belly };

/// Hairs about `root` that share a tip, millimetres: combed along `way`, `long`, each with skin that `Skin` gives.
fn lock(t: Tool, m: *Mesh, root: V, way: V, count: usize, reach: f32, coat: ?Coat) !void {
    const share = t.gauss(0.24);
    const hue = t.random.float(f32);
    const x = root[0];
    const together = 0.72 * smooth(10, 2, x);
    for (0..count) |_| {
        var p = root + t.gauss(reach);
        // Back onto the skin.
        const n = off(p);
        p -= n * splat(skin(p));
        const guard = t.random.float(f32) < 0.07;
        const long = (1.1 + 1.6 * smooth(14, 6, x) + 2.3 * smooth(4, -9, x) + 2.8 * smooth(-4, -34, x) + 1.5 * smooth(-36, -60, x)) * t.between(0.62, 1.15) * @as(f32, if (guard) 1.42 else 1);
        const lift = (0.17 + 0.22 * smooth(3, -22, x)) * t.between(0.7, 1.3) * @as(f32, if (guard) 1.3 else 1);
        var along = unit(way - n * splat(dot(way, n)) + t.gauss(0.13));
        along = unit(along - n * splat(dot(along, n)));
        // The belly's cream runs up its sides in tongues.
        const under = n[1] < -0.45 + 0.3 * (hue - 0.5) + 0.1 * t.any();
        const kind = coat orelse if (guard and t.random.boolean()) Coat.dark else if (under) Coat.belly else if (x > -1 + 3 * t.any()) Coat.hand else .back;
        const pull = if (guard) splat(0) else (root - p - n * splat(dot(root - p, n))) * splat(together);
        try hair(t, m, p, n, along, share + t.gauss(0.1), pull, long, lift, kind, 0.62 * t.random.float(f32) + 0.38 * hue);
    }
}

fn hair(t: Tool, m: *Mesh, p: V, n: V, along: V, stray: V, pull: V, long: f32, lift: f32, coat: Coat, hue: f32) !void {
    const column: f32 = switch (coat) {
        .back => 0.02 + 0.36 * hue,
        .dark => 0.42 + 0.06 * hue,
        .hand => 0.52 + 0.20 * hue,
        .belly => 0.77 + 0.21 * hue,
    };
    const first: u32 = @intCast(m.positions.items.len);
    // It takes the light as the coat does where it grows, more or less.
    const facing = unit(n + along * splat(0.3) + t.gauss(0.22));
    const across = unit(cross(along, n));
    const wide: f32 = if (long < 2) 0.034 else 0.043;
    const steps = [_]f32{ 0, 0.3, 0.65, 1 };
    for (steps) |s| {
        const q = p + (along * splat(s) + n * splat(lift * s * (1.55 - 0.75 * s)) + stray * splat(0.55 * s * s)) * splat(long) + pull * splat(std.math.pow(f32, s, 1.3));
        for ([_]f32{ -1, 1 }) |side| _ = try m.vertex((q + across * splat(side * wide * (1 - 0.8 * s * s))) * splat(mm), facing, .{ column + 0.004 * side, 1 - s });
    }
    for (0..steps.len - 1) |k| try m.cell("fur", first, 1, 0, @intCast(k));
}

/// From the wrist back past the elbow, for as much of it as the eye can see.
fn arm(t: Tool) !void {
    var m = t.mesh();
    try body(&m, -118, 1, 1.5);
    for (0..3100) |_| {
        // Denser to the hand, which the eye sees the most of.
        const x = 1 - 116 * std.math.pow(f32, t.random.float(f32), 1.25);
        try lock(t, &m, at(x, t.between(0, std.math.tau)), .{ 1, 0, 0 }, 24, 0.42, null);
    }
    try t.write(m, "arm");
}

fn hand(t: Tool, pose: Pose) !void {
    var m = t.mesh();
    try body(&m, -3, 14.6, 0.4);
    for (0..560) |_| {
        const p = at(t.between(-2, 13.5), t.between(0, std.math.tau));
        if (p[0] > 2 and off(p)[1] < -0.2) continue;
        try lock(t, &m, p, .{ 1, 0, 0 }, 22, 0.36, null);
    }
    for (knuckles, spread, bones) |knuckle, turn0, lengths| {
        const turn = turn0 * pose.spread;
        const out: V = .{ @cos(turn), 0, @sin(turn) };
        var joints: [5]V = .{ knuckle - out * splat(2.5), knuckle, undefined, undefined, undefined };
        for (lengths, pose.dip, 2..) |long, dip, j| joints[j] = joints[j - 1] + (out * splat(@cos(dip)) - V{ 0, @sin(dip), 0 }) * splat(long);
        const radii = [_]f32{ 1.5, 1.55, 1.33, 1.16, 1.0 };
        var points: [25]V = undefined;
        var thick: [25]f32 = undefined;
        for (&points, &thick, 0..) |*p, *r, k| {
            const j: usize = @min(k / 6, 3);
            const f = @as(f32, @floatFromInt(k)) / 6 - @as(f32, @floatFromInt(j));
            p.* = curve(joints[j -| 1], joints[j], joints[j + 1], joints[@min(j + 2, 4)], f) * splat(mm);
            // A joint is thicker than the bones it joins.
            r.* = (std.math.lerp(radii[j], radii[j + 1], f) - 0.10 * (1 - @cos(std.math.tau * f)) * 0.5) * mm;
        }
        try m.tube("hide", &points, &thick, 14, 50);
        const last = pose.dip[2];
        const way = out * splat(@cos(last)) - V{ 0, @sin(last), 0 };
        const up = out * splat(@sin(last)) + V{ 0, @cos(last), 0 };
        const ball = @import("plants.zig").ball;
        try ball(&m, "hide", joints[4] * splat(mm), splat(1.0 * mm), @splat(0), 0, 9, 14);
        try ball(&m, "hide", (joints[4] - way * splat(0.7) - up * splat(0.62)) * splat(mm), splat(1.15 * mm), @splat(0), 0, 9, 14);
        try claw(&m, joints[4], way, up, 1.05 * lengths[1] + 1.8);
        // Short hairs down its back, to the claw.
        for (0..150) |_| {
            const s = t.between(0.04, 0.97) * 24;
            const k: usize = @intFromFloat(s);
            const along = unit(points[@min(k + 1, 24)] - points[k -| 1]);
            const side = unit(cross(along, .{ 0, 1, 0 }));
            const a = 1.5 * t.any();
            const n = unit(cross(side, along) * splat(@cos(a)) + side * splat(@sin(a)));
            const p = points[k] / splat(mm) + n * splat(thick[k] / mm);
            const hue = t.random.float(f32);
            for (0..14) |_| try hair(t, &m, p + side * splat(t.random.floatNorm(f32) * 0.2) + along * splat(t.random.floatNorm(f32) * 0.3), n, unit(along + t.gauss(0.12)), t.gauss(0.2), @splat(0), t.between(1.0, 1.9), t.between(0.12, 0.3), .hand, hue);
        }
    }
    try t.write(m, pose.name);
}

fn curve(a: V, b: V, c: V, d: V, f: f32) V {
    return (b * splat(2) + (c - a) * splat(f) + (a * splat(2) - b * splat(5) + c * splat(4) - d) * splat(f * f) + (b * splat(3) - a - c * splat(3) + d) * splat(f * f * f)) * splat(0.5);
}

/// A hook, flat from side to side, from the top of a finger's end, `long` millimetres.
fn claw(m: *Mesh, tip: V, way: V, up: V, long: f32) !void {
    const rows = 14;
    const sides = 10;
    const side = cross(way, up);
    var p = tip + up * splat(0.38) - way * splat(0.9);
    const first: u32 = @intCast(m.positions.items.len);
    for (0..rows + 1) |j| {
        const s = @as(f32, @floatFromInt(j)) / rows;
        const turn = std.math.degreesToRadians(18 - 108 * s);
        const along = way * splat(@cos(turn)) + up * splat(@sin(turn));
        const over = up * splat(@cos(turn)) - way * splat(@sin(turn));
        const r = std.math.pow(f32, 1 - s, 0.72) + 0.02;
        for (0..sides + 1) |i| {
            const a = Mesh.around(i, sides);
            const n = side * splat(@cos(a) / 0.52) - over * splat(@sin(a) / 0.95);
            _ = try m.vertex((p + side * splat(0.52 * r * @cos(a)) - over * splat(0.95 * r * @sin(a))) * splat(mm), n, .{ @as(f32, @floatFromInt(i)) / sides, 1 - s });
        }
        p += along * splat(long / rows);
    }
    for (0..rows) |j| for (0..sides) |i| {
        const a = first + @as(u32, @intCast(j * (sides + 1) + i));
        try m.triangle("claw", .{ a, a + 1, a + sides + 2 });
        try m.triangle("claw", .{ a, a + sides + 2, a + sides + 1 });
    };
}
