//! Crowberry heath, the low cover of a windy mountain side: a mat most of a metre across and a hand high of sprawling stems, thick with
//! fine needled shoots that turn up to the light. A slope is many of them, `-Dwilt` for how much of one has gone to rust.

const plant = @import("plant");

pub const materials = .{
    .stem = plant.Bark(.{ .size = .{ 0.05, 0.1 }, .texels = 256, .ridge = .{ 0.003, 0.03 }, .deep = 0.0002, .plate = .{ 0.003, 0.01 }, .lift = 0.0001, .furrow = .{ 0.030, 0.017, 0.011 }, .side = .{ 0.075, 0.038, 0.022 }, .crest = .{ 0.125, 0.080, 0.052 }, .algae = 0, .lichen = 0.1 }),
    // Needles half a centimetre long, thick and rolled, so against the sun they are dark.
    .shoot = plant.Leaf(.{ .long = 0.04, .texels = 512, .wide = 0.24, .widest = 0.5, .foot = 0.3, .tip = 0.4, .stalk = 0.04, .needles = 20, .needle = 0.026, .slant = 0.95, .curl = 0.35, .roll = 0, .fold = 0, .wave = 0, .rows = 2, .across = 1, .roughness = 0.55, .tones = &.{
        .{ .young = .{ 0.072, 0.096, 0.017 }, .old = .{ 0.046, 0.064, 0.014 }, .vein = .{ 0.110, 0.045, 0.022 } },
        .{ .young = .{ 0.104, 0.116, 0.021 }, .old = .{ 0.068, 0.078, 0.017 }, .vein = .{ 0.120, 0.055, 0.025 } },
        .{ .young = .{ 0.050, 0.070, 0.017 }, .old = .{ 0.032, 0.046, 0.014 }, .vein = .{ 0.090, 0.040, 0.022 } },
    }, .fading = &.{
        .{ .young = .{ 0.125, 0.086, 0.021 }, .old = .{ 0.092, 0.058, 0.017 }, .vein = .{ 0.110, 0.045, 0.022 } },
        .{ .young = .{ 0.150, 0.066, 0.019 }, .old = .{ 0.105, 0.044, 0.015 }, .vein = .{ 0.100, 0.042, 0.022 } },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    const stems = 130;
    for (0..stems) |i| {
        const from = @sqrt((@as(f32, @floatFromInt(i)) + 0.5) / stems);
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const at = out * plant.splat(0.36 * from) + p.stray(0.03) * plant.V{ 1, 0, 1 };
        // The wind keeps it low, and lowest at its rim.
        const stem = try p.grow(.{ .at = at - plant.V{ 0, 0.02, 0 }, .way = plant.up * plant.splat(0.75 - 0.5 * from) + out * plant.splat(0.5) + p.stray(0.45), .long = p.between(0.09, 0.17) * p.age, .thick = .{ 0.0020, 0.0009 }, .wander = 0.8, .pull = .{ 0, 0.5, 0 }, .steps = 3 });
        try p.wood("stem", stem);
        // They crowd towards its end, and each turns up to the light.
        for (try p.along(stem, .{ .count = 24, .from = 0.2, .stray = 0.6 })) |s|
            try p.leaf("shoot", s.at, s.lean(if (s.t == 1) 0.1 else p.between(0.5, 1.1)) + plant.V{ 0, 0.4, 0 }, s.out + p.stray(0.6), p.between(0.026, 0.055) * p.age);
    }
}
