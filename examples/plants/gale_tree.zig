//! One of the trees on gale.zig's hill, seen from over a kilometre away.

const plant = @import("plant");
const oak = @import("plants/oak.zig");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.5, 1 }, .texels = 512 }),
    // shortcut: a third as light as an oak's, for far trees throw no shade on each other, until they do.
    .leaf = plant.Leaf(.{ .long = 0.12, .texels = 512, .wide = 0.6, .tones = &.{
        .{ .young = .{ 0.013, 0.025, 0.024 }, .old = .{ 0.016, 0.029, 0.026 } },
        .{ .young = .{ 0.022, 0.036, 0.030 }, .old = .{ 0.026, 0.040, 0.032 } },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    try oak.grown(p, .{ .high = 11, .wide = 8, .clear = 1.5, .leafy = 1, .trunk = 0.14, .leader = 0.55, .limbs = 8, .spread = .{ 0.95, 0.35 }, .mass = 1.2, .gap = 1, .apart = 0.8, .branch = 1.2, .foot = .{ .reach = 0.6, .high = 0.15 } }, 8);
}
