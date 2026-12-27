//! The same paint in a dull violet grey.

const material = @import("material");
const white = @import("white_panel.zig");

pub const size = white.size;

pub fn make(m: material.Maker) !material.Surface {
    return white.painted(m, .{ 0.045, 0.041, 0.048 });
}
