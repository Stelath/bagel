//! The same, greener and not quite as dark.

const material = @import("material");
const dark = @import("dark_tiles.zig");

pub const size = dark.size;

pub fn make(m: material.Maker) !material.Surface {
    return dark.tiled(m, &.{ .{ 0, .{ 0.013, 0.034, 0.044 } }, .{ 0.5, .{ 0.022, 0.074, 0.088 } }, .{ 1, .{ 0.032, 0.11, 0.14 } } }, 0.5);
}
