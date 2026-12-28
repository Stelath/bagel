//! A tuft of meadow grass, some of it dry, with a few heads of seed. `-Dwilt=1` is last year's, bleached and laid over,
//! and `-Dage=2` how it grows in shade: loose, thin and limp.

const plant = @import("plant");

pub const materials = .{
    .stem = plant.Bark(.{ .size = .{ 0.1, 0.2 }, .texels = 256, .ridge = .{ 0.004, 0.06 }, .deep = 0.0001, .plate = .{ 0.004, 0.02 }, .lift = 0.0001, .furrow = .{ 0.13, 0.14, 0.05 }, .side = .{ 0.19, 0.19, 0.075 }, .crest = .{ 0.25, 0.23, 0.10 }, .algae = 0, .lichen = 0 }),
    .blade = plant.Leaf(.{ .eaten = 0, .long = 0.3, .texels = 1024, .wide = 0.022, .widest = 0.3, .foot = 0.25, .tip = 1.1, .stalk = 0, .veins = 0.6, .slant = 0.035, .fold = 0.35, .curl = 1.5, .roll = 0, .stray = 1.3, .wave = 0, .rows = 6, .tones = &.{
        .{ .young = .{ 0.060, 0.110, 0.018 }, .old = .{ 0.095, 0.155, 0.028 }, .dry = 0 },
        .{ .young = .{ 0.050, 0.095, 0.018 }, .old = .{ 0.080, 0.130, 0.026 }, .dry = 0 },
        .{ .young = .{ 0.066, 0.104, 0.022 }, .old = .{ 0.125, 0.148, 0.042 }, .dry = 0.002, .spots = 0.2 },
        .{ .young = .{ 0.110, 0.095, 0.050 }, .old = .{ 0.160, 0.138, 0.078 }, .vein = .{ 0.18, 0.155, 0.095 }, .edge = .{ 0.14, 0.10, 0.052 }, .dry = 0.002, .spots = 0.3 },
    }, .fading = &.{
        .{ .young = .{ 0.078, 0.066, 0.050 }, .old = .{ 0.120, 0.103, 0.080 }, .vein = .{ 0.128, 0.110, 0.090 }, .edge = .{ 0.068, 0.052, 0.040 }, .dry = 0.002, .spots = 0.4 },
        .{ .young = .{ 0.052, 0.042, 0.032 }, .old = .{ 0.086, 0.071, 0.057 }, .vein = .{ 0.090, 0.075, 0.062 }, .edge = .{ 0.044, 0.033, 0.026 }, .dry = 0.002, .spots = 0.5 },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    const blades: u32 = @intFromFloat(150 / p.age);
    for (0..blades) |i| {
        const f = @sqrt(@as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(blades)));
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const at = out * plant.splat(0.07 * p.age * p.age * f) + p.stray(0.006 * p.age * p.age) * plant.V{ 1, 0, 1 };
        const way = plant.up + out * plant.splat(0.75 * f + 0.9 * p.wilt) + p.stray(0.14 * p.age * p.age + 0.25 * p.wilt);
        try p.leaf("blade", at - plant.V{ 0, 0.01, 0 }, way, plant.up * plant.splat(0.5) - out + p.stray(0.3), p.between(0.2, 0.46));
    }
    // Its heads do not outlast the winter.
    for (0..@intFromFloat(7 * (1 - p.wilt))) |_| {
        const culm = try p.grow(.{ .at = p.stray(0.025) * plant.V{ 1, 0, 1 }, .way = plant.up + p.stray(0.16), .long = p.between(0.45, 0.7), .thick = .{ 0.0011, 0.0005 }, .wander = 0.12, .pull = .{ 0, -0.15, 0 }, .steps = 6 });
        try p.wood("stem", culm);
        for (try p.along(culm, .{ .count = 34, .from = 0.78, .turn = 2.2 })) |s| {
            const seed = try p.grow(.{ .at = s.at, .way = s.lean(0.45), .long = p.between(0.006, 0.013) * (1.4 - s.t), .thick = .{ 0.0012, 0.0004 }, .steps = 2 });
            try p.wood("stem", seed);
        }
    }
}
