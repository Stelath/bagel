//! The oak of dry mountain sides where sun reaches its foot: a thicket from one root, not much above a man's head and leafy to the ground.

const plant = @import("plant");
const oak = @import("oak.zig");

pub const materials = @import("oak_gambel.zig").materials;

pub fn make(p: *plant.Plant) !void {
    try oak.grown(p, .{ .high = 2.3, .wide = 2.7, .clear = 0.1, .leafy = 0.35, .trunk = 0.04, .limbs = 8, .leader = 0.05, .wander = 0.32, .spread = .{ 0.95, 0.3 }, .mass = 0.34, .gap = 1.6, .apart = 0.28, .branch = 0.36, .gnarl = 0.14, .form = .{ .wide = 0.3, .peak = 0.2, .side = 1.0, .reach = 0.75, .under = 0.3, .narrow = 0.45 } }, 7);
}
