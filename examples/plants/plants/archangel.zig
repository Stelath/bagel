//! Archangel, the low green of a wood's floor in winter too: a patch half a metre across of short shoots with toothed leaves in
//! pairs. A carpet is many of them.

const std = @import("std");
const plant = @import("plant");

pub const materials = .{
    .stem = plant.Bark(.{ .size = .{ 0.05, 0.1 }, .texels = 256, .ridge = .{ 0.003, 0.03 }, .deep = 0.0002, .plate = .{ 0.003, 0.01 }, .lift = 0.0001, .furrow = .{ 0.045, 0.050, 0.014 }, .side = .{ 0.085, 0.095, 0.026 }, .crest = .{ 0.12, 0.13, 0.04 }, .algae = 0, .lichen = 0 }),
    .leaf = plant.Leaf(.{ .long = 0.05, .texels = 1024, .wide = 0.68, .widest = 0.34, .foot = 0.38, .tip = 0.86, .stalk = 0.14, .teeth = 8, .bite = 0.13, .veins = 5, .slant = 0.8, .curl = 0.55, .fold = 0.12, .wave = 0.03, .rows = 2, .tones = &.{
        .{ .young = .{ 0.036, 0.082, 0.034 }, .old = .{ 0.060, 0.118, 0.044 }, .vein = .{ 0.095, 0.136, 0.088 } },
        .{ .young = .{ 0.048, 0.094, 0.030 }, .old = .{ 0.080, 0.134, 0.044 }, .vein = .{ 0.110, 0.149, 0.088 } },
        .{ .young = .{ 0.024, 0.062, 0.034 }, .old = .{ 0.042, 0.090, 0.043 }, .vein = .{ 0.081, 0.118, 0.088 }, .spots = 0.15 },
    }, .fading = &.{
        .{ .young = .{ 0.20, 0.25, 0.025 }, .old = .{ 0.33, 0.33, 0.030 }, .vein = .{ 0.17, 0.24, 0.05 }, .dry = 0.03, .spots = 0.3 },
        .{ .young = .{ 0.13, 0.080, 0.032 }, .old = .{ 0.19, 0.115, 0.045 }, .vein = .{ 0.10, 0.065, 0.03 }, .edge = .{ 0.07, 0.04, 0.02 }, .dry = 0.08, .spots = 0.6 },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    const shoots = 34;
    for (0..shoots) |i| {
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const at = out * plant.splat(0.27 * @sqrt((@as(f32, @floatFromInt(i)) + 0.5) / shoots)) + p.stray(0.02) * plant.V{ 1, 0, 1 };
        const shoot = try p.grow(.{ .at = at - plant.V{ 0, 0.015, 0 }, .way = plant.up + out * plant.splat(0.3) + p.stray(0.25), .long = p.between(0.025, 0.075) * p.age + 0.015, .thick = .{ 0.0011, 0.0007 }, .wander = 0.3, .steps = 3 });
        try p.wood("stem", shoot);
        // Each pair stands across the one below it, the largest at the foot.
        for (try p.along(shoot, .{ .count = 3, .from = 0.45, .each = 2, .turn = 0.5 * std.math.pi })) |l|
            try p.leaf("leaf", l.at, l.lean(1.35 - 0.4 * l.t), plant.up + p.stray(0.25), p.between(0.036, 0.062) * (1.25 - 0.4 * l.t));
    }
}
