//! The oak in late October: brown, gold and the last green, a third of it on the ground.

const plant = @import("plant");
const oak = @import("oak.zig");

const leaf = turned: {
    var s = oak.leaf;
    s.curl = 0.9;
    s.stray = 1.6;
    s.wave = 0.05;
    s.roughness = 0.8;
    s.tones = &.{
        .{ .young = .{ 0.20, 0.105, 0.022 }, .old = .{ 0.32, 0.17, 0.030 }, .vein = .{ 0.34, 0.24, 0.08 }, .edge = .{ 0.14, 0.065, 0.022 }, .dry = 0.05, .spots = 0.7 },
        .{ .young = .{ 0.13, 0.062, 0.020 }, .old = .{ 0.21, 0.098, 0.028 }, .vein = .{ 0.26, 0.15, 0.06 }, .edge = .{ 0.09, 0.043, 0.018 }, .dry = 0.06, .spots = 0.9 },
        // It turns from its edge, and stays green the longest by its veins.
        .{ .young = .{ 0.085, 0.105, 0.016 }, .old = .{ 0.34, 0.215, 0.028 }, .vein = .{ 0.25, 0.23, 0.06 }, .edge = .{ 0.22, 0.105, 0.025 }, .dry = 0.07, .spots = 0.6 },
    };
    break :turned s;
};
pub const materials = .{ .bark = oak.bark, .leaf = plant.Leaf(leaf) };

pub fn make(p: *plant.Plant) !void {
    try oak.grown(p, .{ .high = 10, .wide = 10, .clear = 2, .leafy = 1.8, .trunk = 0.34, .mass = 1.2, .gap = 1.15, .apart = 0.5, .form = .open }, 6);
}
