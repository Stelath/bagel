//! A spruce of some thirty years in the open: a broad cone of boughs in tiers, green down to the ground.

const plant = @import("plant");
const spruce = @import("spruce.zig");

pub const materials = spruce.materials;

pub fn make(p: *plant.Plant) !void {
    try spruce.grown(p, .{ .high = 8 * p.age, .wide = 2.9 * p.age, .whorls = 22, .load = 0.25, .bare = 0.15, .between = 0.5, .cone = 1, .hang = 1.8 });
}
