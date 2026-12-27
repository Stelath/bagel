//! The same in a greyer blue, with violet in it.

const material = @import("material");
const dark = @import("dark_tiles.zig");

pub const size = dark.size;

pub fn make(m: material.Maker) !material.Surface {
    return dark.tiled(m, &.{ .{ 0, .{ 0.06, 0.045, 0.14 } }, .{ 0.5, .{ 0.05, 0.11, 0.18 } }, .{ 1, .{ 0.07, 0.18, 0.24 } } }, 0.5);
}
