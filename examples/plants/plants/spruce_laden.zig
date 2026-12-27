//! A young spruce as a load of snow bends it, bare of the snow: its shoots are the material `shoot`, for a tool that lays
//! snow on it. `-Dage=2` is twice as high and slim.

const plant = @import("plant");
const spruce = @import("spruce.zig");

pub const materials = .{ .bark = spruce.materials.bark, .shoot = spruce.Shoot(120) };

pub fn make(p: *plant.Plant) !void {
    try spruce.grown(p, .{ .high = 3.6 * p.age, .wide = 1.25 / @sqrt(p.age), .whorls = @intFromFloat(11 * p.age), .load = 1 });
}
