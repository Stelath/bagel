//! The same paint as `white_panel` from another day: a little greyer.

const material = @import("material");
const white = @import("white_panel.zig");

pub const size = white.size;

pub fn make(m: material.Maker) !material.Surface {
    return white.painted(m, .{ 0.435, 0.45, 0.45 });
}
