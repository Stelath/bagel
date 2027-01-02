const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .texels = 512, .furrow = .{ 0.030, 0.024, 0.019 }, .side = .{ 0.085, 0.068, 0.054 }, .crest = .{ 0.150, 0.128, 0.106 }, .algae = 0, .lichen = 0.2 }),
    .dead = plant.Bark(.{ .texels = 256, .furrow = .{ 0.070, 0.062, 0.054 }, .side = .{ 0.150, 0.135, 0.118 }, .crest = .{ 0.230, 0.212, 0.190 }, .algae = 0, .lichen = 0 }),
    .needles = plant.Leaf(.{ .long = 0.1, .texels = 512, .wide = 0.9, .widest = 0.6, .foot = 0.8, .tip = 0.5, .stalk = 0.1, .needles = 80, .needle = 0.018, .slant = 0.55, .curl = 0.3, .roll = 0, .fold = 0, .wave = 0, .rows = 1, .across = 1, .roughness = 0.7, .through = .{ 0.09, 0.09, 0.035 }, .tones = &.{
        .{ .young = .{ 0.175, 0.165, 0.066 }, .old = .{ 0.245, 0.212, 0.098 }, .vein = .{ 0.10, 0.08, 0.05 } },
        .{ .young = .{ 0.140, 0.136, 0.056 }, .old = .{ 0.205, 0.180, 0.084 }, .vein = .{ 0.09, 0.07, 0.045 } },
        .{ .young = .{ 0.205, 0.172, 0.072 }, .old = .{ 0.285, 0.218, 0.104 }, .vein = .{ 0.11, 0.08, 0.05 } },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    const size = p.age;
    const tree = try p.crown(.{ .high = 2.5 * size, .wide = 3.2 * size, .clear = 0.25 * size, .leafy = 0.35 * size, .trunk = 0.13 * size, .leader = 0.05, .limbs = 6, .wander = 0.2, .mass = 0.42 * size, .flat = 0.75, .gap = 1.1, .apart = 0.3 * size, .branch = 0.42 * size, .gnarl = 0.14, .form = .open });
    for (tree.wood) |limb| try p.wood("bark", limb);
    for (tree.branches) |branch| {
        const bare = p.random.float(f32) < 0.1;
        try p.wood(if (bare) "dead" else "bark", branch);
        for (try p.along(branch, .{ .count = 9, .from = 0.2, .stray = 0.5 })) |b| {
            const twig = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t == 1) 0 else 0.9), .long = p.between(0.08, 0.2) * size, .thick = .{ 0.004, 0.002 }, .wander = 0.4, .pull = .{ 0, 0.5, 0 }, .steps = 1 });
            try p.wood(if (bare) "dead" else "bark", twig);
            if (bare) continue;
            const way = twig.at(1) - twig.at(0.5);
            for (0..4) |i| try p.leaf("needles", twig.at(0.25 + 0.25 * @as(f32, @floatFromInt(i))), way * plant.splat(8) + p.stray(0.9), plant.up + p.stray(0.8), p.between(0.2, 0.28) * size);
        }
    }
}
