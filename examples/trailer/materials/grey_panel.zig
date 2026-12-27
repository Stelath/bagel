//! The same paint a shade darker, for covers let into white panels.

const material = @import("material");
const white = @import("white_panel.zig");

pub const size = white.size;

pub fn make(m: material.Maker) !material.Surface {
    return white.painted(m, .{ 0.62, 0.62, 0.585 });
}
