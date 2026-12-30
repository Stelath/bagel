const std = @import("std");
const gravity = @import("world_format").falling.gravity;

pub fn speed(depth: f32) f32 {
    const d = std.math.clamp(depth, 0.06, 2.5);
    return @sqrt(gravity * (d + @min(0.2, 0.7 * d)));
}
