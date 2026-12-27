//! An oak among the forest's trees (tree.zig): lobed leaves, rough grey bark, heavy limbs and a crown wider than it is high.

const plant = @import("plant");
const tree = @import("tree.zig");

const green: plant.Shape = .{ .long = 0.1, .texels = 1024, .wide = 0.62, .widest = 0.62, .foot = 0.95, .tip = 0.5, .stalk = 0.08, .lobes = 4.6, .cut = 0.55, .slant = 0.75, .outline = 13, .curl = 0.6, .roughness = 0.75, .tones = &.{
    .{ .young = .{ 0.060, 0.118, 0.040 }, .old = .{ 0.085, 0.152, 0.052 } },
    .{ .young = .{ 0.048, 0.100, 0.034 }, .old = .{ 0.072, 0.132, 0.044 } },
    .{ .young = .{ 0.082, 0.138, 0.040 }, .old = .{ 0.115, 0.176, 0.054 }, .spots = 0.2 },
} };

pub const materials = .{
    .bark = plant.Bark(.{ .texels = 512, .furrow = .{ 0.026, 0.020, 0.014 }, .side = .{ 0.088, 0.072, 0.050 }, .crest = .{ 0.142, 0.129, 0.104 } }),
    .leaf = plant.Leaf(tree.tinted(green, tree.shade)),
    .sun = plant.Leaf(tree.tinted(green, tree.sun)),
};

pub fn make(p: *plant.Plant) !void {
    _ = try tree.grown(p, .{ .high = 12.5, .wide = 11, .clear = 2.3, .leafy = 2.0, .trunk = 0.36, .leader = 0.2, .wander = 0.05, .limbs = 6, .mass = 1.25, .gap = 1.25, .apart = 1.15, .branch = 1.4, .foot = .{ .reach = 1.2 }, .form = tree.open });
}
