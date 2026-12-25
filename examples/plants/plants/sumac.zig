//! Laurel sumac, the big bush of dry coast hills: smooth red twigs and long leaves folded up along the rib like a boat.

const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.4, 0.8 }, .texels = 1024, .ridge = .{ 0.02, 0.12 }, .deep = 0.0008, .plate = .{ 0.012, 0.03 }, .lift = 0.0006, .furrow = .{ 0.065, 0.045, 0.034 }, .side = .{ 0.15, 0.115, 0.09 }, .crest = .{ 0.22, 0.185, 0.15 }, .algae = 0, .lichen = 0.1 }),
    .twig = plant.Bark(.{ .size = .{ 0.1, 0.2 }, .texels = 256, .ridge = .{ 0.006, 0.05 }, .deep = 0.0002, .plate = .{ 0.005, 0.015 }, .lift = 0.0001, .furrow = .{ 0.11, 0.028, 0.018 }, .side = .{ 0.17, 0.05, 0.03 }, .crest = .{ 0.22, 0.085, 0.05 }, .algae = 0, .lichen = 0 }),
    .leaf = plant.Leaf(.{
        .long = 0.1,
        .texels = 1024,
        .wide = 0.42,
        .widest = 0.42,
        .foot = 0.6,
        .tip = 0.75,
        .stalk = 0.2,
        .veins = 13,
        .slant = 1.1,
        .fold = 0.75,
        .curl = 0.45,
        .roll = 0,
        .rows = 3,
        .roughness = 0.38,
        .tones = &.{
            .{ .young = .{ 0.060, 0.098, 0.030 }, .old = .{ 0.090, 0.130, 0.042 }, .vein = .{ 0.20, 0.17, 0.07 }, .edge = .{ 0.20, 0.06, 0.03 } },
            .{ .young = .{ 0.048, 0.082, 0.027 }, .old = .{ 0.074, 0.110, 0.038 }, .vein = .{ 0.17, 0.15, 0.065 }, .edge = .{ 0.17, 0.055, 0.03 } },
            .{ .young = .{ 0.060, 0.098, 0.030 }, .old = .{ 0.090, 0.130, 0.042 }, .vein = .{ 0.20, 0.17, 0.07 }, .edge = .{ 0.20, 0.06, 0.03 } },
            .{ .young = .{ 0.048, 0.082, 0.027 }, .old = .{ 0.074, 0.110, 0.038 }, .vein = .{ 0.17, 0.15, 0.065 }, .edge = .{ 0.17, 0.055, 0.03 } },
            // The newest at the tips are copper.
            .{ .young = .{ 0.13, 0.075, 0.030 }, .old = .{ 0.17, 0.11, 0.035 }, .vein = .{ 0.24, 0.10, 0.05 }, .edge = .{ 0.24, 0.05, 0.03 }, .dry = 0.03 },
        },
    }),
};

pub fn make(p: *plant.Plant) !void {
    for (0..14) |i| {
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const lean = 0.1 + 1.0 * @sqrt(@as(f32, @floatFromInt(i)) / 14);
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const stem = try p.grow(.{ .at = out * plant.splat(0.09) - plant.V{ 0, 0.08, 0 }, .way = out * plant.splat(@sin(lean)) + plant.up * plant.splat(@cos(lean)), .long = p.between(1.9, 2.5), .thick = .{ 0.03, 0.007 }, .wander = 0.4, .pull = .{ 0, 0.55, 0 }, .steps = 9, .gnarl = 0.06 });
        try p.wood("bark", stem);
        for (try p.along(stem, .{ .count = 12, .from = 0.25 })) |b| {
            const branch = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t == 1) 0 else 0.8), .long = p.between(0.45, 0.75) * (1.2 - 0.4 * b.t), .thick = .{ 0.007, 0.003 }, .wander = 0.35, .pull = .{ 0, 0.6, 0 }, .steps = 5, .on = &stem });
            try p.wood("bark", branch);
            for (try p.along(branch, .{ .count = 8, .from = 0.2 })) |t| {
                const twig = try p.grow(.{ .at = t.at, .way = t.lean(if (t.t == 1) 0 else 0.7), .long = p.between(0.16, 0.3), .thick = .{ 0.0026, 0.0016 }, .pull = .{ 0, 0.6, 0 }, .steps = 3 });
                try p.wood("twig", twig);
                for (try p.along(twig, .{ .count = 11, .from = 0.12 })) |l|
                    try p.leaf("leaf", l.at, l.lean(1.0 - 0.6 * l.t), l.way + p.stray(0.25), p.between(0.075, 0.11) * (1.1 - 0.35 * l.t));
            }
        }
    }
}
