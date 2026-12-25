//! The forest's broad-leaved tree, light enough to stand there by the thousand and to go to the browser: 12 m high, its leaves
//! large and right on the branches.

const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .texels = 512 }),
    .leaf = plant.Leaf(.{ .long = 0.15, .texels = 512, .wide = 0.6, .widest = 0.45, .tip = 0.75, .stalk = 0.1, .teeth = 9, .bite = 0.1, .tones = &.{
        .{},
        .{ .young = .{ 0.032, 0.078, 0.015 }, .old = .{ 0.055, 0.110, 0.018 } },
        .{ .young = .{ 0.058, 0.110, 0.016 }, .old = .{ 0.100, 0.150, 0.022 }, .spots = 0.2 },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    const tree = try p.crown(.{ .high = 12, .wide = 9.5, .clear = 3.6, .leafy = 3.2, .trunk = 0.24, .leader = 0.4, .limbs = 6, .mass = 1.3, .apart = 0.6, .branch = 0.8 });
    for (tree.wood) |limb| try p.wood("bark", limb);
    for (tree.branches) |branch| {
        try p.wood("bark", branch);
        for (try p.along(branch, .{ .count = 32, .from = 0.15 })) |l|
            try p.leaf("leaf", l.at, l.lean(1.3 - 0.7 * l.t) + p.stray(0.25), plant.up + p.stray(0.5), p.between(0.14, 0.2));
    }
}
