//! The same paint, warmer: baked by the sun.

const material = @import("material");
const white = @import("white_panel.zig");

pub const size = white.size;

pub fn make(m: material.Maker) !material.Surface {
    return white.painted(m, .{ 0.74, 0.67, 0.709 });
}
