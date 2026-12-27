//! The same in a greyer blue, with violet in it.

const material = @import("material");
const dark = @import("dark_tiles.zig");

pub const size = dark.size;

pub fn make(m: material.Maker) !material.Surface {
    return dark.tiled(m, &.{ .{ 0, .{ 0.04, 0.03, 0.11 } }, .{ 0.5, .{ 0.032, 0.07, 0.13 } }, .{ 1, .{ 0.045, 0.125, 0.18 } } }, 0.5);
}
