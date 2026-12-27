//! The same film, black.

const material = @import("material");
const foil = @import("foil.zig");

pub const size = foil.size;

pub fn make(m: material.Maker) !material.Surface {
    return foil.crumpled(m, .{ 0.06, 0.06, 0.055 }, 0.3);
}
