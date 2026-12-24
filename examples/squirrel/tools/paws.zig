//! The squirrel's arm and its hand in three poses, skin and claws under a coat of separate hairs. Each lies with its
//! wrist at the origin, the fingers along x and its back up; left and right are alike.

const std = @import("std");
const layout = @import("layout");
const shapes = @import("shapes.zig");
const Mesh = @import("material").Mesh;
const V = layout.V;
const splat = layout.splat;
const unit = layout.unit;
const cross = layout.cross;
const smooth = layout.smooth;

/// How far apart the fingers spread, how the palm tips down, and how each finger's three bones bend on from there, radians.
const Pose = struct { name: []const u8, spread: f32, palm: f32, bend: [3]f32 };

pub fn make(t: shapes.Tool) !void {
    try arm(t);
    for ([_]Pose{
        .{ .name = "hand_flat", .spread = 0.42, .palm = 0.12, .bend = .{ -0.25, 0.25, 0.30 } },
        .{ .name = "hand_reach", .spread = 0.62, .palm = -0.10, .bend = .{ 0.05, 0.30, 0.35 } },
        .{ .name = "hand_grip", .spread = 0.30, .palm = 0.25, .bend = .{ 0.45, 0.65, 0.60 } },
    }) |pose| try hand(t, pose);
}

/// The columns of the fur's image: its back, its long dark hairs and its belly.
const Coat = enum { back, dark, belly };

/// One hair from `root`, which leaves the skin along `way` and is combed over to `comb` by its tip.
fn hair(t: shapes.Tool, m: *Mesh, root: V, n: V, way: V, comb: V, long: f32, wide: f32, coat: Coat) !void {
    const column: f32 = switch (coat) {
        .back => t.between(0.02, 0.48),
        .dark => t.between(0.52, 0.60),
        .belly => t.between(0.64, 0.98),
    };
    const first: u32 = @intCast(m.positions.items.len);
    // It takes the light as the coat does where it grows, more or less.
    const facing = unit(n + t.way() * splat(0.35));
    var p = root;
    const pieces = 3;
    for (0..pieces + 1) |k| {
        const f = @as(f32, @floatFromInt(k)) / pieces;
        const along = unit(way * splat(1 - f) + comb * splat(f));
        const across = unit(cross(along, n)) * splat(0.5 * wide * (1 - 0.85 * f * f));
        for ([_]f32{ -1, 1 }) |side| _ = try m.vertex(p + across * splat(side), facing, .{ column + 0.004 * side, 1 - f });
        p += along * splat(long / pieces);
    }
    for (0..pieces) |k| try m.cell("fur", first, 1, 0, @intCast(k));
}

/// Hairs in locks that share a tip, all over a limb round `from` to `to` whose radii are `radii`.
const Locks = struct { count: usize, long: [2]f32, comb: V, bald_below: f32 = -2, pale: f32 = 0 };

fn coat_(t: shapes.Tool, m: *Mesh, from: V, to: V, radii: [2]f32, l: Locks) !void {
    const way = unit(to - from);
    const side = unit(cross(way, .{ 0, 1, 0 }));
    const up = cross(side, way);
    for (0..l.count) |_| {
        const s = t.random.float(f32);
        const a = std.math.tau * t.random.float(f32);
        const lean = t.way() * splat(0.16);
        const long = std.math.lerp(l.long[0], l.long[1], s) * t.between(0.75, 1.2);
        for (0..7) |_| {
            const s1 = std.math.clamp(s + 0.0010 / layout.length(to - from) * t.random.floatNorm(f32), 0, 1);
            const r = std.math.lerp(radii[0], radii[1], s1);
            const a1 = a + 0.0008 / r * t.random.floatNorm(f32);
            const n = side * splat(@cos(a1)) + up * splat(@sin(a1));
            if (n[1] < l.bald_below) continue;
            const root = from + way * splat(s1 * layout.length(to - from)) + n * splat(r);
            // The belly's cream runs up its sides in tongues.
            const belly = n[1] < -0.30 + 0.12 * @sin(900 * s1 * layout.length(to - from)) + 0.12 * t.any() or t.random.float(f32) < l.pale;
            const dark = !belly and t.random.float(f32) < 0.07;
            const comb = unit(l.comb + n * splat(0.16) + lean);
            try hair(t, m, root, n, unit(comb + n * splat(0.75)), comb, long * @as(f32, if (dark) 1.3 else 1) * t.between(0.85, 1.1), 0.00024, if (belly) .belly else if (dark) .dark else .back);
        }
    }
}

