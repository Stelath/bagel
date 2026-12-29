//! A small oak of dry mountain country, twice a man's height: crooked dark stems, bare to the chest, under a crown one sees the sky through.

const plant = @import("plant");
const oak = @import("oak.zig");

const leaf = blk: {
    var l = oak.leaf;
    l.tones = &.{
        .{ .young = .{ 0.050, 0.092, 0.032 }, .old = .{ 0.074, 0.122, 0.041 } },
        .{ .young = .{ 0.037, 0.072, 0.027 }, .old = .{ 0.057, 0.100, 0.036 } },
        .{ .young = .{ 0.068, 0.103, 0.034 }, .old = .{ 0.096, 0.132, 0.045 }, .spots = 0.2 },
    };
    break :blk l;
};
pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.5, 1 }, .ridge = .{ 0.02, 0.10 }, .deep = 0.004, .plate = .{ 0.02, 0.04 }, .lift = 0.0015, .furrow = .{ 0.030, 0.025, 0.020 }, .side = .{ 0.080, 0.070, 0.058 }, .crest = .{ 0.135, 0.122, 0.105 }, .lichen = 0.3 }),
    .leaf = plant.Leaf(leaf),
};

pub fn make(p: *plant.Plant) !void {
    try oak.grown(p, .{ .high = 4.0, .wide = 2.9, .clear = 1.45, .leafy = 1.9, .trunk = 0.055, .limbs = 6, .leader = 0.15, .wander = 0.2, .spread = .{ 0.95, 0.3 }, .mass = 0.42, .gap = 1.7, .apart = 0.28, .branch = 0.42, .gnarl = 0.1, .form = .open }, 7);
}
