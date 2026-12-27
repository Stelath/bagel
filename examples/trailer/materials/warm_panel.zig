//! The same paint, warmer: baked by the sun.

const material = @import("material");
const white = @import("white_panel.zig");

pub const size = white.size;

pub fn make(m: material.Maker) !material.Surface {
    return white.painted(m, .{ 0.85, 0.82, 0.835 });
}
