//! The same, greener and not quite as dark.

const material = @import("material");
const dark = @import("dark_tiles.zig");

pub const size = dark.size;

pub fn make(m: material.Maker) !material.Surface {
    return dark.tiled(m, &.{ .{ 0, .{ 0.013, 0.034, 0.044 } }, .{ 0.5, .{ 0.028, 0.054, 0.072 } }, .{ 1, .{ 0.038, 0.078, 0.115 } } }, 0.5);
}
