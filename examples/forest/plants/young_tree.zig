//! The forest's broad-leaved tree (tree.zig) thirty years younger: a thin straight stem, short limbs almost to the ground and the lighter
//! green of one that still grows fast.

const plant = @import("plant");
const tree = @import("tree.zig");

pub const materials = tree.dressed(.{ 1.3, 1.15, 0.95 });

pub fn make(p: *plant.Plant) !void {
    _ = try tree.grown(p, .{ .high = 8, .wide = 5, .clear = 1.1, .leafy = 0.9, .trunk = 0.095, .leader = 0.75, .limbs = 9, .spread = .{ 1.0, 0.35 }, .wander = 0.05, .mass = 0.8, .gap = 1.1, .apart = 0.85, .branch = 1.0, .form = tree.open });
}
