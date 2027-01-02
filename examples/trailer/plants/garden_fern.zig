const std = @import("std");
const plant = @import("plant");

pub const materials = .{
    .stem = plant.Bark(.{ .size = .{ 0.1, 0.2 }, .texels = 256, .ridge = .{ 0.005, 0.05 }, .deep = 0.0003, .plate = .{ 0.004, 0.012 }, .lift = 0.0002, .furrow = .{ 0.07, 0.065, 0.016 }, .side = .{ 0.13, 0.15, 0.030 }, .crest = .{ 0.17, 0.20, 0.045 }, .algae = 0, .lichen = 0 }),
    .leaf = plant.Leaf(.{ .long = 0.03, .texels = 512, .wide = 0.30, .widest = 0.25, .foot = 0.4, .tip = 0.65, .stalk = 0.02, .teeth = 12, .bite = 0.05, .veins = 9, .slant = 0.9, .curl = 0.25, .roll = -0.15, .rows = 2, .roughness = 0.5, .tones = &.{
        .{ .young = .{ 0.110, 0.215, 0.014 }, .old = .{ 0.150, 0.270, 0.020 } },
        .{ .young = .{ 0.070, 0.160, 0.012 }, .old = .{ 0.100, 0.200, 0.017 } },
        .{ .young = .{ 0.160, 0.240, 0.016 }, .old = .{ 0.210, 0.290, 0.024 }, .edge = .{ 0.22, 0.17, 0.03 }, .dry = 0.02 },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    const fronds = 110;
    for (0..fronds) |i| {
        const f = @as(f32, @floatFromInt(i)) / fronds;
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const lean = 0.04 + 0.62 * f + 0.12 * p.stray(1)[0];
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const frond = try p.grow(.{ .at = out * plant.splat(0.01 + 0.07 * @sqrt(f)) - plant.V{ 0, 0.02, 0 }, .way = out * plant.splat(@sin(lean)) + plant.up * plant.splat(@cos(lean)), .long = p.between(0.36, 0.60) * (1.05 - 0.35 * f), .thick = .{ 0.0016, 0.0005 }, .wander = 0.14, .pull = out * plant.splat(0.45) - plant.V{ 0, 0.05 + 0.60 * f, 0 }, .steps = 9 });
        try p.wood("stem", frond);
        for (try p.along(frond, .{ .count = 48, .from = 0.10, .each = 2, .turn = 0, .start = 0, .stray = 0.05 })) |l| {
            const q = (l.t - 0.10) / 0.90;
            const face = plant.cross(l.way, l.out) * plant.splat(if (plant.cross(l.way, l.out)[1] < 0) -1 else 1);
            try p.leaf("leaf", l.at, l.lean(1.35 - 0.3 * q), face + p.stray(0.12), (0.031 * std.math.pow(f32, @max(1 - q, 0), 0.55) + 0.004) * @min(0.55 + 4 * q, 1) * p.between(0.9, 1.06));
        }
    }
}
