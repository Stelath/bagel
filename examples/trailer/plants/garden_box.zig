const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.4, 0.8 }, .texels = 1024, .ridge = .{ 0.020, 0.09 }, .deep = 0.0025, .plate = .{ 0.02, 0.04 }, .lift = 0.001, .furrow = .{ 0.030, 0.017, 0.011 }, .side = .{ 0.085, 0.048, 0.031 }, .crest = .{ 0.145, 0.094, 0.066 }, .algae = 0.1, .lichen = 0.15 }),
    .leaf = plant.Leaf(.{ .long = 0.055, .texels = 1024, .wide = 0.50, .widest = 0.5, .foot = 0.65, .tip = 0.6, .stalk = 0.05, .veins = 5, .curl = 0.25, .roll = -0.5, .roughness = 0.36, .tones = &.{
        .{ .young = .{ 0.022, 0.058, 0.013 }, .old = .{ 0.034, 0.078, 0.018 } },
        .{ .young = .{ 0.016, 0.044, 0.011 }, .old = .{ 0.026, 0.060, 0.015 } },
        .{ .young = .{ 0.029, 0.070, 0.015 }, .old = .{ 0.044, 0.092, 0.020 } },
        .{ .young = .{ 0.062, 0.124, 0.020 }, .old = .{ 0.088, 0.156, 0.027 } },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    const tree = try p.crown(.{ .high = 2.55, .wide = 2.9, .clear = 0.34, .leafy = 0.80, .trunk = 0.095, .limbs = 11, .spread = .{ 1.0, 0.35 }, .leader = 0.08, .mass = 0.45, .gap = 0.8, .apart = 0.26, .branch = 0.34, .gnarl = 0.12, .foot = .{ .reach = 0.6, .high = 0.6 } });
    for (tree.wood) |limb| try p.wood("bark", limb);
    for (tree.branches) |branch| {
        try p.wood("bark", branch);
        for (try p.along(branch, .{ .count = 10, .from = 0.25 })) |b| {
            const twig = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t == 1) 0.1 else 0.9), .long = p.between(0.09, 0.19), .thick = .{ 0.0022, 0.0012 }, .steps = 1 });
            try p.wood("bark", twig);
            for (try p.along(twig, .{ .count = 14, .from = 0.1 })) |l|
                try p.leaf("leaf", l.at, l.lean(0.9), plant.up + l.way + p.stray(0.4), p.between(0.040, 0.066));
        }
    }
}
