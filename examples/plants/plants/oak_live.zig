//! An old evergreen oak of a dry coast: a few long limbs that wind out low from a short trunk, bare for most of their length,
//! and small leaves in loose tufts at their ends with the sky between them.

const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.5, 1 }, .ridge = .{ 0.03, 0.14 }, .deep = 0.006, .plate = .{ 0.03, 0.06 }, .lift = 0.002, .furrow = .{ 0.045, 0.036, 0.026 }, .side = .{ 0.120, 0.104, 0.082 }, .crest = .{ 0.190, 0.172, 0.145 }, .lichen = 0.5 }),
    .leaf = plant.Leaf(.{ .long = 0.05, .texels = 1024, .wide = 0.62, .widest = 0.48, .foot = 0.6, .tip = 0.6, .stalk = 0.08, .teeth = 5, .bite = 0.05, .veins = 5, .curl = 0.3, .roll = -0.5, .roughness = 0.6, .tones = &.{
        .{ .young = .{ 0.105, 0.150, 0.022 }, .old = .{ 0.150, 0.190, 0.030 } },
        .{ .young = .{ 0.070, 0.115, 0.020 }, .old = .{ 0.105, 0.150, 0.026 } },
        .{ .young = .{ 0.160, 0.180, 0.028 }, .old = .{ 0.215, 0.210, 0.036 }, .spots = 0.2 },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    const tree = try p.crown(.{ .high = 8.5, .wide = 13, .clear = 1.5, .leafy = 2.4, .trunk = 0.34, .limbs = 7, .leader = 0.05, .wander = 0.22, .spread = .{ 1.25, 0.45 }, .mass = 0.85, .gap = 1.9, .apart = 0.5, .branch = 0.9, .gnarl = 0.14, .form = .open });
    for (tree.wood) |limb| try p.wood("bark", limb);
    for (tree.branches) |branch| {
        try p.wood("bark", branch);
        for (try p.along(branch, .{ .count = 8, .from = 0.3 })) |b| {
            const twig = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t == 1) 0.1 else 0.9), .long = p.between(0.12, 0.26), .thick = .{ 0.0022, 0.0012 }, .steps = 2 });
            try p.wood("bark", twig);
            for (try p.along(twig, .{ .count = 11, .from = 0.2 })) |l|
                try p.leaf("leaf", l.at, l.lean(1.1), plant.up + p.stray(0.5), p.between(0.045, 0.075));
        }
    }
}
