//! A tuft of a lawn: short broad blades that lean every way, and between them the round leaves of clover. `-Dage=3` is one that
//! nobody mows, and `-Dwilt` how much of it is straw.

const plant = @import("plant");

pub const materials = .{
    .blade = plant.Leaf(.{ .eaten = 0, .long = 0.12, .texels = 1024, .wide = 0.045, .widest = 0.35, .foot = 0.25, .tip = 1.1, .stalk = 0, .veins = 0.6, .slant = 0.035, .fold = 0.35, .curl = 1.1, .roll = 0, .stray = 1.2, .wave = 0, .rows = 4, .tones = &.{
        .{ .young = .{ 0.040, 0.092, 0.040 }, .old = .{ 0.054, 0.114, 0.050 }, .dry = 0 },
        .{ .young = .{ 0.033, 0.078, 0.036 }, .old = .{ 0.047, 0.100, 0.046 }, .dry = 0 },
        .{ .young = .{ 0.052, 0.096, 0.044 }, .old = .{ 0.076, 0.120, 0.060 }, .dry = 0.002, .spots = 0.2 },
    }, .fading = &.{
        .{ .young = .{ 0.115, 0.110, 0.080 }, .old = .{ 0.160, 0.150, 0.110 }, .vein = .{ 0.17, 0.16, 0.12 }, .edge = .{ 0.12, 0.10, 0.07 }, .dry = 0.002, .spots = 0.3 },
    } }),
    .clover = plant.Leaf(.{ .eaten = 0, .long = 0.022, .texels = 512, .wide = 0.9, .widest = 0.6, .foot = 0.6, .tip = 0.5, .drawn = 0, .stalk = 0.05, .veins = 8, .slant = 0.8, .fold = 0.2, .curl = 0.2, .rows = 2, .tones = &.{
        .{ .young = .{ 0.040, 0.092, 0.036 }, .old = .{ 0.048, 0.104, 0.040 }, .dry = 0 },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    const wide = 0.09;
    for (0..90) |i| {
        const f = @sqrt((@as(f32, @floatFromInt(i)) + 0.5) / 90);
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const at = out * plant.splat(wide * f) + p.stray(0.01) * plant.V{ 1, 0, 1 } - plant.V{ 0, 0.01, 0 };
        try p.leaf("blade", at, plant.up + out * plant.splat(0.5 * f) + p.stray(0.35), plant.up * plant.splat(0.5) - out + p.stray(0.3), p.between(0.06, 0.13) * p.age);
    }
    for (0..@intFromFloat(14 / p.age)) |_| {
        const stalk = try p.grow(.{ .at = p.stray(wide) * plant.V{ 1, 0, 1 }, .way = plant.up + p.stray(0.3), .long = p.between(0.03, 0.07) * @sqrt(p.age), .thick = .{ 0.0007, 0.0005 }, .steps = 2 });
        const tip = stalk.at(1);
        for (0..3) |k| {
            const turn = 2.1 * @as(f32, @floatFromInt(k)) + stalk.phase[0];
            try p.leaf("clover", tip, .{ @cos(turn), 0.25, @sin(turn) }, plant.up + p.stray(0.2), p.between(0.016, 0.026));
        }
    }
}
