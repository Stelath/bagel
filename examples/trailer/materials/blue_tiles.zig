//! The same in deep blue, a strip of violet here and there.

const material = @import("material");
const dark = @import("dark_tiles.zig");

pub const size = dark.size;

pub fn make(m: material.Maker) !material.Surface {
    return dark.tiled(m, &.{ .{ 0, .{ 0.021, 0.019, 0.066 } }, .{ 0.3, .{ 0.015, 0.033, 0.072 } }, .{ 0.6, .{ 0.034, 0.05, 0.098 } }, .{ 1, .{ 0.036, 0.09, 0.145 } } }, 1);
}
