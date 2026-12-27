//! The same in navy, between the blue ones and the black.

const material = @import("material");
const dark = @import("dark_tiles.zig");

pub const size = dark.size;

pub fn make(m: material.Maker) !material.Surface {
    return dark.tiled(m, &.{ .{ 0, .{ 0.009, 0.018, 0.032 } }, .{ 0.5, .{ 0.029, 0.034, 0.064 } }, .{ 1, .{ 0.043, 0.054, 0.104 } } }, 0.5);
}
