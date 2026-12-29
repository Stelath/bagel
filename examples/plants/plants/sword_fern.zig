//! A sword fern: a thick sheaf of narrow upright fronds, each a rib with one rank of small plain leaflets to a side.

const std = @import("std");
const plant = @import("plant");

pub const materials = .{
    .stem = @import("fern.zig").materials.stem,
    .leaf = plant.Leaf(.{ .long = 0.05, .texels = 512, .wide = 0.24, .widest = 0.25, .foot = 0.5, .tip = 0.8, .stalk = 0.02, .teeth = 10, .bite = 0.04, .veins = 9, .slant = 0.9, .curl = 0.3, .roll = -0.2, .rows = 2, .roughness = 0.5, .tones = &.{
        .{ .young = .{ 0.075, 0.170, 0.012 }, .old = .{ 0.105, 0.215, 0.016 } },
        .{ .young = .{ 0.050, 0.130, 0.010 }, .old = .{ 0.075, 0.165, 0.014 } },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    const fronds = 42;
    for (0..fronds) |i| {
        const f = @as(f32, @floatFromInt(i)) / fronds;
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const lean = 0.08 + 0.75 * f + 0.15 * p.stray(1)[0];
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const frond = try p.grow(.{ .at = out * plant.splat(0.02 + 0.05 * f) - plant.V{ 0, 0.02, 0 }, .way = out * plant.splat(@sin(lean)) + plant.up * plant.splat(@cos(lean)), .long = p.between(0.50, 0.78), .thick = .{ 0.0025, 0.0006 }, .wander = 0.12, .pull = out * plant.splat(0.5) - plant.V{ 0, 0.35 + 0.5 * f, 0 }, .steps = 9 });
        try p.wood("stem", frond);
        for (try p.along(frond, .{ .count = 40, .from = 0.12, .each = 2, .turn = 0, .start = 0, .stray = 0.05 })) |l| {
            const q = (l.t - 0.12) / 0.88;
            const face = plant.cross(l.way, l.out) * plant.splat(if (plant.cross(l.way, l.out)[1] < 0) -1 else 1);
            try p.leaf("leaf", l.at, l.lean(1.35 - 0.3 * q), face + p.stray(0.1), (0.055 * std.math.pow(f32, @max(1 - q, 0), 0.6) + 0.006) * p.between(0.9, 1.05));
        }
    }
}
