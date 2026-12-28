//! Ivy that has nothing to climb: runners over a wood's floor and among its litter, a metre and a half across, their leaves
//! held flat to the light on upright stalks.

const std = @import("std");
const plant = @import("plant");
const ivy = @import("ivy.zig").materials;

pub const materials = .{ .vine = ivy.vine, .ivy = ivy.ivy };

pub fn make(p: *plant.Plant) !void {
    for (0..9) |i| {
        const turn = plant.golden * @as(f32, @floatFromInt(i)) + p.between(-0.3, 0.3);
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const runner = try p.grow(.{ .at = out * plant.splat(p.between(0, 0.25)), .way = out, .long = p.between(0.45, 0.85) * p.age, .thick = .{ 0.0024, 0.0009 }, .wander = 0.8, .steps = 9 });
        // It lies on the ground, over what else lies there.
        for (runner.points) |*q| q.*[1] = 0.004 + 0.3 * @abs(q.*[1]);
        try p.wood("vine", runner);
        for (try p.along(runner, .{ .count = 21, .from = 0.04, .turn = std.math.pi, .start = 0.5 * std.math.pi, .stray = 0.5 })) |l| {
            const way = plant.V{ l.out[0], 0, l.out[2] } + l.way * plant.splat(0.5) + plant.V{ 0, p.between(0.5, 1.3), 0 };
            const stalk = try p.grow(.{ .at = l.at, .way = way, .long = p.between(0.02, 0.06), .thick = .{ 0.0008, 0.0006 }, .pull = .{ 0, 0.4, 0 }, .steps = 2 });
            try p.wood("vine", stalk);
            // The oldest leaves, at the foot, are the largest.
            try p.leaf("ivy", stalk.points[stalk.points.len - 1], way * plant.V{ 1, 0.15, 1 } + p.stray(0.2), plant.up + p.stray(0.22), p.between(0.035, 0.07) * (1.25 - 0.5 * l.t));
        }
    }
}
