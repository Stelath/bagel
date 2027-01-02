const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.5, 1 }, .ridge = .{ 0.03, 0.14 }, .deep = 0.008, .plate = .{ 0.03, 0.06 }, .lift = 0.002, .furrow = .{ 0.035, 0.022, 0.014 }, .side = .{ 0.120, 0.082, 0.056 }, .crest = .{ 0.200, 0.150, 0.110 }, .lichen = 0.3 }),
    .leaf = plant.Leaf(.{ .long = 0.06, .texels = 1024, .wide = 0.62, .widest = 0.48, .foot = 0.6, .tip = 0.6, .stalk = 0.08, .teeth = 5, .bite = 0.05, .veins = 5, .curl = 0.3, .roll = -0.5, .rows = 2, .across = 1, .roughness = 0.5, .tones = &.{
        .{ .young = .{ 0.095, 0.128, 0.016 }, .old = .{ 0.140, 0.165, 0.022 } },
        .{ .young = .{ 0.052, 0.086, 0.015 }, .old = .{ 0.080, 0.115, 0.020 } },
        .{ .young = .{ 0.150, 0.158, 0.020 }, .old = .{ 0.205, 0.190, 0.028 }, .spots = 0.2 },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    const tree = try p.crown(.{ .high = 8.5, .wide = 13, .clear = 1.3, .leafy = 1.9, .trunk = 0.36, .limbs = 9, .leader = 0.05, .wander = 0.42, .spread = .{ 1.20, 0.45 }, .mass = 1.15, .gap = 1.5, .apart = 0.46, .branch = 0.9, .gnarl = 0.22, .form = .open });
    for (tree.wood) |limb| try p.wood("bark", limb);
    for (tree.branches) |branch| {
        try p.wood("bark", branch);
        for (try p.along(branch, .{ .count = 9, .from = 0.25 })) |b| {
            const twig = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t == 1) 0.1 else 0.9), .long = p.between(0.12, 0.28), .thick = .{ 0.0024, 0.0012 }, .steps = 2 });
            try p.wood("bark", twig);
            for (try p.along(twig, .{ .count = 13, .from = 0.15 })) |l|
                try p.leaf("leaf", l.at, l.lean(1.1), plant.up + p.stray(0.5), p.between(0.045, 0.080));
        }
    }
}
