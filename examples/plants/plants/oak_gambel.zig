//! A small oak of dry mountain country, twice a man's height: crooked dark stems, bare to the chest, under a crown one sees the sky through.

const plant = @import("plant");
const oak = @import("oak.zig");

const leaf = blk: {
    var l = oak.leaf;
    l.tones = &.{
        .{ .young = .{ 0.050, 0.082, 0.020 }, .old = .{ 0.078, 0.112, 0.027 } },
        .{ .young = .{ 0.036, 0.064, 0.018 }, .old = .{ 0.058, 0.090, 0.024 } },
        .{ .young = .{ 0.078, 0.100, 0.024 }, .old = .{ 0.115, 0.130, 0.032 }, .spots = 0.2 },
    };
    break :blk l;
};
pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.5, 1 }, .ridge = .{ 0.02, 0.10 }, .deep = 0.004, .plate = .{ 0.02, 0.04 }, .lift = 0.0015, .furrow = .{ 0.030, 0.025, 0.020 }, .side = .{ 0.080, 0.070, 0.058 }, .crest = .{ 0.135, 0.122, 0.105 }, .lichen = 0.3 }),
    .leaf = plant.Leaf(leaf),
};

pub fn make(p: *plant.Plant) !void {
    try oak.grown(p, .{ .high = 3.4, .wide = 2.9, .clear = 0.9, .leafy = 1.35, .trunk = 0.055, .limbs = 6, .leader = 0.15, .wander = 0.2, .spread = .{ 0.95, 0.3 }, .mass = 0.42, .gap = 1.35, .apart = 0.28, .branch = 0.42, .gnarl = 0.1, .form = .open }, 7);
}
