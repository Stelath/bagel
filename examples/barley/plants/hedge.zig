const plant = @import("plant");

pub const materials = .{
    .bark = @import("bare_bush.zig").materials.bark,
    .leaf = plant.Leaf(.{ .long = 0.05, .texels = 1024, .wide = 0.72, .widest = 0.5, .foot = 0.5, .tip = 0.6, .stalk = 0.08, .veins = 5, .curl = 0.3, .roll = -0.2, .roughness = 0.75, .tones = &.{
        .{ .young = .{ 0.018, 0.034, 0.014 }, .old = .{ 0.024, 0.043, 0.017 } },
        .{ .young = .{ 0.013, 0.027, 0.011 }, .old = .{ 0.018, 0.034, 0.014 } },
        .{ .young = .{ 0.027, 0.047, 0.018 }, .old = .{ 0.034, 0.056, 0.021 } },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    const tree = try p.crown(.{ .high = 2.7, .wide = 3.2, .clear = 0.25, .leafy = 1.15, .trunk = 0.08, .limbs = 9, .spread = .{ 1.1, 0.35 }, .leader = 0.1, .mass = 0.45, .gap = 0.7, .apart = 0.26, .branch = 0.34, .gnarl = 0.15, .foot = .{ .reach = 0.6, .high = 0.6 } });
    for (tree.wood) |limb| try p.wood("bark", limb);
    for (tree.branches) |branch| {
        try p.wood("bark", branch);
        for (try p.along(branch, .{ .count = 9, .from = 0.2 })) |b| {
            const twig = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t == 1) 0.1 else 0.9), .long = p.between(0.10, 0.22), .thick = .{ 0.0016, 0.001 }, .steps = 1 });
            try p.wood("bark", twig);
            for (try p.along(twig, .{ .count = 10, .from = 0.1 })) |l|
                try p.leaf("leaf", l.at, l.lean(1.0), plant.up + l.way + p.stray(0.5), p.between(0.045, 0.070));
        }
    }
}
