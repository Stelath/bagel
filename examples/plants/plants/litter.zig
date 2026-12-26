//! Fallen leaves, a metre of them strewn over the ground and curled as they dried: bleached, brown and black ones.

const std = @import("std");
const plant = @import("plant");

pub const materials = .{
    .leaf = plant.Leaf(.{ .long = 0.06, .texels = 1024, .wide = 0.56, .widest = 0.45, .foot = 0.5, .tip = 0.8, .stalk = 0.12, .teeth = 9, .bite = 0.05, .veins = 7, .curl = 0.7, .roll = -0.35, .fold = 0.1, .wave = 0.05, .stray = 1.7, .rows = 2, .roughness = 0.45, .tones = &.{
        .{ .young = .{ 0.40, 0.33, 0.23 }, .old = .{ 0.50, 0.44, 0.34 }, .vein = .{ 0.30, 0.22, 0.13 }, .edge = .{ 0.22, 0.14, 0.07 }, .dry = 0.03, .spots = 0.4 },
        .{ .young = .{ 0.19, 0.105, 0.045 }, .old = .{ 0.27, 0.165, 0.08 }, .vein = .{ 0.14, 0.08, 0.04 }, .edge = .{ 0.09, 0.05, 0.02 }, .dry = 0.05, .spots = 0.6 },
        .{ .young = .{ 0.085, 0.048, 0.025 }, .old = .{ 0.13, 0.072, 0.036 }, .vein = .{ 0.06, 0.035, 0.02 }, .edge = .{ 0.04, 0.025, 0.014 }, .dry = 0.05, .spots = 0.6 },
        .{ .young = .{ 0.036, 0.024, 0.016 }, .old = .{ 0.06, 0.039, 0.025 }, .vein = .{ 0.03, 0.02, 0.014 }, .edge = .{ 0.02, 0.014, 0.01 }, .dry = 0.04, .spots = 0.5 },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    for (0..90) |i| {
        const turn = p.between(0, std.math.tau);
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const way = p.between(0, std.math.tau);
        const at = out * plant.splat(0.6 * @sqrt(p.random.float(f32)));
        // The later ones lie on the earlier.
        const high = 0.002 + 0.00012 * @as(f32, @floatFromInt(i));
        try p.leaf("leaf", at + plant.V{ 0, high, 0 }, .{ @cos(way), 0.12 * p.random.floatNorm(f32), @sin(way) }, plant.up + p.stray(0.25), p.between(0.022, 0.06));
    }
}
