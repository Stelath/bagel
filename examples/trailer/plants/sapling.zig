//! A nursery's young tree in its black pot.

const plant = @import("plant");
const V = plant.V;

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.1, 0.2 }, .texels = 256, .ridge = .{ 0.006, 0.05 }, .deep = 0.0002, .plate = .{ 0.005, 0.015 }, .lift = 0.0001, .furrow = .{ 0.050, 0.038, 0.026 }, .side = .{ 0.105, 0.082, 0.056 }, .crest = .{ 0.17, 0.14, 0.10 }, .algae = 0, .lichen = 0.1 }),
    .pot = plant.Bark(.{ .size = .{ 0.4, 0.4 }, .texels = 256, .ridge = .{ 0.1, 0.1 }, .deep = 0.0001, .plate = .{ 0.1, 0.1 }, .lift = 0.0001, .furrow = .{ 0.008, 0.008, 0.009 }, .side = .{ 0.012, 0.012, 0.013 }, .crest = .{ 0.016, 0.016, 0.017 }, .algae = 0, .lichen = 0 }),
    .leaf = plant.Leaf(.{ .long = 0.06, .texels = 512, .wide = 0.42, .widest = 0.4, .foot = 0.6, .tip = 1.0, .stalk = 0.12, .veins = 6, .slant = 0.7, .curl = 0.3, .roll = -0.15, .rows = 1, .across = 1, .roughness = 0.5, .tones = &.{
        .{ .young = .{ 0.095, 0.098, 0.016 }, .old = .{ 0.150, 0.130, 0.020 }, .vein = .{ 0.16, 0.15, 0.05 } },
        .{ .young = .{ 0.060, 0.070, 0.015 }, .old = .{ 0.095, 0.098, 0.018 }, .vein = .{ 0.12, 0.13, 0.05 } },
        .{ .young = .{ 0.130, 0.090, 0.016 }, .old = .{ 0.190, 0.110, 0.020 }, .vein = .{ 0.18, 0.13, 0.05 }, .dry = 0.03, .spots = 0.3 },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    try p.wood("pot", try p.grow(.{ .at = .{ 0, -0.02, 0 }, .way = plant.up, .long = 0.34, .thick = .{ 0.15, 0.19 }, .steps = 2 }));
    const stem = try p.grow(.{ .at = .{ 0, 0.3, 0 }, .way = plant.up + p.stray(0.08), .long = p.between(1.3, 1.8), .thick = .{ 0.012, 0.004 }, .wander = 0.15, .pull = .{ 0, 0.3, 0 }, .steps = 8, .gnarl = 0.03 });
    try p.wood("bark", stem);
    for (try p.along(stem, .{ .count = 16, .from = 0.22 })) |b| {
        const twig = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t == 1) 0 else 0.9), .long = p.between(0.25, 0.55) * (1.25 - 0.7 * b.t), .thick = .{ 0.003, 0.001 }, .wander = 0.4, .pull = .{ 0, 0.5, 0 }, .steps = 4 });
        try p.wood("bark", twig);
        for (try p.along(twig, .{ .count = 16, .from = 0.15 })) |l|
            try p.leaf("leaf", l.at, l.lean(0.8), l.way + plant.up + p.stray(0.5), p.between(0.045, 0.085));
    }
}
