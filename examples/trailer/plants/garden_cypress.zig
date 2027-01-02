const plant = @import("plant");
const V = plant.V;

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.12, 0.24 }, .texels = 1024, .ridge = .{ 0.006, 0.05 }, .deep = 0.0010, .plate = .{ 0.012, 0.006 }, .lift = 0.0005, .furrow = .{ 0.026, 0.016, 0.011 }, .side = .{ 0.075, 0.046, 0.032 }, .crest = .{ 0.125, 0.088, 0.066 }, .algae = 0.1, .lichen = 0.15 }),
    .spray = plant.Leaf(.{ .long = 0.055, .texels = 1024, .wide = 0.42, .widest = 0.35, .foot = 0.7, .tip = 0.8, .stalk = 0.06, .needles = 60, .needle = 0.016, .shoots = 9, .slant = 0.75, .curl = 0.55, .roll = -0.15, .fold = 0.05, .wave = 0.03, .rows = 2, .across = 1, .roughness = 0.5, .tones = &.{
        .{ .young = .{ 0.030, 0.074, 0.018 }, .old = .{ 0.042, 0.092, 0.022 }, .vein = .{ 0.060, 0.070, 0.024 } },
        .{ .young = .{ 0.022, 0.056, 0.015 }, .old = .{ 0.032, 0.072, 0.019 }, .vein = .{ 0.055, 0.055, 0.022 } },
        .{ .young = .{ 0.048, 0.104, 0.020 }, .old = .{ 0.066, 0.128, 0.026 }, .vein = .{ 0.070, 0.090, 0.028 } },
        .{ .young = .{ 0.026, 0.064, 0.016 }, .old = .{ 0.037, 0.082, 0.020 }, .vein = .{ 0.058, 0.062, 0.023 } },
        .{ .young = .{ 0.038, 0.088, 0.019 }, .old = .{ 0.054, 0.110, 0.024 }, .vein = .{ 0.065, 0.080, 0.026 } },
        .{ .young = .{ 0.028, 0.066, 0.020 }, .old = .{ 0.039, 0.084, 0.025 }, .vein = .{ 0.060, 0.065, 0.026 } },
        .{ .young = .{ 0.120, 0.066, 0.028 }, .old = .{ 0.170, 0.096, 0.040 }, .vein = .{ 0.110, 0.060, 0.030 } },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    for ([_]V{ .{ -0.02, 1, 0.01 }, .{ 0.30, 1, -0.08 } }, [_][2]f32{ .{ 0.0140, 0.95 }, .{ 0.0085, 0.80 } }, 0..) |way, size, k| {
        const stem = try p.grow(.{ .at = .{ 0.010 * @as(f32, @floatFromInt(k)), -0.03, 0 }, .way = way, .long = size[1], .thick = .{ size[0], 0.0022 }, .wander = 0.10, .pull = .{ 0, 0.5, 0 }, .steps = 12, .gnarl = 0.05 });
        try p.wood("bark", stem);
        for (try p.along(stem, .{ .count = 54, .from = 0.30, .stray = 0.5 })) |b| {
            const limb = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t == 1) 0 else p.between(1.0, 1.35)), .long = (0.26 - 0.17 * b.t) * p.between(0.75, 1.15), .thick = .{ 0.0032 - 0.0018 * b.t, 0.0006 }, .wander = 0.25, .pull = .{ 0, -0.45, 0 }, .steps = 5 });
            try p.wood("bark", limb);
            for (try p.along(limb, .{ .count = 26, .from = 0.10, .turn = 2.9, .stray = 0.4 })) |l| {
                const hang = plant.unit(l.lean(if (l.t == 1) 0.1 else 0.75) - V{ 0, p.between(0.1, 0.55), 0 });
                try p.leaf("spray", l.at, hang, plant.up + p.stray(0.45), p.between(0.030, 0.068));
            }
        }
    }
}
