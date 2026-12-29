//! A young spruce as a load of snow bends it, bare of the snow: its shoots are the material `shoot`, for a tool that lays
//! snow on it. `-Dage=2` is twice as high and slim.

const plant = @import("plant");
const spruce = @import("spruce.zig");

pub const materials = .{ .bark = spruce.materials.bark, .young = spruce.young, .shoot = spruce.materials.shoot };

pub fn make(p: *plant.Plant) !void {
    try spruce.grown(p, .{ .high = 3.6 * p.age, .wide = 1.25 / @sqrt(p.age), .whorls = @intFromFloat(14 * p.age), .load = 0.8, .bare = 0, .between = 0.7, .twigs = 0.09, .full = 1.2 });
}
