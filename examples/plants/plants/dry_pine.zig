//! A low pine of a dry hill, for afar: some 3.5 m high and as wide, round, olive with dead wood in it. Its needles stand in tufts at
//! the ends of short branches, and about a branch in four is bare. `seed` for another outline, `age` for its size.

const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .texels = 512, .furrow = .{ 0.030, 0.024, 0.019 }, .side = .{ 0.085, 0.068, 0.054 }, .crest = .{ 0.150, 0.128, 0.106 }, .algae = 0, .lichen = 0.2 }),
    .dead = plant.Bark(.{ .texels = 256, .furrow = .{ 0.070, 0.062, 0.054 }, .side = .{ 0.150, 0.135, 0.118 }, .crest = .{ 0.230, 0.212, 0.190 }, .algae = 0, .lichen = 0 }),
    // Thick needles let next to nothing through, so against the sun they are dark, not lime.
    .needles = plant.Leaf(.{ .long = 0.1, .texels = 512, .wide = 0.75, .widest = 0.6, .foot = 0.7, .tip = 0.5, .stalk = 0.1, .needles = 44, .needle = 0.0095, .slant = 0.55, .curl = 0.3, .roll = 0, .fold = 0, .wave = 0, .rows = 1, .across = 1, .roughness = 0.7, .through = .{ 0.05, 0.05, 0.02 }, .tones = &.{
        .{ .young = .{ 0.062, 0.070, 0.026 }, .old = .{ 0.096, 0.098, 0.040 }, .vein = .{ 0.10, 0.08, 0.05 } },
        .{ .young = .{ 0.050, 0.056, 0.022 }, .old = .{ 0.080, 0.080, 0.034 }, .vein = .{ 0.09, 0.07, 0.045 } },
        .{ .young = .{ 0.074, 0.076, 0.030 }, .old = .{ 0.112, 0.102, 0.046 }, .vein = .{ 0.11, 0.08, 0.05 } },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    const size = p.age;
    const tree = try p.crown(.{ .high = 3 * size, .wide = 3 * size, .clear = 0.25 * size, .leafy = 0.35 * size, .trunk = 0.13 * size, .leader = 0.05, .limbs = 6, .wander = 0.2, .mass = 0.42 * size, .flat = 0.75, .gap = 1.1, .apart = 0.3 * size, .branch = 0.42 * size, .gnarl = 0.14, .form = .open });
    for (tree.wood) |limb| try p.wood("bark", limb);
    for (tree.branches) |branch| {
        const bare = p.random.float(f32) < 0.25;
        try p.wood(if (bare) "dead" else "bark", branch);
        for (try p.along(branch, .{ .count = 9, .from = 0.2, .stray = 0.5 })) |b| {
            const twig = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t == 1) 0 else 0.9), .long = p.between(0.08, 0.2) * size, .thick = .{ 0.004, 0.002 }, .wander = 0.4, .pull = .{ 0, 0.5, 0 }, .steps = 1 });
            try p.wood(if (bare) "dead" else "bark", twig);
            if (bare) continue;
            const way = twig.at(1) - twig.at(0.5);
            for (0..4) |i| try p.leaf("needles", twig.at(0.25 + 0.25 * @as(f32, @floatFromInt(i))), way * plant.splat(8) + p.stray(0.9), plant.up + p.stray(0.8), p.between(0.075, 0.115) * size);
        }
    }
}
