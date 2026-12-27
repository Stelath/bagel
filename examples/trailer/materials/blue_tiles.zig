//! The same in deep blue, a strip of violet here and there.

const material = @import("material");
const dark = @import("dark_tiles.zig");

pub const size = dark.size;

pub fn make(m: material.Maker) !material.Surface {
    return dark.tiled(m, &.{ .{ 0, .{ 0.021, 0.019, 0.066 } }, .{ 0.3, .{ 0.015, 0.033, 0.072 } }, .{ 0.6, .{ 0.02, 0.06, 0.105 } }, .{ 1, .{ 0.02, 0.11, 0.155 } } }, 1);
}
