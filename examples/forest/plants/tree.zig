//! The forest's broad-leaved tree where it has light all round: 12 m high and leafy almost to the ground, its leaves large and
//! right on the branches, light enough to stand there by the thousand and to go to the browser.

const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .texels = 512 }),
    .leaf = plant.Leaf(.{ .long = 0.15, .texels = 512, .wide = 0.6, .widest = 0.45, .tip = 0.75, .stalk = 0.1, .teeth = 9, .bite = 0.1, .tones = &.{
        .{},
        .{ .young = .{ 0.028, 0.078, 0.029 }, .old = .{ 0.044, 0.110, 0.040 } },
        .{ .young = .{ 0.046, 0.110, 0.038 }, .old = .{ 0.074, 0.150, 0.050 }, .spots = 0.2 },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    _ = try grown(p, .{ .high = 12, .wide = 8.5, .clear = 2.4, .leafy = 1.8, .trunk = 0.24, .leader = 0.4, .limbs = 6, .mass = 1.4, .apart = 0.7, .branch = 0.8 });
}

pub fn grown(p: *plant.Plant, crown: plant.Crown) !plant.Tree {
    const tree = try p.crown(crown);
    for (tree.wood) |limb| try p.wood("bark", limb);
    for (tree.branches) |branch| {
        try p.wood("bark", branch);
        for (try p.along(branch, .{ .count = 24, .from = 0.15 })) |l|
            try p.leaf("leaf", l.at, l.lean(1.3 - 0.7 * l.t) + p.stray(0.25), plant.up + p.stray(0.5), p.between(0.14, 0.2));
    }
    return tree;
}
