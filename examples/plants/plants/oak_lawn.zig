//! Stand-ins for the two trees of gale.zig until they have recipes of their own: the oak leafy down to the lawn, and from
//! `age` 1.5 on a slim one that the sky is seen through.

const plant = @import("plant");
const oak = @import("oak.zig");

pub const materials = oak.materials;

pub fn make(p: *plant.Plant) !void {
    if (p.age < 1.5) return oak.grown(p, .{ .high = 13, .wide = 9.4, .clear = 1.7, .leafy = 0.9, .trunk = 0.3, .leader = 0.5, .limbs = 9, .mass = 1.35, .gap = 1.25, .apart = 0.5 }, 9);
    try oak.grown(p, .{ .high = 17, .wide = 6.6, .clear = 4, .leafy = 4, .trunk = 0.19, .leader = 0.8, .wander = 0.03, .limbs = 12, .spread = .{ 0.95, 0.3 }, .mass = 1, .gap = 1.7, .apart = 0.6 }, 6);
}
