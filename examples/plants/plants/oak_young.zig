//! The oak at some twenty years: slim, its limbs still reaching up, and leafy nearly to the ground.

const plant = @import("plant");
const oak = @import("oak.zig");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.5, 1 }, .ridge = .{ 0.02, 0.16 }, .deep = 0.0022, .plate = .{ 0.02, 0.05 }, .lift = 0.0012, .furrow = .{ 0.055, 0.042, 0.028 }, .side = .{ 0.13, 0.105, 0.072 }, .crest = .{ 0.18, 0.155, 0.12 }, .lichen = 0.45 }),
    .leaf = plant.Leaf(oak.leaf),
};

pub fn make(p: *plant.Plant) !void {
    try oak.grown(p, .{ .high = 5, .wide = 3.2, .clear = 1, .leafy = 0.9, .trunk = 0.065, .leader = 0.55, .limbs = 8, .spread = .{ 0.95, 0.35 }, .mass = 0.6, .gap = 1, .apart = 0.36, .branch = 0.55, .foot = .{ .reach = 0.6, .high = 0.15 } }, 8);
}
