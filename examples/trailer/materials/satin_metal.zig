//! The same, bead-blasted: a soft pale sheen from all sides.

const material = @import("material");
const bare = @import("bare_metal.zig");

pub const size = bare.size;

pub fn make(m: material.Maker) !material.Surface {
    return bare.brushed(m, .{ 0.24, 0.24, 0.25 }, 0.35);
}
