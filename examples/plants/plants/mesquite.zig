//! Desert scrub, a mesquite's thicket: as the scrub oak (scrub_oak.zig), with leaves of a dull, dusty olive.

const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.5, 1 }, .texels = 1024, .ridge = .{ 0.02, 0.07 }, .deep = 0.003, .plate = .{ 0.018, 0.025 }, .lift = 0.002, .furrow = .{ 0.05, 0.043, 0.035 }, .side = .{ 0.14, 0.125, 0.105 }, .crest = .{ 0.215, 0.20, 0.175 }, .algae = 0.05, .lichen = 0.5 }),
    .leaf = plant.Leaf(.{
        .long = 0.03,
        .texels = 1024,
        .wide = 0.6,
        .widest = 0.5,
        .foot = 0.5,
        .tip = 0.5,
        .stalk = 0.08,
        .teeth = 5,
        .bite = 0.14,
        .veins = 5,
        .curl = 0.3,
        .roll = -0.6,
        .fold = 0,
        .wave = 0.05,
        .rows = 1,
        .across = 1,
        .roughness = 0.4,
        .tones = &.{
            .{ .young = .{ 0.037, 0.037, 0.014 }, .old = .{ 0.056, 0.050, 0.020 }, .vein = .{ 0.14, 0.15, 0.06 } },
            .{ .young = .{ 0.030, 0.031, 0.013 }, .old = .{ 0.046, 0.042, 0.017 }, .vein = .{ 0.12, 0.13, 0.055 } },
            .{ .young = .{ 0.062, 0.049, 0.018 }, .old = .{ 0.092, 0.064, 0.025 }, .vein = .{ 0.17, 0.16, 0.07 }, .dry = 0.03, .spots = 0.4 },
        },
    }),
};

pub fn make(p: *plant.Plant) !void {
    const bush = try p.crown(.{ .high = 2.6, .wide = 3.2, .clear = 0.12, .leafy = 0.35, .trunk = 0.085, .limbs = 8, .spread = .{ 1.1, 0.2 }, .leader = 0.05, .mass = 0.42, .gap = 0.95, .apart = 0.27, .branch = 0.36, .gnarl = 0.1, .foot = .{ .reach = 0.5, .high = 0.08 } });
    for (bush.wood) |limb| try p.wood("bark", limb);
    for (bush.branches) |branch| {
        try p.wood("bark", branch);
        for (try p.along(branch, .{ .count = 9, .from = 0.15 })) |b| {
            const twig = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t == 1) 0.1 else 0.9), .long = p.between(0.07, 0.15), .thick = .{ 0.0016, 0.001 }, .steps = 2 });
            try p.wood("bark", twig);
            for (try p.along(twig, .{ .count = 11, .from = 0.1 })) |l|
                try p.leaf("leaf", l.at, l.lean(1.0), plant.up + l.way + p.stray(0.4), p.between(0.026, 0.044));
        }
    }
}
