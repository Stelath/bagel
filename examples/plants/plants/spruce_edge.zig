//! A young spruce where a wood ends, 9 m high at its full age here: green to the ground, its boughs close.

const plant = @import("plant");
const spruce = @import("spruce.zig");

pub const materials = spruce.materials;

pub fn make(p: *plant.Plant) !void {
    try spruce.grown(p, .{ .high = 8.8 * p.age, .wide = 2.3 * @sqrt(p.age), .whorls = @intFromFloat(@round(24 * p.age)), .bare = 0.12, .full = 0.9 });
}