/// From the wrist back past the elbow, for as much of it as the eye can see.
fn arm(t: shapes.Tool) !void {
    var m = t.mesh();
    const at = [_]V{ .{ 0.001, 0, 0 }, .{ -0.012, 0.0002, 0 }, .{ -0.032, 0.0008, 0 }, .{ -0.055, 0.0004, 0 }, .{ -0.085, -0.002, 0 }, .{ -0.135, -0.007, 0 } };
    const radii = [_]f32{ 0.0025, 0.0028, 0.0040, 0.0052, 0.0062, 0.0080 };
    try m.tube("hide", &at, &radii, 12, 20);
    for (at[1..], at[0 .. at.len - 1], radii[1..], radii[0 .. radii.len - 1], 1..) |a, b, ra, rb, i| {
        const f: f32 = @floatFromInt(i);
        const span = layout.length(a - b);
        // Longer up the arm.
        try coat_(t, &m, b, a, .{ rb, ra }, .{ .count = @intFromFloat(span * 1e3 * 46), .long = .{ 0.0018 + 0.0012 * f, 0.0030 + 0.0012 * f }, .comb = .{ 1, 0, 0 } });
    }
    try t.write(m, "arm");
}

fn hand(t: shapes.Tool, pose: Pose) !void {
    var m = t.mesh();
    try shapes.ball(&m, "hide", .{ 0.001, 0, 0 }, .{ 0.0032, 0.0025, 0.0030 }, @splat(0), 0);
    for (0..4) |i| {
        const k = (@as(f32, @floatFromInt(i)) - 1.5) / 1.5;
        const palm: V = .{ @cos(pose.palm), -@sin(pose.palm), 0 };
        const knuckle = palm * splat(0.0118 - 0.0012 * k * k) + V{ 0, 0.0004, 0.0041 * k };
        const yaw = k * pose.spread;
        var points: [5]V = .{ .{ 0, 0, 0.0014 * k }, knuckle, undefined, undefined, undefined };
        var pitch = pose.palm;
        for ([_]f32{ 0.0049, 0.0037, 0.0027 }, pose.bend, 2..) |long, bend, j| {
            pitch += bend;
            points[j] = points[j - 1] + V{ @cos(pitch) * @cos(yaw), -@sin(pitch), @cos(pitch) * @sin(yaw) } * splat(long * (1 - 0.12 * k * k));
        }
        const radii = [_]f32{ 0.0019, 0.0018, 0.0014, 0.0012, 0.0010 };
        // Rounded at the joints.
        var round: [17]V = undefined;
        var thick: [17]f32 = undefined;
        for (&round, &thick, 0..) |*p, *r, s| {
            const at: usize = @min(s / 4, 3);
            const f = @as(f32, @floatFromInt(s)) / 4 - @as(f32, @floatFromInt(at));
            const a = points[at -| 1];
            const b = points[at];
            const c = points[at + 1];
            const d = points[@min(at + 2, 4)];
            p.* = (b * splat(2) + (c - a) * splat(f) + (a * splat(2) - b * splat(5) + c * splat(4) - d) * splat(f * f) + (b * splat(3) - a - c * splat(3) + d) * splat(f * f * f)) * splat(0.5);
            // A joint is thicker than the bones it joins.
            r.* = std.math.lerp(radii[at], radii[at + 1], f) * (1 - 0.10 * @sin(std.math.pi * f));
        }
        try m.tube("hide", &round, &thick, 9, 20);
        const down: V = .{ -@sin(pitch) * @cos(yaw), -@cos(pitch), -@sin(pitch) * @sin(yaw) };
        try shapes.ball(&m, "hide", points[4], splat(0.00115), @splat(0), 0);
        try shapes.ball(&m, "hide", points[4] + down * splat(0.0006) - (points[4] - points[3]) * splat(0.3), .{ 0.0014, 0.0011, 0.0011 }, @splat(0), 0);
        try shapes.ball(&m, "hide", points[1] + V{ -0.0005, -0.0014, 0 }, .{ 0.0019, 0.0013, 0.0016 }, @splat(0), 0);
        // A hooked claw, from the top of the finger's end.
        var claw: [7]V = undefined;
        var sharp: [7]f32 = undefined;
        var p = points[4] - down * splat(0.0003);
        for (&claw, &sharp, 0..) |*q, *r, s| {
            const f = @as(f32, @floatFromInt(s)) / 6;
            q.* = p;
            r.* = 0.00062 * (1 - f) + 0.00004;
            const turn = pitch - 0.25 + 1.35 * f;
            p += V{ @cos(turn) * @cos(yaw), -@sin(turn), @cos(turn) * @sin(yaw) } * splat(0.0009);
        }
        const first = m.uvs.items.len;
        try m.tube("claw", &claw, &sharp, 7, 1);
        for (m.uvs.items[first..], 0..) |*uv, s| uv[1] = 1 - @as(f32, @floatFromInt(s / 8)) / 6;
        // Short hair on its back, thinner towards the claws.
        for (points[1..4], points[0..3], radii[1..4], radii[0..3], [_]usize{ 420, 190, 130 }, 0..) |to, from, a, b, count, j| {
            const short = 0.0023 - 0.0004 * @as(f32, @floatFromInt(j));
            try coat_(t, &m, from, to, .{ b, a }, .{ .count = count, .long = .{ short, short }, .comb = unit(to - from), .bald_below = -0.15, .pale = 0.35 + 0.15 * @as(f32, @floatFromInt(j)) });
        }
    }
    try t.write(m, pose.name);
}
