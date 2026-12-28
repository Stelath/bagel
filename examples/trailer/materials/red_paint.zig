//! The same paint as `white_panel`, red.

const material = @import("material");
const white = @import("white_panel.zig");

pub const size = white.size;

pub fn make(m: material.Maker) !material.Surface {
    return white.painted(m, .{ 0.33, 0.052, 0.024 });
}
