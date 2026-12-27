//! Grey-brown primer on what is not meant to be seen.

const material = @import("material");
const white = @import("white_panel.zig");

pub const size = white.size;

pub fn make(m: material.Maker) !material.Surface {
    return white.painted(m, .{ 0.25, 0.212, 0.2 });
}
