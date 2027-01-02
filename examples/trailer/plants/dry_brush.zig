const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.4, 0.8 }, .texels = 1024, .ridge = .{ 0.010, 0.10 }, .deep = 0.001, .plate = .{ 0.01, 0.05 }, .lift = 0.001, .furrow = .{ 0.135, 0.112, 0.082 }, .side = .{ 0.310, 0.268, 0.200 }, .crest = .{ 0.430, 0.380, 0.290 } }),
    .leaf = plant.Leaf(.{ .long = 0.02, .texels = 512, .wide = 0.26, .widest = 0.6, .foot = 0.9, .tip = 0.8, .stalk = 0.05, .teeth = 0, .veins = 1, .curl = 0.5, .roll = 0.5, .roughness = 0.95, .through = .{ 0.30, 0.27, 0.17 }, .tones = &.{
        .{ .young = .{ 0.245, 0.215, 0.115 }, .old = .{ 0.320, 0.275, 0.155 }, .vein = .{ 0.33, 0.29, 0.18 } },
        .{ .young = .{ 0.300, 0.240, 0.145 }, .old = .{ 0.385, 0.310, 0.195 }, .vein = .{ 0.37, 0.30, 0.20 } },
        .{ .young = .{ 0.175, 0.168, 0.075 }, .old = .{ 0.240, 0.222, 0.105 }, .vein = .{ 0.26, 0.24, 0.13 } },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    for (0..34) |i| {
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const lean = 0.10 + 1.15 * @sqrt(@as(f32, @floatFromInt(i)) / 34);
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const stem = try p.grow(.{ .at = out * plant.splat(0.06) - plant.V{ 0, 0.05, 0 }, .way = out * plant.splat(@sin(lean)) + plant.up * plant.splat(@cos(lean)) + p.stray(0.2), .long = p.between(0.38, 0.72), .thick = .{ 0.008, 0.0025 }, .wander = 0.6, .pull = .{ 0, 0.7, 0 }, .steps = 6, .gnarl = 0.12 });
        try p.wood("bark", stem);
        for (try p.along(stem, .{ .count = 13, .from = 0.15 })) |b| {
            const branch = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t == 1) 0 else 0.8) + p.stray(0.25), .long = p.between(0.11, 0.24) * (1.25 - 0.4 * b.t), .thick = .{ 0.0028, 0.0014 }, .wander = 0.5, .pull = .{ 0, 0.6, 0 }, .steps = 3 });
            try p.wood("bark", branch);
            for (try p.along(branch, .{ .count = 8, .from = 0.1 })) |t| {
                const twig = try p.grow(.{ .at = t.at, .way = t.lean(0.75) + p.stray(0.2), .long = p.between(0.035, 0.095), .thick = .{ 0.0014, 0.0008 }, .pull = .{ 0, 0.4, 0 }, .steps = 2 });
                try p.wood("bark", twig);
                for (try p.along(twig, .{ .count = 2, .from = 0.3 })) |l|
                    try p.leaf("leaf", l.at, l.lean(0.9), l.way + plant.up + p.stray(0.4), p.between(0.008, 0.018));
            }
        }
    }
}
