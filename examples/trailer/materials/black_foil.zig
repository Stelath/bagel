//! The same film, black.

const material = @import("material");
const foil = @import("foil.zig");

pub const size = foil.size;

pub fn make(m: material.Maker) !material.Surface {
    return foil.crumpled(m, .{ 0.2, 0.195, 0.185 }, 0.36);
}
