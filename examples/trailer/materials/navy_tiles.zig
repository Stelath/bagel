//! The same in navy, between the blue ones and the black.

const material = @import("material");
const dark = @import("dark_tiles.zig");

pub const size = dark.size;

pub fn make(m: material.Maker) !material.Surface {
    return dark.tiled(m, &.{ .{ 0, .{ 0.009, 0.018, 0.032 } }, .{ 0.5, .{ 0.017, 0.039, 0.067 } }, .{ 1, .{ 0.025, 0.065, 0.11 } } }, 0.5);
}
