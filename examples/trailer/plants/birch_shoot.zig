//! What comes up behind a mountain road's kerb: a few whips of birch from one root, knee to waist high, loose enough to see through.

const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.1, 0.2 }, .texels = 256, .ridge = .{ 0.006, 0.05 }, .deep = 0.0002, .plate = .{ 0.005, 0.015 }, .lift = 0.0001, .furrow = .{ 0.050, 0.030, 0.022 }, .side = .{ 0.105, 0.066, 0.048 }, .crest = .{ 0.17, 0.125, 0.10 }, .algae = 0, .lichen = 0.1 }),
    // Broad at the foot and coarsely toothed.
    .leaf = plant.Leaf(.{ .long = 0.065, .texels = 1024, .wide = 0.68, .widest = 0.34, .foot = 0.6, .tip = 1.0, .stalk = 0.2, .teeth = 7, .bite = 0.1, .veins = 6, .slant = 0.75, .curl = 0.3, .roll = -0.15, .rows = 1, .across = 1, .roughness = 0.45, .tones = &.{
        .{ .young = .{ 0.070, 0.129, 0.038 }, .old = .{ 0.094, 0.152, 0.044 }, .vein = .{ 0.132, 0.159, 0.104 } },
        .{ .young = .{ 0.051, 0.098, 0.032 }, .old = .{ 0.073, 0.120, 0.038 }, .vein = .{ 0.109, 0.137, 0.088 } },
        .{ .young = .{ 0.094, 0.114, 0.035 }, .old = .{ 0.148, 0.125, 0.038 }, .vein = .{ 0.163, 0.152, 0.104 }, .dry = 0.03, .spots = 0.3 },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    const stems = 9;
    for (0..stems) |i| {
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const lean = 0.12 + 0.75 * @sqrt(@as(f32, @floatFromInt(i)) / stems);
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const stem = try p.grow(.{ .at = out * plant.splat(0.04) - plant.V{ 0, 0.05, 0 }, .way = out * plant.splat(@sin(lean)) + plant.up * plant.splat(@cos(lean)), .long = p.between(0.55, 1.0), .thick = .{ 0.0065, 0.0015 }, .wander = 0.35, .pull = .{ 0, 0.4, 0 }, .steps = 7, .gnarl = 0.05 });
        try p.wood("bark", stem);
        for (try p.along(stem, .{ .count = 10, .from = 0.2 })) |b| {
            const twig = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t == 1) 0 else 0.8), .long = p.between(0.14, 0.30) * (1.2 - 0.6 * b.t), .thick = .{ 0.0016, 0.0008 }, .wander = 0.4, .pull = .{ 0, 0.3, 0 }, .steps = 3 });
            try p.wood("bark", twig);
            for (try p.along(twig, .{ .count = 9, .from = 0.15 })) |l|
                try p.leaf("leaf", l.at, l.lean(0.8), l.way + plant.up + p.stray(0.5), p.between(0.042, 0.075));
        }
    }
}
