//! An old box clipped up into a small tree: a bare crooked stem that forks low, under a thick dark dome of small hard leaves.

const plant = @import("plant");

pub const materials = .{
    .bark = @import("scrub_oak.zig").materials.bark,
    .leaf = plant.Leaf(.{ .long = 0.03, .texels = 1024, .wide = 0.55, .widest = 0.5, .foot = 0.7, .tip = 0.7, .stalk = 0.05, .veins = 4, .curl = 0.25, .roll = -0.5, .roughness = 0.42, .tones = &.{
        .{ .young = .{ 0.034, 0.078, 0.017 }, .old = .{ 0.050, 0.104, 0.023 } },
        .{ .young = .{ 0.024, 0.060, 0.014 }, .old = .{ 0.036, 0.082, 0.019 } },
        .{ .young = .{ 0.062, 0.112, 0.022 }, .old = .{ 0.086, 0.140, 0.029 } },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    const tree = try p.crown(.{ .high = 2.6, .wide = 2.7, .clear = 0.85, .leafy = 1.15, .trunk = 0.095, .limbs = 8, .spread = .{ 1.0, 0.3 }, .leader = 0.1, .mass = 0.45, .gap = 0.8, .apart = 0.26, .branch = 0.32, .gnarl = 0.12, .foot = .{ .reach = 0.6, .high = 0.6 } });
    for (tree.wood) |limb| try p.wood("bark", limb);
    for (tree.branches) |branch| {
        try p.wood("bark", branch);
        for (try p.along(branch, .{ .count = 10, .from = 0.2 })) |b| {
            const twig = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t == 1) 0.1 else 0.9), .long = p.between(0.08, 0.17), .thick = .{ 0.0016, 0.001 }, .steps = 1 });
            try p.wood("bark", twig);
            for (try p.along(twig, .{ .count = 20, .from = 0.1 })) |l|
                try p.leaf("leaf", l.at, l.lean(1.0), plant.up + l.way + p.stray(0.4), p.between(0.030, 0.046));
        }
    }
}
